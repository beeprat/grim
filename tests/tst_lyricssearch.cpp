#include "core/LyricsSearch.h"

#include <QTest>

using namespace Qt::StringLiterals;

class TestLyricsSearch : public QObject
{
    Q_OBJECT

private slots:
    void findsAPhraseAcrossLines()
    {
        const QHash<QString, QString> texts{
            {u"/a"_s, LyricsSearch::fold(u"[00:01.00] Hello, darkness\n[00:05.00] my old friend"_s)},
            {u"/b"_s, LyricsSearch::fold(u"Friend of the darkness"_s)}};
        QCOMPARE(LyricsSearch::find(texts, u"darkness my old"_s), QSet<QString>{u"/a"_s});
        QCOMPARE(LyricsSearch::find(texts, u"Hello darkness, MY"_s), QSet<QString>{u"/a"_s});
        QCOMPARE(LyricsSearch::find(texts, u"old"_s), QSet<QString>{}); // too short
        QCOMPARE(LyricsSearch::find(texts, u"darkness"_s).size(), 2); // one word is enough
        QVERIFY(LyricsSearch::find(texts, u"old darkness"_s).isEmpty()); // not in this order
        QVERIFY(LyricsSearch::find(texts, u"00 01 00"_s).isEmpty()); // timestamps are not lyrics
    }

    void excerptBoldsTheMatch()
    {
        const QString plain = u"Hello, darkness\nmy old <friend>\nbye"_s;
        QCOMPARE(LyricsSearch::excerpt(plain, u"darkness MY"_s),
                 u"Hello, <b>darkness / my</b> old &lt;friend&gt;"_s);
        QCOMPARE(LyricsSearch::excerpt(plain, u"frie"_s), u"my old &lt;<b>frie</b>nd&gt;"_s);
        QVERIFY(LyricsSearch::excerpt(plain, u"nothing"_s).isEmpty());
    }
};

QTEST_GUILESS_MAIN(TestLyricsSearch)
#include "tst_lyricssearch.moc"
