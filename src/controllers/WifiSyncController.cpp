#include "WifiSyncController.h"

#include "core/LibrarySidecar.h"
#include "core/PlaylistSync.h"
#include "core/WifiSyncChannel.h"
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
#include <QRandomGenerator>
#include <QSaveFile>
#include <QSettings>
#include <QStorageInfo>
#include <QSysInfo>
#include <QTcpServer>
#include <QTcpSocket>
#include <QTimer>
#include <QUdpSocket>
#include <QUuid>
#include <QVariantMap>

#include <QtConcurrent/QtConcurrentRun>
#include <QtEndian>
#ifdef Q_OS_ANDROID
#include <QJniObject>
#endif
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
constexpr quint32 kMaxStrangerFrame = 4096; // before pairing is proven
constexpr int kMaxWrongCodes = 5; // then no code works until the user asks for a new one
constexpr auto kPairedPhonesKey = "sync/pairedPhones"; // computer: phone id -> {name, token}
constexpr auto kPairTokensKey = "sync/pairTokens"; // phone: computer id -> token
constexpr auto kEditedLyricsKey = "sync/editedLyrics"; // phone: relative .lrc paths not yet on the computer

// This device's own random id, made on first use.
QString ownId(const QString &key)
{
    QSettings settings;
    QString id = settings.value(key).toString();
    if (id.isEmpty()) {
        id = QUuid::createUuid().toString(QUuid::WithoutBraces);
        settings.setValue(key, id);
    }
    return id;
}

QString randomToken()
{
    QByteArray bytes(32, Qt::Uninitialized);
    QRandomGenerator::system()->fillRange(reinterpret_cast<quint32 *>(bytes.data()), bytes.size() / 4);
    return QString::fromLatin1(bytes.toHex());
}

QString phoneName()
{
#ifdef Q_OS_ANDROID
    return QJniObject::getStaticObjectField<jstring>("android/os/Build", "MODEL").toString();
#else
    return QSysInfo::machineHostName();
#endif
}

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

constexpr auto kPresetsKey = "effects/equalizerPresets"; // where QML's Settings stores them
// Phone: the presets as the last sync left them on both sides, so deletes and renames show.
constexpr auto kPresetsBaseKey = "sync/equalizerPresets";
constexpr auto kFavorites = "\x01""favorites"; // the Favorites list among the playlists to keep

} // namespace

// Blocking I/O with the computer, for the phone's worker thread. Encrypted once the channel is started.
struct WifiSyncController::Link
{
    QTcpSocket socket;
    WifiSyncChannel channel;
    QByteArray wire; // received, not yet decrypted
    QByteArray plain; // decrypted, not yet read
    QString computerId;
    QString computerName;

    bool send(const QJsonObject &message)
    {
        const QByteArray data = P::frame(message);
        socket.write(channel.started() ? channel.seal(data) : data);
        while (socket.bytesToWrite() > 0)
            if (!socket.waitForBytesWritten(kTimeoutMs))
                return false;
        return true;
    }

    // Until `plain` holds this many bytes.
    bool fill(qsizetype size)
    {
        while (plain.size() < size) {
            if (socket.bytesAvailable() == 0 && !socket.waitForReadyRead(kTimeoutMs))
                return false;
            if (!channel.started()) {
                plain += socket.readAll();
                continue;
            }
            wire += socket.readAll();
            if (!channel.open(wire, plain)) {
                socket.abort(); // changed on the way: nothing after it can be trusted
                return false;
            }
        }
        return true;
    }

    QByteArray take(qsizetype size)
    {
        const QByteArray taken = plain.first(size);
        plain.remove(0, size);
        return taken;
    }

    QJsonObject readFrame()
    {
        if (!fill(4))
            return {{u"error"_s, socket.errorString()}};
        const quint32 size = qFromBigEndian<quint32>(take(4).constData());
        if (size > P::kMaxFrame)
            return {{u"error"_s, u"bad reply"_s}};
        if (!fill(size))
            return {{u"error"_s, socket.errorString()}};
        return QJsonDocument::fromJson(take(size)).object();
    }

    QJsonObject request(const QJsonObject &message)
    {
        if (!send(message))
            return {{u"error"_s, socket.errorString()}};
        return readFrame();
    }
};

WifiSyncController::WifiSyncController(Hooks hooks, QObject *parent)
    : QObject(parent)
    , m_hooks(std::move(hooks))
    , m_host(QSettings().value(u"sync/host"_s).toString())
{
    if (!s_instance) // the sync test has both sides in one process
        s_instance = this;
    QSettings settings;
    if (settings.value(u"sync/serve"_s).toBool())
        setServing(true);
    m_selectedFolders = settings.value(u"sync/folders"_s).toStringList();
    m_selectedPlaylists = settings.value(u"sync/playlists"_s).toStringList();
    m_autoSync = settings.value(u"sync/auto"_s).toBool();
    m_keepLocal = settings.value(u"sync/keepLocal"_s).toBool();
    // While the app runs (also in the background); GrimSyncJob covers the rest.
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

void WifiSyncController::setSelectedPlaylists(const QStringList &ids)
{
    if (ids == m_selectedPlaylists)
        return;
    m_selectedPlaylists = ids;
    QSettings().setValue(u"sync/playlists"_s, ids);
    m_prepared = false;
    emit selectedPlaylistsChanged();
    emit stateChanged();
}

quint16 WifiSyncController::port() const
{
    return m_hooks.testPort != 0 ? m_hooks.testPort : P::kTcpPort;
}

void WifiSyncController::setKeepLocal(bool on)
{
    if (on == m_keepLocal)
        return;
    m_keepLocal = on;
    QSettings().setValue(u"sync/keepLocal"_s, on);
    m_prepared = false; // the plan's deletions were for the old choice
    emit keepLocalChanged();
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
    if (s_instance == this)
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
        if (!m_server->listen(m_hooks.testPort != 0 ? QHostAddress::LocalHost : QHostAddress::AnyIPv4, port())) {
            delete m_server;
            m_server = nullptr;
            setStatus(tr("Could not listen on the network."));
            emit servingChanged();
            return;
        }
        connect(m_server, &QTcpServer::newConnection, this, &WifiSyncController::acceptClient);
        newPairingCode();
        if (m_hooks.testPort != 0) {
            emit servingChanged();
            return;
        }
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
        m_server->close(); // the port is free at once, for turning it on again
        m_server->deleteLater();
        m_server = nullptr;
        delete m_responder;
        m_responder = nullptr;
    }
    emit servingChanged();
}

void WifiSyncController::newPairingCode()
{
    m_wrongCodes = 0;
    m_pairingCode = u"%1"_s.arg(QRandomGenerator::system()->bounded(1000000), 6, 10, u'0');
    emit pairingChanged();
}

QVariantList WifiSyncController::pairedPhones() const
{
    QVariantList phones;
    const QVariantMap paired = QSettings().value(kPairedPhonesKey).toMap();
    for (auto it = paired.cbegin(); it != paired.cend(); ++it)
        phones.append(QVariantMap{{u"id"_s, it.key()}, {u"name"_s, it.value().toMap().value(u"name"_s)}});
    return phones;
}

void WifiSyncController::unpair(const QString &phoneId)
{
    QSettings settings;
    QVariantMap paired = settings.value(kPairedPhonesKey).toMap();
    paired.remove(phoneId);
    settings.setValue(kPairedPhonesKey, paired);
    dropClient(); // it may be the one connected
    emit pairingChanged();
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
        m_channel = std::make_unique<WifiSyncChannel>();
        m_wire.clear();
        m_buffer.clear();
        m_authorized = false;
        // A stranger must not hold the only place.
        QTimer::singleShot(15000, socket, [this, socket] {
            if (m_client == socket && !m_authorized)
                dropClient();
        });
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
    m_authorized = false;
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
    m_wire.append(m_client->readAll());
    while (m_client) {
        if (!m_channel->started())
            m_buffer.append(std::exchange(m_wire, {}));
        else if (!m_channel->open(m_wire, m_buffer))
            return dropClient();
        // While a file streams, the next commands (the phone asks ahead) wait: replies keep their order.
        if (m_sending.isOpen() || m_buffer.size() < 4)
            return;
        const quint32 size = qFromBigEndian<quint32>(m_buffer.constData());
        if (size > (m_authorized ? P::kMaxFrame : kMaxStrangerFrame)) // only "stats" and "meta" are large
            return dropClient();
        if (quint32(m_buffer.size()) < 4 + size)
            return;
        const QJsonObject message = QJsonDocument::fromJson(m_buffer.mid(4, size)).object();
        m_buffer.remove(0, 4 + size);
        handle(message);
    }
}

void WifiSyncController::handle(const QJsonObject &message)
{
    const auto reply = [this](const QJsonObject &m) {
        m_client->write(m_channel->started() ? m_channel->seal(P::frame(m)) : P::frame(m));
    };
    const QString cmd = message.value(u"cmd"_s).toString();
    const QString folder = m_hooks.libraryFolder();
    if (m_sending.isOpen()) { // a command while a file streams: the phone is confused
        dropClient();
    } else if (cmd == "hello"_L1) {
        if (m_channel->started())
            return dropClient();
        const QByteArray key = QByteArray::fromHex(message.value(u"key"_s).toString().toLatin1());
        if (key.size() != WifiSyncChannel::kKeySize) // a phone from before encryption shows this text
            return reply({{u"error"_s, tr("Update grim. on this phone, then pair it with the computer.")}});
        reply({{u"ok"_s, true}, {u"name"_s, QSysInfo::machineHostName()}, {u"v"_s, P::kVersion},
               {u"id"_s, ownId(u"sync/computerPairId"_s)}, {u"key"_s, QString::fromLatin1(m_channel->publicKey().toHex())}});
        m_channel->start(key, false);
        m_wire = std::exchange(m_buffer, {}); // anything already here must be encrypted
    } else if (!m_channel->started()) {
        reply({{u"error"_s, tr("Update grim. on this phone, then pair it with the computer.")}});
    } else if (cmd == "auth"_L1) {
        const QString token = QSettings().value(kPairedPhonesKey).toMap().value(message.value(u"id"_s).toString())
                                  .toMap().value(u"token"_s).toString();
        m_authorized = !token.isEmpty() && message.value(u"proof"_s).toString() == m_channel->proof(token, true);
        if (!m_authorized)
            return reply({{u"error"_s, u"not paired"_s}});
        setStatus(tr("A phone is syncing…"));
        reply({{u"ok"_s, true}, {u"proof"_s, m_channel->proof(token, false)}});
    } else if (cmd == "pair"_L1) {
        const QString id = message.value(u"id"_s).toString();
        if (m_pairingCode.isEmpty())
            return reply({{u"error"_s, tr("Too many wrong codes. Press New code in grim. on the computer.")}});
        if (id.isEmpty() || message.value(u"code"_s).toString() != m_pairingCode) {
            if (++m_wrongCodes >= kMaxWrongCodes) {
                m_pairingCode.clear();
                emit pairingChanged();
            }
            return reply({{u"error"_s, tr("Wrong code.")}});
        }
        const QString token = randomToken();
        QSettings settings;
        QVariantMap paired = settings.value(kPairedPhonesKey).toMap();
        paired.insert(id, QVariantMap{{u"name"_s, message.value(u"name"_s).toString().left(64)}, {u"token"_s, token}});
        settings.setValue(kPairedPhonesKey, paired);
        m_authorized = true;
        newPairingCode(); // a code works once
        reply({{u"ok"_s, true}, {u"token"_s, token}});
    } else if (!m_authorized) {
        reply({{u"error"_s, u"not paired"_s}});
    } else if (cmd == "lyrics"_L1) {
        const QString rel = P::safeRelativePath(message.value(u"p"_s).toString());
        const QByteArray text = message.value(u"text"_s).toString().toUtf8();
        if (rel.isEmpty() || folder.isEmpty() || !P::isSynced(rel) || !rel.endsWith(".lrc"_L1, Qt::CaseInsensitive)
            || text.size() > 1024 * 1024)
            return reply({{u"error"_s, u"not lyrics"_s}});
        QSaveFile file(folder + u'/' + rel); // no such folder: the song is not here, and it fails
        if (!file.open(QIODevice::WriteOnly) || file.write(text) != text.size() || !file.commit())
            return reply({{u"error"_s, file.errorString()}});
        reply({{u"ok"_s, true}});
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
            m_hooks.takePhoneMeta(phone);
        const QJsonObject mine = m_hooks.computerMeta();
        // Equalizer presets ride along both ways. The merged ones reach Effects through QML, which writes the
        // setting; the reply already has them.
        QString presets = QSettings().value(kPresetsKey).toString();
        const QJsonValue phone = message.value(u"doc"_s);
        if (const QString phonePresets = phone[u"eqPresets"_s].toString(); !phonePresets.isEmpty()) {
            const QString computerId = phone[u"computerId"_s].toString(); // the base is from that computer
            const bool same = !computerId.isEmpty() && mine.value(u"computerId"_s) == computerId;
            presets = PlaylistSync::mergePresets(presets, phonePresets, same ? phone[u"eqBase"_s].toString() : QString());
            emit equalizerPresetsReceived(presets);
        }
        reply({{u"ok"_s, true}, {u"doc"_s, mine}, {u"eqPresets"_s, presets}});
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
            m_client->write(m_channel->seal(chunk));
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
    m_worker = QtConcurrent::run([=, this, selection = m_selectedFolders, playlists = m_selectedPlaylists,
                                  code = std::exchange(m_code, QString())] {
        runPrepare(m_host, folder, selection, playlists, code);
    });
}

void WifiSyncController::pair(const QString &code)
{
    if (m_busy)
        return;
    m_code = code.trimmed();
    prepare();
}

void WifiSyncController::lyricsEdited(const QString &songPath)
{
    const QFileInfo song(songPath);
    const QString rel = QDir(m_hooks.libraryFolder()).relativeFilePath(song.path() + u'/' + song.completeBaseName() + u".lrc"_s);
    if (P::safeRelativePath(rel).isEmpty())
        return; // in an extra folder, which is not synced
    QSettings settings;
    QStringList edited = settings.value(kEditedLyricsKey).toStringList();
    if (!edited.contains(rel))
        settings.setValue(kEditedLyricsKey, edited << rel);
}

QString WifiSyncController::connectTo(Link &link, const QString &host, const QString &code)
{
    enlargeBuffers(&link.socket);
    link.socket.connectToHost(host, port());
    if (!link.socket.waitForConnected(8000))
        return tr("Could not reach %1. Is \"Let phones sync\" on in grim. on the computer?").arg(host);
    const QJsonObject hello = link.request(
        {{u"cmd"_s, u"hello"_s}, {u"key"_s, QString::fromLatin1(link.channel.publicKey().toHex())}});
    if (!hello.value(u"ok"_s).toBool())
        return tr("Sync failed: %1").arg(hello.value(u"error"_s).toString());
    // Never without encryption, whatever the other side says it is.
    if (hello.value(u"v"_s).toInt() < P::kVersion
        || !link.channel.start(QByteArray::fromHex(hello.value(u"key"_s).toString().toLatin1()), true))
        return tr("Update grim. on the computer, then sync again.");
    link.wire = std::exchange(link.plain, {});
    link.computerId = hello.value(u"id"_s).toString();
    link.computerName = hello.value(u"name"_s).toString();
    return authenticate(link, code);
}

QString WifiSyncController::authenticate(Link &link, const QString &code)
{
    const QString id = ownId(u"sync/phonePairId"_s);
    QSettings settings;
    QVariantMap tokens = settings.value(kPairTokensKey).toMap();
    QString message = tr("Type the code shown in Settings → Sync to phone in grim. on the computer.");
    if (!code.isEmpty()) {
        const QJsonObject answer = link.request({{u"cmd"_s, u"pair"_s}, {u"id"_s, id}, {u"name"_s, phoneName()},
                                                 {u"code"_s, code}});
        if (answer.value(u"ok"_s).toBool()) {
            tokens.insert(link.computerId, answer.value(u"token"_s).toString());
            settings.setValue(kPairTokensKey, tokens);
            return {};
        }
        message = answer.value(u"error"_s).toString();
    } else if (const QString token = tokens.value(link.computerId).toString(); !token.isEmpty()) {
        const QJsonObject answer = link.request({{u"cmd"_s, u"auth"_s}, {u"id"_s, id},
                                                 {u"proof"_s, link.channel.proof(token, true)}});
        if (answer.value(u"ok"_s).toBool())
            return answer.value(u"proof"_s).toString() == link.channel.proof(token, false)
                ? QString() : tr("This is not the computer the phone was paired with.");
        if (link.socket.state() != QAbstractSocket::ConnectedState)
            return tr("Sync failed: %1").arg(link.socket.errorString());
    }
    QMetaObject::invokeMethod(this, [this, message] {
        if (!m_autoRun) // nobody is looking at the phone then
            emit pairingNeeded(message);
    }, Qt::QueuedConnection);
    return tr("Not paired with this computer.");
}

void WifiSyncController::sendEditedLyrics(Link &link, const QString &folder)
{
    for (const QString &rel : QSettings().value(kEditedLyricsKey).toStringList()) {
        QFile file(folder + u'/' + rel);
        const bool gone = !file.exists();
        if (!gone && (!file.open(QIODevice::ReadOnly)
                      || !link.request({{u"cmd"_s, u"lyrics"_s}, {u"p"_s, rel}, {u"text"_s, QString::fromUtf8(file.readAll())}})
                              .value(u"ok"_s).toBool()))
            continue; // stays on the list, and so on the phone
        QSettings settings;
        QStringList left = settings.value(kEditedLyricsKey).toStringList();
        left.removeAll(rel);
        settings.setValue(kEditedLyricsKey, left);
    }
}

void WifiSyncController::runPrepare(const QString &host, const QString &folder, const QStringList &selection,
                                    const QStringList &chosenPlaylists, const QString &code)
{
    Link link;
    if (const QString refused = connectTo(link, host, code); !refused.isEmpty())
        return report(refused, 0, true);
    sendEditedLyrics(link, folder);
    const QJsonObject answer = link.request({{u"cmd"_s, u"list"_s}});
    if (!answer.value(u"ok"_s).toBool())
        return report(tr("Sync failed: %1").arg(answer.value(u"error"_s).toString()), 0, true);
    const QJsonObject lists = link.request({{u"cmd"_s, u"meta"_s}}).value(u"doc"_s).toObject();
    link.request({{u"cmd"_s, u"done"_s}});
    link.socket.disconnectFromHost();

    Plan plan;
    plan.computerName = link.computerName;
    QHash<QString, QPair<qint64, qint64>> computer;
    QMap<QString, QPair<qint64, int>> folders; // top folder -> bytes, files (all of them, for the chooser)
    const QSet<QString> chosen(selection.cbegin(), selection.cend());
    int computerFiles = 0;
    // The computer's playlists, to choose from; `wanted`: the songs of the chosen ones.
    QHash<QString, qint64> sizes;
    for (const QJsonValue &v : answer.value(u"files"_s).toArray())
        sizes.insert(v[u"p"_s].toString(), v[u"s"_s].toInteger());
    QSet<QString> wanted; // without the extension, so a song's .lrc comes along
    const auto base = [](const QString &rel) { return rel.left(rel.lastIndexOf(u'.')); };
    const auto addPlaylist = [&](const QString &id, const QString &name, const QJsonArray &tracks) {
        // by name: chosen when the computer still sent no ids
        const bool chosenOne = chosenPlaylists.contains(id) || chosenPlaylists.contains(name);
        double bytes = 0;
        int files = 0;
        for (const QJsonValue &track : tracks) {
            const auto it = sizes.constFind(track.toString());
            if (it == sizes.cend())
                continue;
            bytes += it.value();
            ++files;
            if (chosenOne)
                wanted.insert(base(it.key()));
        }
        plan.playlists.append(QVariantMap{{u"id"_s, id}, {u"name"_s, name}, {u"bytes"_s, bytes}, {u"files"_s, files}});
    };
    addPlaylist(QString::fromLatin1(kFavorites), tr("Favorites"), lists.value(u"favorites"_s).toArray());
    for (const QJsonValue &v : lists.value(u"playlists"_s).toArray()) // older computers send no ids
        addPlaylist(v[u"uid"_s].toString(v[u"name"_s].toString()), v[u"name"_s].toString(), v[u"tracks"_s].toArray());
    const bool onlyPlaylists = chosen.isEmpty() && !chosenPlaylists.isEmpty();
    // Deleted on the computer, or it did not answer: that must not read as "keep no songs".
    if (!chosenPlaylists.isEmpty() && (lists.isEmpty() || (onlyPlaylists && wanted.isEmpty())))
        return report(tr("The chosen playlists have no songs on the computer. Choose the music again."), 0, true);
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
        }
        // Not chosen: not kept on the phone. Files at the top go with any chosen folder.
        const bool kept = onlyPlaylists ? false : chosen.isEmpty() || slash < 0 || chosen.contains(rel.left(slash));
        if (!kept && !wanted.contains(base(rel)))
            continue;
        computer.insert(rel, {size, f.value(u"m"_s).toInteger()});
    }
    for (auto it = folders.cbegin(); it != folders.cend(); ++it)
        plan.folders.append(QVariantMap{{u"name"_s, it.key()}, {u"bytes"_s, double(it.value().first)},
                                        {u"files"_s, it.value().second}});
    const auto phone = scan(folder);
    plan.computerFiles = computerFiles;
    plan.phoneFiles = int(phone.size());
    // Lyrics edited here that the computer did not take yet: neither replaced nor deleted.
    const QStringList editedLyrics = QSettings().value(kEditedLyricsKey).toStringList();
    QStringList updates;
    for (auto it = computer.cbegin(); it != computer.cend(); ++it) {
        const auto mine = phone.value(it.key(), {-1, 0});
        if (!P::needsSend(it.value().first, it.value().second, mine.first, mine.second)
            || (mine.first >= 0 && editedLyrics.contains(it.key())))
            continue;
        (mine.first < 0 ? plan.fetch : updates).append(it.key());
        plan.bytesNeeded += it.value().first - qMax<qint64>(0, mine.first);
    }
    plan.toAdd = int(plan.fetch.size());
    plan.fetch += updates;
    plan.synced = computer.keys();
    // keepLocal: only songs an earlier sync brought go. With no record yet (first sync with it on) none do.
    const QSettings settings;
    const bool keepLocal = settings.value(u"sync/keepLocal"_s).toBool();
    const QStringList list = settings.value(u"sync/files"_s).toStringList();
    const QSet<QString> fromSync(list.cbegin(), list.cend());
    // An empty list is a wrong or unmounted folder, not a request to wipe the phone.
    if (computerFiles > 0)
        for (auto it = phone.cbegin(); it != phone.cend(); ++it)
            if (!computer.contains(it.key()) && (!keepLocal || fromSync.contains(it.key()))
                && !editedLyrics.contains(it.key())) {
                plan.remove.append(it.key());
                plan.bytesFreed += it.value().first;
            }
    plan.bytesNeeded -= plan.bytesFreed;
    plan.remove.sort();
    plan.bytesFree = QStorageInfo(folder).bytesAvailable();

    QMetaObject::invokeMethod(this, [this, plan] {
        m_computerName = plan.computerName;
        m_computerFiles = plan.computerFiles;
        m_phoneFiles = plan.phoneFiles;
        m_toAdd = plan.toAdd;
        m_done = 0;
        m_fetch = plan.fetch;
        m_delete = plan.remove;
        m_synced = plan.synced;
        m_folders = plan.folders;
        m_playlists = plan.playlists;
        m_bytesNeeded = plan.bytesNeeded;
        m_bytesFree = plan.bytesFree;
        const bool autoRun = std::exchange(m_autoRun, false);
        m_withheld.clear();
        if (autoRun) { // nobody is watching: deletions wait for the user, who hears of each new set once
            m_withheld = std::exchange(m_delete, {});
            m_bytesNeeded += plan.bytesFreed;
            QSettings settings;
            if (!m_withheld.isEmpty() && settings.value(u"sync/askedDeletes"_s).toStringList() != m_withheld)
                emit deletesWaiting(int(m_withheld.size()));
            settings.setValue(u"sync/askedDeletes"_s, m_withheld);
        }
        m_prepared = true;
        m_busy = false;
        const bool upToDate = m_fetch.isEmpty() && m_delete.isEmpty();
        setStatus(upToDate ? tr("Up to date.") : QString());
        // Same songs: playlists, ratings and stats may still differ, and only sync() carries them.
        // A computer with no songs is a wrong or unmounted folder: leave the phone alone.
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
    // Held-back songs stay known as the computer's, but only those that were: keepLocal must spare the rest.
    const QStringList before = QSettings().value(u"sync/files"_s).toStringList();
    const QSet<QString> fromSync(before.cbegin(), before.cend());
    QStringList synced = m_synced;
    for (const QString &rel : std::as_const(m_withheld))
        if (fromSync.contains(rel))
            synced.append(rel);
    QSettings().setValue(u"sync/files"_s, synced); // kept even if the sync breaks off: the missing ones come next time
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
    QJsonObject meta = m_hooks.phoneMeta ? m_hooks.phoneMeta() : QJsonObject();
    meta.insert(u"eqPresets"_s, QSettings().value(kPresetsKey).toString());
    meta.insert(u"eqBase"_s, QSettings().value(kPresetsBaseKey).toString());
    const QStringList fromComputer = QSettings().value(PlaylistSync::kComputerPlaylistsKey).toStringList();
    const QVariantMap deletedAt = QSettings().value(PlaylistSync::kDeletedAtKey).toMap();
    m_worker = QtConcurrent::run([=, this] { runSync(m_host, folder, plan, stats, meta, deletedAt, fromComputer); });
}

void WifiSyncController::runSync(const QString &host, const QString &folder, const Plan &plan,
                                 const QByteArray &phoneStats, const QJsonObject &phoneMeta,
                                 const QVariantMap &deletedAt, const QStringList &fromComputer)
{
    Link link;
    if (const QString refused = connectTo(link, host, {}); !refused.isEmpty())
        return report(refused, 0, true);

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
        return link.send(get);
    };
    bool asked = !m_cancel && ask(0);
    for (qsizetype i = 0; asked; ++i) {
        const QString &rel = plan.fetch[i];
        asked = !m_cancel && ask(i + 1);
        const qreal mbps = clock.elapsed() > 1000 ? received / 1048576.0 / (clock.elapsed() / 1000.0) : 0;
        report(mbps > 0 ? tr("Downloading %1 (%2 MB/s)").arg(QFileInfo(rel).fileName()).arg(mbps, 0, 'f', 1)
                        : tr("Downloading %1").arg(QFileInfo(rel).fileName()),
               qreal(done) / steps, false, done);
        const QJsonObject head = link.readFrame();
        if (!head.value(u"ok"_s).toBool()) {
            if (link.socket.state() != QAbstractSocket::ConnectedState)
                return report(tr("Sync failed: %1").arg(link.socket.errorString()), 0, true);
            ++failed;
            ++done;
            continue;
        }
        const QFileInfo target(folder + u'/' + rel);
        QDir().mkpath(target.path());
        // Keeps the extension: Android's shared folders only take files their type allows.
        QFile part(partPath(rel));
        const qint64 offset = head.value(u"o"_s).toInteger();
        bool ok = part.open(offset > 0 ? QIODevice::Append : QIODevice::WriteOnly | QIODevice::Truncate);
        ok = ok && (offset <= 0 || part.size() == offset);
        for (qint64 left = head.value(u"s"_s).toInteger() - qMax<qint64>(offset, 0); left > 0;) {
            if (!link.fill(1)) {
                // Kept for the next sync to finish; hidden, so never shown as a half song.
                if (ok)
                    part.setFileTime(QDateTime::fromMSecsSinceEpoch(head.value(u"m"_s).toInteger()),
                                     QFileDevice::FileModificationTime);
                else
                    part.remove();
                part.close();
                return report(tr("Sync failed: %1").arg(link.socket.errorString()), 0, true);
            }
            const QByteArray chunk = link.take(qMin<qint64>(left, link.plain.size()));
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

    // A delete here must not take a playlist made on the computer since: look at its playlists first. No answer:
    // nothing is deleted.
    QJsonObject doc = phoneMeta;
    QJsonArray deletes;
    if (!deletedAt.isEmpty())
        if (const QJsonObject theirs = link.request({{u"cmd"_s, u"meta"_s}}).value(u"doc"_s).toObject(); !theirs.isEmpty())
            deletes = LibrarySidecar::deletesToSend(deletedAt, fromComputer, theirs.value(u"playlists"_s).toArray());
    doc.insert(u"deletedPlaylists"_s, deletes);
    const QJsonObject meta = link.request({{u"cmd"_s, u"meta"_s}, {u"doc"_s, doc}});
    const QJsonObject stats = phoneStats.isEmpty()
        ? QJsonObject() : link.request({{u"cmd"_s, u"stats"_s}, {u"doc"_s, QString::fromUtf8(phoneStats)}});
    link.request({{u"cmd"_s, u"done"_s}});
    link.socket.disconnectFromHost();
    QMetaObject::invokeMethod(this, [this, doc = meta.value(u"doc"_s).toObject(), phoneMeta,
                                     computerStats = stats.value(u"doc"_s).toString().toUtf8(),
                                     presets = meta.value(u"eqPresets"_s).toString()] {
        if (!doc.isEmpty())
            m_hooks.takeComputerMeta(doc, phoneMeta);
        if (!presets.isEmpty()) {
            QSettings settings;
            const QString now = settings.value(kPresetsKey).toString(); // maybe edited while the sync ran
            settings.setValue(kPresetsBaseKey, presets);
            emit equalizerPresetsReceived(
                PlaylistSync::mergePresets(presets, now, phoneMeta.value(u"eqPresets"_s).toString()));
        }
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
