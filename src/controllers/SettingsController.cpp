#include "controllers/SettingsController.h"

#include <QCoreApplication>
#include <QDateTime>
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
const auto kLanguageKey = "ui/language"_L1;
// Translations built into the app (resources/translations).
const auto kTranslationsFolder = ":/translations"_L1;
const auto kOnlineLyricsKey = "lyrics/fetchOnline"_L1;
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
    m_minimizeToTray = settings.value(kMinimizeToTrayKey, false).toBool();
    m_language = settings.value(kLanguageKey).toString();
    m_onlineLyrics = settings.value(kOnlineLyricsKey, true).toBool();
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

void SettingsController::setLibraryFolder(const QUrl &folderUrl)
{
    QString folder = QDir::cleanPath(folderUrl.toLocalFile());
    // Android's folder picker gives a tree URI ("content://.../tree/primary:Music"): the shared storage path.
    if (folderUrl.scheme() == u"content"_s) {
        const QString document = folderUrl.path().section(u"/tree/"_s, 1, 1);
        folder = document.startsWith(u"primary:"_s) ? QDir::cleanPath(u"/storage/emulated/0/"_s + document.mid(8)) : QString();
    }
    if (folder.isEmpty() || folder == m_libraryFolder)
        return;
    m_libraryFolder = folder;
    QSettings().setValue(kLibraryFolderKey, folder);
    emit libraryFolderChanged();
}

bool SettingsController::minimizeToTray() const
{
    return m_minimizeToTray;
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
