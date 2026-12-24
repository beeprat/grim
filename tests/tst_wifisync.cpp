#include "controllers/WifiSyncController.h"
#include "core/LibraryDatabase.h"
#include "core/LibrarySidecar.h"
#include "core/PlaylistSync.h"
#include "core/WifiSyncChannel.h"
#include "core/WifiSyncProtocol.h"

#include <QJsonArray>
#include <QSignalSpy>
#include <QTcpServer>
#include <QTcpSocket>
#include <QTemporaryDir>
#include <QTest>
#include <QtEndian>

#include <memory>

using namespace Qt::StringLiterals;

// One device: a music folder, a library database, its settings and the controller, wired as in main.cpp.
struct Device
{
    QTemporaryDir music;
    QTemporaryDir data;
    LibraryDatabase db;
    std::unique_ptr<QSettings> settings;
    std::unique_ptr<WifiSyncController> sync;
    bool byName = false; // answers like 0.5.0, which knows no ids

    explicit Device(quint16 port)
    {
        db.open(data.filePath(u"library.sqlite"_s));
        settings = std::make_unique<QSettings>(data.filePath(u"settings.ini"_s), QSettings::IniFormat);
        WifiSyncController::Hooks hooks;
        hooks.libraryFolder = [this] { return music.path(); };
        hooks.computerMeta = [this] {
            QJsonObject doc = PlaylistSync::computerDoc(db, music.path(), *settings);
            return byName ? withoutIds(doc) : doc;
        };
        hooks.takePhoneMeta = [this](const QJsonObject &doc) {
            PlaylistSync::takePhone(db, byName ? withoutIds(doc) : doc, music.path(), *settings);
        };
        hooks.phoneMeta = [this] { return PlaylistSync::phoneDoc(db, music.path(), *settings); };
        hooks.takeComputerMeta = [this](const QJsonObject &doc, const QJsonObject &sent) {
            PlaylistSync::takeComputer(db, doc, sent, music.path(), *settings);
        };
        hooks.rescan = [] {};
        hooks.canAutoSync = [] { return true; };
        hooks.testPort = port;
        sync = std::make_unique<WifiSyncController>(hooks);
    }

    static QJsonObject withoutIds(QJsonObject doc)
    {
        QJsonArray playlists;
        for (const QJsonValue &value : doc.value(u"playlists"_s).toArray()) {
            QJsonObject playlist = value.toObject();
            for (const QString &key : {u"uid"_s, u"base"_s, u"baseName"_s})
                playlist.remove(key);
            playlists.append(playlist);
        }
        doc.insert(u"playlists"_s, playlists);
        doc.remove(u"computerId"_s);
        doc.remove(u"deletedIds"_s);
        return doc;
    }

    QString song(const QString &rel)
    {
        const QString path = LibrarySidecar::root(music.path()) + rel;
        QDir().mkpath(QFileInfo(path).path());
        QFile file(path);
        if (!file.exists() && file.open(QIODevice::WriteOnly))
            file.write(rel.toUtf8());
        return path;
    }
    QString path(const QString &rel) const { return LibrarySidecar::root(music.path()) + rel; }
    bool has(const QString &rel) const { return QFile::exists(path(rel)); }

    Playlist find(const QString &name) const
    {
        for (const Playlist &playlist : db.playlists())
            if (playlist.name == name)
                return playlist;
        return {};
    }
    QStringList names() const
    {
        QStringList names;
        for (const Playlist &playlist : db.playlists())
            names.append(playlist.name);
        return names;
    }
    qint64 make(const QString &name, const QStringList &rels)
    {
        PlaylistSync::unmarkDeleted(*settings, Playlist{.name = name});
        QStringList paths;
        for (const QString &rel : rels)
            paths.append(path(rel));
        return db.createPlaylist(name, paths);
    }
    void remove(const QString &name)
    {
        const Playlist playlist = find(name);
        db.deletePlaylist(playlist.id);
        PlaylistSync::markDeleted(*settings, playlist);
    }
    void rename(const QString &name, const QString &to)
    {
        db.renamePlaylist(find(name).id, to);
        PlaylistSync::markDeleted(*settings, Playlist{.name = name});
        PlaylistSync::unmarkDeleted(*settings, Playlist{.name = to});
    }
};

// The other end of a connection to the computer, by hand.
struct Peer
{
    QTcpSocket socket;
    WifiSyncChannel channel;

    explicit Peer(quint16 port) { socket.connectToHost(QHostAddress::LocalHost, port); }

    QJsonObject ask(const QJsonObject &message)
    {
        const QByteArray sent = WifiSyncProtocol::frame(message);
        socket.write(channel.started() ? channel.seal(sent) : sent);
        QByteArray wire, data;
        const auto complete = [&] {
            wire += socket.readAll();
            if (!channel.started())
                data = wire;
            else if (!channel.open(wire, data))
                return false;
            return data.size() >= 4 && data.size() >= 4 + qFromBigEndian<qint32>(data.constData());
        };
        return QTest::qWaitFor(complete, 5000) ? QJsonDocument::fromJson(data.mid(4)).object() : QJsonObject();
    }

    bool hello()
    {
        const QJsonObject answer =
            ask({{u"cmd"_s, u"hello"_s}, {u"key"_s, QString::fromLatin1(channel.publicKey().toHex())}});
        return channel.start(QByteArray::fromHex(answer.value(u"key"_s).toString().toLatin1()), true);
    }

    bool hungUp()
    {
        return QTest::qWaitFor([this] { return socket.state() == QAbstractSocket::UnconnectedState; }, 5000);
    }
};

class TestWifiSync : public QObject
{
    Q_OBJECT

    quint16 m_port = 0;
    QTemporaryDir m_settings;
    std::unique_ptr<Device> computer;
    std::unique_ptr<Device> phone;

    // Prepare, then Sync: the whole thing over a real connection.
    bool run()
    {
        // The controller reads these from the app's settings, which in grim. are the phone's.
        for (const char *key : {PlaylistSync::kComputerPlaylistsKey, PlaylistSync::kDeletedAtKey})
            QSettings().setValue(key, phone->settings->value(key));
        QSignalSpy finished(phone->sync.get(), &WifiSyncController::syncFinished);
        phone->sync->prepare();
        if (!QTest::qWaitFor([&] { return !phone->sync->busy() || phone->sync->syncing(); }, 15000))
            return false;
        if (phone->sync->prepared())
            phone->sync->sync();
        if (!QTest::qWaitFor([&] { return !phone->sync->busy(); }, 15000))
            return false;
        QTest::qWait(2); // changes made next get a later time
        return finished.size() == 1 && finished.first().first().toString() == u"Synced."_s;
    }

    // Whether the computer let the phone in.
    bool pairWith(const QString &code)
    {
        QSignalSpy refused(phone->sync.get(), &WifiSyncController::pairingNeeded);
        phone->sync->pair(code);
        return QTest::qWaitFor([&] { return !phone->sync->busy(); }, 15000) && refused.isEmpty()
            && phone->sync->computerFiles() >= 0;
    }

private slots:
    void initTestCase()
    {
        QCoreApplication::setOrganizationName(u"grim-test"_s); // never the real app's settings
        QCoreApplication::setApplicationName(u"tst_wifisync"_s);
        QSettings::setDefaultFormat(QSettings::IniFormat);
        QSettings::setPath(QSettings::IniFormat, QSettings::UserScope, m_settings.path());
    }

    void init()
    {
        QSettings().clear();
        QTcpServer free;
        QVERIFY(free.listen(QHostAddress::LocalHost));
        m_port = free.serverPort();
        QVERIFY(m_port != 52741); // a running grim.
        free.close();
        computer = std::make_unique<Device>(m_port);
        phone = std::make_unique<Device>(m_port);
        computer->sync->setServing(true);
        QVERIFY(computer->sync->serving());
        phone->sync->setHost(u"127.0.0.1"_s);
        for (const QString &rel : {u"A/1.mp3"_s, u"A/1.lrc"_s, u"A/2.mp3"_s, u"B/3.mp3"_s})
            computer->song(rel);
        QVERIFY(pairWith(computer->sync->pairingCode()));
    }

    void cleanup()
    {
        phone.reset();
        computer.reset();
    }

    void pairing()
    {
        QCOMPARE(computer->sync->pairedPhones().size(), 1);
        const QString used = computer->sync->pairingCode();
        QVERIFY(run()); // the stored token is enough now
        // Taken off the computer's list: shut out, songs stay.
        computer->sync->unpair(computer->sync->pairedPhones().first().toMap().value(u"id"_s).toString());
        QSignalSpy asked(phone->sync.get(), &WifiSyncController::pairingNeeded);
        QVERIFY(!run());
        QCOMPARE(asked.size(), 1);
        QVERIFY(phone->has(u"A/1.mp3"_s));
        // Five wrong codes, then even the right one is refused until the user asks for another.
        const QString code = computer->sync->pairingCode();
        const QString wrong = code == u"000000"_s ? u"000001"_s : u"000000"_s;
        for (int i = 0; i < 5; ++i)
            QVERIFY(!pairWith(wrong));
        QVERIFY(computer->sync->pairingCode().isEmpty());
        QVERIFY(!pairWith(code));
        computer->sync->newPairingCode();
        QVERIFY(pairWith(computer->sync->pairingCode()));
        QVERIFY(used == code || run());
    }

    // Anyone on the network who is not paired: hello answers, nothing else does.
    void strangers()
    {
        const QString id = computer->sync->pairedPhones().first().toMap().value(u"id"_s).toString();
        {
            Peer old(m_port); // a phone from before encryption: told to update, and nothing without a hello
            for (const QString &cmd : {u"hello"_s, u"list"_s, u"auth"_s, u"pair"_s}) {
                const QJsonObject answer = old.ask({{u"cmd"_s, cmd}, {u"id"_s, id}, {u"proof"_s, QString()},
                                                    {u"code"_s, computer->sync->pairingCode()}});
                QVERIFY2(answer.value(u"error"_s).toString().startsWith(u"Update grim."_s) && answer.size() == 1, qPrintable(cmd));
            }
            // Dropped by the server, so the next one does not find the only place taken.
            old.socket.write(QByteArray::fromHex("00100000"));
            QVERIFY(old.hungUp());
        }
        {
            Peer peer(m_port);
            QVERIFY(peer.hello());
            QVERIFY(peer.ask({{u"cmd"_s, u"auth"_s}, {u"id"_s, id}, {u"proof"_s, u"0"_s}}).contains(u"error"_s));
            QVERIFY(peer.ask({{u"cmd"_s, u"auth"_s}, {u"id"_s, u"new"_s}, {u"proof"_s, peer.channel.proof({}, true)}})
                        .contains(u"error"_s));
            for (const QString &cmd : {u"list"_s, u"get"_s, u"meta"_s, u"stats"_s, u"lyrics"_s, u"done"_s}) {
                const QJsonObject answer = peer.ask({{u"cmd"_s, cmd}, {u"p"_s, u"A/1.mp3"_s}});
                QVERIFY2(answer.contains(u"error"_s) && answer.size() == 1, qPrintable(cmd));
            }
            peer.socket.write(peer.channel.seal(QByteArray::fromHex("00100000"))); // a large frame from a stranger
            QVERIFY(peer.hungUp());
        }
        {
            Peer peer(m_port); // unencrypted after the hello
            QVERIFY(peer.hello());
            peer.socket.write(WifiSyncProtocol::frame({{u"cmd"_s, u"list"_s}, {u"p"_s, u"A/1.mp3"_s}}).repeated(2));
            QVERIFY(peer.hungUp());
        }
        {
            Peer peer(m_port); // a second hello, to change the keys
            QVERIFY(peer.hello());
            peer.socket.write(peer.channel.seal(WifiSyncProtocol::frame({{u"cmd"_s, u"hello"_s}})));
            QVERIFY(peer.hungUp());
        }
        QVERIFY(run()); // the paired phone still gets in
    }

    // Something answering in the computer's place: the phone sends it nothing past the first proof.
    void fakeComputer_data()
    {
        QTest::addColumn<int>("version");
        QTest::addColumn<bool>("key");
        QTest::addColumn<bool>("echo"); // the phone's own proof sent back, else a made-up one
        QTest::addColumn<QStringList>("asked");
        QTest::newRow("old") << 2 << false << false << QStringList{u"hello"_s};
        QTest::newRow("noKey") << 4 << false << false << QStringList{u"hello"_s};
        QTest::newRow("downgrade") << 3 << true << false << QStringList{u"hello"_s};
        QTest::newRow("noToken") << 4 << true << false << QStringList{u"hello"_s, u"auth"_s};
        QTest::newRow("echo") << 4 << true << true << QStringList{u"hello"_s, u"auth"_s};
    }

    void fakeComputer()
    {
        QFETCH(int, version);
        QFETCH(bool, key);
        QFETCH(bool, echo);
        QFETCH(QStringList, asked);
        const QString id = QSettings().value(u"sync/computerPairId"_s).toString();
        QVERIFY(!id.isEmpty());
        computer->sync->setServing(false);
        QTcpServer server;
        QVERIFY2(server.listen(QHostAddress::LocalHost, m_port), qPrintable(server.errorString()));
        WifiSyncChannel channel;
        QStringList commands;
        connect(&server, &QTcpServer::newConnection, &server, [&] {
            QTcpSocket *socket = server.nextPendingConnection();
            connect(socket, &QTcpSocket::readyRead, &server, [&, socket] {
                QByteArray wire = socket->readAll();
                QByteArray data = wire;
                if (channel.started()) {
                    data.clear();
                    QVERIFY(channel.open(wire, data));
                }
                const QJsonObject message = QJsonDocument::fromJson(data.mid(4)).object();
                commands.append(message.value(u"cmd"_s).toString());
                QJsonObject answer{{u"ok"_s, true}};
                if (commands.last() == u"hello"_s) {
                    answer.insert(u"v"_s, version);
                    answer.insert(u"id"_s, id);
                    if (key)
                        answer.insert(u"key"_s, QString::fromLatin1(channel.publicKey().toHex()));
                    socket->write(WifiSyncProtocol::frame(answer));
                    if (key)
                        channel.start(QByteArray::fromHex(message.value(u"key"_s).toString().toLatin1()), false);
                    return;
                }
                answer.insert(u"proof"_s, echo ? message.value(u"proof"_s).toString() : u"0"_s);
                socket->write(channel.seal(WifiSyncProtocol::frame(answer)));
            });
        });
        phone->sync->prepare();
        QVERIFY(QTest::qWaitFor([&] { return !phone->sync->busy(); }, 15000));
        QVERIFY(!phone->sync->prepared());
        QCOMPARE(commands, asked);
    }

    void autoSyncAsksBeforeDeleting()
    {
        QVERIFY(run());
        QFile::remove(computer->path(u"B/3.mp3"_s));
        computer->song(u"B/4.mp3"_s);
        phone->song(u"Mine/local.mp3"_s); // never on the computer
        phone->sync->setAutoSync(true);
        QSignalSpy waiting(phone->sync.get(), &WifiSyncController::deletesWaiting);
        const auto autoSync = [&] {
            QSignalSpy finished(phone->sync.get(), &WifiSyncController::syncFinished);
            phone->sync->autoCheck();
            return finished.wait(15000);
        };
        QVERIFY(autoSync());
        QVERIFY(phone->has(u"B/4.mp3"_s) && phone->has(u"B/3.mp3"_s));
        QCOMPARE(waiting.size(), 1);
        QCOMPARE(waiting.first().first().toInt(), 2);
        QVERIFY(autoSync());
        QCOMPARE(waiting.size(), 1); // the same songs: said once
        phone->sync->setKeepLocal(true); // still known as the computer's
        QVERIFY(run()); // the user's own Sync deletes
        QVERIFY(!phone->has(u"B/3.mp3"_s));
        QVERIFY(phone->has(u"Mine/local.mp3"_s));
    }

    void editedLyrics()
    {
        QVERIFY(run());
        const auto edit = [&](const QString &song, const QByteArray &text) {
            QFile lrc(phone->path(song + u".lrc"_s));
            QVERIFY(lrc.open(QIODevice::WriteOnly));
            lrc.write(text);
            lrc.close();
            phone->sync->lyricsEdited(phone->path(song + u".mp3"_s));
        };
        const auto read = [](const QString &path) {
            QFile file(path);
            return file.open(QIODevice::ReadOnly) ? file.readAll() : QByteArray();
        };
        edit(u"A/1"_s, "changed"); // replaces the computer's
        edit(u"A/2"_s, "new"); // the computer has none: must not count as a file to delete
        QVERIFY(run());
        for (Device *device : {computer.get(), phone.get()}) {
            QCOMPARE(read(device->path(u"A/1.lrc"_s)), QByteArray("changed"));
            QCOMPARE(read(device->path(u"A/2.lrc"_s)), QByteArray("new"));
        }
    }

    void songsAndPlaylists()
    {
        computer->make(u"Mix"_s, {u"A/1.mp3"_s, u"B/3.mp3"_s});
        computer->db.setFavorite(computer->path(u"A/2.mp3"_s), true);
        phone->song(u"Old/gone.mp3"_s); // not on the computer: goes
        QVERIFY(run());
        QVERIFY(phone->has(u"A/1.mp3"_s) && phone->has(u"A/1.lrc"_s) && phone->has(u"B/3.mp3"_s));
        QVERIFY(!phone->has(u"Old/gone.mp3"_s));
        QCOMPARE(phone->names(), QStringList{u"Mix"_s});
        QCOMPARE(phone->db.playlistTracks(phone->find(u"Mix"_s).id),
                 (QStringList{phone->path(u"A/1.mp3"_s), phone->path(u"B/3.mp3"_s)}));
        QVERIFY(phone->db.isFavorite(phone->path(u"A/2.mp3"_s)));
        QCOMPARE(computer->names(), QStringList{u"Mix"_s});

        // Changes travel both ways, whichever side made the playlist; a phone-made one arrives.
        computer->db.addToPlaylist(computer->find(u"Mix"_s).id, {computer->path(u"A/2.mp3"_s)});
        phone->make(u"Phone"_s, {u"A/1.mp3"_s});
        QVERIFY(run());
        QCOMPARE(phone->find(u"Mix"_s).trackCount, 3);
        QCOMPARE(computer->names(), (QStringList{u"Mix"_s, u"Phone"_s}));
        phone->db.removeFromPlaylist(phone->find(u"Mix"_s).id, 0);
        QVERIFY(run());
        QCOMPARE(computer->find(u"Mix"_s).trackCount, 2);
    }

    void keepLocal()
    {
        phone->sync->setKeepLocal(true);
        phone->song(u"Mine/local.mp3"_s); // put on the phone some other way
        QVERIFY(run());
        QVERIFY(phone->has(u"Mine/local.mp3"_s) && phone->has(u"B/3.mp3"_s));
        QFile::remove(computer->path(u"B/3.mp3"_s)); // a synced song gone from the computer still goes
        QVERIFY(run());
        QVERIFY(phone->has(u"Mine/local.mp3"_s) && !phone->has(u"B/3.mp3"_s));
        phone->sync->setKeepLocal(false);
        QVERIFY(run());
        QVERIFY(!phone->has(u"Mine/local.mp3"_s));
    }

    void clocksDoNotMatter()
    {
        computer->make(u"Mix"_s, {u"A/1.mp3"_s});
        QVERIFY(run());
        // The phone's clock is an hour behind: its change still counts, the computer made none.
        const Playlist mix = phone->find(u"Mix"_s);
        phone->db.setPlaylistTracks(mix.id, {phone->path(u"B/3.mp3"_s)}, mix.modifiedAt - 3600 * 1000);
        QVERIFY(run());
        QCOMPARE(computer->db.playlistTracks(computer->find(u"Mix"_s).id), QStringList{computer->path(u"B/3.mp3"_s)});
        QCOMPARE(phone->db.playlistTracks(phone->find(u"Mix"_s).id), QStringList{phone->path(u"B/3.mp3"_s)});
    }

    void renames()
    {
        computer->make(u"One"_s, {u"A/1.mp3"_s});
        computer->make(u"Two"_s, {u"A/2.mp3"_s});
        QVERIFY(run());
        phone->rename(u"One"_s, u"Uno"_s);
        computer->rename(u"Two"_s, u"Dos"_s);
        computer->db.addToPlaylist(computer->find(u"One"_s).id, {computer->path(u"B/3.mp3"_s)}); // both survive
        QVERIFY(run());
        QCOMPARE(computer->names(), (QStringList{u"Dos"_s, u"Uno"_s}));
        QCOMPARE(phone->names(), (QStringList{u"Dos"_s, u"Uno"_s}));
        QCOMPARE(phone->find(u"Uno"_s).trackCount, 2);
    }

    void deletes()
    {
        for (const QString &name : {u"On phone"_s, u"On pc"_s, u"Changed"_s})
            computer->make(name, {u"A/1.mp3"_s});
        QVERIFY(run());
        phone->remove(u"On phone"_s);
        phone->remove(u"Changed"_s);
        computer->remove(u"On pc"_s);
        computer->db.addToPlaylist(computer->find(u"Changed"_s).id, {computer->path(u"A/2.mp3"_s)}); // beats the delete
        QVERIFY(run());
        QCOMPARE(computer->names(), QStringList{u"Changed"_s});
        QCOMPARE(phone->names(), QStringList{u"Changed"_s});

        // The name of a deleted playlist is free again on either side.
        computer->make(u"On phone"_s, {u"A/2.mp3"_s});
        phone->make(u"On pc"_s, {u"B/3.mp3"_s});
        QVERIFY(run());
        QCOMPARE(computer->names(), (QStringList{u"Changed"_s, u"On pc"_s, u"On phone"_s}));
        QCOMPARE(phone->names(), computer->names());
    }

    void undoneDelete()
    {
        const auto remove = [this](Playlist playlist) {
            phone->remove(playlist.name);
            return playlist;
        };
        const auto undo = [this](Playlist playlist) { // as PlaylistController::undoDelete
            if (!PlaylistSync::unmarkDeleted(*phone->settings, playlist)) {
                playlist.syncedName.clear();
                playlist.syncedAt = 0;
            }
            return phone->db.restorePlaylist(playlist, {phone->path(u"A/1.mp3"_s)});
        };
        computer->make(u"Mix"_s, {u"A/1.mp3"_s});
        QVERIFY(run());
        const Playlist mix = phone->find(u"Mix"_s);
        QCOMPARE(undo(remove(mix)), mix.id);
        QVERIFY(run());
        QCOMPARE(computer->names(), QStringList{u"Mix"_s});
        remove(mix);
        QVERIFY(run()); // the computer deletes it too
        QCOMPARE(computer->names(), QStringList{});
        undo(mix);
        QVERIFY(run());
        QCOMPARE(computer->names(), QStringList{u"Mix"_s});
        QCOMPARE(phone->names(), QStringList{u"Mix"_s});
    }

    void olderComputer()
    {
        computer->byName = true;
        computer->make(u"Mix"_s, {u"A/1.mp3"_s});
        computer->make(u"Gone"_s, {u"A/1.mp3"_s});
        QVERIFY(run());
        phone->remove(u"Gone"_s);
        phone->make(u"Phone"_s, {u"A/2.mp3"_s});
        computer->make(u"New"_s, {u"B/3.mp3"_s});
        QVERIFY(run());
        QCOMPARE(computer->names(), (QStringList{u"Mix"_s, u"New"_s, u"Phone"_s}));
        QCOMPARE(phone->names(), computer->names());

        // The computer updates: the first sync by id pairs them by name and still knows what was deleted.
        computer->byName = false;
        computer->remove(u"Mix"_s);
        phone->remove(u"New"_s);
        QVERIFY(run());
        QCOMPARE(computer->names(), QStringList{u"Phone"_s});
        QCOMPARE(phone->names(), QStringList{u"Phone"_s});
        QCOMPARE(phone->find(u"Phone"_s).uid, computer->find(u"Phone"_s).uid);
        phone->rename(u"Phone"_s, u"Mobile"_s);
        QVERIFY(run());
        QCOMPARE(computer->names(), QStringList{u"Mobile"_s});
    }

    void anotherComputer()
    {
        computer->make(u"Mix"_s, {u"A/1.mp3"_s});
        QVERIFY(run());
        phone->make(u"Own"_s, {u"A/1.mp3"_s});
        // Same address, another library (or this one made anew): nothing on the phone counts as deleted there.
        computer.reset();
        computer = std::make_unique<Device>(m_port);
        computer->sync->setServing(true);
        computer->song(u"A/1.mp3"_s);
        computer->make(u"Mix"_s, {u"A/1.mp3"_s});
        computer->make(u"Theirs"_s, {u"A/1.mp3"_s});
        QVERIFY(run());
        QCOMPARE(computer->names(), (QStringList{u"Mix"_s, u"Own"_s, u"Theirs"_s}));
        QCOMPARE(phone->names(), computer->names());
    }

    void chosenPlaylists()
    {
        computer->make(u"Mix"_s, {u"A/1.mp3"_s});
        computer->make(u"Other"_s, {u"B/3.mp3"_s});
        phone->sync->setSelectedPlaylists({computer->find(u"Mix"_s).uid});
        QVERIFY(run());
        QVERIFY(phone->has(u"A/1.mp3"_s) && phone->has(u"A/1.lrc"_s));
        QVERIFY(!phone->has(u"A/2.mp3"_s) && !phone->has(u"B/3.mp3"_s));
        QCOMPARE(phone->sync->playlists().size(), 3); // Favorites, Mix, Other

        phone->sync->setSelectedFolders({u"B"_s}); // both
        QVERIFY(run());
        QVERIFY(phone->has(u"A/1.mp3"_s) && phone->has(u"B/3.mp3"_s) && !phone->has(u"A/2.mp3"_s));
        QCOMPARE(computer->find(u"Other"_s).trackCount, 1); // songs missing on the phone stay in the computer's lists

        // The only chosen playlist is gone: that must not empty the phone.
        phone->sync->setSelectedFolders({});
        computer->remove(u"Mix"_s);
        QVERIFY(!run());
        QVERIFY(phone->has(u"A/1.mp3"_s));
    }

    void presets()
    {
        const auto json = [](const QString &names) { // "a1 b2": preset a with gains 1, ...
            QJsonArray presets;
            for (const QString &entry : names.split(u' ', Qt::SkipEmptyParts)) {
                QJsonArray gains;
                for (int i = 0; i < 16; ++i)
                    gains.append(entry.mid(1).toInt());
                presets.append(QJsonObject{{u"name"_s, entry.left(1)}, {u"gains"_s, gains}});
            }
            return QString::fromUtf8(QJsonDocument(presets).toJson(QJsonDocument::Compact));
        };
        const auto merge = [&](const QString &pc, const QString &phone, const QString &base) {
            return PlaylistSync::mergePresets(json(pc), json(phone), json(base));
        };
        QCOMPARE(merge(u"a1"_s, u"b1"_s, {}), json(u"a1 b1"_s)); // first time: joined
        QCOMPARE(merge(u"a1 b1"_s, u"a1"_s, u"a1 b1"_s), json(u"a1"_s)); // deleted on the phone
        QCOMPARE(merge(u"a1"_s, u"a1 b1"_s, u"a1 b1"_s), json(u"a1"_s)); // deleted on the computer
        QCOMPARE(merge(u"a1"_s, u"c1"_s, u"a1"_s), json(u"c1"_s)); // renamed
        QCOMPARE(merge(u"a2"_s, {}, u"a1"_s), json(u"a2"_s)); // a change beats a delete
        QCOMPARE(merge(u"a2"_s, u"a1"_s, u"a1"_s), json(u"a2"_s));
        QCOMPARE(merge(u"a2"_s, u"a3"_s, u"a1"_s), json(u"a3"_s));
    }
};

QTEST_GUILESS_MAIN(TestWifiSync)
#include "tst_wifisync.moc"
