#pragma once

#include "core/SlskdClient.h"
#include "core/SpotifyMatch.h"
#include "providers/PlaylistDownloadsModel.h"

#include <QList>
#include <QHash>
#include <QObject>
#include <QSettings>
#include <QString>
#include <QVariantMap>
#include <QtQml/qqmlregistration.h>

class LibraryController;
class PlaylistController;
class QJSEngine;
class QNetworkAccessManager;
class QQmlEngine;
class QTimer;
class SlskdController;
class YtDlp;

// Spotify playlist import for the Playlists page: the user pastes a playlist or album link, the
// public embed page gives its name and songs (up to 100; no account or API key needed), each song
// is matched to a library file (Spotify::Matcher) and the matches become a grim playlist.
// Importing the same link again replaces that playlist (spotify/imported/<id> = grim playlist id).
//
// downloadMissing() then fetches the songs not in the library from Soulseek: it starts grim.'s slskd
// if needed, searches kParallelSearches songs at a time, queues the best result (TrackPicker), tries
// the next result when a transfer fails, and once nothing is left running rebuilds the playlist in
// Spotify's order with the new files. One instance, created in main.cpp before the QML engine.
class SpotifyController : public QObject
{
    Q_OBJECT
    QML_ELEMENT
    QML_SINGLETON
    Q_PROPERTY(bool busy READ busy NOTIFY busyChanged FINAL)
    Q_PROPERTY(QString errorText READ errorText NOTIFY errorTextChanged FINAL)
    // After an import: {name, playlistId, matched, total, missing: [{title, artist}]}.
    Q_PROPERTY(QVariantMap lastImport READ lastImport NOTIFY lastImportChanged FINAL)
    Q_PROPERTY(PlaylistDownloadsModel *downloads READ downloads CONSTANT FINAL)
    // downloadMissing() is running (something not finished yet).
    Q_PROPERTY(bool downloading READ downloading NOTIFY downloadingChanged FINAL)
    // Songs downloaded and added so far, of the missing ones.
    Q_PROPERTY(int downloadedCount READ downloadedCount NOTIFY downloadingChanged FINAL)
    // 0..1 over all songs to fetch: finished ones (added, not found, failed) count whole, a download in
    // progress by its share of bytes.
    Q_PROPERTY(double progress READ progress NOTIFY progressChanged FINAL)
    // Imports (Spotify and YouTube playlists) make a grim. playlist; off = the songs only go into the library.
    Q_PROPERTY(bool makePlaylist READ makePlaylist WRITE setMakePlaylist NOTIFY makePlaylistChanged FINAL)

public:
    static constexpr int kParallelSearches = 3;
    static constexpr int kAlbumSearchMin = 3;

    SpotifyController(LibraryController &library, PlaylistController &playlists, SlskdController &slskd,
                      QObject *parent = nullptr);
    ~SpotifyController() override;

    static SpotifyController *create(QQmlEngine *qmlEngine, QJSEngine *jsEngine);

    bool busy() const;
    QString errorText() const;
    QVariantMap lastImport() const;
    PlaylistDownloadsModel *downloads() const;
    bool downloading() const;
    int downloadedCount() const;
    double progress() const;

    Q_INVOKABLE void importLink(const QString &link);
    // The song's cover URL if already known; else empty, and trackCoverFetched follows.
    Q_INVOKABLE QString trackCover(const QString &uri);
    // A YouTube playlist link that importLink() can list (yt-dlp is there).
    Q_INVOKABLE static bool listsYoutube(const QString &link);
    // Opens the Playlists page's import popup on a link pasted elsewhere.
    Q_INVOKABLE void openPicker(const QString &link) { emit pickerRequested(link); }
    Q_INVOKABLE void clearResult();
    // Fetches the last import's missing songs. `searchFormat`: file type to prefer ("flac", "mp3",
    // "" = any); `saveFormat`: what they become ("original" or an AudioConverter format).
    // `wanted`: the songs to fetch, by their place in the link (`order`), owned ones included; empty fetches all
    // the missing ones.
    Q_INVOKABLE void downloadMissing(const QString &searchFormat, const QString &saveFormat,
                                     const QList<int> &wanted = {});
    // One song again: a fresh search (not found / failed) or the next search result (done, but the
    // wrong file).
    Q_INVOKABLE void retry(int row);
    Q_INVOKABLE void stopDownloads();

    bool makePlaylist() const { return QSettings().value(QStringLiteral("import/makePlaylist"), true).toBool(); }
    void setMakePlaylist(bool make)
    {
        if (make == makePlaylist())
            return;
        QSettings().setValue(QStringLiteral("import/makePlaylist"), make);
        emit makePlaylistChanged();
    }

signals:
    void makePlaylistChanged();
    void pickerRequested(const QString &link);
    void trackCoverFetched(const QString &uri, const QString &url);
    void busyChanged();
    void errorTextChanged();
    void lastImportChanged();
    void downloadingChanged();
    void progressChanged();

private:
    // GETs the embed page for `parsed`; one retry on a network error (the first request often fails).
    void fetchEmbed(const Spotify::Link &parsed, bool retried);
    void listYoutube(const QString &url);
    // Matches the tracks against the library and publishes lastImport (and the playlist).
    void showTracks(const QString &id, const QString &name, const QString &cover,
                    const QList<Spotify::RemoteTrack> &tracks, const QStringList &covers = {});
    int youtubeRow(const QString &url) const;
    struct Item
    {
        int order = -1; // position in the Spotify list
        Spotify::RemoteTrack track;
        QList<SlskdSearchFile> candidates; // best first
        int tried = 0;                     // candidates queued so far
        QString username;                  // the queued file
        QString filename;
        QString downloadId;
        SlskdDownload transfer; // as last listed, to cancel it
        QString path; // in the library, once done
        qint64 deadline = 0; // search timeout (ms since epoch)
        double fraction = 0; // bytes received / file size while downloading
    };

    void startWhenOnline();
    void pump();
    // Song by song: the TrackPicker::searchTexts() in turn until one finds results.
    void search(int row, int attempt = 0);
    // One search per album with kAlbumSearchMin+ missing songs; songs it does not find are then
    // searched one by one.
    void searchAlbums();
    void searchAlbum(const QList<int> &rows, const QStringList &texts, int attempt);
    void queueNext(int row);
    void onTransfers(const QList<SlskdDownload> &downloads);
    void onImported(const QString &downloadId, const QString &path);
    void onImportFailed(const QString &downloadId, const QString &reason);
    void checkFinished();
    // The import's playlist, in Spotify's order, with every file found or downloaded so far.
    void rebuildPlaylist();
    int activeSearches() const;

    void setBusy(bool busy);
    void setErrorText(const QString &text);

    static inline SpotifyController *s_instance = nullptr;
    LibraryController &m_library;
    PlaylistController &m_playlists;
    SlskdController &m_slskd;
    QNetworkAccessManager *m_network;
    bool m_busy = false;
    bool m_youtube = false; // the import is a YouTube playlist: track uri = video link
    YtDlp *m_ytDlp;
    QString m_errorText;
    QVariantMap m_lastImport;
    QHash<QString, QString> m_covers; // track uri → cover URL, empty while asked

    // The last import, for downloadMissing().
    QString m_spotifyId;
    QString m_name;
    QList<Spotify::RemoteTrack> m_tracks;
    QStringList m_paths; // per Spotify track: library file, empty if missing

    PlaylistDownloadsModel *m_downloads;
    QList<Item> m_items; // rows of m_downloads
    QString m_searchFormat;
    bool m_running = false;
    bool m_waitingForSlskd = false;
    QTimer *m_watchdog; // search timeouts
};
