#include "core/SearchQuery.h"

#include <QTest>

using namespace Qt::StringLiterals;

class TestSearchQuery : public QObject
{
    Q_OBJECT

private slots:
    void rank_data()
    {
        QTest::addColumn<QString>("typed");
        QTest::addColumn<QString>("name");
        QTest::addColumn<QString>("others");
        QTest::addColumn<int>("rank");
        QTest::newRow("whole") << u"the wall"_s << u"The Wall"_s << QString() << 0;
        QTest::newRow("start") << u"the w"_s << u"The Wall"_s << QString() << 1;
        QTest::newRow("word") << u"wall"_s << u"The Wall"_s << QString() << 2;
        QTest::newRow("inside") << u"all"_s << u"The Wall"_s << QString() << 3;
        QTest::newRow("order") << u"wall the"_s << u"The Wall"_s << QString() << 2;
        QTest::newRow("punctuation") << u"acdc"_s << u"AC/DC"_s << QString() << 0;
        QTest::newRow("apart") << u"ac dc"_s << u"AC/DC"_s << QString() << 2;
        QTest::newRow("accents") << u"sesir moj dzord"_s << u"Šešir moj, Džord"_s << QString() << 0;
        QTest::newRow("dj") << u"dorde"_s << u"Đorđe Balašević"_s << QString() << 1;
        QTest::newRow("typedAccents") << u"Björk"_s << u"Bjork"_s << QString() << 0;
        QTest::newRow("withArtist") << u"time pink"_s << u"Time"_s << u"Pink Floyd"_s << 2;
        QTest::newRow("onlyArtist") << u"pink"_s << u"Time"_s << u"Pink Floyd"_s << -1;
        QTest::newRow("oneMissing") << u"time queen"_s << u"Time"_s << u"Pink Floyd"_s << -1;
        QTest::newRow("cyrillic") << u"кино"_s << u"Кино"_s << QString() << 0;
    }

    void rank()
    {
        QFETCH(QString, typed);
        QFETCH(QString, name);
        QFETCH(QString, others);
        QTEST(SearchQuery(typed).rank(name, others), "rank");
    }

    void empty()
    {
        QVERIFY(SearchQuery(u"  "_s).isEmpty());
        QVERIFY(SearchQuery(u"?!"_s).isEmpty());
        QCOMPARE(SearchQuery(QString()).rank(u"Time"_s), -1);
    }
};

QTEST_APPLESS_MAIN(TestSearchQuery)
#include "tst_searchquery.moc"
