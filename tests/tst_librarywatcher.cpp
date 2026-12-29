#include "core/LibraryWatcher.h"

#include <QDir>
#include <QFile>
#include <QSignalSpy>
#include <QTemporaryDir>
#include <QTest>

using namespace Qt::StringLiterals;

class TestLibraryWatcher : public QObject
{
    Q_OBJECT

private:
    static void write(const QString &path)
    {
        QFile file(path);
        QVERIFY(file.open(QIODevice::WriteOnly));
        file.write("x");
    }

private slots:
    void reportsNewSongsNotDotFiles()
    {
        QTemporaryDir dir;
        LibraryWatcher watcher(50);
        watcher.setRoots({dir.path()});
        QSignalSpy spy(&watcher, &LibraryWatcher::changed);

        write(dir.filePath(u".grim-library.json"_s));
        QTest::qWait(500);
        QCOMPARE(spy.count(), 0);

        QVERIFY(QDir(dir.path()).mkpath(u"Artist/Album"_s));
        write(dir.filePath(u"Artist/Album/song.mp3"_s));
        QTRY_COMPARE(spy.count(), 1);

        // Watching must not stop the folders being renamed.
        QVERIFY(QDir(dir.path()).rename(u"Artist"_s, u"Renamed"_s));
        QTRY_COMPARE(spy.count(), 2);
    }
};

QTEST_GUILESS_MAIN(TestLibraryWatcher)
#include "tst_librarywatcher.moc"
