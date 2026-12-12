#include "WifiSyncController.h"

#include "core/WifiSyncProtocol.h"

#include <QCoreApplication>
#include <QDateTime>
#include <QDir>
#include <QDirIterator>
#include <QElapsedTimer>
#include <QFileInfo>
#include <QHash>
#include <QJsonArray>
#include <QJsonDocument>
#include <QJSEngine>
#include <QNetworkDatagram>
#include <QNetworkInterface>
#include <QSettings>
#include <QStorageInfo>
#include <QSysInfo>
#include <QTcpServer>
#include <QTcpSocket>
#include <QTimer>
#include <QUdpSocket>
#include <QVariantMap>

#include <QtConcurrent/QtConcurrentRun>
#include <QtEndian>
#ifdef Q_OS_WIN
#include <qt_windows.h>
#include <shellapi.h>
#endif

using namespace Qt::StringLiterals;
namespace P = WifiSyncProtocol;

WifiSyncController *WifiSyncController::s_instance = nullptr;

namespace {

constexpr int kTimeoutMs = 30000;
constexpr qint64 kChunk = 1024 * 1024;
// Kept queued on the computer and asked of both kernels: Wi-Fi idles between refills of a small buffer.
constexpr qint64 kSendAhead = 8 * kChunk;
constexpr int kSocketBuffer = 4 * 1024 * 1024;

void enlargeBuffers(QTcpSocket *socket)
{
    socket->setSocketOption(QAbstractSocket::SendBufferSizeSocketOption, kSocketBuffer);
    socket->setSocketOption(QAbstractSocket::ReceiveBufferSizeSocketOption, kSocketBuffer);
}

QString localAddress()
{
    for (const QHostAddress &address : QNetworkInterface::allAddresses())
        if (address.protocol() == QAbstractSocket::IPv4Protocol && !address.isLoopback())
            return address.toString();
    return {};
}

#ifdef Q_OS_WIN
// Windows Firewall drops phones' connections to a program without an inbound rule, and adding one
// needs admin: asked once per exe path (UAC), an older rule of the same name replaced.
void allowThroughFirewall()
{
    const QString exe = QDir::toNativeSeparators(QCoreApplication::applicationFilePath());
    QSettings settings;
    if (settings.value(u"sync/firewallFor"_s).toString() == exe)
        return;
    const std::wstring args = uR"(/c netsh advfirewall firewall delete rule name="grim. sync" & netsh advfirewall firewall add rule name="grim. sync" dir=in action=allow program="%1" profile=private,domain)"_s
                                  .arg(exe).toStdWString();
    SHELLEXECUTEINFOW info{};
    info.cbSize = sizeof(info);
    info.lpVerb = L"runas";
    info.lpFile = L"cmd.exe";
    info.lpParameters = args.c_str();
    info.nShow = SW_HIDE;
    if (ShellExecuteExW(&info)) // false when the UAC prompt is declined: asked again next time
        settings.setValue(u"sync/firewallFor"_s, exe);
}
#endif

// relative path -> {size, mtime ms} of the synced files under `folder`.
QHash<QString, QPair<qint64, qint64>> scan(const QString &folder)
{
    QHash<QString, QPair<qint64, qint64>> files;
    const QDir root(folder);
    QDirIterator it(folder, QDir::Files, QDirIterator::Subdirectories);
    while (it.hasNext()) {
        const QFileInfo info = it.nextFileInfo();
        const QString rel = root.relativeFilePath(info.filePath());
        if (P::isSynced(rel))
            files.insert(rel, {info.size(), info.lastModified().toMSecsSinceEpoch()});
    }
    return files;
}

// Blocking frame I/O for the phone's worker thread.
bool writeAll(QTcpSocket &socket, const QByteArray &data)
{
    socket.write(data);
    while (socket.bytesToWrite() > 0)
        if (!socket.waitForBytesWritten(kTimeoutMs))
            return false;
    return true;
}

QJsonObject readFrame(QTcpSocket &socket)
{
    while (socket.bytesAvailable() < 4)
        if (!socket.waitForReadyRead(kTimeoutMs))
            return {{u"error"_s, socket.errorString()}};
    char header[4];
    socket.read(header, 4);
    const quint32 size = qFromBigEndian<quint32>(header);
    if (size > P::kMaxFrame)
        return {{u"error"_s, u"bad reply"_s}};
    while (socket.bytesAvailable() < size)
        if (!socket.waitForReadyRead(kTimeoutMs))
            return {{u"error"_s, socket.errorString()}};
    return QJsonDocument::fromJson(socket.read(size)).object();
}

QJsonObject request(QTcpSocket &socket, const QJsonObject &message)
{
    if (!writeAll(socket, P::frame(message)))
        return {{u"error"_s, socket.errorString()}};
    return readFrame(socket);
}

// Equalizer presets (JSON [{name, gains}]): `theirs` join `mine`, replacing one of the same name; sorted by name.
QString mergePresets(const QString &mine, const QString &theirs)
{
    QMap<QString, QJsonValue> byName; // sorted by name
    for (const QString &json : {mine, theirs})
        for (const QJsonValue &preset : QJsonDocument::fromJson(json.toUtf8()).array())
            if (const QString name = preset[u"name"_s].toString();
                !name.isEmpty() && preset[u"gains"_s].toArray().size() == 16)
                byName.insert(name, preset);
    QJsonArray all;
    for (const QJsonValue &preset : std::as_const(byName))
        all.append(preset);
    return QString::fromUtf8(QJsonDocument(all).toJson(QJsonDocument::Compact));
}

} // namespace

WifiSyncController::WifiSyncController(Hooks hooks, QObject *parent)
    : QObject(parent)
    , m_hooks(std::move(hooks))
    , m_host(QSettings().value(u"sync/host"_s).toString())
{
    Q_ASSERT(!s_instance);
    s_instance = this;
    QSettings settings;
    if (settings.value(u"sync/serve"_s).toBool())
        setServing(true);
    m_selectedFolders = settings.value(u"sync/folders"_s).toStringList();
    m_autoSync = settings.value(u"sync/auto"_s).toBool();
    // shortcut: checks only while the app runs (also in the background); WorkManager would wake it.
    m_autoTimer = new QTimer(this);
    m_autoTimer->setInterval(15 * 60 * 1000);
    connect(m_autoTimer, &QTimer::timeout, this, &WifiSyncController::autoCheck);
    if (m_autoSync)
        m_autoTimer->start();
    QTimer::singleShot(60 * 1000, this, &WifiSyncController::autoCheck);
}

void WifiSyncController::setSelectedFolders(const QStringList &folders)
{
    if (folders == m_selectedFolders)
        return;
    m_selectedFolders = folders;
    QSettings().setValue(u"sync/folders"_s, folders);
    m_prepared = false; // the plan was for the old choice
    emit selectedFoldersChanged();
    emit stateChanged();
}

void WifiSyncController::setAutoSync(bool on)
{
    if (on == m_autoSync)
        return;
    m_autoSync = on;
    QSettings().setValue(u"sync/auto"_s, on);
    if (on)
        m_autoTimer->start();
    else
        m_autoTimer->stop();
    emit autoSyncChanged();
}

void WifiSyncController::autoCheck()
{
    if (!m_autoSync || m_busy || m_host.isEmpty() || !m_hooks.canAutoSync || !m_hooks.canAutoSync())
        return;
    m_autoRun = true;
    prepare();
}

WifiSyncController::~WifiSyncController()
{
    m_cancel = true;
    m_worker.waitForFinished();
    s_instance = nullptr;
}

WifiSyncController *WifiSyncController::create(QQmlEngine *, QJSEngine *)
{
    Q_ASSERT_X(s_instance, "WifiSyncController::create", "construct WifiSyncController before loading QML");
    QJSEngine::setObjectOwnership(s_instance, QJSEngine::CppOwnership);
    return s_instance;
}

void WifiSyncController::setStatus(const QString &status)
{
    m_status = status;
    emit stateChanged();
}

// ---- Computer side: serves the library ----

void WifiSyncController::setServing(bool on)
{
    if (on == serving())
        return;
    QSettings().setValue(u"sync/serve"_s, on);
    if (on) {
        m_server = new QTcpServer(this);
        if (!m_server->listen(QHostAddress::AnyIPv4, P::kTcpPort)) {
            delete m_server;
            m_server = nullptr;
            setStatus(tr("Could not listen on the network."));
            emit servingChanged();
            return;
        }
        connect(m_server, &QTcpServer::newConnection, this, &WifiSyncController::acceptClient);
        m_address = localAddress();
        // Answer the phone's Find so nobody types this address. Optional: typing still works.
        m_responder = new QUdpSocket(this);
        if (m_responder->bind(QHostAddress::AnyIPv4, P::kUdpPort, QUdpSocket::ShareAddress | QUdpSocket::ReuseAddressHint)) {
            connect(m_responder, &QUdpSocket::readyRead, this, [this] {
                while (m_responder->hasPendingDatagrams()) {
                    const QNetworkDatagram query = m_responder->receiveDatagram(64);
                    if (query.data() == P::kQuery)
                        m_responder->writeDatagram(P::announcement(QSysInfo::machineHostName()),
                                                   query.senderAddress(), quint16(query.senderPort()));
                }
            });
        }
        setStatus({});
#ifdef Q_OS_WIN
        allowThroughFirewall();
#endif
    } else {
        dropClient();
        m_server->deleteLater();
        m_server = nullptr;
        delete m_responder;
        m_responder = nullptr;
    }
    emit servingChanged();
}

void WifiSyncController::acceptClient()
{
    while (QTcpSocket *socket = m_server->nextPendingConnection()) {
        if (m_client) { // one phone at a time
            socket->abort();
            socket->deleteLater();
            continue;
        }
        m_client = socket;
        m_buffer.clear();
        enlargeBuffers(socket);
        connect(socket, &QTcpSocket::readyRead, this, &WifiSyncController::readClient);
        connect(socket, &QTcpSocket::bytesWritten, this, &WifiSyncController::sendMore);
        connect(socket, &QTcpSocket::disconnected, this, [this, socket] {
            if (m_client == socket)
                dropClient();
        });
    }
}

void WifiSyncController::dropClient()
{
    m_sending.close();
    if (m_client) {
        QTcpSocket *socket = m_client;
        m_client = nullptr;
        socket->disconnect(this);
        socket->abort();
        socket->deleteLater();
    }
}

void WifiSyncController::readClient()
{
    if (!m_client)
        return;
    m_buffer.append(m_client->readAll());
    // While a file streams, the next commands (the phone asks ahead) wait: replies keep their order.
    while (m_client && !m_sending.isOpen() && m_buffer.size() >= 4) {
        const quint32 size = qFromBigEndian<quint32>(m_buffer.constData());
        if (size > P::kMaxFrame) { // commands are small; only "stats" carries the phone's history
            dropClient();
            return;
        }
        if (quint32(m_buffer.size()) < 4 + size)
            return;
        const QJsonObject message = QJsonDocument::fromJson(m_buffer.mid(4, size)).object();
        m_buffer.remove(0, 4 + size);
        handle(message);
    }
}

void WifiSyncController::handle(const QJsonObject &message)
{
    const auto reply = [this](const QJsonObject &m) { m_client->write(P::frame(m)); };
    const QString cmd = message.value(u"cmd"_s).toString();
    const QString folder = m_hooks.libraryFolder();
    if (m_sending.isOpen()) { // a command while a file streams: the phone is confused
        dropClient();
    } else if (cmd == "hello"_L1) {
        setStatus(tr("A phone is syncing…"));
        // v2: answers "get"s asked ahead in order and takes "stats". Older computers send no version.
        reply({{u"ok"_s, true}, {u"name"_s, QSysInfo::machineHostName()}, {u"v"_s, 2}});
    } else if (cmd == "list"_L1) {
        QJsonArray files;
        const auto all = scan(folder);
        for (auto it = all.cbegin(); it != all.cend(); ++it)
            files.append(QJsonObject{{u"p"_s, it.key()}, {u"s"_s, it.value().first}, {u"m"_s, it.value().second}});
        reply({{u"ok"_s, true}, {u"files"_s, files}});
    } else if (cmd == "get"_L1) {
        const QString rel = P::safeRelativePath(message.value(u"p"_s).toString());
        if (rel.isEmpty() || !P::isSynced(rel) || folder.isEmpty())
            return reply({{u"error"_s, u"not shared"_s}});
        m_sending.setFileName(folder + u'/' + rel);
        if (!m_sending.open(QIODevice::ReadOnly))
            return reply({{u"error"_s, m_sending.errorString()}});
        const qint64 modified = QFileInfo(m_sending).lastModified().toMSecsSinceEpoch();
        // Resume: the phone has the first "o" bytes of this same version ("m") from a copy that broke off.
        qint64 offset = message.value(u"o"_s).toInteger();
        if (offset <= 0 || offset >= m_sending.size() || message.value(u"m"_s).toInteger() != modified
            || !m_sending.seek(offset))
            offset = 0;
        reply({{u"ok"_s, true}, {u"s"_s, m_sending.size()}, {u"m"_s, modified}, {u"o"_s, offset}});
        sendMore();
    } else if (cmd == "meta"_L1) {
        // The phone's own playlists, favorites and ratings fill the computer's gaps first, so they come
        // back in the reply instead of being overwritten.
        if (const QJsonObject phone = message.value(u"doc"_s).toObject(); !phone.isEmpty())
            m_hooks.mergeMeta(phone, false);
        // Equalizer presets ride along both ways: QML's Settings stores them as "effects/equalizerPresets".
        // The phone's join Effects through QML (which writes the setting); the reply already has them.
        QString presets = QSettings().value(u"effects/equalizerPresets"_s).toString();
        if (const QString phonePresets = message.value(u"doc"_s)[u"eqPresets"_s].toString(); !phonePresets.isEmpty()) {
            presets = mergePresets(presets, phonePresets);
            emit equalizerPresetsReceived(phonePresets);
        }
        reply({{u"ok"_s, true}, {u"doc"_s, m_hooks.libraryMeta()}, {u"eqPresets"_s, presets}});
    } else if (cmd == "stats"_L1) {
        // The phone's plays come in, the computer's go back: both end up with the whole history.
        const QByteArray mine = m_hooks.exportStats ? m_hooks.exportStats() : QByteArray();
        if (m_hooks.importStats)
            m_hooks.importStats(message.value(u"doc"_s).toString().toUtf8());
        reply({{u"ok"_s, true}, {u"doc"_s, QString::fromUtf8(mine)}});
    } else if (cmd == "done"_L1) {
        setStatus(tr("Last sync: %1").arg(QDateTime::currentDateTime().toString(u"HH:mm"_s)));
        reply({{u"ok"_s, true}});
    } else {
        reply({{u"error"_s, u"unknown command"_s}});
    }
}

// Streams the open file a chunk at a time, so a large FLAC is never all in memory.
void WifiSyncController::sendMore()
{
    while (m_client && m_sending.isOpen() && m_client->bytesToWrite() < kSendAhead) {
        const QByteArray chunk = m_sending.read(kChunk);
        if (!chunk.isEmpty())
            m_client->write(chunk);
        if (m_sending.atEnd() || chunk.isEmpty()) {
            m_sending.close(); // a file that shrank leaves the phone waiting: it times out
            QTimer::singleShot(0, this, &WifiSyncController::readClient); // commands that came meanwhile
        }
    }
}

// ---- Phone side: Prepare and Sync ----

void WifiSyncController::setHost(const QString &host)
{
    const QString h = host.trimmed();
    if (h == m_host)
        return;
    m_host = h;
    QSettings().setValue(u"sync/host"_s, h);
    m_prepared = false;
    emit hostChanged();
    emit stateChanged();
}

void WifiSyncController::cancel()
{
    m_cancel = true;
}

void WifiSyncController::report(const QString &status, qreal progress, bool finished, int done)
{
    QMetaObject::invokeMethod(this, [=, this] {
        m_progress = progress;
        emit progressChanged();
        if (done >= 0)
            m_done = done;
        if (finished) {
            m_busy = false;
            m_autoRun = false; // a failed auto Prepare does not sync
        }
        const bool syncEnded = finished && std::exchange(m_syncing, false); // before setStatus: it emits stateChanged
        setStatus(status);
        if (syncEnded && progress >= 1) { // got through, maybe with some songs failed
            QSettings().setValue(kLastSyncedKey, QDateTime::currentDateTime());
            emit lastSyncedChanged();
            if (std::exchange(m_autoSyncing, false) && m_syncAdded > 0)
                emit songsAdded(m_syncAdded);
        }
        if (syncEnded)
            emit syncFinished(status);
    }, Qt::QueuedConnection);
}

void WifiSyncController::prepare()
{
    const QString folder = m_hooks.libraryFolder();
    if (m_busy || m_host.isEmpty() || folder.isEmpty())
        return;
    m_busy = true;
    m_cancel = false;
    m_prepared = false;
    setStatus(tr("Connecting…"));
    m_worker = QtConcurrent::run([=, this, selection = m_selectedFolders] { runPrepare(m_host, folder, selection); });
}

void WifiSyncController::runPrepare(const QString &host, const QString &folder, const QStringList &selection)
{
    QTcpSocket socket;
    socket.connectToHost(host, P::kTcpPort);
    if (!socket.waitForConnected(8000))
        return report(tr("Could not reach %1. Is \"Let phones sync\" on in grim. on the computer?").arg(host), 0, true);
    QJsonObject answer = request(socket, {{u"cmd"_s, u"hello"_s}});
    const QString name = answer.value(u"name"_s).toString();
    if (answer.value(u"ok"_s).toBool())
        answer = request(socket, {{u"cmd"_s, u"list"_s}});
    if (!answer.value(u"ok"_s).toBool())
        return report(tr("Sync failed: %1").arg(answer.value(u"error"_s).toString()), 0, true);
    request(socket, {{u"cmd"_s, u"done"_s}});
    socket.disconnectFromHost();

    Plan plan;
    plan.computerName = name;
    QHash<QString, QPair<qint64, qint64>> computer;
    QMap<QString, QPair<qint64, int>> folders; // top folder -> bytes, files (all of them, for the chooser)
    const QSet<QString> chosen(selection.cbegin(), selection.cend());
    int computerFiles = 0;
    for (const QJsonValue &v : answer.value(u"files"_s).toArray()) {
        const QJsonObject f = v.toObject();
        const QString rel = P::safeRelativePath(f.value(u"p"_s).toString());
        if (rel.isEmpty() || !P::isSynced(rel))
            continue;
        ++computerFiles;
        const qint64 size = f.value(u"s"_s).toInteger();
        const qsizetype slash = rel.indexOf(u'/');
        if (slash > 0) {
            auto &entry = folders[rel.left(slash)];
            entry.first += size;
            ++entry.second;
            if (!chosen.isEmpty() && !chosen.contains(rel.left(slash)))
                continue; // not chosen: not kept on the phone (files at the top always are)
        }
        computer.insert(rel, {size, f.value(u"m"_s).toInteger()});
    }
    for (auto it = folders.cbegin(); it != folders.cend(); ++it)
        plan.folders.append(QVariantMap{{u"name"_s, it.key()}, {u"bytes"_s, double(it.value().first)},
                                        {u"files"_s, it.value().second}});
    const auto phone = scan(folder);
    plan.computerFiles = computerFiles;
    plan.phoneFiles = int(phone.size());
    QStringList updates;
    for (auto it = computer.cbegin(); it != computer.cend(); ++it) {
        const auto mine = phone.value(it.key(), {-1, 0});
        if (!P::needsSend(it.value().first, it.value().second, mine.first, mine.second))
            continue;
        (mine.first < 0 ? plan.fetch : updates).append(it.key());
        plan.bytesNeeded += it.value().first - qMax<qint64>(0, mine.first);
    }
    plan.toAdd = int(plan.fetch.size());
    plan.fetch += updates;
    // An empty list is a wrong or unmounted folder, not a request to wipe the phone.
    if (computerFiles > 0)
        for (auto it = phone.cbegin(); it != phone.cend(); ++it)
            if (!computer.contains(it.key())) {
                plan.remove.append(it.key());
                plan.bytesNeeded -= it.value().first;
            }
    plan.bytesFree = QStorageInfo(folder).bytesAvailable();

    QMetaObject::invokeMethod(this, [this, plan] {
        m_computerName = plan.computerName;
        m_computerFiles = plan.computerFiles;
        m_phoneFiles = plan.phoneFiles;
        m_toAdd = plan.toAdd;
        m_done = 0;
        m_fetch = plan.fetch;
        m_delete = plan.remove;
        m_folders = plan.folders;
        m_bytesNeeded = plan.bytesNeeded;
        m_bytesFree = plan.bytesFree;
        m_prepared = true;
        m_busy = false;
        const bool upToDate = m_fetch.isEmpty() && m_delete.isEmpty();
        setStatus(upToDate ? tr("Up to date.") : QString());
        // Same songs: playlists, ratings and stats may still differ, and only sync() carries them.
        // A computer with no songs is a wrong or unmounted folder: leave the phone alone.
        const bool autoRun = std::exchange(m_autoRun, false);
        if ((autoRun || upToDate) && m_computerFiles > 0) {
            m_autoSyncing = autoRun; // only auto-sync tells of new songs: a tapped Sync is watched
            sync();
        }
    }, Qt::QueuedConnection);
}

void WifiSyncController::sync()
{
    const QString folder = m_hooks.libraryFolder();
    if (m_busy || !m_prepared || folder.isEmpty())
        return;
    if (m_bytesNeeded > m_bytesFree) {
        setStatus(tr("Not enough space on this phone."));
        return;
    }
    Plan plan;
    plan.fetch = m_fetch;
    plan.remove = m_delete;
    m_syncAdded = m_toAdd; // shortcut: counts the planned new songs, even ones that then fail to copy
    m_busy = true;
    m_syncing = true;
    m_done = 0;
    m_cancel = false;
    m_prepared = false;
    m_progress = 0;
    emit progressChanged();
    setStatus(tr("Connecting…"));
    const QByteArray stats = m_hooks.exportStats ? m_hooks.exportStats() : QByteArray();
    QJsonObject meta = m_hooks.libraryMeta ? m_hooks.libraryMeta() : QJsonObject();
    // Playlists the computer sent last time are its own: if it no longer has them they were deleted
    // there, so they must not go back to it as the phone's (only playlists made on the phone do).
    const QStringList fromComputer = QSettings().value(kComputerPlaylistsKey).toStringList();
    QJsonArray own;
    for (const QJsonValue &playlist : meta.value(u"playlists"_s).toArray())
        if (!fromComputer.contains(playlist[u"name"_s].toString(), Qt::CaseInsensitive))
            own.append(playlist);
    meta.insert(u"playlists"_s, own);
    meta.insert(u"eqPresets"_s, QSettings().value(u"effects/equalizerPresets"_s).toString()); // to the computer too
    m_worker = QtConcurrent::run([=, this] { runSync(m_host, folder, plan, stats, meta); });
}

void WifiSyncController::runSync(const QString &host, const QString &folder, const Plan &plan,
                                 const QByteArray &phoneStats, const QJsonObject &phoneMeta)
{
    QTcpSocket socket;
    enlargeBuffers(&socket);
    socket.connectToHost(host, P::kTcpPort);
    if (!socket.waitForConnected(8000))
        return report(tr("Could not reach %1.").arg(host), 0, true);
    const QJsonObject hello = request(socket, {{u"cmd"_s, u"hello"_s}});
    if (!hello.value(u"ok"_s).toBool())
        return report(tr("Sync failed: %1").arg(socket.errorString()), 0, true);
    const bool modern = hello.value(u"v"_s).toInt() >= 2; // else one get at a time and no stats

    const int steps = int(plan.fetch.size() + plan.remove.size()) + 1;
    int done = 0;
    int failed = 0;
    // Deletions first: they free the space the downloads need.
    for (const QString &rel : plan.remove) {
        if (m_cancel)
            break;
        if (!QFile::remove(folder + u'/' + rel))
            ++failed;
        ++done;
    }
    report(tr("Connecting…"), qreal(done) / steps, false, done);
    qint64 received = 0;
    QElapsedTimer clock;
    clock.start();
    // Each file is asked for one ahead, so the computer never waits a round trip between files.
    // A copy that broke off stays as a hidden ".name.part.ext" (the library skips hidden files), stamped
    // with the computer's time for that version, so the next sync asks for the rest only.
    const auto partPath = [&](const QString &rel) {
        const QFileInfo target(folder + u'/' + rel);
        return target.path() + u"/."_s + target.completeBaseName() + u".part."_s + target.suffix();
    };
    const auto ask = [&](qsizetype i) {
        if (i >= plan.fetch.size())
            return false;
        QJsonObject get{{u"cmd"_s, u"get"_s}, {u"p"_s, plan.fetch[i]}};
        if (const QFileInfo part(partPath(plan.fetch[i])); part.exists() && part.size() > 0) {
            get.insert(u"o"_s, part.size());
            get.insert(u"m"_s, part.lastModified().toMSecsSinceEpoch());
        }
        return writeAll(socket, P::frame(get));
    };
    bool asked = !m_cancel && ask(0);
    for (qsizetype i = 0; asked; ++i, asked = asked || (!modern && !m_cancel && ask(i))) {
        const QString &rel = plan.fetch[i];
        // Older computers take one at a time: the next is asked when this one is done (loop end).
        asked = modern && !m_cancel && ask(i + 1);
        const qreal mbps = clock.elapsed() > 1000 ? received / 1048576.0 / (clock.elapsed() / 1000.0) : 0;
        report(mbps > 0 ? tr("Downloading %1 (%2 MB/s)").arg(QFileInfo(rel).fileName()).arg(mbps, 0, 'f', 1)
                        : tr("Downloading %1").arg(QFileInfo(rel).fileName()),
               qreal(done) / steps, false, done);
        const QJsonObject head = readFrame(socket);
        if (!head.value(u"ok"_s).toBool()) {
            if (socket.state() != QAbstractSocket::ConnectedState)
                return report(tr("Sync failed: %1").arg(socket.errorString()), 0, true);
            ++failed;
            ++done;
            continue;
        }
        const QFileInfo target(folder + u'/' + rel);
        QDir().mkpath(target.path());
        // Keeps the extension: Android's shared folders only take files their type allows.
        QFile part(partPath(rel));
        const qint64 offset = head.value(u"o"_s).toInteger(); // older computers send none: start over
        bool ok = part.open(offset > 0 ? QIODevice::Append : QIODevice::WriteOnly | QIODevice::Truncate);
        ok = ok && (offset <= 0 || part.size() == offset);
        for (qint64 left = head.value(u"s"_s).toInteger() - qMax<qint64>(offset, 0); left > 0;) {
            if (socket.bytesAvailable() == 0 && !socket.waitForReadyRead(kTimeoutMs)) {
                // Kept for the next sync to finish; hidden, so never shown as a half song.
                if (ok)
                    part.setFileTime(QDateTime::fromMSecsSinceEpoch(head.value(u"m"_s).toInteger()),
                                     QFileDevice::FileModificationTime);
                else
                    part.remove();
                part.close();
                return report(tr("Sync failed: %1").arg(socket.errorString()), 0, true);
            }
            const QByteArray chunk = socket.read(qMin(left, kChunk));
            ok = ok && part.write(chunk) == chunk.size();
            left -= chunk.size();
            received += chunk.size();
        }
        part.close();
        if (ok) {
            QFile::remove(target.filePath());
            ok = part.rename(target.filePath());
        }
        if (ok) {
            QFile file(target.filePath());
            if (file.open(QIODevice::Append)) // so the next Prepare sees it as up to date
                file.setFileTime(QDateTime::fromMSecsSinceEpoch(head.value(u"m"_s).toInteger()),
                                 QFileDevice::FileModificationTime);
        } else {
            part.remove();
            ++failed;
        }
        ++done;
    }

    QJsonObject metaRequest{{u"cmd"_s, u"meta"_s}};
    if (modern)
        metaRequest.insert(u"doc"_s, phoneMeta);
    const QJsonObject meta = request(socket, metaRequest);
    const QJsonObject stats = phoneStats.isEmpty() || !modern
        ? QJsonObject() : request(socket, {{u"cmd"_s, u"stats"_s}, {u"doc"_s, QString::fromUtf8(phoneStats)}});
    request(socket, {{u"cmd"_s, u"done"_s}});
    socket.disconnectFromHost();
    QMetaObject::invokeMethod(this, [this, doc = meta.value(u"doc"_s).toObject(),
                                     computerStats = stats.value(u"doc"_s).toString().toUtf8(),
                                     presets = meta.value(u"eqPresets"_s).toString()] {
        if (!doc.isEmpty())
            m_hooks.mergeMeta(doc, true);
        if (!presets.isEmpty())
            emit equalizerPresetsReceived(presets);
        if (!computerStats.isEmpty() && m_hooks.importStats)
            m_hooks.importStats(computerStats);
        m_hooks.rescan();
    }, Qt::QueuedConnection);
    if (m_cancel)
        return report(tr("Sync stopped."), 0, true, done);
    report(failed ? tr("Synced, %1 failed.").arg(failed) : tr("Synced."), 1, true, done);
}

// ---- Phone side: Find ----

QVariantList WifiSyncController::computers() const
{
    return m_computers;
}

void WifiSyncController::findComputers()
{
    if (m_finder)
        return;
    m_finder = new QUdpSocket(this);
    if (!m_finder->bind(QHostAddress::AnyIPv4, 0)) {
        delete m_finder;
        m_finder = nullptr;
        return; // typing the host still works
    }
    m_computers.clear();
    emit computersChanged();
    connect(m_finder, &QUdpSocket::readyRead, this, [this] {
        bool changed = false;
        while (m_finder->hasPendingDatagrams()) {
            const QNetworkDatagram answer = m_finder->receiveDatagram(512);
            const QString name = P::announcedName(answer.data());
            const QString address = QHostAddress(answer.senderAddress().toIPv4Address()).toString();
            if (name.isEmpty() || std::any_of(m_computers.cbegin(), m_computers.cend(), [&address](const QVariant &c) {
                    return c.toMap().value(u"address"_s) == address;
                }))
                continue;
            m_computers.append(QVariantMap{{u"name"_s, name}, {u"address"_s, address}});
            changed = true;
        }
        if (changed)
            emit computersChanged();
    });
    // Ask every second for 10 s: one lost datagram must not hide a computer.
    m_queriesLeft = 10;
    m_findTimer = new QTimer(this);
    const auto query = [this] {
        if (m_queriesLeft-- <= 0) {
            stopFinding();
            return;
        }
        // Each interface's own broadcast address: 255.255.255.255 can leave by mobile data.
        for (const QNetworkInterface &iface : QNetworkInterface::allInterfaces()) {
            if (!(iface.flags() & QNetworkInterface::IsUp) || (iface.flags() & QNetworkInterface::IsLoopBack))
                continue;
            for (const QNetworkAddressEntry &entry : iface.addressEntries())
                if (!entry.broadcast().isNull())
                    m_finder->writeDatagram(P::kQuery, entry.broadcast(), P::kUdpPort);
        }
        m_finder->writeDatagram(P::kQuery, QHostAddress::Broadcast, P::kUdpPort);
    };
    connect(m_findTimer, &QTimer::timeout, this, query);
    m_findTimer->start(1000);
    query();
}

void WifiSyncController::stopFinding()
{
    if (!m_finder)
        return;
    m_findTimer->deleteLater();
    m_findTimer = nullptr;
    m_finder->deleteLater();
    m_finder = nullptr;
    emit computersChanged(); // searching changed; found computers stay listed
}
