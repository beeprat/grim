#include "controllers/SpotifyController.h"

#include "controllers/LibraryController.h"
#include "controllers/PlaylistController.h"
#include "controllers/SlskdController.h"
#include "core/TrackPicker.h"
#include "core/AudioConverter.h"
#include "core/SpotifyMatch.h"
#include "core/YtDlp.h"
#include "providers/LibraryModel.h"

#include <QJSEngine>
#include <QJsonDocument>
#include <QJsonObject>
#include <QNetworkAccessManager>
#include <QNetworkReply>
#include <QNetworkRequest>
#include <QDateTime>
#include <QSettings>
#include <QTimer>
#include <QUrl>

using namespace Qt::StringLiterals;

namespace {

const QString kImportedGroup = u"spotify/imported/"_s;
// A batch search that has not answered by then counts as finished without results.
constexpr qint64 kSearchTimeoutMs = 120000;
// A queued file slskd never lists (the uploader went away) is given up after this; the next result follows.
constexpr qint64 kEnqueueTimeoutMs = 60000;
// Downloaded but never imported (conversion stuck) after this: failed.
// Waiting in an uploader's queue this long without starting: cancel, try the next result.
constexpr qint64 kRemoteQueueTimeoutMs = 5 * 60 * 1000;
constexpr qint64 kAddingTimeoutMs = 10 * 60 * 1000;

} // namespace

SpotifyController::SpotifyController(LibraryController &library, PlaylistController &playlists, SlskdController &slskd,
                                     QObject *parent)
    : QObject(parent)
    , m_library(library)
    , m_playlists(playlists)
    , m_slskd(slskd)
    , m_network(new QNetworkAccessManager(this))
    , m_ytDlp(new YtDlp(this))
    , m_downloads(new PlaylistDownloadsModel(this))
    , m_watchdog(new QTimer(this))
{
    Q_ASSERT(!s_instance);
    s_instance = this;
    connect(&m_slskd, &SlskdController::transfersUpdated, this, &SpotifyController::onTransfers);
    connect(m_downloads, &QAbstractItemModel::dataChanged, this, &SpotifyController::progressChanged);
    connect(m_downloads, &QAbstractItemModel::modelReset, this, &SpotifyController::progressChanged);
    connect(&m_slskd, &SlskdController::downloadImported, this, &SpotifyController::onImported);
    connect(&m_slskd, &SlskdController::downloadImportFailed, this, &SpotifyController::onImportFailed);
    connect(&m_slskd, &SlskdController::statusChanged, this, &SpotifyController::startWhenOnline);
    connect(&m_slskd, &SlskdController::youtubeItemStarted, this, [this](const QString &url) {
        if (const int row = youtubeRow(url); row >= 0)
            m_downloads->update(row, PlaylistDownloadsModel::Downloading);
    });
    connect(&m_slskd, &SlskdController::youtubeItemProgress, this, [this](const QString &url, double fraction) {
        if (const int row = youtubeRow(url); row >= 0) {
            m_items[row].fraction = fraction;
            emit progressChanged();
        }
    });
    connect(&m_slskd, &SlskdController::youtubeItemFinished, this, [this](const QString &url, const QString &path) {
        const int row = youtubeRow(url);
        if (row < 0)
            return;
        Item &item = m_items[row];
        if (path.isEmpty()) {
            m_downloads->update(row, PlaylistDownloadsModel::Failed);
        } else {
            item.path = path;
            m_paths[item.order] = path;
            m_downloads->update(row, PlaylistDownloadsModel::Done, path.section(u'/', -1));
            emit downloadingChanged(); // downloadedCount
        }
        checkFinished();
    });
    m_watchdog->setInterval(5000);
    connect(m_watchdog, &QTimer::timeout, this, [this] {
        const qint64 now = QDateTime::currentMSecsSinceEpoch();
        for (int row = 0; row < m_items.size(); ++row) {
            const PlaylistDownloadsModel::State state = m_downloads->at(row).state;
            const Item &item = m_items.at(row);
            if (now <= item.deadline)
                continue;
            if (state == PlaylistDownloadsModel::Searching)
                m_downloads->update(row, PlaylistDownloadsModel::NotFound, tr("Search got no answer"));
            else if (state == PlaylistDownloadsModel::Queued) {
                if (!item.downloadId.isEmpty())
                    m_slskd.cancelTransfer(item.transfer);
                queueNext(row);
            }
            else if (state == PlaylistDownloadsModel::Adding)
                m_downloads->update(row, PlaylistDownloadsModel::Failed, tr("Downloaded, but not added to the library"));
        }
        pump();
        // Downloads also report through the transfer list; keep it coming while waiting.
        m_slskd.refreshDownloads();
    });
}

SpotifyController::~SpotifyController()
{
    s_instance = nullptr;
}

SpotifyController *SpotifyController::create(QQmlEngine *, QJSEngine *)
{
    Q_ASSERT_X(s_instance, "SpotifyController::create", "construct SpotifyController before loading QML");
    QJSEngine::setObjectOwnership(s_instance, QJSEngine::CppOwnership);
    return s_instance;
}

bool SpotifyController::busy() const { return m_busy; }
PlaylistDownloadsModel *SpotifyController::downloads() const { return m_downloads; }
bool SpotifyController::downloading() const { return m_running; }

int SpotifyController::downloadedCount() const
{
    int count = 0;
    for (const Item &item : m_items) {
        if (!item.path.isEmpty())
            ++count;
    }
    return count;
}
double SpotifyController::progress() const
{
    if (m_items.isEmpty())
        return 0;
    double sum = 0;
    for (int row = 0; row < m_items.size(); ++row) {
        switch (m_downloads->at(row).state) {
        case PlaylistDownloadsModel::Done:
        case PlaylistDownloadsModel::NotFound:
        case PlaylistDownloadsModel::Failed:
        case PlaylistDownloadsModel::Adding:
            sum += 1;
            break;
        case PlaylistDownloadsModel::Downloading:
            sum += m_items[row].fraction;
            break;
        default:
            break;
        }
    }
    return sum / m_items.size();
}

QString SpotifyController::errorText() const { return m_errorText; }
QVariantMap SpotifyController::lastImport() const { return m_lastImport; }

void SpotifyController::importLink(const QString &link)
{
    if (m_busy || m_running)
        return;
    setErrorText({});
    if (listsYoutube(link)) {
        listYoutube(link.trimmed());
        return;
    }
    const Spotify::Link parsed = Spotify::parseLink(link);
    if (parsed.kind.isEmpty()) {
        setErrorText(tr("That is not a Spotify playlist or album link."));
        return;
    }
    fetchEmbed(parsed, false);
}

void SpotifyController::fetchEmbed(const Spotify::Link &parsed, bool retried)
{
    QNetworkRequest request(QUrl(u"https://open.spotify.com/embed/%1/%2"_s.arg(parsed.kind, parsed.id)));
    // The embed page is served to browsers; without one it may answer differently.
    request.setHeader(QNetworkRequest::UserAgentHeader, u"Mozilla/5.0 (X11; Linux x86_64) GRIM/0.1"_s);
    QNetworkReply *reply = m_network->get(request);
    setBusy(true);
    connect(reply, &QNetworkReply::finished, this, [this, reply, parsed, retried] {
        reply->deleteLater();
        setBusy(false);
        if (reply->error() != QNetworkReply::NoError) {
            const int status = reply->attribute(QNetworkRequest::HttpStatusCodeAttribute).toInt();
            // The first request after start often fails (connection setup); a second one works.
            if (status != 404 && !retried) {
                fetchEmbed(parsed, true);
                return;
            }
            setErrorText(status == 404 ? tr("Spotify has no such playlist, or it is private.")
                                       : tr("Could not reach Spotify: %1").arg(reply->errorString()));
            return;
        }
        QString name;
        QList<Spotify::RemoteTrack> tracks;
        QString cover;
        if (!Spotify::parseEmbedPage(reply->readAll(), &name, &tracks, &cover)) {
            setErrorText(tr("Could not read that Spotify page. It may be private."));
            return;
        }

        m_youtube = false;
        showTracks(parsed.id, name, cover, tracks);
    });
}

bool SpotifyController::listsYoutube(const QString &link)
{
    return YtDlp::isYoutubeUrl(link) && !YtDlp::path().isEmpty() && !AudioConverter::ffmpegPath().isEmpty();
}

void SpotifyController::listYoutube(const QString &url)
{
    clearResult();
    setBusy(true);
    auto *context = new QObject(this); // drops the connection after one answer
    connect(m_ytDlp, &YtDlp::playlistListed, context,
            [this, context, url](const QString &title, const QStringList &videos, const QString &error,
                                 const QList<QStringList> &details) {
        context->deleteLater();
        setBusy(false);
        QList<Spotify::RemoteTrack> tracks;
        QStringList covers;
        for (int i = 0; i < videos.size(); ++i) {
            const QStringList detail = details.value(i);
            const QString name = detail.value(0);
            if (name == u"[Deleted video]"_s || name == u"[Private video]"_s)
                continue;
            Spotify::RemoteTrack track =
                Spotify::remoteFromVideo(name, detail.value(1), qint64(detail.value(2).toDouble() * 1000));
            track.uri = videos.at(i);
            tracks.append(track);
            covers.append(u"https://i.ytimg.com/vi/%1/mqdefault.jpg"_s.arg(videos.at(i).section(u"v="_s, 1)));
        }
        if (tracks.isEmpty()) {
            setErrorText(YtDlp::isPlaylistUrl(url) ? tr("YouTube playlist failed: %1").arg(error)
                                                   : tr("YouTube download failed: %1").arg(error));
            return;
        }
        m_youtube = true;
        if (YtDlp::isPlaylistUrl(url))
            showTracks(QUrl(url).query(), title.isEmpty() ? tr("YouTube playlist") : title, covers.value(0), tracks, covers);
        else // one video: no id, so no playlist is made of it
            showTracks({}, tracks.first().title, covers.value(0), tracks, covers);
    });
    m_ytDlp->listPlaylist(url);
}

int SpotifyController::youtubeRow(const QString &url) const
{
    if (!m_youtube || !m_running)
        return -1;
    for (int row = 0; row < m_items.size(); ++row) {
        if (m_items.at(row).track.uri == url && m_items.at(row).path.isEmpty())
            return row;
    }
    return -1;
}

void SpotifyController::showTracks(const QString &id, const QString &name, const QString &cover,
                                   const QList<Spotify::RemoteTrack> &tracks, const QStringList &covers)
{
    const Spotify::Matcher matcher(m_library.tracks()->tracks());
    QList<QUrl> matched;
    QVariantList missing;
    QVariantList owned; // shown greyed in the song list
    m_spotifyId = id;
    m_name = name.isEmpty() ? tr("Spotify playlist") : name;
    m_tracks = tracks;
    m_paths.clear();
    m_items.clear();
    m_downloads->setRows({});
    for (const Spotify::RemoteTrack &remote : tracks) {
        // Videos carry intros and outros, so their lengths say less.
        const QString path = matcher.match(remote, m_youtube ? 45000 : 15000);
        const QVariantMap song{{u"title"_s, remote.title}, {u"artist"_s, remote.artists.join(u", "_s)},
                               {u"durationMs"_s, remote.durationMs}, {u"uri"_s, remote.uri},
                               {u"order"_s, int(m_paths.size())},
                               {u"cover"_s, covers.value(m_paths.size())}};
        m_paths.append(path);
        if (path.isEmpty()) {
            missing.append(song);
            continue;
        }
        owned.append(song);
        const QUrl fileUrl = QUrl::fromLocalFile(path);
        if (!matched.contains(fileUrl))
            matched.append(fileUrl);
    }

    // Importing again replaces the playlist made last time.
    qint64 playlistId = -1;
    if (!matched.isEmpty() && !id.isEmpty() && makePlaylist()) {
        QSettings settings;
        const QString key = kImportedGroup + id;
        if (settings.contains(key))
            m_playlists.deletePlaylist(settings.value(key).toLongLong());
        playlistId = m_playlists.createPlaylist(m_name, matched);
        if (playlistId > 0)
            settings.setValue(key, playlistId);
    }

    m_lastImport = {{u"name"_s, name},
                    {u"cover"_s, cover},
                    {u"youtube"_s, m_youtube},
                    {u"single"_s, id.isEmpty()},
                    {u"playlistId"_s, playlistId},
                    {u"matched"_s, int(tracks.size() - missing.size())},
                    {u"total"_s, int(tracks.size())},
                    {u"missing"_s, missing},
                    {u"owned"_s, owned}};
    emit lastImportChanged();
}

// The playlist page names no cover per song; Spotify's public oEmbed does, one song a request.
QString SpotifyController::trackCover(const QString &uri)
{
    const auto known = m_covers.constFind(uri);
    if (known != m_covers.constEnd())
        return *known;
    if (!uri.startsWith(u"spotify:track:"_s))
        return {};
    m_covers.insert(uri, {});
    QUrl url(u"https://open.spotify.com/oembed"_s);
    url.setQuery(u"url="_s + QString::fromLatin1(QUrl::toPercentEncoding(uri)));
    QNetworkRequest request(url);
    request.setTransferTimeout(15000);
    QNetworkReply *reply = m_network->get(request);
    connect(reply, &QNetworkReply::finished, this, [this, reply, uri] {
        reply->deleteLater();
        const QString cover = QJsonDocument::fromJson(reply->readAll()).object().value(u"thumbnail_url"_s).toString();
        if (reply->error() != QNetworkReply::NoError || cover.isEmpty()) {
            m_covers.remove(uri); // failures are not cached
            return;
        }
        m_covers.insert(uri, cover);
        emit trackCoverFetched(uri, cover);
    });
    return {};
}

void SpotifyController::clearResult()
{
    if (m_running)
        return;
    m_items.clear();
    m_downloads->setRows({});
    if (m_lastImport.isEmpty() && m_errorText.isEmpty())
        return;
    m_lastImport.clear();
    emit lastImportChanged();
    setErrorText({});
}

void SpotifyController::setBusy(bool busy)
{
    if (m_busy == busy)
        return;
    m_busy = busy;
    emit busyChanged();
}

void SpotifyController::setErrorText(const QString &text)
{
    if (m_errorText == text)
        return;
    m_errorText = text;
    emit errorTextChanged();
}

void SpotifyController::downloadMissing(const QString &searchFormat, const QString &saveFormat,
                                        const QList<int> &wanted)
{
    if (m_running || m_tracks.isEmpty())
        return;
    setErrorText({});
    if (!m_youtube && !m_slskd.managed()) {
        setErrorText(tr("Set your Soulseek login in Settings → Soulseek first."));
        return;
    }
    if (!m_youtube)
        m_slskd.setDownloadFormat(saveFormat);
    m_searchFormat = searchFormat;

    QList<PlaylistDownloadsModel::Row> rows;
    m_items.clear();
    for (int i = 0; i < m_tracks.size(); ++i) {
        // Asked for by row, a song the library seems to have is fetched too: the match can be wrong.
        if (wanted.isEmpty() ? !m_paths.at(i).isEmpty() : !wanted.contains(i))
            continue;
        Item item;
        item.order = i;
        item.track = m_tracks.at(i);
        m_items.append(item);
        rows.append({item.track.title, item.track.artists.join(u", "_s), PlaylistDownloadsModel::Waiting, {}});
    }
    if (m_items.isEmpty())
        return;
    m_downloads->setRows(rows);
    m_running = true;
    emit downloadingChanged();
    if (m_youtube) {
        for (const Item &item : std::as_const(m_items))
            m_slskd.downloadYoutube(item.track.uri);
        return;
    }
    m_watchdog->start();

    if (m_slskd.status() == SlskdController::Online) {
        searchAlbums();
        pump();
        return;
    }
    // Start grim.'s slskd; the status change brings it back here.
    m_waitingForSlskd = true;
    for (int row = 0; row < m_items.size(); ++row)
        m_downloads->update(row, PlaylistDownloadsModel::Waiting, tr("Starting Soulseek…"));
    if (!m_slskd.managedRunning())
        m_slskd.setManagedRunning(true);
    else
        m_slskd.recheckStatus();
}

void SpotifyController::startWhenOnline()
{
    if (!m_waitingForSlskd || m_slskd.status() != SlskdController::Online)
        return;
    m_waitingForSlskd = false;
    for (int row = 0; row < m_items.size(); ++row)
        m_downloads->update(row, PlaylistDownloadsModel::Waiting);
    searchAlbums();
    pump();
}

int SpotifyController::activeSearches() const
{
    int count = 0;
    for (int row = 0; row < m_items.size(); ++row) {
        if (m_downloads->at(row).state == PlaylistDownloadsModel::Searching)
            ++count;
    }
    return count;
}

void SpotifyController::pump()
{
    if (!m_running || m_waitingForSlskd)
        return;
    for (int row = 0; row < m_items.size() && activeSearches() < kParallelSearches; ++row) {
        if (m_downloads->at(row).state == PlaylistDownloadsModel::Waiting)
            search(row);
    }
    checkFinished();
}

void SpotifyController::search(int row, int attempt)
{
    Item &item = m_items[row];
    const QStringList texts = TrackPicker::searchTexts(item.track);
    if (attempt == 0) {
        item.candidates.clear();
        item.tried = 0;
        item.deadline = QDateTime::currentMSecsSinceEpoch() + kSearchTimeoutMs * texts.size();
    }
    const QString text = texts.at(attempt);
    m_downloads->update(row, PlaylistDownloadsModel::Searching, text);
    m_slskd.searchFiles(text, [this, row, text, attempt, texts](QList<SlskdSearchFile> files) {
        if (row >= m_items.size() || m_downloads->at(row).state != PlaylistDownloadsModel::Searching
            || m_downloads->at(row).detail != text)
            return; // timed out, stopped or a newer search
        // Nothing at all (a blocked artist name?): the next way of searching.
        if (files.isEmpty() && attempt + 1 < texts.size()) {
            search(row, attempt + 1);
            return;
        }
        Item &item = m_items[row];
        for (const int index : TrackPicker::rank(files, item.track, m_searchFormat))
            item.candidates.append(files.at(index));
        if (item.candidates.isEmpty())
            m_downloads->update(row, PlaylistDownloadsModel::NotFound,
                                files.isEmpty() ? tr("No results") : tr("No result matched this song"));
        else
            queueNext(row);
        pump();
    });
}

void SpotifyController::searchAlbums()
{
    // Rows by album + first artist; albums with enough missing songs get one search.
    QHash<QString, QList<int>> groups;
    QStringList order;
    for (int row = 0; row < m_items.size(); ++row) {
        const Spotify::RemoteTrack &track = m_items.at(row).track;
        if (track.album.isEmpty() || track.artists.isEmpty() || m_downloads->at(row).state != PlaylistDownloadsModel::Waiting)
            continue;
        const QString key = Spotify::normalize(track.artists.first()) + u'\x1f' + Spotify::baseTitle(track.album);
        if (!groups.contains(key))
            order.append(key);
        groups[key].append(row);
    }
    for (const QString &key : std::as_const(order)) {
        const QList<int> rows = groups.value(key);
        if (rows.size() < kAlbumSearchMin)
            continue;
        const Spotify::RemoteTrack &first = m_items.at(rows.first()).track;
        searchAlbum(rows, TrackPicker::albumSearchTexts(first.artists.first(), first.album), 0);
    }
}

void SpotifyController::searchAlbum(const QList<int> &rows, const QStringList &texts, int attempt)
{
    const QString text = tr("Album: %1").arg(texts.at(attempt));
    for (const int row : rows) {
        Item &item = m_items[row];
        item.candidates.clear();
        item.tried = 0;
        item.deadline = QDateTime::currentMSecsSinceEpoch() + kSearchTimeoutMs * texts.size();
        m_downloads->update(row, PlaylistDownloadsModel::Searching, text);
    }
    m_slskd.searchFiles(texts.at(attempt), [this, rows, texts, attempt, text](QList<SlskdSearchFile> files) {
        QList<int> live; // rows still waiting for this search
        for (const int row : rows) {
            if (row < m_items.size() && m_downloads->at(row).state == PlaylistDownloadsModel::Searching
                && m_downloads->at(row).detail == text)
                live.append(row);
        }
        if (live.isEmpty())
            return;
        if (files.isEmpty() && attempt + 1 < texts.size()) {
            searchAlbum(live, texts, attempt + 1);
            return;
        }
        for (const int row : std::as_const(live)) {
            Item &item = m_items[row];
            for (const int index : TrackPicker::rank(files, item.track, m_searchFormat))
                item.candidates.append(files.at(index));
            if (item.candidates.isEmpty())
                m_downloads->update(row, PlaylistDownloadsModel::Waiting); // searched on its own next
            else
                queueNext(row);
        }
        pump();
    });
}

void SpotifyController::queueNext(int row)
{
    Item &item = m_items[row];
    if (item.tried >= item.candidates.size()) {
        m_downloads->update(row, PlaylistDownloadsModel::Failed, tr("Every result failed"));
        checkFinished();
        return;
    }
    const SlskdSearchFile &file = item.candidates.at(item.tried++);
    item.username = file.username;
    item.filename = file.filename;
    item.downloadId.clear();
    item.path.clear();
    const QString shown = file.filename.section(u'\\', -1);
    const QString quality = Slskd::qualityText(file);
    item.deadline = QDateTime::currentMSecsSinceEpoch() + kEnqueueTimeoutMs;
    m_downloads->update(row, PlaylistDownloadsModel::Queued,
                        quality.isEmpty() ? shown : shown + u"  ·  "_s + quality);
    m_slskd.enqueueFile(file);
}

void SpotifyController::onTransfers(const QList<SlskdDownload> &downloads)
{
    if (!m_running)
        return;
    for (int row = 0; row < m_items.size(); ++row) {
        const PlaylistDownloadsModel::State state = m_downloads->at(row).state;
        if (state != PlaylistDownloadsModel::Queued && state != PlaylistDownloadsModel::Downloading)
            continue;
        Item &item = m_items[row];
        for (const SlskdDownload &download : downloads) {
            if (download.username != item.username || download.filename != item.filename)
                continue;
            if (item.downloadId.isEmpty())
                item.deadline = QDateTime::currentMSecsSinceEpoch() + kRemoteQueueTimeoutMs;
            item.downloadId = download.id;
            item.transfer = download;
            const QString name = item.filename.section(u'\\', -1);
            if (download.state.contains(u"Succeeded"_s)) {
                item.deadline = QDateTime::currentMSecsSinceEpoch() + kAddingTimeoutMs;
                m_downloads->update(row, PlaylistDownloadsModel::Adding, tr("Adding to the library…"));
            } else if (download.state.contains(u"Cancelled"_s)) {
                // Cancelled by the user (grim's own cancels move the row on first): stop, no other copy.
                m_downloads->update(row, PlaylistDownloadsModel::Failed, tr("Cancelled"));
                checkFinished();
            } else if (Slskd::isTransferFinished(download.state)) {
                queueNext(row); // errored, rejected or timed out: the next result
            } else if (download.state.contains(u"InProgress"_s) && download.size > 0) {
                item.fraction = double(download.bytesTransferred) / download.size;
                m_downloads->update(row, PlaylistDownloadsModel::Downloading,
                                    u"%1  ·  %2 %"_s.arg(name).arg(download.bytesTransferred * 100 / download.size));
            }
            break;
        }
    }
}

void SpotifyController::onImported(const QString &downloadId, const QString &path)
{
    for (int row = 0; row < m_items.size(); ++row) {
        Item &item = m_items[row];
        if (item.downloadId != downloadId || downloadId.isEmpty())
            continue;
        item.path = path;
        m_paths[item.order] = path;
        m_downloads->update(row, PlaylistDownloadsModel::Done, path.section(u'/', -1));
        emit downloadingChanged(); // downloadedCount
        if (m_running)
            checkFinished();
        else
            rebuildPlaylist(); // finished after Stop: still goes into the playlist
        return;
    }
}

void SpotifyController::onImportFailed(const QString &downloadId, const QString &reason)
{
    for (int row = 0; row < m_items.size(); ++row) {
        if (m_items.at(row).downloadId == downloadId && !downloadId.isEmpty()) {
            m_downloads->update(row, PlaylistDownloadsModel::Failed, reason);
            checkFinished();
            return;
        }
    }
}

void SpotifyController::checkFinished()
{
    if (!m_running)
        return;
    for (int row = 0; row < m_items.size(); ++row) {
        switch (m_downloads->at(row).state) {
        case PlaylistDownloadsModel::Done:
        case PlaylistDownloadsModel::NotFound:
        case PlaylistDownloadsModel::Failed:
            break;
        default:
            return; // still going
        }
    }
    m_running = false;
    m_watchdog->stop();
    rebuildPlaylist();
    emit downloadingChanged();
}

void SpotifyController::retry(int row)
{
    if (row < 0 || row >= m_items.size())
        return;
    const PlaylistDownloadsModel::State state = m_downloads->at(row).state;
    Item &item = m_items[row];
    if (m_youtube) {
        if (state != PlaylistDownloadsModel::NotFound && state != PlaylistDownloadsModel::Failed)
            return;
        if (!m_running) {
            m_running = true;
            emit downloadingChanged();
        }
        m_downloads->update(row, PlaylistDownloadsModel::Waiting);
        m_slskd.downloadYoutube(item.track.uri);
        return;
    }
    if (state == PlaylistDownloadsModel::Done) {
        // The wrong file: drop it from the playlist and fetch the next result.
        m_paths[item.order].clear();
        item.path.clear();
    } else if (state != PlaylistDownloadsModel::NotFound && state != PlaylistDownloadsModel::Failed) {
        return;
    }
    if (!m_running) {
        m_running = true;
        m_watchdog->start();
        emit downloadingChanged();
    }
    if (state == PlaylistDownloadsModel::Done && item.tried >= item.candidates.size()) {
        // A new search would pick the same file again.
        m_downloads->update(row, PlaylistDownloadsModel::Failed, tr("No other result"));
        checkFinished();
        return;
    }
    if (state == PlaylistDownloadsModel::Done)
        queueNext(row);
    else
        m_downloads->update(row, PlaylistDownloadsModel::Waiting); // a fresh search
    if (m_slskd.status() != SlskdController::Online) {
        m_waitingForSlskd = true;
        if (!m_slskd.managedRunning())
            m_slskd.setManagedRunning(true);
        else
            m_slskd.recheckStatus();
        return;
    }
    pump();
}

void SpotifyController::stopDownloads()
{
    if (!m_running)
        return;
    if (m_youtube) {
        m_running = false; // first: the dropped links report back while being cancelled
        m_slskd.cancelYoutube();
        for (int row = 0; row < m_items.size(); ++row) {
            if (m_items.at(row).path.isEmpty())
                m_downloads->update(row, PlaylistDownloadsModel::Failed, tr("Cancelled"));
        }
        rebuildPlaylist();
        emit downloadingChanged();
        return;
    }
    // Cancels slskd transfers too, so nothing keeps downloading (or shows in the title bar).
    for (int row = 0; row < m_items.size(); ++row) {
        const PlaylistDownloadsModel::State state = m_downloads->at(row).state;
        if (state == PlaylistDownloadsModel::Queued || state == PlaylistDownloadsModel::Downloading) {
            if (!m_items.at(row).transfer.id.isEmpty())
                m_slskd.cancelTransfer(m_items.at(row).transfer);
            m_downloads->update(row, PlaylistDownloadsModel::Failed, tr("Cancelled"));
        } else if (state == PlaylistDownloadsModel::Waiting || state == PlaylistDownloadsModel::Searching) {
            m_downloads->update(row, PlaylistDownloadsModel::NotFound, tr("Stopped"));
        }
    }
    m_waitingForSlskd = false;
    m_running = false;
    m_watchdog->stop();
    rebuildPlaylist();
    emit downloadingChanged();
}

void SpotifyController::rebuildPlaylist()
{
    QList<QUrl> urls;
    for (const QString &path : std::as_const(m_paths)) {
        if (!path.isEmpty() && !urls.contains(QUrl::fromLocalFile(path)))
            urls.append(QUrl::fromLocalFile(path));
    }
    if (urls.isEmpty() || m_spotifyId.isEmpty() || !makePlaylist())
        return;
    QSettings settings;
    const QString key = kImportedGroup + m_spotifyId;
    const bool wasCurrent = settings.contains(key) && m_playlists.currentId() == settings.value(key).toLongLong();
    if (settings.contains(key))
        m_playlists.deletePlaylist(settings.value(key).toLongLong());
    const qint64 id = m_playlists.createPlaylist(m_name, urls);
    if (id > 0) {
        settings.setValue(key, id);
        m_lastImport.insert(u"playlistId"_s, id);
        m_lastImport.insert(u"matched"_s, int(urls.size()));
        emit lastImportChanged();
        if (wasCurrent)
            m_playlists.setCurrentId(id);
    }
}
