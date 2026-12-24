#include "core/WifiSyncChannel.h"

#include <QTest>

class TestWifiSyncChannel : public QObject
{
    Q_OBJECT

    static void connect(WifiSyncChannel &phone, WifiSyncChannel &computer)
    {
        QVERIFY(phone.start(computer.publicKey(), true));
        QVERIFY(computer.start(phone.publicKey(), false));
    }

private slots:
    void roundTrip()
    {
        WifiSyncChannel phone, computer;
        connect(phone, computer);
        const QByteArray big(3 * WifiSyncChannel::kMaxRecord + 7, 'x');
        QByteArray wire = phone.seal("hello");
        wire += phone.seal(big);
        QVERIFY(!wire.contains("hello"));
        // In pieces, as TCP may deliver it.
        QByteArray pending, plain;
        for (qsizetype at = 0; at < wire.size(); at += 1000) {
            pending += wire.mid(at, 1000);
            QVERIFY(computer.open(pending, plain));
        }
        QCOMPARE(plain, "hello" + big);
        QVERIFY(pending.isEmpty());
        // And back, with the other key.
        plain.clear();
        wire = computer.seal("hello");
        QVERIFY(phone.open(wire, plain));
        QCOMPARE(plain, "hello");
    }

    void tampering()
    {
        const auto refused = [](auto change) {
            WifiSyncChannel phone, computer;
            connect(phone, computer);
            QByteArray first = phone.seal("first"), second = phone.seal("other"), plain;
            QByteArray wire = change(first, second);
            return !computer.open(wire, plain);
        };
        QVERIFY(!refused([](const QByteArray &a, const QByteArray &b) { return a + b; }));
        QVERIFY(refused([](const QByteArray &a, const QByteArray &b) { return b + a; }));
        QVERIFY(refused([](const QByteArray &a, const QByteArray &) { return a + a; }));
        QVERIFY(refused([](const QByteArray &, const QByteArray &b) { return b; }));
        QVERIFY(refused([](QByteArray a, const QByteArray &) { a[4] = char(a[4] ^ 1); return a; }));
        QVERIFY(refused([](const QByteArray &, const QByteArray &) { return QByteArray("{\"cmd\":\"list\"}"); }));
    }

    void proofs()
    {
        WifiSyncChannel phone, computer, middle, other;
        connect(phone, computer);
        const QString token = QStringLiteral("token");
        QCOMPARE(phone.proof(token, true), computer.proof(token, true));
        QVERIFY(phone.proof(token, true) != phone.proof(token, false));
        QVERIFY(phone.proof(token, true) != phone.proof(QStringLiteral("other"), true));
        connect(other, middle); // another connection, so another session
        QVERIFY(other.proof(token, true) != phone.proof(token, true));
        QVERIFY(!WifiSyncChannel().start("short", true));
    }
};

QTEST_APPLESS_MAIN(TestWifiSyncChannel)
#include "tst_wifisyncchannel.moc"
