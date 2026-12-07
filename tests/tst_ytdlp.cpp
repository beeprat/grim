#include "core/YtDlp.h"

#include <QTest>

using namespace Qt::StringLiterals;

class TestYtDlp : public QObject
{
    Q_OBJECT

private slots:
    void isYoutubeUrl()
    {
        QVERIFY(YtDlp::isYoutubeUrl(u"https://www.youtube.com/watch?v=dQw4w9WgXcQ"_s));
        QVERIFY(YtDlp::isYoutubeUrl(u"  https://youtu.be/dQw4w9WgXcQ?si=x "_s));
        QVERIFY(YtDlp::isYoutubeUrl(u"https://music.youtube.com/watch?v=abc&list=RD"_s));
        QVERIFY(YtDlp::isYoutubeUrl(u"https://m.youtube.com/shorts/abc"_s));
        QVERIFY(!YtDlp::isYoutubeUrl(u"https://youtu.be/"_s));
        QVERIFY(!YtDlp::isYoutubeUrl(u"https://www.youtube.com/@channel"_s));
        QVERIFY(!YtDlp::isYoutubeUrl(u"https://notyoutube.com/watch?v=x"_s));
        QVERIFY(!YtDlp::isYoutubeUrl(u"Daft Punk"_s));
        QVERIFY(!YtDlp::isYoutubeUrl(u"file:///watch"_s));
    }

    void playlists()
    {
        QVERIFY(YtDlp::isYoutubeUrl(u"https://www.youtube.com/playlist?list=PL123"_s));
        QVERIFY(YtDlp::isPlaylistUrl(u"https://music.youtube.com/playlist?list=OLAK5uy"_s));
        QVERIFY(!YtDlp::isPlaylistUrl(u"https://www.youtube.com/watch?v=abc&list=PL123"_s));
        QVERIFY(!YtDlp::isPlaylistUrl(u"https://www.youtube.com/playlist"_s));
        QString title;
        QString video;
        QVERIFY(YtDlp::parsePlaylistLine("My Mix\tdQw4w9WgXcQ\r\n", &title, &video));
        QCOMPARE(title, u"My Mix"_s);
        QCOMPARE(video, u"https://www.youtube.com/watch?v=dQw4w9WgXcQ"_s);
        QVERIFY(YtDlp::parsePlaylistLine("NA\tdQw4w9WgXcQ", &title, &video));
        QVERIFY(title.isEmpty());
        QVERIFY(YtDlp::parsePlaylistLine("\tdQw4w9WgXcQ", &title, &video));
        QVERIFY(!YtDlp::parsePlaylistLine("WARNING: something", &title, &video));
        QVERIFY(!YtDlp::parsePlaylistLine("x\tbad id!", &title, &video));
    }

    void sha256For()
    {
        const QByteArray hash(64, 'a');
        const QByteArray sums = QByteArray(64, 'b') + "  yt-dlp\n" + hash + "  yt-dlp.exe\n" + QByteArray(64, 'c')
                                + " *yt-dlp_linux\r\n";
        QCOMPARE(YtDlp::sha256For(sums, u"yt-dlp.exe"_s), hash);
        QCOMPARE(YtDlp::sha256For(sums, u"yt-dlp_linux"_s), QByteArray(64, 'c'));
        QVERIFY(YtDlp::sha256For(sums, u"yt-dlp_macos"_s).isEmpty());
        QVERIFY(YtDlp::sha256For("short  yt-dlp.exe", u"yt-dlp.exe"_s).isEmpty());
    }

    void progressOf()
    {
        QCOMPARE(YtDlp::progressOf(" 42.5%"), 0.425);
        QCOMPARE(YtDlp::progressOf("100.0%"), 1.0);
        QCOMPARE(YtDlp::progressOf("C:/Music/abc.m4a"), -1.0);
    }
};

QTEST_GUILESS_MAIN(TestYtDlp)
#include "tst_ytdlp.moc"
