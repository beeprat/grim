#pragma once

#include "core/DownloadConverter.h"
#include "core/CoverFetcher.h"
#include "core/SlskdClient.h"
#include "core/SlskdRunner.h"
#include "core/YtDlp.h"
#include "models/Track.h"
#include "providers/DownloadsModel.h"
#include "providers/SearchGroupsModel.h"
#include "providers/SearchResultsModel.h"

#include <QHash>
#include <QList>
#include <QMap>
#include <QUrl>
#include <QObject>
#include <QSet>
#include <QtQml/qqmlregistration.h>

#include <functional>

class QJSEngine;
class QQmlEngine;
class QTimer;
class SettingsController;

// Soulseek page backend: slskd connection settings, status, search, downloads,
// and the download pipeline: finished downloads are converted to AAC 320 kbps
// .m4a, the original goes to the Recycle Bin, and the result moves into the
// library folder. One instance, created in main.cpp before the QML engine.
class SlskdController : public QObject
{
    Q_OBJECT
    QML_ELEMENT
    QML_SINGLETON
    // grim. downloads and runs its own slskd (SlskdRunner), logged in as `username`; `managed` once a login is set.
    Q_PROPERTY(bool managed READ managed NOTIFY settingsChanged FINAL)
    Q_PROPERTY(QString username READ username NOTIFY settingsChanged FINAL)
    Q_PROPERTY(QString managedStatus READ managedStatus NOTIFY managedStatusChanged FINAL)
    // slskd's own web page (Settings → Soulseek), at webUrl, behind its own login (webUsername).
    Q_PROPERTY(bool webUi READ webUi NOTIFY settingsChanged FINAL)
    Q_PROPERTY(QString webUsername READ webUsername NOTIFY settingsChanged FINAL)
    Q_PROPERTY(QString webUrl READ webUrl CONSTANT FINAL)
    Q_PROPERTY(bool managedBusy READ managedBusy NOTIFY managedStatusChanged FINAL) // downloading slskd
    Q_PROPERTY(bool managedFailed READ managedFailed NOTIFY managedStatusChanged FINAL)
    // The title bar's start/stop button. Stopping is remembered across restarts (it saves CPU, memory and
    // network while Soulseek isn't needed).
    Q_PROPERTY(bool managedRunning READ managedRunning WRITE setManagedRunning NOTIFY managedStatusChanged FINAL)
    // What finished downloads become: "original" (moved as downloaded, no ffmpeg needed) or an
    // AudioConverter format ("m4a", "mp3", "flac"). Default "m4a".
    Q_PROPERTY(QString downloadFormat READ downloadFormat WRITE setDownloadFormat NOTIFY downloadFormatChanged FINAL)
    Q_PROPERTY(Status status READ status NOTIFY statusChanged FINAL)
    Q_PROPERTY(bool searching READ searching NOTIFY searchingChanged FINAL)
    Q_PROPERTY(int responseCount READ responseCount NOTIFY searchingChanged FINAL)
    Q_PROPERTY(QString errorText READ errorText NOTIFY errorTextChanged FINAL)
    // The file downloading now, "name  ·  42 %" (plus "+N" for others going); empty while none.
    Q_PROPERTY(QString currentDownload READ currentDownload NOTIFY currentDownloadChanged FINAL)
    Q_PROPERTY(SearchResultsModel *results READ results CONSTANT FINAL)
    Q_PROPERTY(SearchGroupsModel *groups READ groups CONSTANT FINAL)
    Q_PROPERTY(DownloadsModel *downloads READ downloads CONSTANT FINAL)
    // grim. can download ffmpeg itself (Windows); elsewhere the user installs it from the system's packages.
    Q_PROPERTY(bool canDownloadFfmpeg READ canDownloadFfmpeg CONSTANT FINAL)
    // YouTube links (yt-dlp): what the current one is doing, empty when idle; links still waiting.
    Q_PROPERTY(QString youtubeStatus READ youtubeStatus NOTIFY youtubeChanged FINAL)
    Q_PROPERTY(bool youtubeBusy READ youtubeBusy NOTIFY youtubeChanged FINAL)
    // grim. can download yt-dlp itself (Windows, Linux x64).
    Q_PROPERTY(bool canDownloadYtDlp READ canDownloadYtDlp CONSTANT FINAL)

public:
    enum Status {
        Checking, // no answer yet since start or a settings change
        Offline,
        AuthRequired,
        NotLoggedIn,
        Online,
    };
    Q_ENUM(Status)

    explicit SlskdController(SettingsController &settings, QObject *parent = nullptr);
    ~SlskdController() override;

    static SlskdController *create(QQmlEngine *qmlEngine, QJSEngine *jsEngine);

    // The library's tracks, so a download joins the album it belongs to (DownloadTagger).
    void setLibraryTracks(std::function<QList<Track>()> tracks);

    bool managed() const;
    bool webUi() const;
    QString webUsername() const;
    QString webUrl() const;
    // Turns the web page on with this login (an empty password keeps the stored one) or off; restarts slskd.
    Q_INVOKABLE void setWebUi(bool enabled, const QString &username = {}, const QString &password = {});
    QString username() const;
    QString managedStatus() const;
    bool managedBusy() const;
    bool managedFailed() const;
    bool managedRunning() const;
    void setManagedRunning(bool running);
    QString downloadFormat() const;
    void setDownloadFormat(const QString &format);
    Status status() const;
    bool searching() const;
    int responseCount() const;
    QString errorText() const;
    QString currentDownload() const { return m_currentDownload; }
    SearchResultsModel *results() const;
    SearchGroupsModel *groups() const;
    DownloadsModel *downloads() const;
    bool canDownloadFfmpeg() const;

    // Stores the Soulseek login (the password in the system's credential store), downloads slskd if needed
    // and (re)starts it. An empty password keeps the stored one.
    Q_INVOKABLE void useManaged(const QString &username, const QString &password);
    // Starts grim.'s slskd again after it failed (or retries the download).
    Q_INVOKABLE void restartManaged();
    Q_INVOKABLE void checkStatus();
    // Shows "Checking" and asks slskd again (the title bar status was clicked, settings changed).
    Q_INVOKABLE void recheckStatus();
    Q_INVOKABLE void search(const QString &text);
    Q_INVOKABLE void download(int resultRow);
    // Every file of an album from groups(), in one request.
    Q_INVOKABLE void downloadAlbum(int albumIndex);
    Q_INVOKABLE void downloadAlbumFile(int albumIndex, int fileIndex);
    Q_INVOKABLE void refreshDownloads();
    // Removes finished transfers from the Downloads list (in slskd too); active ones stay.
    Q_INVOKABLE void clearFinishedDownloads();
    // Stops one running download; it stays listed as cancelled until cleared.
    Q_INVOKABLE void cancelDownload(int row);
    void cancelTransfer(const SlskdDownload &download);
    // Answers to ffmpegNeeded: convert the waiting downloads (downloading ffmpeg first where supported), or
    // add them to the library as downloaded, as later ones this session.
    Q_INVOKABLE void installFfmpeg();
    Q_INVOKABLE void keepOriginals();

    // A YouTube link to download as m4a into the library (yt-dlp). Without yt-dlp or ffmpeg it waits and
    // ytDlpNeeded asks once; installYtDlp() fetches what is missing, cancelYoutube() drops the waiting links.
    Q_INVOKABLE static bool isYoutubeUrl(const QString &text) { return YtDlp::isYoutubeUrl(text); }
    Q_INVOKABLE void downloadYoutube(const QString &url);
    Q_INVOKABLE void installYtDlp();
    Q_INVOKABLE void cancelYoutube();
    QString youtubeStatus() const { return m_youtubeStatus; }
    bool youtubeBusy() const { return m_youtubeRunning || !m_youtubeQueue.isEmpty(); }
    static bool canDownloadYtDlp() { return YtDlp::canInstall(); }

    // For batch downloads (SpotifyController), apart from the Soulseek page's search: one search,
    // its results once it is complete (or after kBatchSearchMs). Empty list on failure.
    void searchFiles(const QString &text, std::function<void(QList<SlskdSearchFile>)> onFiles);
    // Queues one file; transfersUpdated and downloadImported follow it.
    void enqueueFile(const SlskdSearchFile &file);

signals:
    void settingsChanged();
    void managedStatusChanged();
    void statusChanged();
    void downloadFormatChanged();
    void searchingChanged();
    void errorTextChanged();
    void currentDownloadChanged();
    // A converted download now sits in the library folder at `path`.
    void trackImported(const QString &path);
    // The same, with the slskd download it came from; or why it did not get there.
    void downloadImported(const QString &downloadId, const QString &path);
    void downloadImportFailed(const QString &downloadId, const QString &reason);
    // The same, for the "song added" notification at the top of the window.
    void songAdded(const QString &artist, const QString &title);
    // Every refresh of slskd's transfer list.
    void transfersUpdated(const QList<SlskdDownload> &downloads);
    // A download should be converted but ffmpeg is missing; it waits for installFfmpeg() or keepOriginals().
    void ffmpegNeeded();
    void ytDlpNeeded();
    // A YouTube playlist link finished: its songs that reached the library, in order (main.cpp makes a playlist).
    void youtubePlaylistDone(const QString &name, const QList<QUrl> &fileUrls);
    void youtubeChanged();
    void youtubeItemStarted(const QString &url);
    void youtubeItemProgress(const QString &url, double fraction);
    void youtubeItemFinished(const QString &url, const QString &path); // empty path = not added

private:
    void pollSearch();
    void finishSearch();
    void setErrorText(const QString &text);
    void setYoutubeStatus(const QString &text);
    void startNextYoutube();
    void youtubeDownloaded(const QString &path, const QString &error);
    void setStatus(Status status);
    // Starts grim.'s slskd (downloading it first if needed) once a login is set.
    void applyServer();
    // Polls the status every kStatusPollMs up to `checks` times (slskd may still be starting).
    void pollStatus(int checks);
    // Queues every newly succeeded, not-yet-handled download for conversion.
    void convertFinished(const QList<SlskdDownload> &downloads);
    void importToLibrary(const QString &path, const QString &downloadId, const QString &doneNote);
    // searchFiles(): starts the queued searches one at a time (slskd answers 429 to overlapping starts).
    void startNextBatchSearch();
    void collectBatchSearch(const QString &searchId, std::function<void(QList<SlskdSearchFile>)> onFiles);

    static inline SlskdController *s_instance = nullptr;
    SettingsController &m_settings;

    SlskdClient *m_client;
    SearchResultsModel *m_results;
    SearchGroupsModel *m_groups;
    DownloadsModel *m_downloads;
    QTimer *m_searchTimer;
    QTimer *m_downloadsTimer;
    QTimer *m_statusTimer;
    int m_statusChecksLeft = 0;
    SlskdRunner *m_runner;
    QString m_webUsername; // empty: web page off
    QString m_username;
    QString m_managedApiKey; // random, accepted only from 127.0.0.1
    std::function<QList<Track>()> m_libraryTracks;
    bool m_stopped = false;   // stopped from the title bar
    DownloadConverter *m_converter; // format conversion and ffmpeg, before importToLibrary
    CoverFetcher *m_covers;
    YtDlp *m_ytDlp;
    struct YoutubeItem
    {
        QString url;
        int batch = -1;    // the playlist it came from (m_youtubeBatches), -1 = a single link
        int position = 0;  // its place in that playlist
    };
    struct YoutubeBatch
    {
        QString name;
        int pending = 0;          // songs not yet imported or failed
        QMap<int, QUrl> imported; // by position, so the playlist keeps YouTube's order
    };
    void finishYoutubeItem(const QString &downloadId, const QString &path);
    QList<YoutubeItem> m_youtubeQueue;
    QHash<int, YoutubeBatch> m_youtubeBatches;
    QHash<QString, YoutubeItem> m_youtubeImports; // download id -> item, while importToLibrary runs
    int m_nextBatch = 0;
    bool m_youtubeRunning = false;
    bool m_youtubeInstalling = false;
    bool m_youtubeCancelled = false; // the running download was stopped on purpose
    int m_youtubeCount = 0; // makes each one's download id
    QString m_youtubeStatus;
    Status m_status = Checking;

    QString m_downloadsDirectory;           // local folder slskd moves finished files to
    QSet<QString> m_handledDownloads;       // download ids already sent to (or skipped by) conversion

    // Downloads started from the Soulseek page: one still queued at its uploader after
    // kRemoteQueueSwitchMs moves to another user with a free slot (switchSource()).
    struct Watched
    {
        SlskdSearchFile file;
        qint64 queuedSince = 0; // 0 = not seen waiting yet
        int switches = 0;
        bool searching = false;
    };
    QHash<QString, Watched> m_watched; // by watchKey(username, filename)
    void watch(const QList<SlskdSearchFile> &files, int switches = 0);
    void checkWatched(const QList<SlskdDownload> &downloads);
    void switchSource(const SlskdDownload &download);
    // Same song and format from another user with a free slot (shortest queue, then fastest);
    // nullopt if none.
    void findReplacement(const SlskdSearchFile &original, std::function<void(std::optional<SlskdSearchFile>)> onDone);
    // A finished FLAC: ffmpeg compares the 16.5-19 kHz band with 13-15.5 kHz. MP3s at 192 kbps or less
    // cut off around 16 kHz, so a much quieter top band means an MP3 turned into FLAC: the file goes
    // to the Recycle Bin and the song downloaded from someone else. Otherwise it goes on to conversion.
    void checkFlac(const QString &path, const QString &downloadId, std::optional<Watched> watched);

    struct BatchSearch
    {
        QString text;
        std::function<void(QList<SlskdSearchFile>)> onFiles;
        int attempts = 0;
    };
    QList<BatchSearch> m_batchSearches; // waiting to start
    bool m_batchStarting = false;

    QString m_downloadFormat;
    QString m_searchId; // current search; replies for older searches are dropped
    bool m_searching = false;
    int m_responseCount = 0;
    QString m_errorText;
    QString m_currentDownload;
};
