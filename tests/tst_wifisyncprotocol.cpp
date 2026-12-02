#include "core/WifiSyncProtocol.h"

#include <QJsonDocument>
#include <QTest>
#include <QtEndian>

using namespace Qt::StringLiterals;

class TestWifiSyncProtocol : public QObject
{
    Q_OBJECT

private slots:
    void safeRelativePath()
    {
        QCOMPARE(WifiSyncProtocol::safeRelativePath(u"Artist/Album/01 Song.flac"_s), u"Artist/Album/01 Song.flac"_s);
        QCOMPARE(WifiSyncProtocol::safeRelativePath(u"Artist\\Song.mp3"_s), u"Artist/Song.mp3"_s);
        QVERIFY(WifiSyncProtocol::safeRelativePath(u"../evil.mp3"_s).isEmpty());
        QVERIFY(WifiSyncProtocol::safeRelativePath(u"a/../../evil.mp3"_s).isEmpty());
        QVERIFY(WifiSyncProtocol::safeRelativePath(u"/etc/evil.mp3"_s).isEmpty());
        QVERIFY(WifiSyncProtocol::safeRelativePath(u"C:/evil.mp3"_s).isEmpty());
        QVERIFY(WifiSyncProtocol::safeRelativePath(u"a//b.mp3"_s).isEmpty());
        QVERIFY(WifiSyncProtocol::safeRelativePath(QString()).isEmpty());
    }

    void announcement()
    {
        QCOMPARE(WifiSyncProtocol::announcedName(WifiSyncProtocol::announcement(u"DESKTOP-1"_s)), u"DESKTOP-1"_s);
        QCOMPARE(WifiSyncProtocol::announcedName("grim-sync\n"), u"Computer"_s);
        QVERIFY(WifiSyncProtocol::announcedName("grim-sync?").isEmpty());
        QVERIFY(WifiSyncProtocol::announcedName(QByteArray("grim-sync\n") + QByteArray(400, 'x')).isEmpty());
    }

    void isSynced()
    {
        QVERIFY(WifiSyncProtocol::isSynced(u"A/b.flac"_s));
        QVERIFY(WifiSyncProtocol::isSynced(u"A/b.LRC"_s));
        QVERIFY(!WifiSyncProtocol::isSynced(u"A/cover.jpg"_s));
        QVERIFY(!WifiSyncProtocol::isSynced(u".grim-library.json"_s));
        QVERIFY(!WifiSyncProtocol::isSynced(u"A/b.converting.m4a"_s));
        QVERIFY(!WifiSyncProtocol::isSynced(u"A/b.part.flac"_s));
    }

    void needsSend()
    {
        QVERIFY(WifiSyncProtocol::needsSend(10, 1000, -1, 0));     // missing
        QVERIFY(WifiSyncProtocol::needsSend(10, 1000, 11, 1000));  // other size
        QVERIFY(WifiSyncProtocol::needsSend(10, 9000, 10, 1000));  // newer
        QVERIFY(!WifiSyncProtocol::needsSend(10, 2500, 10, 1000)); // within rounding
        QVERIFY(!WifiSyncProtocol::needsSend(10, 1000, 10, 5000)); // phone newer
    }

    void frame()
    {
        const QByteArray f = WifiSyncProtocol::frame({{u"cmd"_s, u"list"_s}});
        QCOMPARE(qFromBigEndian<quint32>(f.constData()), quint32(f.size() - 4));
        QCOMPARE(QJsonDocument::fromJson(f.mid(4)).object().value(u"cmd"_s).toString(), u"list"_s);
    }
};

QTEST_GUILESS_MAIN(TestWifiSyncProtocol)
#include "tst_wifisyncprotocol.moc"
