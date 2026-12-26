#include "controllers/SettingsController.h"

#include <QCoreApplication>
#include <QDateTime>
#include <QCursor>
#include <QDesktopServices>
#include <QDir>
#include <QDirIterator>
#include <QFile>
#include <QFileInfo>
#include <QImageReader>
#include <QJSEngine>
#include <QPointer>
#include <QRegularExpression>
#include <QSettings>
#include <QStandardPaths>
#include <QThreadPool>

#include <algorithm>
#include <cmath>

using namespace Qt::StringLiterals;

namespace {

const auto kLibraryFolderKey = "library/folder"_L1;
const auto kMinimizeToTrayKey = "window/minimizeToTray"_L1;
#ifdef Q_OS_WIN
const auto kRunKey = R"(HKEY_CURRENT_USER\Software\Microsoft\Windows\CurrentVersion\Run)"_L1;
#endif
const auto kLanguageKey = "ui/language"_L1;
// Translations built into the app (resources/translations).
const auto kTranslationsFolder = ":/translations"_L1;
const auto kOnlineLyricsKey = "lyrics/fetchOnline"_L1;
const auto kGameOverlayKey = "overlay/enabled"_L1;
const auto kCrossfadeKey = "playback/crossfadeSeconds"_L1;
constexpr double kMaxCrossfadeSeconds = 12;

// Tenths of a second within 0..12: the slider's precision, and what gets stored.
double roundedCrossfade(double seconds)
{
    return std::round(std::clamp(seconds, 0.0, kMaxCrossfadeSeconds) * 10) / 10;
}

} // namespace

SettingsController::SettingsController(QObject *parent)
    : QObject(parent)
{
    Q_ASSERT(!s_instance);
    s_instance = this;

    const QSettings settings;
#ifdef Q_OS_ANDROID
    // Qt's MusicLocation on Android is the app's private folder; songs live in the shared one.
    const QString defaultFolder = QStringLiteral("/storage/emulated/0/Music");
#elif defined(Q_OS_IOS)
    // Songs are copied into the app's Documents folder through Files / Finder (UIFileSharingEnabled).
    const QString defaultFolder = QStandardPaths::writableLocation(QStandardPaths::DocumentsLocation);
#else
    const QString defaultFolder = QStandardPaths::writableLocation(QStandardPaths::MusicLocation);
#endif
#ifdef Q_OS_IOS
    m_libraryFolder = defaultFolder; // a saved one goes stale: each update moves the app's container
#else
    m_libraryFolder = settings.value(kLibraryFolderKey, defaultFolder).toString();
#endif
    m_extraFolders = settings.value(u"library/extraFolders"_s).toList();
    m_minimizeToTray = settings.value(kMinimizeToTrayKey, false).toBool();
    m_language = settings.value(kLanguageKey).toString();
    m_onlineLyrics = settings.value(kOnlineLyricsKey, true).toBool();
    m_gameOverlay = settings.value(kGameOverlayKey, false).toBool();
    m_crossfadeSeconds = roundedCrossfade(settings.value(kCrossfadeKey, 0).toDouble()); // older versions stored whole seconds

    loadLanguages();
}

SettingsController::~SettingsController()
{
    QCoreApplication::removeTranslator(&m_translator);
    s_instance = nullptr;
}

SettingsController *SettingsController::create(QQmlEngine *, QJSEngine *)
{
    Q_ASSERT_X(s_instance, "SettingsController::create", "construct SettingsController before loading QML");
    // Owned by main.cpp; stop the QML engine from deleting it.
    QJSEngine::setObjectOwnership(s_instance, QJSEngine::CppOwnership);
    return s_instance;
}

QString SettingsController::libraryFolder() const
{
    return m_libraryFolder;
}

namespace {

// CoverCache (covers), ArtistImageFetcher (artists) and LyricsFetcher (lyrics) folders, as created in
// main.cpp, StatsController and PlayerController.
QStringList cacheFolders()
{
    const QString base = QStandardPaths::writableLocation(QStandardPaths::CacheLocation);
    return {base + QStringLiteral("/covers"), base + QStringLiteral("/artist-photos"), base + QStringLiteral("/lyrics")};
}

} // namespace

qint64 SettingsController::cacheBytes() const
{
    return m_cacheBytes;
}

void SettingsController::refreshCacheSize()
{
    QThreadPool::globalInstance()->start([self = QPointer(this), folders = cacheFolders()] {
        qint64 bytes = 0;
        for (const QString &folder : folders) {
            QDirIterator it(folder, QDir::Files, QDirIterator::Subdirectories);
            while (it.hasNext())
                bytes += it.nextFileInfo().size();
        }
        QMetaObject::invokeMethod(self, [self, bytes] {
            if (self && self->m_cacheBytes != bytes) {
                self->m_cacheBytes = bytes;
                emit self->cacheChanged();
            }
        }, Qt::QueuedConnection);
    });
}

void SettingsController::clearCache()
{
    // Files only: the folders stay, since the caches write into them without re-creating them.
    for (const QString &folder : cacheFolders()) {
        QDirIterator it(folder, QDir::Files, QDirIterator::Subdirectories);
        while (it.hasNext())
            QFile::remove(it.next()); // a file being written right now may stay; harmless
    }
    refreshCacheSize();
}

QString SettingsController::importBackground(const QUrl &imageUrl)
{
    const QString source = imageUrl.toLocalFile();
    // Videos (played by the background) are taken as they are; pictures must be readable.
    const QString suffix = QFileInfo(source).suffix().toLower();
    const bool video = suffix == "webm"_L1 || suffix == "mp4"_L1;
    if (!source.isEmpty() && !video && QImageReader(source).format().isEmpty())
        return {}; // not a picture Qt can read: keep the current one
    const QDir data(QStandardPaths::writableLocation(QStandardPaths::AppDataLocation));
    const QString name = source.isEmpty() ? QString()
                                          : u"background-%1.%2"_s.arg(QDateTime::currentMSecsSinceEpoch())
                                                .arg(QFileInfo(source).suffix().toLower());
    if (!name.isEmpty() && !QFile::copy(source, data.filePath(name)))
        return {}; // the current picture stays
    for (const QString &old : data.entryList({u"background-*"_s}, QDir::Files))
        if (old != name)
            QFile::remove(data.filePath(old));
    return name.isEmpty() ? QString() : QUrl::fromLocalFile(data.filePath(name)).toString();
}

namespace {

QString localFolder(const QUrl &folderUrl)
{
    QString folder = QDir::cleanPath(folderUrl.toLocalFile());
    // Android's folder picker gives a tree URI: "content://.../tree/primary:Music" is internal storage,
    // "1234-ABCD:Music" an SD card or USB drive, mounted at /storage/1234-ABCD.
    // shortcut: other providers (Downloads, cloud apps) give no file path and are still refused.
    if (folderUrl.scheme() == u"content"_s) {
        const QString document = folderUrl.path().section(u"/tree/"_s, 1, 1);
        const QString volume = document.section(u':', 0, 0);
        const QString rest = document.section(u':', 1);
        folder = volume.isEmpty() || !document.contains(u':') ? QString()
               : QDir::cleanPath((volume == u"primary"_s ? u"/storage/emulated/0/"_s : u"/storage/"_s + volume + u'/') + rest);
    }
    return folder;
}

// Why localFolder() gave nothing: the picker's Downloads entry and cloud apps hand out no file path.
QString refusal(const QUrl &folderUrl)
{
    const QString host = folderUrl.host();
    if (host.contains(u"downloads"_s))
        return SettingsController::tr("The Downloads shortcut can't be used. Pick the phone's storage in the picker's menu, then Download.");
    if (folderUrl.scheme() == u"content"_s && !host.startsWith(u"com.android.externalstorage"_s))
        return SettingsController::tr("Folders from other apps or the cloud can't be used. Pick one on the phone's storage or SD card.");
    return SettingsController::tr("This folder can't be used.");
}

} // namespace

QString SettingsController::setLibraryFolder(const QUrl &folderUrl)
{
    const QString folder = localFolder(folderUrl);
    if (folder.isEmpty())
        return refusal(folderUrl);
    if (folder == m_libraryFolder)
        return {};
    m_libraryFolder = folder;
    QSettings().setValue(kLibraryFolderKey, folder);
    emit libraryFolderChanged();
    return {};
}

QStringList SettingsController::enabledExtraFolders() const
{
    QStringList folders;
    for (const QVariant &v : m_extraFolders)
        if (v.toMap().value(u"enabled"_s).toBool())
            folders.append(v.toMap().value(u"path"_s).toString());
    return folders;
}

void SettingsController::saveExtraFolders()
{
    QSettings().setValue(u"library/extraFolders"_s, m_extraFolders);
    emit extraFoldersChanged();
}

QString SettingsController::addExtraFolder(const QUrl &folderUrl)
{
    const QString folder = localFolder(folderUrl);
    if (folder.isEmpty())
        return refusal(folderUrl);
    if (folder == m_libraryFolder)
        return tr("This is already the library folder.");
    // Inside the library folder sync would delete its songs; around it they would be listed twice.
    if (folder.startsWith(m_libraryFolder + u'/'))
        return tr("This folder is inside the library folder: its songs are already there, and sync could delete them.");
    if (m_libraryFolder.startsWith(folder + u'/'))
        return tr("This folder holds the library folder: its songs would be listed twice.");
    for (const QVariant &v : std::as_const(m_extraFolders))
        if (v.toMap().value(u"path"_s).toString() == folder)
            return tr("This folder is already added.");
    m_extraFolders.append(QVariantMap{{u"path"_s, folder}, {u"enabled"_s, true}});
    saveExtraFolders();
    return {};
}

void SettingsController::removeExtraFolder(int index)
{
    if (index < 0 || index >= m_extraFolders.size())
        return;
    m_extraFolders.removeAt(index);
    saveExtraFolders();
}

void SettingsController::setExtraFolderEnabled(int index, bool enabled)
{
    if (index < 0 || index >= m_extraFolders.size())
        return;
    QVariantMap folder = m_extraFolders[index].toMap();
    if (folder.value(u"enabled"_s).toBool() == enabled)
        return;
    folder.insert(u"enabled"_s, enabled);
    m_extraFolders[index] = folder;
    saveExtraFolders();
}

// The value is named after the organization, so a GRIM_PROFILE copy does not take over the installed one's entry.
bool SettingsController::startWithWindows() const
{
#ifdef Q_OS_WIN
    return QSettings(kRunKey, QSettings::NativeFormat).contains(QCoreApplication::organizationName());
#else
    return false;
#endif
}

void SettingsController::setStartWithWindows(bool enabled)
{
#ifdef Q_OS_WIN
    if (enabled == startWithWindows())
        return;
    QSettings run(kRunKey, QSettings::NativeFormat);
    if (enabled) {
        const QString exe = QDir::toNativeSeparators(QCoreApplication::applicationFilePath());
        run.setValue(QCoreApplication::organizationName(), QString(u'"' + exe + u'"'));
    } else {
        run.remove(QCoreApplication::organizationName());
    }
    run.sync();
    emit startWithWindowsChanged();
#else
    Q_UNUSED(enabled)
#endif
}

bool SettingsController::minimizeToTray() const
{
    return m_minimizeToTray;
}

void SettingsController::clipWindow(QWindow *window, int x, int y, int width, int height) const
{
    if (window)
        window->setMask(QRegion(x, y, width, height));
}

QPoint SettingsController::cursorPos() const
{
    return QCursor::pos();
}

bool SettingsController::gameOverlay() const
{
    return m_gameOverlay;
}

void SettingsController::setGameOverlay(bool enabled)
{
    if (enabled == m_gameOverlay)
        return;
    m_gameOverlay = enabled;
    QSettings().setValue(kGameOverlayKey, enabled);
    emit gameOverlayChanged();
}

bool SettingsController::onlineLyrics() const
{
    return m_onlineLyrics;
}

void SettingsController::setOnlineLyrics(bool enabled)
{
    if (enabled == m_onlineLyrics)
        return;
    m_onlineLyrics = enabled;
    QSettings().setValue(kOnlineLyricsKey, enabled);
    emit onlineLyricsChanged();
}

double SettingsController::crossfadeSeconds() const
{
    return m_crossfadeSeconds;
}

void SettingsController::setCrossfadeSeconds(double seconds)
{
    seconds = roundedCrossfade(seconds);
    if (seconds == m_crossfadeSeconds)
        return;
    m_crossfadeSeconds = seconds;
    QSettings().setValue(kCrossfadeKey, seconds);
    emit crossfadeSecondsChanged();
}

QString SettingsController::language() const
{
    return m_language;
}

void SettingsController::setLanguage(const QString &language)
{
    if (language == m_language)
        return;
    m_language = language;
    QSettings().setValue(kLanguageKey, language);
    applyLanguage();
    emit languageChanged();
}

QStringList SettingsController::languages() const
{
    return m_languages;
}

void SettingsController::loadLanguages()
{
    QStringList found;
    for (const QFileInfo &file : QDir(kTranslationsFolder).entryInfoList({u"*.txt"_s}, QDir::Files, QDir::Name))
        found.append(file.completeBaseName());
    if (found != m_languages) {
        m_languages = found;
        emit languagesChanged();
    }
    applyLanguage();
}

void SettingsController::applyLanguage()
{
    QCoreApplication::removeTranslator(&m_translator);
    m_translator.clear();
    if (!m_language.isEmpty()) {
        QString error;
        if (m_translator.loadFile(QDir(kTranslationsFolder).filePath(m_language + u".txt"_s), &error))
            QCoreApplication::installTranslator(&m_translator);
        else
            qWarning().noquote() << "SettingsController: cannot load language" << m_language << error;
    }
    emit translationApplied();
}

void SettingsController::setMinimizeToTray(bool enabled)
{
    if (enabled == m_minimizeToTray)
        return;
    m_minimizeToTray = enabled;
    QSettings().setValue(kMinimizeToTrayKey, enabled);
    emit minimizeToTrayChanged();
}
