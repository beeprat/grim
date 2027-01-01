#include "core/YtDlp.h"

#include "core/AudioConverter.h"

#include <QBuffer>
#include <QCryptographicHash>
#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QNetworkAccessManager>
#include <QNetworkReply>
#if QT_CONFIG(process)
#include <QProcess>
#endif
#include <QRegularExpression>
#include <QSaveFile>
#include <QStandardPaths>
#include <QUrl>
#include <QUrlQuery>
#include <private/qzipreader_p.h>

#include <memory>

using namespace Qt::StringLiterals;

namespace {

#if defined(Q_OS_WIN) && defined(Q_PROCESSOR_X86_64)
const auto kAsset = "yt-dlp.exe"_L1;
#elif defined(Q_OS_LINUX) && !defined(Q_OS_ANDROID) && defined(Q_PROCESSOR_X86_64)
const auto kAsset = "yt-dlp_linux"_L1;
#else
const auto kAsset = ""_L1;
#endif

#ifdef Q_OS_WIN
const auto kExecutable = "yt-dlp.exe"_L1;
#else
const auto kExecutable = "yt-dlp"_L1;
#endif

const auto kReleases = "https://github.com/yt-dlp/yt-dlp/releases/latest/download/"_L1;

const auto kDenoReleases = "https://github.com/denoland/deno/releases/latest/download/"_L1;
#ifdef Q_OS_WIN
const auto kDenoArchive = "deno-x86_64-pc-windows-msvc.zip"_L1;
const auto kDeno = "deno.exe"_L1;
#else
const auto kDenoArchive = "deno-x86_64-unknown-linux-gnu.zip"_L1;
const auto kDeno = "deno"_L1;
#endif

QString denoDirectory()
{
    return QStandardPaths::writableLocation(QStandardPaths::AppLocalDataLocation) + u"/deno"_s;
}

QString installDirectory()
{
    return QStandardPaths::writableLocation(QStandardPaths::AppLocalDataLocation) + u"/yt-dlp"_s;
}

} // namespace

YtDlp::YtDlp(QObject *parent)
    : QObject(parent)
    , m_network(new QNetworkAccessManager(this))
{
}

bool YtDlp::isYoutubeUrl(const QString &text)
{
    const QUrl url(text.trimmed());
    if (!url.isValid() || (url.scheme() != "https"_L1 && url.scheme() != "http"_L1))
        return false;
    const QString host = url.host().toLower();
    if (host == "youtu.be"_L1)
        return url.path().size() > 1;
    if (host != "youtube.com"_L1 && !host.endsWith(".youtube.com"_L1))
        return false;
    return url.path() == "/watch"_L1 || url.path().startsWith("/shorts/"_L1) || isPlaylistUrl(text);
}

bool YtDlp::isPlaylistUrl(const QString &text)
{
    const QUrl url(text.trimmed());
    const QString host = url.host().toLower();
    return (host == "youtube.com"_L1 || host.endsWith(".youtube.com"_L1)) && url.path() == "/playlist"_L1
           && !QUrlQuery(url).queryItemValue(u"list"_s).isEmpty();
}

bool YtDlp::parsePlaylistLine(const QByteArray &line, QString *title, QString *videoUrl)
{
    QString text = QString::fromUtf8(line);
    while (text.endsWith(u'\n') || text.endsWith(u'\r')) // not trimmed(): an empty title leaves a leading tab
        text.chop(1);
    const qsizetype tab = text.lastIndexOf(QChar(u'\t'));
    const QString id = text.mid(tab + 1);
    static const QRegularExpression videoId(u"^[A-Za-z0-9_-]{6,20}$"_s);
    if (tab < 0 || !videoId.match(id).hasMatch())
        return false;
    *title = text.left(tab) == "NA"_L1 ? QString() : text.left(tab);
    *videoUrl = u"https://www.youtube.com/watch?v="_s + id;
    return true;
}

QString YtDlp::path()
{
    const QString own = installDirectory() + u'/' + kExecutable;
    if (QFile::exists(own))
        return own;
    return QStandardPaths::findExecutable(u"yt-dlp"_s);
}

QString YtDlp::denoPath()
{
    const QString own = denoDirectory() + u'/' + kDeno;
    if (QFile::exists(own))
        return own;
    return QStandardPaths::findExecutable(u"deno"_s);
}

void YtDlp::installDeno()
{
    if (m_busy)
        return;
    m_busy = true;
    const auto finish = [this](const QString &error) {
        m_busy = false;
        emit denoInstalled(error);
    };
    QNetworkRequest sums(QUrl(kDenoReleases + kDenoArchive + u".sha256sum"_s));
    sums.setTransferTimeout(30000);
    QNetworkReply *list = m_network->get(sums);
    connect(list, &QNetworkReply::finished, this, [this, list, finish] {
        list->deleteLater();
        // Windows' file is PowerShell's Get-FileHash table, Linux's "<hex>  <name>": take the hash in either.
        static const QRegularExpression hex(u"\\b[0-9A-Fa-f]{64}\\b"_s);
        const QByteArray sha256 = hex.match(QString::fromUtf8(list->readAll())).captured().toLatin1().toLower();
        if (list->error() != QNetworkReply::NoError || sha256.isEmpty())
            return finish(tr("Download failed: %1").arg(list->errorString()));
        QNetworkRequest request(QUrl(kDenoReleases + kDenoArchive));
        request.setTransferTimeout(60000);
        QNetworkReply *reply = m_network->get(request); // about 45 MB, held in memory until checked
        connect(reply, &QNetworkReply::downloadProgress, this, [this](qint64 received, qint64 total) {
            if (total > 0)
                emit progressChanged(double(received) / double(total));
        });
        connect(reply, &QNetworkReply::finished, this, [reply, sha256, finish] {
            reply->deleteLater();
            if (reply->error() != QNetworkReply::NoError)
                return finish(tr("Download failed: %1").arg(reply->errorString()));
            QByteArray zip = reply->readAll();
            if (QCryptographicHash::hash(zip, QCryptographicHash::Sha256).toHex() != sha256)
                return finish(tr("The deno download is damaged or not the expected file."));
            QBuffer buffer(&zip);
            buffer.open(QIODevice::ReadOnly);
            const QByteArray program = QZipReader(&buffer).fileData(kDeno);
            QDir().mkpath(denoDirectory());
            QSaveFile out(denoDirectory() + u'/' + kDeno);
            if (program.isEmpty() || !out.open(QIODevice::WriteOnly) || out.write(program) != program.size()
                || !out.commit())
                return finish(tr("Could not install deno to %1").arg(QDir::toNativeSeparators(denoDirectory())));
#ifndef Q_OS_WIN
            QFile::setPermissions(out.fileName(), QFile::permissions(out.fileName()) | QFile::ExeOwner);
#endif
            finish({});
        });
    });
}

bool YtDlp::canInstall()
{
    return !kAsset.isEmpty();
}

QByteArray YtDlp::sha256For(const QByteArray &sums, const QString &assetName)
{
    for (const QByteArray &line : sums.split('\n')) {
        const QList<QByteArray> parts = line.simplified().split(' ');
        if (parts.size() == 2 && QString::fromUtf8(parts.at(1)).remove(u'*') == assetName && parts.at(0).size() == 64)
            return parts.at(0).toLower();
    }
    return {};
}

double YtDlp::progressOf(const QByteArray &line)
{
    static const QRegularExpression percent(u"(\\d{1,3}(?:\\.\\d+)?)%"_s);
    const QRegularExpressionMatch match = percent.match(QString::fromUtf8(line));
    return match.hasMatch() ? qBound(0.0, match.captured(1).toDouble() / 100.0, 1.0) : -1;
}

void YtDlp::install()
{
    if (m_busy)
        return;
    if (!canInstall()) {
        emit installed(tr("yt-dlp can't be downloaded automatically on this system."));
        return;
    }
    m_busy = true;
    // The checksums first: the binary is only kept if it matches the release's own list.
    QNetworkRequest request(QUrl(kReleases + u"SHA2-256SUMS"_s));
    request.setTransferTimeout(30000);
    QNetworkReply *reply = m_network->get(request);
    connect(reply, &QNetworkReply::finished, this, [this, reply] {
        reply->deleteLater();
        const QByteArray sha256 = sha256For(reply->readAll(), kAsset);
        if (reply->error() != QNetworkReply::NoError || sha256.isEmpty()) {
            m_busy = false;
            emit installed(reply->error() != QNetworkReply::NoError
                               ? tr("Download failed: %1").arg(reply->errorString())
                               : tr("The yt-dlp release has no checksum for this system."));
            return;
        }
        fetchBinary(sha256);
    });
}

void YtDlp::fetchBinary(const QByteArray &sha256)
{
    QNetworkRequest request(QUrl(kReleases + kAsset));
    request.setTransferTimeout(60000);
    QNetworkReply *reply = m_network->get(request); // about 20 MB, held in memory until checked
    connect(reply, &QNetworkReply::downloadProgress, this, [this](qint64 received, qint64 total) {
        if (total > 0)
            emit progressChanged(double(received) / double(total));
    });
    connect(reply, &QNetworkReply::finished, this, [this, reply, sha256] {
        reply->deleteLater();
        m_busy = false;
        if (reply->error() != QNetworkReply::NoError) {
            emit installed(tr("Download failed: %1").arg(reply->errorString()));
            return;
        }
        const QByteArray data = reply->readAll();
        if (QCryptographicHash::hash(data, QCryptographicHash::Sha256).toHex() != sha256) {
            emit installed(tr("The yt-dlp download is damaged or not the expected file."));
            return;
        }
        QDir().mkpath(installDirectory());
        QSaveFile out(installDirectory() + u'/' + kExecutable);
        if (!out.open(QIODevice::WriteOnly) || out.write(data) != data.size() || !out.commit()) {
            emit installed(tr("Could not install yt-dlp to %1").arg(QDir::toNativeSeparators(installDirectory())));
            return;
        }
#ifndef Q_OS_WIN
        QFile::setPermissions(out.fileName(), QFile::permissions(out.fileName()) | QFile::ExeOwner);
#endif
        emit installed({});
    });
}

void YtDlp::download(const QString &url, const QString &directory)
{
    m_stopped = false;
    run(url, directory, false);
}

// YouTube changes break an old yt-dlp (or its cached player data) with "403 Forbidden".
void YtDlp::updateThenRetry(const QString &url, const QString &directory, const QString &error)
{
#if QT_CONFIG(process)
    m_busy = true;
    m_process = new QProcess(this);
    connect(m_process, &QProcess::finished, this, [this, url, directory, error] {
        m_process->deleteLater();
        m_process = nullptr;
        m_busy = false;
        if (m_stopped)
            emit downloaded({}, error);
        else
            run(url, directory, true); // even if the update failed: the cache is cleared
    });
    connect(m_process, &QProcess::errorOccurred, this, [this, error](QProcess::ProcessError failure) {
        if (failure != QProcess::FailedToStart)
            return;
        m_process->deleteLater();
        m_process = nullptr;
        m_busy = false;
        emit downloaded({}, error);
    });
    m_process->start(path(), {u"--rm-cache-dir"_s, u"-U"_s});
#else
    Q_UNUSED(url)
    Q_UNUSED(directory)
    Q_UNUSED(error)
#endif
}

void YtDlp::run(const QString &url, const QString &directory, bool retried)
{
    if (m_busy)
        return;
#if !QT_CONFIG(process)
    Q_UNUSED(url)
    Q_UNUSED(directory)
    Q_UNUSED(retried)
    emit downloaded({}, tr("yt-dlp can't run on this system"));
#else
    const QString program = path();
    const QString ffmpeg = AudioConverter::ffmpegPath();
    if (program.isEmpty() || ffmpeg.isEmpty()) {
        emit downloaded({}, program.isEmpty() ? tr("yt-dlp not found") : tr("ffmpeg not found"));
        return;
    }
    QDir().mkpath(directory);
    m_busy = true;
    m_process = new QProcess(this);
    m_process->setProcessChannelMode(QProcess::SeparateChannels);
    QProcessEnvironment environment = QProcessEnvironment::systemEnvironment();
    environment.insert(u"PYTHONIOENCODING"_s, u"utf-8"_s);
    m_process->setProcessEnvironment(environment);

    QStringList args{
        u"--no-playlist"_s, u"--newline"_s, u"--no-colors"_s, u"--no-mtime"_s,
        u"--ffmpeg-location"_s, QDir::toNativeSeparators(ffmpeg),
        // AAC as YouTube serves it when there is one (no re-encode), else the best audio converted to m4a.
        u"-f"_s, u"bestaudio[ext=m4a]/bestaudio"_s, u"-x"_s, u"--audio-format"_s, u"m4a"_s,
        // "Artist - Topic" channels carry artist/album; otherwise the uploader is the artist and a
        // "Artist - Song" title is split. Video notes leave the title.
        u"--parse-metadata"_s, u"%(artist,creator,uploader)s:%(artist)s"_s,
        u"--parse-metadata"_s, u"title:(?P<artist>.+?) - (?P<title>.+)"_s,
        u"--replace-in-metadata"_s, u"artist"_s, u" - Topic$"_s, QString(),
        u"--replace-in-metadata"_s, u"title"_s,
        u"(?i)\\s*[\\(\\[](official|lyrics?|audio|music|hd|hq|visuali[sz]er)[^\\)\\]]*[\\)\\]]"_s, QString(),
        u"--embed-metadata"_s,
        u"--progress-template"_s, u"download:%(progress._percent_str)s"_s,
        u"--print"_s, u"after_move:filepath"_s,
        u"-o"_s, QDir::toNativeSeparators(directory + u"/%(id)s.%(ext)s"_s),
        url.trimmed(),
    };
    if (const QString deno = denoPath(); !deno.isEmpty())
        args = QStringList{u"--js-runtimes"_s, u"deno:"_s + deno} + args;

    auto lastPath = std::make_shared<QString>();
    auto lastError = std::make_shared<QString>();
    connect(m_process, &QProcess::readyReadStandardOutput, this, [this, lastPath] {
        while (m_process->canReadLine()) {
            const QByteArray line = m_process->readLine().trimmed();
            if (const double fraction = progressOf(line); fraction >= 0)
                emit progressChanged(fraction);
            else if (QFileInfo::exists(QString::fromUtf8(line)))
                *lastPath = QString::fromUtf8(line);
        }
    });
    connect(m_process, &QProcess::readyReadStandardError, this, [this, lastError] {
        for (const QByteArray &line : m_process->readAllStandardError().split('\n'))
            if (line.startsWith("ERROR:"))
                *lastError = QString::fromUtf8(line.mid(6)).trimmed();
    });
    connect(m_process, &QProcess::finished, this, [this, lastPath, lastError, url, directory, retried](int exitCode) {
        m_process->deleteLater();
        m_process = nullptr;
        m_busy = false;
        if (exitCode == 0 && !lastPath->isEmpty())
            emit downloaded(*lastPath, {});
        else if (!retried && !m_stopped && lastError->contains(u"HTTP Error 403"_s))
            updateThenRetry(url, directory, *lastError);
        else
            emit downloaded({}, !lastError->isEmpty() ? *lastError : tr("yt-dlp failed (exit code %1)").arg(exitCode));
    });
    connect(m_process, &QProcess::errorOccurred, this, [this](QProcess::ProcessError error) {
        if (error != QProcess::FailedToStart)
            return;
        m_process->deleteLater();
        m_process = nullptr;
        m_busy = false;
        emit downloaded({}, tr("Could not start yt-dlp"));
    });
    m_process->start(program, args);
#endif
}

void YtDlp::stop()
{
#if QT_CONFIG(process)
    if (!m_process)
        return;
    m_stopped = true;
#ifdef Q_OS_WIN
    // The standalone yt-dlp is a launcher with the real process as its child: end both.
    QProcess::startDetached(u"taskkill"_s, {u"/T"_s, u"/F"_s, u"/PID"_s, QString::number(m_process->processId())});
#else
    m_process->kill();
#endif
#endif
}

void YtDlp::listPlaylist(const QString &url)
{
#if !QT_CONFIG(process)
    emit playlistListed({}, {}, tr("yt-dlp can't run on this system"));
#else
    const QString program = path();
    if (program.isEmpty()) {
        emit playlistListed({}, {}, tr("yt-dlp not found"));
        return;
    }
    auto *process = new QProcess(this);
    QProcessEnvironment environment = QProcessEnvironment::systemEnvironment();
    environment.insert(u"PYTHONIOENCODING"_s, u"utf-8"_s);
    process->setProcessEnvironment(environment);
    connect(process, &QProcess::finished, this, [this, process](int exitCode) {
        process->deleteLater();
        QString title;
        QStringList videos;
        QList<QStringList> details;
        for (const QByteArray &line : process->readAllStandardOutput().split('\n')) {
            QString lineTitle;
            QString video;
            const QList<QByteArray> fields = line.split('\x1f');
            if (parsePlaylistLine(fields.first(), &lineTitle, &video)) {
                videos.append(video);
                QStringList detail;
                for (int i = 1; i <= 3; ++i)
                    detail.append(QString::fromUtf8(fields.value(i)).trimmed());
                details.append(detail);
                if (title.isEmpty())
                    title = lineTitle;
            }
        }
        QString error;
        if (videos.isEmpty()) {
            for (const QByteArray &line : process->readAllStandardError().split('\n'))
                if (line.startsWith("ERROR:"))
                    error = QString::fromUtf8(line.mid(6)).trimmed();
            if (error.isEmpty())
                error = exitCode == 0 ? tr("The playlist is empty") : tr("yt-dlp failed (exit code %1)").arg(exitCode);
        }
        emit playlistListed(title, videos, error, details);
    });
    connect(process, &QProcess::errorOccurred, this, [this, process](QProcess::ProcessError error) {
        if (error != QProcess::FailedToStart)
            return;
        process->deleteLater();
        emit playlistListed({}, {}, tr("Could not start yt-dlp"));
    });
    // --no-playlist: a watch?v=…&list= link is that one video.
    process->start(program, {u"--flat-playlist"_s, u"--no-playlist"_s, u"--encoding"_s, u"utf-8"_s, u"--no-colors"_s, u"--no-warnings"_s,
                             u"--print"_s, u"%(playlist_title)s\t%(id)s\x1f%(title)s\x1f%(channel,uploader)s\x1f%(duration)s"_s, url.trimmed()});
#endif
}
