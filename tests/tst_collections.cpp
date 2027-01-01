#include "providers/CollectionFilterModel.h"
#include "providers/LibraryModel.h"

#include <QTest>

using namespace Qt::StringLiterals;

class TestCollections : public QObject
{
    Q_OBJECT

private slots:
    void narrowsBothModelsExceptWhileSearching()
    {
        LibraryModel tracks;
        AlbumsModel albums(tracks, [](const QString &) { return 0.0; });
        Track a;
        a.path = u"C:/music/a.mp3"_s;
        a.title = u"one"_s;
        a.album = u"A"_s;
        Track b = a;
        b.path = u"C:/music/b.mp3"_s;
        b.title = u"two"_s;
        b.album = u"B"_s;
        tracks.setTracks({a, b});

        tracks.setOnly(QSet<QString>{albumIdOf(a)});
        albums.refilter();
        QCOMPARE(tracks.count(), 1);
        QCOMPARE(albums.count(), 1);
        QCOMPARE(tracks.total(), 2);
        QCOMPARE(albums.total(), 2);

        albums.setFilter(u"o"_s); // in "one" and "two"
        tracks.setFilter(u"o"_s);
        QCOMPARE(tracks.count(), 2);
        QCOMPARE(albums.count(), 2);

        albums.setFilter({});
        tracks.setFilter({});
        QCOMPARE(tracks.count(), 1);
        QCOMPARE(albums.count(), 1);

        tracks.setOnly({});
        albums.refilter();
        QCOMPARE(albums.count(), 2);

        // The phone's grid: narrowed on its own, with rows that still lead to the right album.
        CollectionFilterModel shown;
        shown.setAlbums(&albums);
        QCOMPARE(shown.rowCount(), 2);
        shown.setKeys({albumIdOf(b), u"gone"_s});
        QCOMPARE(shown.rowCount(), 2); // not narrowed yet
        shown.setNarrowed(true);
        QCOMPARE(shown.rowCount(), 1);
        QCOMPARE(albums.count(), 2);
        QCOMPARE(albums.albumInfo(shown.albumRow(0)).value(u"title"_s).toString(), u"B"_s);
        QCOMPARE(shown.urls(), QList<QUrl>{QUrl::fromLocalFile(b.path)});
        tracks.setTracks({b, a}); // a rescan
        QCOMPARE(shown.urls(), QList<QUrl>{QUrl::fromLocalFile(b.path)});
        shown.setKeys({});
        QCOMPARE(shown.rowCount(), 0);
    }
};

QTEST_GUILESS_MAIN(TestCollections)
#include "tst_collections.moc"
