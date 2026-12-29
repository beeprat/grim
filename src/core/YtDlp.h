#pragma once

#include <QByteArray>
#include <QObject>
#include <QString>

class QNetworkAccessManager;
class QProcess;

// Downloads a YouTube link as an m4a with yt-dlp, for the library. grim. keeps its own yt-dlp (the latest
// release's standalone build, checked against that release's SHA2-256SUMS) in the local data folder, else
// uses one on PATH. yt-dlp needs ffmpeg (AudioConverter::ffmpegPath) to extract the audio.
// One download at a time; Windows and Linux x64 only (no QProcess on iOS, no build for Android).
class YtDlp : public QObject
{
    Q_OBJECT

public:
    explicit YtDlp(QObject *parent = nullptr);

    // youtube.com/watch?v=, youtu.be/, music.youtube.com, /shorts/ and /playlist?list= links.
    static bool isYoutubeUrl(const QString &text);
    // A /playlist?list= link (a watch link inside a playlist is one video).
    static bool isPlaylistUrl(const QString &text);
    // One line of listPlaylist's output, "<playlist title>\t<video id>": the title and the video's link.
    static bool parsePlaylistLine(const QByteArray &line, QString *title, QString *videoUrl);
    // grim.'s own copy, else yt-dlp on PATH; empty if neither.
    static QString path();
    // A standalone yt-dlp build exists for this system.
    static bool canInstall();
    // The hash for `assetName` in a release's SHA2-256SUMS text ("<hex>  <name>" lines); empty if absent.
    static QByteArray sha256For(const QByteArray &sums, const QString &assetName);
    // The download percentage (0..1) in one of yt-dlp's progress lines, or -1.
    static double progressOf(const QByteArray &line);

    bool busy() const { return m_busy; }

    void install(); // installed(error)
    // YouTube hides its links behind JavaScript, which yt-dlp runs with deno: grim.'s own, else on PATH.
    static QString denoPath();
    void installDeno(); // the latest release, checked against its .sha256sum; denoInstalled(error)
    // Downloads `url` into `directory` (created if needed) as <video id>.m4a.
    // A 403 updates yt-dlp, clears its cache and tries once more.
    void download(const QString &url, const QString &directory);
    // The videos of a playlist link, in order (playlistListed). Runs apart from download().
    void listPlaylist(const QString &url);
    // Ends the running download; downloaded() follows with an error.
    void stop();

signals:
    void progressChanged(double fraction); // install or download, 0..1
    void installed(const QString &error);  // empty = ready
    void denoInstalled(const QString &error);
    void downloaded(const QString &path, const QString &error);
    // `details`, per video: title, channel, length in seconds.
    void playlistListed(const QString &title, const QStringList &videoUrls, const QString &error,
                        const QList<QStringList> &details = {});

private:
    void fetchBinary(const QByteArray &sha256);
    void run(const QString &url, const QString &directory, bool retried);
    void updateThenRetry(const QString &url, const QString &directory, const QString &error);

    QNetworkAccessManager *m_network;
    QProcess *m_process = nullptr;
    bool m_busy = false;
    bool m_stopped = false;
};
