#include "controllers/SlskdController.h"

#include "controllers/SettingsController.h"
#include "core/AudioConverter.h"
#include "core/CredentialStore.h"
#include "core/DownloadTagger.h"
#include "core/LibraryFiles.h"
#include "core/TagEditor.h"
#include "core/TagReader.h"

#include <memory>
#include <utility>

#include <QDebug>
#include <QDir>
#include <QDirIterator>
#include <QFile>
#include <QFileInfo>
#include <QJSEngine>
#include <QRandomGenerator>
#include <QSettings>
#include <QStandardPaths>
#include <QPointer>
#include <QProcess>
#include <QRegularExpression>
#include <QDateTime>
#include <QTimer>

using namespace Qt::StringLiterals;

namespace {

constexpr int kSearchPollMs = 1000;
constexpr int kDownloadsPollMs = 1500;
// Status is checked only while the app starts (slskd may still be launching), then on demand:
// no background polling. kManagedStartupChecks tries, kStatusPollMs apart (slskd starts with grim., and a
// first run sets up its database).
constexpr int kStatusPollMs = 2000;
constexpr int kManagedStartupChecks = 20;

const auto kDownloadFormatKey = "slskd/downloadFormat"_L1;
// searchFiles(): slskd's search timeout (time without new responses), the poll interval, and when a
// running search is stopped so its responses can be read (slskd lists them only once complete):
// after kBatchSearchMs of running, or kBatchSearchEnoughMs with kBatchSearchEnough responses.
constexpr int kBatchSearchTimeoutMs = 8000;
constexpr int kBatchSearchPollMs = 1500;
constexpr int kBatchSearchMs = 20000;
constexpr int kBatchSearchEnoughMs = 8000;
constexpr int kBatchSearchEnough = 60;
// A page download waiting in its uploader's queue this long moves to another user; at most this often.
constexpr qint64 kRemoteQueueSwitchMs = 2 * 60 * 1000;
constexpr int kMaxSourceSwitches = 3;

QString watchKey(const QString &username, const QString &filename)
{
    return username + u'\n' + filename;
}

// "03 - Song Name (feat. X).flac" -> "songnamefeatx": compares one song's file names across users.
QString songKey(const QString &remotePath)
{
    QString name = remotePath.section(u'\\', -1);
    name = name.left(name.lastIndexOf(u'.'));
    name.remove(QRegularExpression(u"^\\s*\\d{1,3}\\s*[-._)]?\\s*"_s));
    QString key;
    for (const QChar c : name)
        if (c.isLetterOrNumber())
            key += c.toLower();
    return key;
}
const auto kUsernameKey = "slskd/username"_L1;
const auto kManagedApiKeyKey = "slskd/managedApiKey"_L1;
const auto kPasswordName = "slskd-password"_L1; // CredentialStore
const auto kWebUsernameKey = "slskd/webUsername"_L1;
const auto kWebPasswordName = "slskd-web-password"_L1; // CredentialStore

} // namespace

SlskdController::SlskdController(SettingsController &settings, QObject *parent)
    : QObject(parent)
    , m_settings(settings)
    , m_client(new SlskdClient(this))
    , m_results(new SearchResultsModel(this))
    , m_groups(new SearchGroupsModel(*m_results, this))
    , m_downloads(new DownloadsModel(this))
    , m_searchTimer(new QTimer(this))
    , m_downloadsTimer(new QTimer(this))
    , m_statusTimer(new QTimer(this))
    , m_runner(new SlskdRunner(this))
    , m_converter(new DownloadConverter(this))
    , m_covers(new CoverFetcher(this))
    , m_ytDlp(new YtDlp(this))
{
    Q_ASSERT(!s_instance);
    s_instance = this;

    const QSettings stored;
    m_downloadFormat = stored.value(kDownloadFormatKey, u"m4a"_s).toString();
    if (!DownloadConverter::isValidFormat(m_downloadFormat))
        m_downloadFormat = u"m4a"_s;
    m_converter->setFormat(m_downloadFormat);
    m_username = stored.value(kUsernameKey).toString();
    m_stopped = true; // never started at launch (saves RAM): the title bar button or a Spotify download starts it
    m_webUsername = stored.value(kWebUsernameKey).toString();
    if (!m_webUsername.isEmpty())
        m_runner->setWebLogin(m_webUsername, CredentialStore::read(kWebPasswordName));
    // Only grim. and only this PC use it (slskd accepts it from 127.0.0.1 only), so plain QSettings is fine.
    m_managedApiKey = stored.value(kManagedApiKeyKey).toString();
    if (m_managedApiKey.size() < 32) {
        m_managedApiKey.clear();
        for (int i = 0; i < 4; ++i)
            m_managedApiKey += QString::number(QRandomGenerator::system()->generate64(), 16).rightJustified(16, u'0');
        QSettings().setValue(kManagedApiKeyKey, m_managedApiKey);
    }

    connect(m_runner, &SlskdRunner::stateChanged, this, [this, previous = m_runner->state()]() mutable {
        const SlskdRunner::State state = m_runner->state();
        // Just downloaded: start it. Just started: slskd answers within seconds, so look for it.
        if (managed() && previous == SlskdRunner::Downloading && state == SlskdRunner::Stopped)
            applyServer();
        else if (previous != SlskdRunner::Running && state == SlskdRunner::Running)
            pollStatus(kManagedStartupChecks);
        previous = state;
        emit managedStatusChanged();
    });
    connect(this, &SlskdController::statusChanged, this, &SlskdController::managedStatusChanged);

    m_searchTimer->setInterval(kSearchPollMs);
    connect(m_searchTimer, &QTimer::timeout, this, &SlskdController::pollSearch);
    m_downloadsTimer->setInterval(kDownloadsPollMs);
    connect(m_downloadsTimer, &QTimer::timeout, this, &SlskdController::refreshDownloads);
    connect(m_converter, &DownloadConverter::note, m_downloads, &DownloadsModel::setNote);
    connect(m_converter, &DownloadConverter::ready, this, &SlskdController::importToLibrary);
    connect(m_converter, &DownloadConverter::failed, this, &SlskdController::downloadImportFailed);
    connect(m_converter, &DownloadConverter::ffmpegNeeded, this, &SlskdController::ffmpegNeeded);
    connect(m_ytDlp, &YtDlp::downloaded, this, &SlskdController::youtubeDownloaded);
    connect(this, &SlskdController::downloadImported, this, &SlskdController::finishYoutubeItem);
    connect(this, &SlskdController::downloadImportFailed, this,
            [this](const QString &downloadId) { finishYoutubeItem(downloadId, {}); });
    connect(m_ytDlp, &YtDlp::progressChanged, this, [this](double fraction) {
        if (m_youtubeRunning && !m_youtubeQueue.isEmpty())
            emit youtubeItemProgress(m_youtubeQueue.first().url, fraction);
        setYoutubeStatus((m_youtubeInstalling ? tr("Downloading yt-dlp… %1 %") : tr("Downloading from YouTube… %1 %"))
                             .arg(qRound(fraction * 100)));
    });
    connect(m_converter, &DownloadConverter::installFailed, this, [this](const QString &error) {
        setErrorText(tr("Could not download ffmpeg: %1").arg(error));
    });

    m_statusTimer->setInterval(kStatusPollMs);
    connect(m_statusTimer, &QTimer::timeout, this, [this] {
        if (--m_statusChecksLeft <= 0 || m_status == Online)
            m_statusTimer->stop();
        else
            checkStatus();
    });
    applyServer();

    // Any failure stops polling, so a stopped slskd gives one message, not one per second.
    connect(m_client, &SlskdClient::errorOccurred, this, [this](const QString &message) {
        m_searchTimer->stop();
        m_downloadsTimer->stop();
        if (m_searching) {
            m_searching = false;
            emit searchingChanged();
        }
        setErrorText(message);
        // Without background polling, a failed request is the moment to update the status dot.
        checkStatus();
    });
}

void SlskdController::pollStatus(int checks)
{
    m_statusChecksLeft = checks;
    m_statusTimer->start();
    recheckStatus();
}

void SlskdController::applyServer()
{
    m_client->setServer(QUrl(m_runner->serverUrl()), m_managedApiKey);
    switch (m_runner->state()) {
    case SlskdRunner::NotInstalled:
        if (managed() && !m_stopped)
            m_runner->install(); // starts it once downloaded (stateChanged)
        break;
    case SlskdRunner::Stopped:
        if (managed() && !m_stopped)
            m_runner->start(m_username, CredentialStore::read(kPasswordName), m_managedApiKey);
        break;
    case SlskdRunner::Downloading:
    case SlskdRunner::Running:
    case SlskdRunner::Failed:
        break;
    }
    setStatus(managed() && !m_stopped ? Checking : Offline);
}

void SlskdController::useManaged(const QString &username, const QString &password)
{
    const QString name = username.trimmed();
    if (name.isEmpty())
        return;
    if (!password.isEmpty() && !CredentialStore::write(kPasswordName, password)) {
        setErrorText(tr("Could not store the Soulseek password."));
        return;
    }
    m_username = name;
    m_stopped = false; // saving the login means "start it"
    QSettings settings;
    settings.setValue(kUsernameKey, m_username);
    setErrorText({});
    emit settingsChanged();
    // slskd reads the login at start: (re)start it, or download it first.
    if (m_runner->state() == SlskdRunner::NotInstalled || m_runner->state() == SlskdRunner::Downloading)
        applyServer();
    else
        restartManaged();
}

void SlskdController::restartManaged()
{
    if (!managed())
        return;
    // start() stops a running copy first; with no install it reports NotInstalled: download it again.
    m_runner->start(m_username, CredentialStore::read(kPasswordName), m_managedApiKey);
    if (m_runner->state() == SlskdRunner::NotInstalled)
        m_runner->install();
    setStatus(Checking);
}

bool SlskdController::managedRunning() const
{
    return !m_stopped && managed();
}

void SlskdController::setManagedRunning(bool running)
{
    if (running == managedRunning() || !managed())
        return;
    m_stopped = !running;
    if (running) {
        restartManaged();
    } else {
        m_runner->stop();
        setStatus(Offline);
    }
    emit managedStatusChanged();
}

bool SlskdController::webUi() const
{
    return !m_webUsername.isEmpty();
}

QString SlskdController::webUsername() const
{
    return m_webUsername;
}

QString SlskdController::webUrl() const
{
    return m_runner->serverUrl();
}

void SlskdController::setWebUi(bool enabled, const QString &username, const QString &password)
{
    const QString name = enabled ? username.trimmed() : QString();
    if (enabled && name.isEmpty())
        return;
    if (enabled && !password.isEmpty() && !CredentialStore::write(kWebPasswordName, password)) {
        setErrorText(tr("Could not store the web page password."));
        return;
    }
    const QString stored = enabled ? CredentialStore::read(kWebPasswordName) : QString();
    if (enabled && stored.isEmpty())
        return; // a login needs a password
    m_webUsername = name;
    QSettings().setValue(kWebUsernameKey, m_webUsername);
    m_runner->setWebLogin(m_webUsername, stored);
    emit settingsChanged();
    // slskd reads it at start.
    if (managedRunning() && m_runner->state() == SlskdRunner::Running)
        restartManaged();
}

bool SlskdController::managed() const
{
    return !m_username.isEmpty();
}

QString SlskdController::username() const
{
    return m_username;
}

bool SlskdController::managedBusy() const
{
    return m_runner->state() == SlskdRunner::Downloading;
}

bool SlskdController::managedFailed() const
{
    return m_runner->state() == SlskdRunner::Failed;
}

QString SlskdController::managedStatus() const
{
    switch (m_runner->state()) {
    case SlskdRunner::NotInstalled:
        if (!managed())
            return tr("Not connected yet.");
        return tr("slskd %1 will be downloaded from GitHub (about 55 MB).").arg(QLatin1StringView(SlskdRunner::kVersion));
    case SlskdRunner::Downloading:
        return tr("Downloading slskd… %1 %").arg(qRound(m_runner->progress() * 100));
    case SlskdRunner::Stopped:
        return m_stopped ? tr("Stopped: start it from the title bar") : tr("Stopped");
    case SlskdRunner::Failed:
        return m_runner->errorText();
    case SlskdRunner::Running:
        break;
    }
    switch (m_status) {
    case Online:
        return tr("Running, logged in to Soulseek as %1").arg(m_username);
    case NotLoggedIn:
        return tr("Not logged in to Soulseek: that username is taken by someone else, or the password is wrong. Try another username.");
    case Checking:
    case Offline:
    case AuthRequired:
        break;
    }
    return tr("Starting slskd…");
}

void SlskdController::setLibraryTracks(std::function<QList<Track>()> tracks)
{
    m_libraryTracks = std::move(tracks);
}

SlskdController::~SlskdController()
{
    s_instance = nullptr;
}

SlskdController *SlskdController::create(QQmlEngine *, QJSEngine *)
{
    Q_ASSERT_X(s_instance, "SlskdController::create", "construct SlskdController before loading QML");
    // Owned by main.cpp; stop the QML engine from deleting it.
    QJSEngine::setObjectOwnership(s_instance, QJSEngine::CppOwnership);
    return s_instance;
}

QString SlskdController::downloadFormat() const
{
    return m_downloadFormat;
}

void SlskdController::setDownloadFormat(const QString &format)
{
    if (format == m_downloadFormat || !DownloadConverter::isValidFormat(format))
        return;
    m_downloadFormat = format;
    m_converter->setFormat(format);
    QSettings().setValue(kDownloadFormatKey, format);
    emit downloadFormatChanged();
}

SlskdController::Status SlskdController::status() const
{
    return m_status;
}

void SlskdController::checkStatus()
{
    if (!m_client->isConfigured()) {
        setStatus(Offline);
        return;
    }
    m_client->fetchStatus([this](SlskdStatus status) {
        switch (status) {
        case SlskdStatus::Offline:
            setStatus(Offline);
            break;
        case SlskdStatus::AuthRequired:
            setStatus(AuthRequired);
            break;
        case SlskdStatus::NotLoggedIn:
            setStatus(NotLoggedIn);
            break;
        case SlskdStatus::Online:
            setStatus(Online);
            break;
        }
        // A failed request stopped the transfer poll; still reachable, so resume it or queued
        // downloads look stuck forever.
        if ((m_status == Online || m_status == NotLoggedIn) && !m_downloadsTimer->isActive())
            refreshDownloads();
    });
}

void SlskdController::setStatus(Status status)
{
    if (status == m_status)
        return;
    const bool wasReachable = m_status == Online || m_status == NotLoggedIn;
    m_status = status;
    emit statusChanged();
    // slskd just came up (or settings were fixed): drop stale errors and load the queue.
    if (!wasReachable && (status == Online || status == NotLoggedIn)) {
        setErrorText({});
        m_client->fetchDownloadsDirectory([this](const QString &directory) {
            m_downloadsDirectory = directory;
            refreshDownloads();
        });
    }
}

bool SlskdController::searching() const
{
    return m_searching;
}

int SlskdController::responseCount() const
{
    return m_responseCount;
}

QString SlskdController::errorText() const
{
    return m_errorText;
}

SearchResultsModel *SlskdController::results() const
{
    return m_results;
}

SearchGroupsModel *SlskdController::groups() const
{
    return m_groups;
}

DownloadsModel *SlskdController::downloads() const
{
    return m_downloads;
}

void SlskdController::recheckStatus()
{
    setStatus(Checking);
    checkStatus();
}

void SlskdController::search(const QString &text)
{
    const QString query = text.trimmed();
    if (query.isEmpty() || m_status != Online)
        return;

    setErrorText({});
    m_searchId.clear();
    m_searchTimer->stop();
    m_results->setFiles({});
    m_responseCount = 0;
    m_searching = true;
    emit searchingChanged();

    m_client->startSearch(query, [this](const QString &searchId) {
        m_searchId = searchId;
        m_searchTimer->start();
    });
}

void SlskdController::pollSearch()
{
    const QString searchId = m_searchId;
    m_client->fetchSearchState(searchId, [this, searchId](const QString &state, int responseCount) {
        if (searchId != m_searchId)
            return;
        const bool complete = Slskd::isSearchComplete(state);
        // Responses only change when the count does; skip the larger request otherwise.
        if (responseCount != m_responseCount || complete) {
            m_responseCount = responseCount;
            emit searchingChanged();
            m_client->fetchSearchResponses(searchId, [this, searchId](QList<SlskdSearchFile> files) {
                // Results only grow; a smaller list is an older reply arriving late.
                if (searchId == m_searchId && files.size() >= m_results->totalCount())
                    m_results->setFiles(std::move(files));
            });
        }
        if (complete)
            finishSearch();
    });
}

void SlskdController::finishSearch()
{
    m_searchTimer->stop();
    m_searching = false;
    emit searchingChanged();
}

void SlskdController::download(int resultRow)
{
    const SlskdSearchFile *file = m_results->fileAt(resultRow);
    if (!file)
        return;
    setErrorText({});
    watch({*file});
    m_client->enqueueDownloads({*file}, [this] { refreshDownloads(); });
}

void SlskdController::downloadAlbum(int albumIndex)
{
    const Slskd::Album *album = m_groups->albumAt(albumIndex);
    if (!album)
        return;
    setErrorText({});
    watch(album->files);
    m_client->enqueueDownloads(album->files, [this] { refreshDownloads(); });
}

void SlskdController::downloadAlbumFile(int albumIndex, int fileIndex)
{
    const Slskd::Album *album = m_groups->albumAt(albumIndex);
    if (!album || fileIndex < 0 || fileIndex >= album->files.size())
        return;
    setErrorText({});
    watch({album->files.at(fileIndex)});
    m_client->enqueueDownloads({album->files.at(fileIndex)}, [this] { refreshDownloads(); });
}

void SlskdController::refreshDownloads()
{
    if (m_status != Online && m_status != NotLoggedIn)
        return;
    m_client->fetchDownloads([this](QList<SlskdDownload> downloads) {
        // Listeners learn the download ids first: "Keep original" imports inside convertFinished.
        emit transfersUpdated(downloads);
        convertFinished(downloads);
        checkWatched(downloads);
        QString current;
        int others = 0;
        for (const SlskdDownload &download : std::as_const(downloads)) {
            if (!download.state.contains("InProgress"_L1) || download.size <= 0)
                continue;
            if (current.isEmpty())
                current = u"%1  ·  %2 %"_s.arg(download.filename.section(u'\\', -1))
                              .arg(download.bytesTransferred * 100 / download.size);
            else
                ++others;
        }
        if (others > 0)
            current += u"  +%1"_s.arg(others);
        if (current != m_currentDownload) {
            m_currentDownload = current;
            emit currentDownloadChanged();
        }
        m_downloads->setDownloads(std::move(downloads));
        // Keep polling only while something is still moving.
        if (m_downloads->hasActive())
            m_downloadsTimer->start();
        else
            m_downloadsTimer->stop();
    });
}

void SlskdController::convertFinished(const QList<SlskdDownload> &downloads)
{
    QList<const SlskdDownload *> fresh;
    for (const SlskdDownload &download : downloads) {
        if (download.state.contains("Succeeded"_L1) && !m_handledDownloads.contains(download.id))
            fresh.append(&download);
    }
    if (fresh.isEmpty() || m_downloadsDirectory.isEmpty())
        return;

    // slskd's API does not report where a file landed (subfolder templates, rename on clash),
    // so find it by name in the downloads folder, newest first.
    QHash<QString, QFileInfo> byName;
    QDirIterator it(m_downloadsDirectory, QDir::Files, QDirIterator::Subdirectories);
    while (it.hasNext()) {
        const QFileInfo info = it.nextFileInfo();
        const auto existing = byName.constFind(info.fileName());
        if (existing == byName.cend() || existing->lastModified() < info.lastModified())
            byName.insert(info.fileName(), info);
    }

    for (const SlskdDownload *download : fresh) {
        m_handledDownloads.insert(download->id);
        const QString name = download->filename.section(u'\\', -1);
        const auto found = byName.constFind(name);
        if (found == byName.cend()) {
            // Also the case for downloads already moved into the library in an earlier session.
            m_downloads->setNote(download->id, tr("Not in slskd's downloads folder"));
            emit downloadImportFailed(download->id, tr("Not in slskd's downloads folder"));
            continue;
        }
        if (found->suffix().compare("flac"_L1, Qt::CaseInsensitive) == 0) {
            const auto watched = m_watched.constFind(watchKey(download->username, download->filename));
            checkFlac(found->absoluteFilePath(), download->id,
                      watched != m_watched.cend() ? std::optional<Watched>(*watched) : std::nullopt);
            continue;
        }
        m_converter->process(found->absoluteFilePath(), download->id);
    }
}

bool SlskdController::canDownloadFfmpeg() const
{
    return DownloadConverter::canDownloadFfmpeg();
}

void SlskdController::installFfmpeg()
{
    setErrorText({});
    m_converter->installFfmpeg();
}

void SlskdController::keepOriginals()
{
    m_converter->keepOriginals();
}

void SlskdController::importToLibrary(const QString &path, const QString &downloadId, const QString &doneNote)
{
    // Join the album already in the library: its folder, artist, album name, year and cover. Edition notes
    // ("(Remastered 2009)") leave the title either way.
    const Track tags = TagReader::read(path);
    const DownloadTagger::AlbumMatch match =
        DownloadTagger::findAlbum(tags, m_libraryTracks ? m_libraryTracks() : QList<Track>());
    const QString title = DownloadTagger::cleanTitle(tags.title);
    // shortcut: covers are read on the GUI thread (one album's files); move to a worker if imports stutter.
    const QByteArray cover = match.found ? DownloadTagger::majorityCover(match.paths) : QByteArray();
    // Always written: TagReader::read already cleaned title and album, so a changed name can't be detected here,
    // and the file's own tags must lose "(Deluxe Edition)" too or phone players split the album.
    const QString album = match.found ? match.album : tags.album;
    if (!DownloadTagger::writeTags(path, title, match.artist, album, match.year, cover))
        qWarning() << "SlskdController: could not retag" << path;

    // No track number in the file name ("01 Help!.m4a"): it is in the tags. Renamed in the download folder,
    // so the move below keeps its no-overwrite handling.
    QString source = path;
    const QFileInfo info(path);
    const QString fileName = DownloadTagger::cleanFileName(info.fileName(), tags.trackNumber);
    if (fileName != info.fileName() && !QFileInfo::exists(info.dir().filePath(fileName))
        && QFile::rename(path, info.dir().filePath(fileName)))
        source = info.dir().filePath(fileName);

    // A new album goes into <Artist>/<Album> (existing folders reused); without an artist tag it
    // keeps its download folder as before.
    QString error;
    const QString folder = match.found ? match.folder
                                       : DownloadTagger::libraryFolderFor(m_settings.libraryFolder(), tags.artist, tags.album);
    const QString moved = !folder.isEmpty()
                              ? LibraryFiles::moveIntoFolder(source, folder, &error)
                              : LibraryFiles::moveIntoLibrary(source, m_downloadsDirectory, m_settings.libraryFolder(), &error);
    if (moved.isEmpty()) {
        m_downloads->setNote(downloadId, tr("Not added to the library: %1").arg(error));
        emit downloadImportFailed(downloadId, tr("Not added to the library: %1").arg(error));
        return;
    }
    const auto announce = [this, downloadId, doneNote, moved] {
        m_downloads->setNote(downloadId, doneNote);
        emit trackImported(moved);
        emit downloadImported(downloadId, moved);
        const Track added = TagReader::read(moved);
        emit songAdded(added.artist, added.title.isEmpty() ? QFileInfo(moved).completeBaseName() : added.title);
    };
    // No cover in the file, next to it or on the album it joined: look one up online first.
    if (!cover.isEmpty() || !TagReader::readCover(moved).isEmpty()) {
        announce();
        return;
    }
    const Track placed = TagReader::read(moved);
    m_downloads->setNote(downloadId, tr("Looking for the album cover…"));
    m_covers->fetch(placed.artist, placed.album,
                    [moved, announce](const QByteArray &found) {
                        if (!found.isEmpty()) {
                            const QString error = TagEditor::write(moved, {}, TagEditor::Cover::Replace, found);
                            if (!error.isEmpty())
                                qWarning() << "SlskdController: could not add the cover to" << moved << error;
                        }
                        announce();
                    });
}

void SlskdController::clearFinishedDownloads()
{
    setErrorText({});
    m_client->clearFinishedDownloads([this] { refreshDownloads(); });
}

void SlskdController::cancelDownload(int row)
{
    const SlskdDownload download = m_downloads->at(row);
    if (download.id.isEmpty())
        return;
    m_client->cancelDownload(download, [this] { refreshDownloads(); });
}

void SlskdController::watch(const QList<SlskdSearchFile> &files, int switches)
{
    for (const SlskdSearchFile &file : files)
        m_watched.insert(watchKey(file.username, file.filename), {file, 0, switches, false});
}

void SlskdController::checkWatched(const QList<SlskdDownload> &downloads)
{
    const qint64 now = QDateTime::currentMSecsSinceEpoch();
    for (const SlskdDownload &download : downloads) {
        const auto it = m_watched.find(watchKey(download.username, download.filename));
        if (it == m_watched.end())
            continue;
        if (Slskd::isTransferFinished(download.state) || download.state.contains("Succeeded"_L1)) {
            m_watched.erase(it);
        } else if (!download.state.contains("Queued"_L1)) {
            it->queuedSince = 0; // started (or initializing): only time spent waiting counts
        } else if (it->queuedSince == 0) {
            it->queuedSince = now;
        } else if (now - it->queuedSince >= kRemoteQueueSwitchMs && !it->searching
                   && it->switches < kMaxSourceSwitches) {
            switchSource(download);
        }
    }
}

void SlskdController::switchSource(const SlskdDownload &download)
{
    const QString key = watchKey(download.username, download.filename);
    Watched &watched = m_watched[key];
    watched.searching = true;
    const SlskdSearchFile original = watched.file;
    const int switches = watched.switches;
    QString name = original.filename.section(u'\\', -1);
    name = name.left(name.lastIndexOf(u'.'));
    name.remove(QRegularExpression(u"^\\s*\\d{1,3}\\s*[-._)]?\\s*"_s));
    name.replace(QRegularExpression(u"[^\\w\\s]"_s), u" "_s);
    findReplacement(original, [this, key, download, switches](std::optional<SlskdSearchFile> next) {
        const auto it = m_watched.find(key);
        if (it == m_watched.end())
            return; // finished or cancelled meanwhile
        it->searching = false;
        if (!next) {
            it->queuedSince = QDateTime::currentMSecsSinceEpoch(); // nobody better yet: look again later
            ++it->switches;
            return;
        }
        m_watched.erase(it);
        watch({*next}, switches + 1);
        cancelTransfer(download);
        m_client->enqueueDownloads({*next}, [this] { refreshDownloads(); });
    });
}

void SlskdController::findReplacement(const SlskdSearchFile &original,
                                      std::function<void(std::optional<SlskdSearchFile>)> onDone)
{
    QString name = original.filename.section(u'\\', -1);
    name = name.left(name.lastIndexOf(u'.'));
    name.remove(QRegularExpression(u"^\\s*\\d{1,3}\\s*[-._)]?\\s*"_s));
    name.replace(QRegularExpression(u"[^\\w\\s]"_s), u" "_s);
    const QString target = songKey(original.filename);
    searchFiles(name.simplified(), [original, target, onDone](QList<SlskdSearchFile> files) {
        const SlskdSearchFile *best = nullptr;
        for (const SlskdSearchFile &file : files) {
            if (!file.hasFreeSlot || file.username == original.username || file.extension != original.extension
                || songKey(file.filename) != target)
                continue;
            if (original.lengthSec > 0 && file.lengthSec > 0 && std::abs(original.lengthSec - file.lengthSec) > 3)
                continue;
            if (!best || file.queueLength < best->queueLength
                || (file.queueLength == best->queueLength && file.uploadSpeed > best->uploadSpeed))
                best = &file;
        }
        onDone(best ? std::optional<SlskdSearchFile>(*best) : std::nullopt);
    });
}

void SlskdController::checkFlac(const QString &path, const QString &downloadId, std::optional<Watched> watched)
{
    const QString ffmpeg = AudioConverter::ffmpegPath();
    if (ffmpeg.isEmpty()) {
        m_converter->process(path, downloadId); // the converter asks for ffmpeg itself
        return;
    }
#if !QT_CONFIG(process)
    Q_UNUSED(watched)
    m_converter->process(path, downloadId);
#else
    m_downloads->setNote(downloadId, tr("Checking quality…"));
    // Two passes over the first 90 s, one per band; volumedetect prints each band's mean level.
    const auto band = [](int low, int high) {
        return u"firequalizer=gain='if(between(f,%1,%2),0,-120)':delay=0.05,volumedetect"_s.arg(low).arg(high);
    };
    auto *process = new QProcess(this);
    process->setProcessChannelMode(QProcess::MergedChannels);
    process->start(ffmpeg, {u"-hide_banner"_s, u"-nostats"_s, u"-t"_s, u"90"_s, u"-i"_s, path,
                            u"-filter_complex"_s,
                            u"[0:a]asplit[a][b];[a]%1[x];[b]%2[y]"_s.arg(band(13000, 15500), band(16500, 19000)),
                            u"-map"_s, u"[x]"_s, u"-f"_s, u"null"_s, u"-"_s, u"-map"_s, u"[y]"_s, u"-f"_s, u"null"_s, u"-"_s});
    connect(process, &QProcess::finished, this, [this, process, path, downloadId, watched] {
        process->deleteLater();
        QList<double> levels;
        static const QRegularExpression kMean(u"mean_volume: (-?[\\d.]+|-inf) dB"_s);
        for (auto it = kMean.globalMatch(QString::fromUtf8(process->readAll())); it.hasNext();) {
            const QString value = it.next().captured(1);
            levels.append(value == "-inf"_L1 ? -200.0 : value.toDouble());
        }
        // Real FLAC measured ~8 dB quieter in the top band, a 128 kbps MP3 in FLAC ~38 dB.
        // shortcut: 256-320 kbps MP3s keep up to ~19-20 kHz and pass; a sharper test needs a spectrum.
        const bool fake = levels.size() == 2 && levels.at(0) > -90 && levels.at(0) - levels.at(1) > 25;
        if (!fake) {
            m_converter->process(path, downloadId);
            return;
        }
        QFile::moveToTrash(path);
        if (!watched || watched->switches >= kMaxSourceSwitches) {
            m_downloads->setNote(downloadId, tr("Deleted: an MP3 turned into FLAC"));
            emit downloadImportFailed(downloadId, tr("Deleted: an MP3 turned into FLAC"));
            return;
        }
        m_downloads->setNote(downloadId, tr("An MP3 turned into FLAC: looking for another copy…"));
        const int switches = watched->switches;
        findReplacement(watched->file, [this, downloadId, switches](std::optional<SlskdSearchFile> next) {
            if (!next) {
                m_downloads->setNote(downloadId, tr("Deleted: an MP3 turned into FLAC, no other copy found"));
                emit downloadImportFailed(downloadId, tr("Deleted: an MP3 turned into FLAC, no other copy found"));
                return;
            }
            m_downloads->setNote(downloadId, tr("An MP3 turned into FLAC: downloading from %1").arg(next->username));
            watch({*next}, switches + 1);
            m_client->enqueueDownloads({*next}, [this] { refreshDownloads(); });
        });
    });
#endif
}

void SlskdController::cancelTransfer(const SlskdDownload &download)
{
    m_client->cancelDownload(download, [this] { refreshDownloads(); });
}

void SlskdController::setErrorText(const QString &text)
{
    if (text == m_errorText)
        return;
    m_errorText = text;
    emit errorTextChanged();
}

void SlskdController::searchFiles(const QString &text, std::function<void(QList<SlskdSearchFile>)> onFiles)
{
    if (m_status != Online) {
        onFiles({});
        return;
    }
    m_batchSearches.append({text, std::move(onFiles), 0});
    startNextBatchSearch();
}

void SlskdController::startNextBatchSearch()
{
    if (m_batchStarting || m_batchSearches.isEmpty())
        return;
    m_batchStarting = true;
    BatchSearch next = m_batchSearches.takeFirst();
    m_client->startSearch(
        next.text,
        [this, onFiles = next.onFiles](const QString &searchId) {
            m_batchStarting = false;
            startNextBatchSearch();
            collectBatchSearch(searchId, onFiles);
        },
        kBatchSearchTimeoutMs,
        [this, next](int status) mutable {
            m_batchStarting = false;
            // Busy: try again shortly, behind the others.
            if (status == 429 && ++next.attempts < 10) {
                m_batchSearches.append(next);
                QTimer::singleShot(1000, this, &SlskdController::startNextBatchSearch);
                return;
            }
            qWarning() << "SlskdController: batch search did not start, HTTP" << status;
            next.onFiles({});
            startNextBatchSearch();
        });
}

void SlskdController::collectBatchSearch(const QString &searchId, std::function<void(QList<SlskdSearchFile>)> onFiles)
{
    // Polls until slskd calls the search complete (it lists the responses only then), at most
    // kBatchSearchMs. A complete search with responses but an empty list is read again once: the
    // responses are stored a moment after the state changes.
    QPointer<QTimer> timer = new QTimer(this);
    timer->setInterval(kBatchSearchPollMs);
    const auto finish = [this, searchId, onFiles, timer](int responseCount) {
        if (!timer || !timer->isActive())
            return; // already finished
        timer->stop();
        timer->deleteLater();
        const auto read = [this, searchId, onFiles](bool again, auto &self) -> void {
            m_client->fetchSearchResponses(
                searchId,
                [this, onFiles, again, self](QList<SlskdSearchFile> files) {
                    if (files.isEmpty() && again) {
                        QTimer::singleShot(2000, this, [self] { self(false, self); });
                        return;
                    }
                    onFiles(std::move(files));
                },
                [onFiles](int) { onFiles({}); });
        };
        read(responseCount > 0, read);
    };
    connect(timer, &QTimer::timeout, this, [this, searchId, timer, finish] {
        m_client->fetchSearchState(searchId, [this, searchId, timer, finish](const QString &state, int responseCount) {
            if (!timer || !timer->isActive())
                return;
            if (Slskd::isSearchComplete(state)) {
                finish(responseCount);
                return;
            }
            // Time counts only while running: slskd queues searches beyond a few at once.
            if (!state.contains(u"InProgress"_s))
                return;
            const int running = timer->property("running").toInt() + kBatchSearchPollMs;
            timer->setProperty("running", running);
            if (running >= kBatchSearchMs || (running >= kBatchSearchEnoughMs && responseCount >= kBatchSearchEnough)) {
                if (!timer->property("stopping").toBool()) {
                    timer->setProperty("stopping", true);
                    m_client->stopSearch(searchId, [] {}); // the next poll sees it complete
                }
            }
        });
    });
    timer->start();
}

void SlskdController::enqueueFile(const SlskdSearchFile &file)
{
    m_client->enqueueDownloads({file}, [this] { refreshDownloads(); });
}

// ---- YouTube links (yt-dlp) ----

void SlskdController::setYoutubeStatus(const QString &text)
{
    if (text == m_youtubeStatus)
        return;
    m_youtubeStatus = text;
    emit youtubeChanged();
}

void SlskdController::downloadYoutube(const QString &url)
{
    const QString link = url.trimmed();
    if (!YtDlp::isYoutubeUrl(link)
        || std::any_of(m_youtubeQueue.cbegin(), m_youtubeQueue.cend(), [&](const YoutubeItem &item) { return item.url == link; }))
        return;
    m_youtubeQueue.append({link});
    emit youtubeChanged();
    if (YtDlp::path().isEmpty() || AudioConverter::ffmpegPath().isEmpty()
        || (YtDlp::canInstall() && YtDlp::denoPath().isEmpty())) {
        if (!m_youtubeInstalling)
            emit ytDlpNeeded();
        return;
    }
    startNextYoutube();
}

void SlskdController::installYtDlp()
{
    if (m_youtubeInstalling)
        return;
    m_youtubeInstalling = true;
    // yt-dlp first, then ffmpeg where grim. can fetch it; then the waiting links start.
    const auto installFfmpeg = [this] {
        if (!AudioConverter::ffmpegPath().isEmpty() || !FfmpegInstaller::supported()) {
            m_youtubeInstalling = false;
            if (AudioConverter::ffmpegPath().isEmpty()) {
                setYoutubeStatus(tr("YouTube downloads need ffmpeg: install it from your system's packages."));
                cancelYoutube();
                return;
            }
            startNextYoutube();
            return;
        }
        auto *ffmpeg = new FfmpegInstaller(this);
        connect(ffmpeg, &FfmpegInstaller::progressChanged, this, [this, ffmpeg] {
            setYoutubeStatus(tr("Downloading ffmpeg… %1 %").arg(qRound(ffmpeg->progress() * 100)));
        });
        connect(ffmpeg, &FfmpegInstaller::finished, this, [this, ffmpeg](const QString &error) {
            ffmpeg->deleteLater();
            m_youtubeInstalling = false;
            if (!error.isEmpty()) {
                setYoutubeStatus(tr("Could not download ffmpeg: %1").arg(error));
                cancelYoutube();
                return;
            }
            startNextYoutube();
        });
        ffmpeg->install();
    };
    // deno next; without it downloads still work for now, so a failure does not stop them.
    const auto installDeno = [this, installFfmpeg] {
        if (!YtDlp::canInstall() || !YtDlp::denoPath().isEmpty()) {
            installFfmpeg();
            return;
        }
        connect(m_ytDlp, &YtDlp::denoInstalled, this, [installFfmpeg] { installFfmpeg(); },
                Qt::SingleShotConnection);
        setYoutubeStatus(tr("Downloading deno…"));
        m_ytDlp->installDeno();
    };
    if (!YtDlp::path().isEmpty()) {
        installDeno();
        return;
    }
    auto connection = std::make_shared<QMetaObject::Connection>();
    *connection = connect(m_ytDlp, &YtDlp::installed, this, [this, connection, installDeno](const QString &error) {
        disconnect(*connection);
        if (!error.isEmpty()) {
            m_youtubeInstalling = false;
            setYoutubeStatus(tr("Could not download yt-dlp: %1").arg(error));
            cancelYoutube();
            return;
        }
        installDeno();
    });
    setYoutubeStatus(tr("Downloading yt-dlp…"));
    m_ytDlp->install();
}

void SlskdController::cancelYoutube()
{
    if (m_youtubeQueue.isEmpty())
        return;
    // A playlist's songs already in the library still get their playlist.
    const QList<YoutubeItem> dropped = std::exchange(m_youtubeQueue, {});
    if (m_youtubeRunning) {
        m_youtubeCancelled = true;
        m_ytDlp->stop();
    }
    for (const YoutubeItem &item : dropped) {
        const QString id = u"youtube-dropped:%1"_s.arg(++m_youtubeCount);
        m_youtubeImports.insert(id, item);
        finishYoutubeItem(id, {});
    }
    emit youtubeChanged();
}

void SlskdController::startNextYoutube()
{
    if (m_youtubeRunning || m_youtubeInstalling || m_youtubeQueue.isEmpty())
        return;
    m_youtubeRunning = true;
    const YoutubeItem item = m_youtubeQueue.first();
    emit youtubeItemStarted(item.url);
    if (YtDlp::isPlaylistUrl(item.url)) {
        // A playlist link becomes its videos, queued in its place.
        setYoutubeStatus(tr("Reading the YouTube playlist…"));
        auto connection = std::make_shared<QMetaObject::Connection>();
        *connection = connect(m_ytDlp, &YtDlp::playlistListed, this,
                              [this, connection](const QString &title, const QStringList &videos, const QString &error) {
            disconnect(*connection);
            m_youtubeRunning = false;
            if (!m_youtubeQueue.isEmpty())
                m_youtubeQueue.removeFirst();
            if (videos.isEmpty()) {
                setYoutubeStatus(tr("YouTube playlist failed: %1").arg(error));
            } else {
                const int batch = m_nextBatch++;
                m_youtubeBatches.insert(batch, {title.isEmpty() ? tr("YouTube playlist") : title, int(videos.size()), {}});
                QList<YoutubeItem> items;
                for (int i = 0; i < videos.size(); ++i)
                    items.append({videos.at(i), batch, i});
                m_youtubeQueue = items + m_youtubeQueue;
            }
            emit youtubeChanged();
            startNextYoutube();
        });
        m_ytDlp->listPlaylist(item.url);
        return;
    }
    setYoutubeStatus(m_youtubeQueue.size() > 1 ? tr("Downloading from YouTube… (%1 left)").arg(m_youtubeQueue.size())
                                               : tr("Downloading from YouTube…"));
    // Next to slskd's downloads when known, so the import's folder logic treats both alike.
    const QString directory = (m_downloadsDirectory.isEmpty()
                                   ? QStandardPaths::writableLocation(QStandardPaths::CacheLocation)
                                   : m_downloadsDirectory)
                              + u"/youtube"_s;
    m_ytDlp->download(item.url, directory);
}

void SlskdController::youtubeDownloaded(const QString &path, const QString &error)
{
    m_youtubeRunning = false;
    if (std::exchange(m_youtubeCancelled, false)) { // already off the queue
        setYoutubeStatus({});
        emit youtubeChanged();
        startNextYoutube();
        return;
    }
    const YoutubeItem item = m_youtubeQueue.isEmpty() ? YoutubeItem{} : m_youtubeQueue.takeFirst();
    const QString downloadId = u"youtube:%1"_s.arg(++m_youtubeCount);
    m_youtubeImports.insert(downloadId, item);
    if (path.isEmpty()) {
        setYoutubeStatus(tr("YouTube download failed: %1").arg(error));
        finishYoutubeItem(downloadId, {});
    } else {
        // Saved as <video id>.m4a; the library gets the song's title as its name.
        QString file = path;
        const Track tags = TagReader::read(path);
        QString name = DownloadTagger::cleanTitle(tags.title);
        name.replace(QRegularExpression(u"[<>:\"/\\\\|?*\\x00-\\x1f]"_s), u"_"_s);
        name = name.trimmed();
        const QFileInfo info(path);
        const QString renamed = info.dir().filePath(name + u'.' + info.suffix());
        if (!name.isEmpty() && !QFileInfo::exists(renamed) && QFile::rename(path, renamed))
            file = renamed;
        if (m_youtubeQueue.isEmpty())
            setYoutubeStatus({});
        importToLibrary(file, downloadId, tr("Added"));
    }
    emit youtubeChanged();
    startNextYoutube();
}

// One YouTube song reached the library (path) or failed (empty); the last one of a playlist makes the playlist.
void SlskdController::finishYoutubeItem(const QString &downloadId, const QString &path)
{
    const auto found = m_youtubeImports.constFind(downloadId);
    if (found == m_youtubeImports.cend())
        return;
    const YoutubeItem item = *found;
    m_youtubeImports.erase(found);
    emit youtubeItemFinished(item.url, path);
    const auto batch = m_youtubeBatches.find(item.batch);
    if (batch == m_youtubeBatches.end())
        return;
    if (!path.isEmpty())
        batch->imported.insert(item.position, QUrl::fromLocalFile(path));
    if (--batch->pending > 0)
        return;
    const YoutubeBatch done = *batch;
    m_youtubeBatches.erase(batch);
    if (!done.imported.isEmpty())
        emit youtubePlaylistDone(done.name, done.imported.values());
}
