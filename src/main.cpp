#include "controllers/DiscordController.h"
#include "controllers/LastFmController.h"
#include "controllers/SpotifyController.h"
#include "controllers/LibraryController.h"
#ifdef Q_OS_WIN
#include "controllers/MediaKeys.h"
#include "controllers/MemoryTrim.h"
#elif !defined(Q_OS_ANDROID) && !defined(Q_OS_IOS)
#include "controllers/Mpris.h"
#endif
#include "controllers/PlaylistController.h"
#include "controllers/WifiSyncController.h"
#ifdef Q_OS_ANDROID
#include "controllers/AndroidMediaSession.h"
#include "controllers/QmlDevReload.h"
#include <QJniObject>
#include <QtCore/private/qandroidextras_p.h> // QAndroidService
#elif defined(Q_OS_IOS)
#include "controllers/IosMediaSession.h"
#endif
#include "controllers/PlayerController.h"
#include "controllers/SettingsController.h"
#include "controllers/SlskdController.h"
#include "controllers/StatsController.h"
#include "controllers/TrayController.h"
#include "controllers/UpdateController.h"
#include "controllers/WindowFrame.h"
#include "core/LyricsFetcher.h"
#include "core/LibraryDatabase.h"
#include "core/LibrarySidecar.h"
#include "core/PlaylistSync.h"
#include "core/StatsDatabase.h"
#include "core/UserDataMigration.h"
#include "providers/CoverImageProvider.h"
#include "providers/WallpaperImageProvider.h"
#include "providers/LibraryModel.h"

#include <QApplication>
#include <QDir>
#include <QIcon>
#include <QLocalServer>
#include <QLocalSocket>
#include <QQmlApplicationEngine>
#include <QQuickWindow>
#include <QSettings>
#include <QStandardPaths>
#include <QTimer>

#include <functional>
#include <utility>

#ifdef Q_OS_WIN
#include <qt_windows.h>
#include <dwmapi.h>
#else
#include <QFont>
#include <QFontDatabase>
#endif

namespace {

// What Wi-Fi sync reads and writes. All the arguments must outlive the controller.
WifiSyncController::Hooks syncHooks(const SettingsController &settings, LibraryDatabase &libraryData,
                                    LibraryController &library, PlaylistController &playlists, StatsDatabase &stats,
                                    std::function<void()> rescan, std::function<void()> statsImported,
                                    StatsController *photos = nullptr)
{
    const auto takeMeta = [&library, &playlists, photos](bool changed, const QJsonObject &doc, bool fromComputer) {
        if (photos) // the phone takes the computer's artist photos; the computer only adds what it lacks
            photos->applyArtistPhotos(doc.value(QStringLiteral("artistPhotos")).toObject(), fromComputer);
        if (changed) {
            emit library.metaChanged();
            emit playlists.playlistsChanged();
        }
        playlists.takeSyncImages(doc.value(QStringLiteral("playlistImages")).toObject());
    };
    return {
        [&settings] { return settings.libraryFolder(); },
        [&, photos] {
            QJsonObject doc = PlaylistSync::computerDoc(libraryData, settings.libraryFolder(), QSettings());
            doc.insert(QStringLiteral("playlistImages"), playlists.syncImages()); // only for sync, not the sidecar
            doc.insert(QStringLiteral("collections"), QJsonObject::fromVariantMap(library.syncCollections()));
            if (photos)
                doc.insert(QStringLiteral("artistPhotos"), photos->artistPhotos());
            return doc;
        },
        [&, takeMeta](const QJsonObject &doc) {
            QSettings store;
            takeMeta(PlaylistSync::takePhone(libraryData, doc, settings.libraryFolder(), store), doc, false);
        },
        [&, photos] {
            QJsonObject doc = PlaylistSync::phoneDoc(libraryData, settings.libraryFolder(), QSettings());
            doc.insert(QStringLiteral("playlistImages"), playlists.syncImages());
            if (photos)
                doc.insert(QStringLiteral("artistPhotos"), photos->artistPhotos());
            return doc;
        },
        [&, takeMeta](const QJsonObject &doc, const QJsonObject &sent) {
            QSettings store;
            takeMeta(PlaylistSync::takeComputer(libraryData, doc, sent, settings.libraryFolder(), store), doc, true);
            if (doc.contains(QStringLiteral("collections"))) // an older computer: keep what is here
                library.setCollections(doc.value(QStringLiteral("collections")).toObject().toVariantMap());
        },
        std::move(rescan),
        [&] { return stats.exportJson(settings.libraryFolder()); },
        [&, statsImported = std::move(statsImported)](const QByteArray &json) {
            if (stats.importJson(json, settings.libraryFolder(), true) > 0)
                statsImported();
        },
#ifdef Q_OS_ANDROID
        [] {
            return QJniObject::callStaticMethod<jboolean>("io/github/beeprat/grim/GrimSyncService", "canAutoSync",
                                                          "(Landroid/content/Context;)Z",
                                                          QNativeInterface::QAndroidApplication::context());
        },
#elif defined(Q_OS_IOS)
        &IosMediaSession::canAutoSync,
#else
        {},
#endif
    };
}

#ifdef Q_OS_ANDROID
void showSongsAdded(int count)
{
    QJniObject::callStaticMethod<void>("io/github/beeprat/grim/GrimSyncService", "songsAdded",
                                       "(Landroid/content/Context;I)V",
                                       QNativeInterface::QAndroidApplication::context(), jint(count));
}

void showDeletesWaiting(int count)
{
    QJniObject::callStaticMethod<void>("io/github/beeprat/grim/GrimSyncService", "deletesWaiting",
                                       "(Landroid/content/Context;I)V",
                                       QNativeInterface::QAndroidApplication::context(), jint(count));
}

// One auto-sync without a window, in GrimSyncJob's process. The app itself is not running then.
int syncOnly(int argc, char *argv[])
{
    // Not QCoreApplication: the service's start waits for this one, and nothing else in the process would run.
    QAndroidService app(argc, argv);
    QCoreApplication::setOrganizationName(QStringLiteral("grimPlayer")); // as in main()
    QCoreApplication::setApplicationName(QStringLiteral("grimPlayer"));
    const QString dataDir = QStandardPaths::writableLocation(QStandardPaths::AppDataLocation);
    {
        StatsDatabase stats;
        LibraryDatabase libraryData;
        LibraryDatabase::backupDaily(dataDir + QStringLiteral("/library.sqlite"), dataDir + QStringLiteral("/backups"),
                                     QDate::currentDate());
        if (stats.open(dataDir + QStringLiteral("/stats.sqlite"))
            && libraryData.open(dataDir + QStringLiteral("/library.sqlite"))) {
            SettingsController settings(nullptr);
            LibraryController library(settings, libraryData);
            PlaylistController playlists(libraryData, library);
            // Nothing to rescan or refresh: the app does both when it opens.
            StatsController photos(stats); // for the artist photos
            WifiSyncController wifiSync(syncHooks(settings, libraryData, library, playlists, stats, [] {}, [] {}, &photos));
            QObject::connect(&wifiSync, &WifiSyncController::songsAdded, &app, &showSongsAdded);
            QObject::connect(&wifiSync, &WifiSyncController::deletesWaiting, &app, &showDeletesWaiting);
            QObject::connect(&wifiSync, &WifiSyncController::equalizerPresetsReceived, &app, [](const QString &json) {
                QSettings().setValue(QStringLiteral("effects/equalizerPresets"), json); // Effects.qml reads it
            });
            // The app reads this file when it opens; an old one would bring back playlists just deleted. At once, not
            // at the end: opening the app kills this process.
            QObject::connect(&playlists, &PlaylistController::playlistsChanged, &app, [&] {
                LibrarySidecar::write(libraryData, settings.libraryFolder());
            });
            wifiSync.autoCheck();
            // Not busy for a moment between Prepare and Sync, so it must stay idle a while.
            QTimer idle;
            idle.setSingleShot(true);
            idle.setInterval(3000);
            QObject::connect(&idle, &QTimer::timeout, &app, [&] {
                if (!wifiSync.busy())
                    QCoreApplication::quit();
            });
            QObject::connect(&wifiSync, &WifiSyncController::stateChanged, &idle, qOverload<>(&QTimer::start));
            idle.start();
            QCoreApplication::exec();
        }
        QSettings().sync();
    }
    QJniObject::callStaticMethod<void>("io/github/beeprat/grim/GrimSyncJob", "finished", "()V");
    return 0;
}
#endif

} // namespace

int main(int argc, char *argv[])
{
#ifdef Q_OS_ANDROID
    if (argc > 1 && qstrcmp(argv[1], "-sync") == 0)
        return syncOnly(argc, argv);
#endif
    // QApplication (not QGuiApplication): the tray icon's context menu is a widget.
#ifdef Q_OS_WIN
    // Flip-model swapchains left a user's window black after un-minimizing, until resized.
    qputenv("QT_D3D_NO_FLIP", "1");
#endif
    QApplication app(argc, argv);

#ifdef Q_OS_ANDROID
    QJniObject::callStaticMethod<void>("io/github/beeprat/grim/GrimSyncJob", "appStarted",
                                       "(Landroid/content/Context;)V",
                                       QNativeInterface::QAndroidApplication::context());
#endif
    // One grim. per user: a second start (shortcut, "Open with") hands its file, if any, to the running one,
    // which comes to the front, and exits before touching any data.
    // Debug builds only: GRIM_PROFILE runs a second grim. with its own settings and data, beside the installed one.
    QString profile;
#ifdef QT_DEBUG
    if (const QString name = qEnvironmentVariable("GRIM_PROFILE"); !name.isEmpty())
        profile = u'-' + name;
#endif
    const QString instanceName = QStringLiteral("grimPlayer-")
        + qEnvironmentVariable("USERNAME", qEnvironmentVariable("USER")) + profile;
    const QString fileArgument = QCoreApplication::arguments().value(1);
    {
        QLocalSocket running;
        running.connectToServer(instanceName);
        if (running.waitForConnected(1000)) {
#ifdef Q_OS_WIN
            AllowSetForegroundWindow(ASFW_ANY); // we were just started by the user, so we may pass that on
#endif
            running.write(fileArgument.toUtf8());
            running.waitForBytesWritten(1000);
            running.disconnectFromServer();
            return 0;
        }
    }
    QLocalServer::removeServer(instanceName); // a crashed instance's leftover socket file (Linux)
    QLocalServer instanceServer;
    if (!instanceServer.listen(instanceName))
        qWarning("Cannot listen for other instances: %s", qPrintable(instanceServer.errorString()));
    // Organization/application names locate the settings (HKCU\Software\grimPlayer\grimPlayer), the
    // databases (%APPDATA%\grimPlayer\grimPlayer) and caches (%LOCALAPPDATA%\grimPlayer\grimPlayer).
    // Before 2026-10 they were "MusicPlayer"; that data is moved over once, on the first start.
    QApplication::setOrganizationName(QStringLiteral("MusicPlayer"));
    QApplication::setApplicationName(QStringLiteral("MusicPlayer"));
    const QString oldRoaming = QStandardPaths::writableLocation(QStandardPaths::AppDataLocation);
    const QString oldLocal = QStandardPaths::writableLocation(QStandardPaths::AppLocalDataLocation);
    QApplication::setOrganizationName(QStringLiteral("grimPlayer"));
    QApplication::setApplicationName(QStringLiteral("grimPlayer"));
    UserDataMigration::moveFolder(oldRoaming, QStandardPaths::writableLocation(QStandardPaths::AppDataLocation));
    UserDataMigration::moveFolder(oldLocal, QStandardPaths::writableLocation(QStandardPaths::AppLocalDataLocation));
    {
        QSettings oldSettings(QStringLiteral("MusicPlayer"), QStringLiteral("MusicPlayer"));
        QSettings newSettings;
        UserDataMigration::moveSettings(oldSettings, newSettings);
    }
#ifdef Q_OS_LINUX
    // Linux taskbars and trays label the app by its application name, so it is "grim" there:
    // ~/.local/share/grimPlayer/grim, ~/.cache/grimPlayer/grim, ~/.config/grimPlayer/grim.conf.
    // Before 0.3.2 it was "grimPlayer"; that data is moved over once, on the first start.
    {
        const QString oldData = QStandardPaths::writableLocation(QStandardPaths::AppDataLocation);
        const QString oldCache = QStandardPaths::writableLocation(QStandardPaths::CacheLocation);
        QApplication::setApplicationName(QStringLiteral("grim"));
        UserDataMigration::moveFolder(oldData, QStandardPaths::writableLocation(QStandardPaths::AppDataLocation));
        UserDataMigration::moveFolder(oldCache, QStandardPaths::writableLocation(QStandardPaths::CacheLocation));
        QSettings oldSettings(QStringLiteral("grimPlayer"), QStringLiteral("grimPlayer"));
        QSettings newSettings;
        UserDataMigration::moveSettings(oldSettings, newSettings);
    }
#endif
#ifdef Q_OS_WIN
    {
        // Drop the emptied old registry key, but only if nothing else lives under "MusicPlayer"
        // (another program could use that organization name).
        QSettings software(QStringLiteral(R"(HKEY_CURRENT_USER\Software)"), QSettings::NativeFormat);
        QSettings oldOrganization(QStringLiteral(R"(HKEY_CURRENT_USER\Software\MusicPlayer)"), QSettings::NativeFormat);
        const QStringList groups = oldOrganization.childGroups();
        const bool onlyOurs = groups.isEmpty() || groups == QStringList{QStringLiteral("MusicPlayer")};
        if (software.childGroups().contains(QStringLiteral("MusicPlayer")) && onlyOurs
            && oldOrganization.allKeys().isEmpty())
            software.remove(QStringLiteral("MusicPlayer"));
    }
#else
    // Windows draws the UI in Segoe UI; Linux gets Selawik, Microsoft's open-licence Segoe UI stand-in,
    // so text keeps the same look and metrics.
    for (const char *face : {"selawk", "selawksl", "selawkl", "selawksb", "selawkb"})
        QFontDatabase::addApplicationFont(QStringLiteral(":/fonts/%1.ttf").arg(QLatin1String(face)));
    QApplication::setFont(QFont(QStringLiteral("Selawik"), 9));
    // Wayland matches the window to grim.desktop (icon, name in the dock).
    QGuiApplication::setDesktopFileName(QStringLiteral("grim"));
#endif
    if (!profile.isEmpty())
        QApplication::setOrganizationName(QStringLiteral("grimPlayer") + profile);
    // Shown name.
    QApplication::setApplicationDisplayName(QStringLiteral("grim."));
    QApplication::setApplicationVersion(QStringLiteral(GRIM_VERSION));
    const QIcon appIcon(QStringLiteral(":/qt/qml/MusicPlayer/qml/icons/app.svg"));
    QApplication::setWindowIcon(appIcon);

    const QString dataDir = QStandardPaths::writableLocation(QStandardPaths::AppDataLocation);
    QDir().mkpath(dataDir);
    // Playback still works without stats, so a failed open is logged, not fatal.
    StatsDatabase stats;
    stats.open(dataDir + QStringLiteral("/stats.sqlite"));
    // Ratings, favorites, playlists. Like stats, the app still runs if it fails to open.
    const auto backup = [&dataDir] {
        LibraryDatabase::backupDaily(dataDir + QStringLiteral("/library.sqlite"), dataDir + QStringLiteral("/backups"),
                                     QDate::currentDate());
    };
    backup(); // before open(), which may migrate it
    QTimer backupTimer; // grim. can stay in the tray for days
    QObject::connect(&backupTimer, &QTimer::timeout, backup);
    backupTimer.start(60 * 60 * 1000);
    LibraryDatabase libraryData;
    libraryData.open(dataDir + QStringLiteral("/library.sqlite"));

    // Declared before the engine so they outlive every QML binding that reads them.
    SettingsController settings(nullptr);
#ifdef Q_OS_IOS
    // Each update gives the app a new container folder: move saved paths to the current Documents.
    libraryData.moveDocuments(settings.libraryFolder() + u'/');
    stats.moveDocuments(settings.libraryFolder() + u'/');
#endif
    // What a backup of the music folder carried over (another computer's ratings, favorites, playlists).
    LibrarySidecar::read(libraryData, settings.libraryFolder());
    StatsController statsController(stats);
    PlayerController playerController(stats);
    // Before the library: its lyrics worker reads this until the library is gone.
    const LyricsFetcher lyricsCache(QStandardPaths::writableLocation(QStandardPaths::CacheLocation)
                                    + QStringLiteral("/lyrics"));
    LibraryController library(settings, libraryData);
    statsController.setGenreLookup([&library](const QString &path) {
        const Track *track = library.findTrack(path);
        return track ? track->genre : QString();
    });
    PlaylistController playlists(libraryData, library);
    statsController.setLibraryTracks([&library] { return library.tracks()->tracks(); });
    statsController.setLibraryData([&](const QString &folder) { return LibrarySidecar::toJson(libraryData, folder); },
                                   [&](const QJsonObject &doc, const QString &folder) {
                                       if (LibrarySidecar::merge(libraryData, doc, folder)) {
                                           emit library.metaChanged();
                                           emit playlists.playlistsChanged();
                                       }
                                   });
#ifndef Q_OS_ANDROID
    // Statistics, ratings, playlists and artist photos, copied into the music folder: it survives a reinstall.
    const auto backupStats = [&] { statsController.backupTo(settings.libraryFolder()); };
    QTimer::singleShot(10000, &statsController, backupStats);
    QObject::connect(&backupTimer, &QTimer::timeout, &statsController, backupStats);
#endif
    // Keeps .grim-library.json in the music folder up to date, a moment after each change and on quit.
    QTimer sidecarWrite;
    sidecarWrite.setSingleShot(true);
    sidecarWrite.setInterval(2000);
    QObject::connect(&sidecarWrite, &QTimer::timeout, [&] { LibrarySidecar::write(libraryData, settings.libraryFolder()); });
    QObject::connect(&library, &LibraryController::metaChanged, &sidecarWrite, qOverload<>(&QTimer::start));
    QObject::connect(&playlists, &PlaylistController::playlistsChanged, &sidecarWrite, qOverload<>(&QTimer::start));
    QObject::connect(&app, &QCoreApplication::aboutToQuit, [&] {
        if (sidecarWrite.isActive())
            LibrarySidecar::write(libraryData, settings.libraryFolder());
    });
    QObject::connect(&settings, &SettingsController::libraryFolderChanged, &library, [&] {
        if (LibrarySidecar::read(libraryData, settings.libraryFolder()))
            emit library.metaChanged();
    });
    library.setCachedLyrics([&lyricsCache](const Track &track) {
        bool known = false;
        return lyricsCache.cached(track, &known);
    });
    QObject::connect(&playerController, &PlayerController::lyricsChanged, &library,
                     [&] { library.forgetLyrics(playerController.url().toLocalFile()); });
    WifiSyncController wifiSync(syncHooks(settings, libraryData, library, playlists, stats, [&] { library.rescan(); },
                                          [&] { statsController.refresh(); }, &statsController));
#if defined(Q_OS_ANDROID) || defined(Q_OS_IOS)
    QObject::connect(&playerController, &PlayerController::lyricsSaved, &wifiSync, &WifiSyncController::lyricsEdited);
#endif
    SlskdController slskd(settings);
    SpotifyController spotify(library, playlists, slskd);
    QObject::connect(&slskd, &SlskdController::trackImported, &library, &LibraryController::addFile);
    QObject::connect(&slskd, &SlskdController::youtubePlaylistDone, &playlists,
                     [&playlists, &spotify](const QString &name, const QList<QUrl> &urls) {
                         if (spotify.makePlaylist())
                             playlists.createPlaylist(name, urls);
                     });
    QObject::connect(&slskd, &SlskdController::trackImported, &library, &LibraryController::addUnseen);
    slskd.setLibraryTracks([&library] { return library.tracks()->tracks(); });
    QObject::connect(&library, &LibraryController::aboutToDelete, &playerController, &PlayerController::releaseFiles);
    QObject::connect(&library, &LibraryController::aboutToMove, &playerController, &PlayerController::releaseForMove);
    QObject::connect(&library, &LibraryController::filesMoved, &app,
                     [&](const QStringList &from, const QStringList &to) {
                         for (qsizetype i = 0; i < from.size(); ++i)
                             stats.relink(from[i], to[i]); // listening history follows the file
                         playerController.finishMove(from, to);
                         emit playlists.playlistsChanged();
                     });
    TrayController tray(settings, playerController, appIcon);
    UpdateController updates(QApplication::applicationVersion());
    playerController.setOnlineLyrics(settings.onlineLyrics());
    playerController.setCrossfadeMs(qRound(settings.crossfadeSeconds() * 1000));
    QObject::connect(&settings, &SettingsController::crossfadeSecondsChanged, &playerController,
                     [&] { playerController.setCrossfadeMs(qRound(settings.crossfadeSeconds() * 1000)); });
    playerController.setSongGains(&libraryData);
    // A song's own dB value lives with ratings; reapply it to the playing track.
    QObject::connect(&library, &LibraryController::metaChanged, &playerController, &PlayerController::refreshReplayGain);
    QObject::connect(&settings, &SettingsController::onlineLyricsChanged, &playerController,
                     [&] { playerController.setOnlineLyrics(settings.onlineLyrics()); });
#ifdef Q_OS_WIN
    MediaKeys mediaKeys(playerController);
#elif defined(Q_OS_ANDROID)
    AndroidMediaSession mediaSession(playerController);
    QObject::connect(&wifiSync, &WifiSyncController::songsAdded, &app, &showSongsAdded);
    QObject::connect(&wifiSync, &WifiSyncController::deletesWaiting, &app, &showDeletesWaiting);
    const auto scheduleSync = [&wifiSync] { // auto-sync with the app closed
        QJniObject::callStaticMethod<void>("io/github/beeprat/grim/GrimSyncJob", "schedule",
                                           "(Landroid/content/Context;Z)V",
                                           QNativeInterface::QAndroidApplication::context(),
                                           jboolean(wifiSync.autoSync()));
    };
    scheduleSync();
    QObject::connect(&wifiSync, &WifiSyncController::autoSyncChanged, &app, scheduleSync);
    // Sync keeps going with the app in the background: a foreground service while it runs.
    QObject::connect(&wifiSync, &WifiSyncController::stateChanged, &app,
                     [&wifiSync, running = false, shown = -1]() mutable {
        const auto context = QNativeInterface::QAndroidApplication::context();
        if (wifiSync.busy() != running) {
            running = wifiSync.busy();
            shown = -1;
            QJniObject::callStaticMethod<void>("io/github/beeprat/grim/GrimSyncService", "setRunning",
                                               "(Landroid/content/Context;Z)V", context, jboolean(running));
        }
        if (running && wifiSync.syncing() && wifiSync.syncDone() != shown) { // "312 / 1076" and a bar
            shown = wifiSync.syncDone();
            QJniObject::callStaticMethod<void>("io/github/beeprat/grim/GrimSyncService", "progress",
                                               "(Landroid/content/Context;II)V", context, jint(shown),
                                               jint(wifiSync.syncTotal()));
        }
    });
#elif defined(Q_OS_IOS)
    IosMediaSession mediaSession(playerController);
#else
    Mpris mpris(playerController,
                QStandardPaths::writableLocation(QStandardPaths::CacheLocation) + QStringLiteral("/covers"));
#endif
    // Windows may end the process at shutdown/logoff before destructors run: save while it still asks.
    QObject::connect(&app, &QGuiApplication::commitDataRequest, &playerController,
                     [&] { playerController.saveLastTrack(); }, Qt::DirectConnection);
#if defined(Q_OS_ANDROID) || defined(Q_OS_IOS)
    // Android kills a backgrounded app without quitting it: save whenever it leaves the screen.
    // Back on screen with the audio permission just granted (its dialog pauses the app): rescan, since
    // the first scan saw only the files grim wrote itself.
    const auto hasAudioPermission = [] {
#ifdef Q_OS_ANDROID
        return bool(QJniObject::callStaticMethod<jboolean>("io/github/beeprat/grim/GrimMedia", "hasAudioPermission",
                                                           "(Landroid/content/Context;)Z",
                                                           QNativeInterface::QAndroidApplication::context()));
#else
        return true; // iOS: the music is in the app's own Documents folder, no permission to wait for
#endif
    };
    QObject::connect(&app, &QGuiApplication::applicationStateChanged, &playerController,
                     [&, hasAudioPermission, couldRead = bool(hasAudioPermission())](Qt::ApplicationState state) mutable {
        if (state != Qt::ApplicationActive) {
            playerController.saveLastTrack();
            QSettings().sync(); // QML Settings changes too: a killed app never writes them otherwise
        } else if (!couldRead && hasAudioPermission()) {
            couldRead = true;
            library.rescan();
        }
    });
#endif
    // Plays not yet accepted by Last.fm survive restarts in this file.
    LastFmController lastFm(dataDir + QStringLiteral("/scrobble-queue.json"), dataDir + QStringLiteral("/lastfm.txt"));
    playerController.setScrobbleAfterMs(LastFmController::kScrobbleAfterMs);
    QObject::connect(&playerController, &PlayerController::sessionStarted, &lastFm, &LastFmController::trackStarted);
    QObject::connect(&playerController, &PlayerController::listenedLongEnough, &lastFm,
                     &LastFmController::trackListened);
    QObject::connect(&playerController, &PlayerController::privateSessionChanged, &lastFm,
                     [&] { lastFm.setPrivateSession(playerController.privateSession()); });
    // imgur links are kept with the user data (losing them means uploading covers again).
    DiscordController discord(playerController,
                              QStandardPaths::writableLocation(QStandardPaths::CacheLocation)
                                  + QStringLiteral("/covers"),
                              dataDir + QStringLiteral("/imgur-covers.json"), dataDir + QStringLiteral("/discord.txt"));

    // "Open with" / command line: play the first argument; otherwise reload the last track, paused.
    if (!fileArgument.isEmpty())
        playerController.open(QUrl::fromLocalFile(fileArgument));
    else
        playerController.restoreLastTrack();

    WindowFrame windowFrame;
#ifdef Q_OS_WIN
    MemoryTrim memoryTrim;
#endif
    QQmlApplicationEngine engine;
    // Engine takes ownership. Scaled covers are cached under the local (not roaming) cache folder.
    engine.addImageProvider(QStringLiteral("cover"),
                            new CoverImageProvider(QStandardPaths::writableLocation(QStandardPaths::CacheLocation)
                                                   + QStringLiteral("/covers")));
    engine.addImageProvider(QStringLiteral("wallpaper"), new WallpaperImageProvider);
    QObject::connect(
        &engine, &QQmlApplicationEngine::objectCreationFailed, &app,
        [] { QCoreApplication::exit(-1); }, Qt::QueuedConnection);
    QObject::connect(&settings, &SettingsController::translationApplied, &engine, &QQmlEngine::retranslate);
#ifdef Q_OS_ANDROID
#ifndef NDEBUG
    auto *devReload = new QmlDevReload(engine, QUrl(QStringLiteral("http://127.0.0.1:8000/PhoneMain.qml")), &app);
    if (devReload->serverUp())
        devReload->start();
    else
#endif
        engine.loadFromModule("MusicPlayer", "PhoneMain");
#elif defined(Q_OS_IOS)
    engine.loadFromModule("MusicPlayer", "PhoneMain");
#else
    engine.loadFromModule("MusicPlayer", "Main");
#endif
    if (!engine.rootObjects().isEmpty()) {
        auto *window = qobject_cast<QQuickWindow *>(engine.rootObjects().constFirst());
        tray.setWindow(window);
#ifndef Q_OS_IOS
        QObject::connect(window, SIGNAL(minimizeRequested()), &tray, SLOT(minimizeWindow()));
        updates.check(); // iOS forbids installing apps from the app: no update pill
#else
        updates.fetchNotes();
#endif
        QObject::connect(&instanceServer, &QLocalServer::newConnection, &app, [&] {
            QLocalSocket *other = instanceServer.nextPendingConnection();
            const auto handle = [&, other] {
                if (const QString file = QString::fromUtf8(other->readAll()); !file.isEmpty())
                    playerController.open(QUrl::fromLocalFile(file));
                tray.restoreWindow();
                other->deleteLater();
            };
            // The other start sends everything, then disconnects; it may already be gone by now.
            if (other->state() == QLocalSocket::UnconnectedState)
                handle();
            else
                QObject::connect(other, &QLocalSocket::disconnected, other, handle);
        });
#ifdef Q_OS_WIN
        mediaKeys.registerFor(window); // debug copy too: whoever starts first gets them
        QObject::connect(window, SIGNAL(overlayOpened()), &tray, SLOT(restoreWindow()));
        mediaKeys.setOverlayHotkey(settings.gameOverlay());
        QObject::connect(&settings, &SettingsController::gameOverlayChanged, &mediaKeys,
                         [&] { mediaKeys.setOverlayHotkey(settings.gameOverlay()); });
        QObject::connect(&mediaKeys, &MediaKeys::overlayRequested, window, [window](QPoint monitor) {
            QMetaObject::invokeMethod(window, "toggleOverlay", Q_ARG(QVariant, monitor.x()),
                                      Q_ARG(QVariant, monitor.y()));
        });
        windowFrame.attach(window);
        memoryTrim.watch(window, &engine);
        QObject::connect(&playerController, &PlayerController::trackChanged, &memoryTrim, &MemoryTrim::arm);
        // Windows 11 rounds the frameless window's corners like normal windows (ignored on Windows 10).
        const DWM_WINDOW_CORNER_PREFERENCE corners = DWMWCP_ROUND;
        DwmSetWindowAttribute(reinterpret_cast<HWND>(window->winId()), DWMWA_WINDOW_CORNER_PREFERENCE,
                              &corners, sizeof(corners));
#elif !defined(Q_OS_ANDROID) && !defined(Q_OS_IOS)
        mpris.setWindow(window);
#endif
    }

    return QApplication::exec();
}
