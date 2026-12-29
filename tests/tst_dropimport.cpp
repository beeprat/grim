#include "core/DropImport.h"

#include <QDir>
#include <QFile>
#include <QTemporaryDir>
#include <QTest>

using namespace Qt::StringLiterals;

class TestDropImport : public QObject
{
    Q_OBJECT

private:
    static void write(const QString &path, const QByteArray &data = "x")
    {
        QVERIFY(QDir().mkpath(QFileInfo(path).path()));
        QFile file(path);
        QVERIFY(file.open(QIODevice::WriteOnly));
        file.write(data);
    }
    static Track tagged(const QString &)
    {
        Track track;
        track.artist = u"Artist"_s;
        track.album = u"Album"_s;
        return track;
    }

private slots:
    void copiesSongsWithoutOverwriting()
    {
        QTemporaryDir from;
        QTemporaryDir library;
        write(from.filePath(u"a/song.mp3"_s));
        write(from.filePath(u"a/song.lrc"_s));
        write(from.filePath(u"a/notes.txt"_s));

        const QStringList files = DropImport::audioFiles({QUrl::fromLocalFile(from.path())});
        QCOMPARE(files.size(), 1);

        QCOMPARE(DropImport::copyInto(files, library.path(), &tagged).added, 1);
        QVERIFY(QFile::exists(library.filePath(u"Artist/Album/song.mp3"_s)));
        QVERIFY(QFile::exists(library.filePath(u"Artist/Album/song.lrc"_s)));
        QVERIFY(QFile::exists(files.first())); // copied, not moved

        QCOMPARE(DropImport::copyInto(files, library.path(), &tagged).skipped, 1);

        QTemporaryDir empty; // `from` as another music folder: its songs are in the library already
        const DropImport::Result there = DropImport::copyInto(files, empty.path(), &tagged, {from.path()});
        QCOMPARE(there.skipped, 1);
        QCOMPARE(there.added, 0);

        write(files.first(), "another song"); // same name, different file
        QCOMPARE(DropImport::copyInto(files, library.path(), &tagged).added, 1);
        QVERIFY(QFile::exists(library.filePath(u"Artist/Album/song (2).mp3"_s)));
    }
};

QTEST_GUILESS_MAIN(TestDropImport)
#include "tst_dropimport.moc"
