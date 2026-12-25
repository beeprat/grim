#include "controllers/UpdateController.h"

#include "core/UpdateCheck.h"

#include <QCoreApplication>
#include <QDesktopServices>
#include <QDir>
#include <QFile>
#include <QJSEngine>
#include <QJsonDocument>
#include <QJsonObject>
#include <QNetworkAccessManager>
#include <QNetworkReply>
#include <QNetworkRequest>
#include <QProcess>
#include <QSettings>
#include <QStandardPaths>

namespace {

UpdateController *s_instance = nullptr;

const auto kLatestReleaseUrl = QStringLiteral("https://api.github.com/repos/beeprat/grim/releases/latest");
const auto kNotesUrl = QStringLiteral("https://api.github.com/repos/beeprat/grim/releases/tags/v%1");
const auto kNotesSeenKey = QStringLiteral("update/notesSeen"); // the last version whose notes were shown

} // namespace

UpdateController::UpdateController(const QString &currentVersion, QObject *parent)
    : QObject(parent)
    , m_currentVersion(currentVersion)
    , m_network(new QNetworkAccessManager(this))
{
    Q_ASSERT(!s_instance);
    s_instance = this;
}

UpdateController::~UpdateController()
{
    s_instance = nullptr;
}

UpdateController *UpdateController::create(QQmlEngine *, QJSEngine *)
{
    Q_ASSERT_X(s_instance, "UpdateController::create", "construct UpdateController before loading QML");
    // Owned by main.cpp; stop the QML engine from deleting it.
    QJSEngine::setObjectOwnership(s_instance, QJSEngine::CppOwnership);
    return s_instance;
}

QString UpdateController::latestVersion() const
{
    return m_latestVersion;
}

QUrl UpdateController::downloadUrl() const
{
    return m_downloadUrl;
}

QString UpdateController::notes() const
{
    return m_notes;
}

void UpdateController::notesShown()
{
    QSettings().setValue(kNotesSeenKey, m_currentVersion);
}

// Fetched until they have been shown once: offline, or with the notes not written yet, the next start tries again.
void UpdateController::fetchNotes()
{
    const QSettings settings;
    const QString seen = settings.value(kNotesSeenKey).toString();
    // Versions before this one stored nothing: the volume, saved on every quit, tells an update from a new install.
    if (!UpdateCheck::notesDue(seen, m_currentVersion, settings.contains(QStringLiteral("player/volume")))) {
        if (seen.isEmpty())
            notesShown();
        return;
    }
    QNetworkRequest request{QUrl(kNotesUrl.arg(m_currentVersion))};
    request.setHeader(QNetworkRequest::UserAgentHeader, QStringLiteral("GRIM/%1").arg(m_currentVersion));
    request.setRawHeader("Accept", "application/vnd.github+json");
    request.setTransferTimeout(15000);
    QNetworkReply *reply = m_network->get(request);
    connect(reply, &QNetworkReply::finished, this, [this, reply] {
        reply->deleteLater();
        if (reply->error() != QNetworkReply::NoError)
            return;
        const QString body = QJsonDocument::fromJson(reply->readAll()).object().value(QLatin1String("body")).toString();
        if (body.trimmed().isEmpty())
            return;
        m_notes = body;
        emit notesChanged();
    });
}

void UpdateController::check()
{
    fetchNotes();
    QNetworkRequest request{QUrl(kLatestReleaseUrl)};
    request.setHeader(QNetworkRequest::UserAgentHeader, QStringLiteral("GRIM/%1").arg(m_currentVersion));
    request.setRawHeader("Accept", "application/vnd.github+json");
    request.setTransferTimeout(15000);
    QNetworkReply *reply = m_network->get(request);
    connect(reply, &QNetworkReply::finished, this, [this, reply] {
        reply->deleteLater();
        if (reply->error() != QNetworkReply::NoError)
            return;
        const std::optional<UpdateCheck::Release> release = UpdateCheck::parse(reply->readAll());
        if (!release || !UpdateCheck::isNewer(release->version, m_currentVersion))
            return;
        m_latestVersion = release->version;
        m_downloadUrl = release->pageUrl;
#ifdef Q_OS_ANDROID
        m_installerUrl = release->apkUrl;
#else
        m_installerUrl = release->installerUrl;
#endif
        emit updateFound();
    });
}

UpdateController::State UpdateController::state() const
{
    return m_state;
}

double UpdateController::progress() const
{
    return m_progress;
}

void UpdateController::setState(State state)
{
    m_state = state;
    emit stateChanged();
}

bool UpdateController::installedByInstaller() const
{
#ifdef Q_OS_WIN
    // installer/grim.nsi installs per user into %LOCALAPPDATA%\Programs\grim.
    const QString installDir = QStandardPaths::writableLocation(QStandardPaths::GenericDataLocation)
                               + QStringLiteral("/Programs/grim");
    return QDir(QCoreApplication::applicationDirPath()) == QDir(installDir);
#elif defined(Q_OS_ANDROID)
    return true; // Android's own installer replaces the app, keeping its data
#else
    return false;
#endif
}

void UpdateController::install()
{
    if (m_state == Downloading || m_state == Installing)
        return;
    if (m_state == Failed || m_installerUrl.isEmpty() || !installedByInstaller()) {
        QDesktopServices::openUrl(m_downloadUrl);
        return;
    }
    m_progress = 0;
    setState(Downloading);
    QNetworkRequest request(m_installerUrl);
    request.setHeader(QNetworkRequest::UserAgentHeader, QStringLiteral("GRIM/%1").arg(m_currentVersion));
    request.setTransferTimeout(60000);
    QNetworkReply *reply = m_network->get(request); // follows GitHub's https redirect to its file host
    connect(reply, &QNetworkReply::downloadProgress, this, [this](qint64 received, qint64 total) {
        m_progress = total > 0 ? double(received) / double(total) : 0;
        emit stateChanged();
    });
    connect(reply, &QNetworkReply::finished, this, [this, reply] {
        reply->deleteLater();
        const QByteArray installer = reply->readAll();
#ifdef Q_OS_ANDROID
        // An APK (a zip), not an error page. Saved under the app's files folder, which Qt's file provider
        // shares; opening it shows Android's install prompt (the user allows "Install unknown apps" once).
        // Android keeps an update only if it is signed with the same key as the installed app.
        if (reply->error() != QNetworkReply::NoError || installer.size() < 1024 * 1024 || !installer.startsWith("PK")) {
            qWarning() << "UpdateController: download failed:" << reply->errorString();
            setState(Failed);
            return;
        }
        const QString dir = QStandardPaths::writableLocation(QStandardPaths::AppDataLocation) + QStringLiteral("/updates");
        QDir().mkpath(dir);
        QFile apk(dir + QStringLiteral("/grim.apk"));
        if (!apk.open(QIODevice::WriteOnly) || apk.write(installer) != installer.size()) {
            setState(Failed);
            return;
        }
        apk.close();
        // Back to Available: a cancelled prompt is reopened by tapping again.
        setState(QDesktopServices::openUrl(QUrl::fromLocalFile(apk.fileName())) ? Available : Failed);
        return;
#endif
        // A Windows executable, not an error page.
        if (reply->error() != QNetworkReply::NoError || installer.size() < 1024 * 1024 || !installer.startsWith("MZ")) {
            qWarning() << "UpdateController: download failed:" << reply->errorString();
            setState(Failed);
            return;
        }
        const QString path = QDir(QStandardPaths::writableLocation(QStandardPaths::TempLocation))
                                 .filePath(QStringLiteral("grim-setup-%1.exe").arg(m_latestVersion));
        QFile file(path);
        if (!file.open(QIODevice::WriteOnly) || file.write(installer) != installer.size()) {
            setState(Failed);
            return;
        }
        file.close();
        // /S: no pages; the installer waits for this process to end, then starts the new version.
#if QT_CONFIG(process)
        if (!QProcess::startDetached(path, {QStringLiteral("/S")})) {
#else
        if (true) {
#endif
            setState(Failed);
            return;
        }
        setState(Installing);
        QCoreApplication::quit(); // saves the player state on the way out
    });
}
