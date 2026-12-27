#include "core/FileOrganizer.h"

#include <QDir>
#include <QFile>
#include <QTemporaryDir>
#include <QTest>

using namespace Qt::StringLiterals;

namespace {

void touch(const QString &path)
{
    QDir().mkpath(QFileInfo(path).path());
    QFile file(path);
    QVERIFY(file.open(QIODevice::WriteOnly));
}

void run(const QList<FileOrganizer::Edit> &edits, const QString &root)
{
    FileOrganizer::apply(FileOrganizer::plan(edits, {root}), {root});
}

} // namespace

class TestFileOrganizer : public QObject
{
    Q_OBJECT

private slots:
    void titleRenamesTheFileAndItsLyrics()
    {
        QTemporaryDir dir;
        const QString root = dir.path();
        touch(root + u"/Album/01 - old.m4a"_s);
        touch(root + u"/Album/01 - old.lrc"_s);
        touch(root + u"/Album/Taken.m4a"_s);
        run({{root + u"/Album/01 - old.m4a"_s, u"Taken"_s, {}}}, root);
        QVERIFY(QFile::exists(root + u"/Album/Taken (2).m4a"_s)); // never overwrites
        QVERIFY(QFile::exists(root + u"/Album/Taken (2).lrc"_s));
    }

    void caseOnlyRename()
    {
        QTemporaryDir dir;
        const QString root = dir.path();
        touch(root + u"/revolver/help.m4a"_s);
        run({{root + u"/revolver/help.m4a"_s, u"Help"_s, u"Revolver"_s}}, root);
        QCOMPARE(QDir(root).entryList(QDir::Dirs | QDir::NoDotAndDotDot), QStringList{u"Revolver"_s});
        QCOMPARE(QDir(root + u"/Revolver"_s).entryList(QDir::Files), QStringList{u"Help.m4a"_s});
    }

    void wholeAlbumTakesItsCoverAndCanBeUndone()
    {
        QTemporaryDir dir;
        const QString root = dir.path();
        touch(root + u"/Old/a.m4a"_s);
        touch(root + u"/Old/b.m4a"_s);
        touch(root + u"/Old/cover.jpg"_s);
        const QList<FileOrganizer::Move> done = FileOrganizer::apply(
            FileOrganizer::plan({{root + u"/Old/a.m4a"_s, {}, u"New: One"_s},
                                 {root + u"/Old/b.m4a"_s, {}, u"New: One"_s}},
                                {root}),
            {root});
        QCOMPARE(done.size(), 2);
        QVERIFY(QFile::exists(root + u"/New_ One/cover.jpg"_s));
        QVERIFY(!QDir(root + u"/Old"_s).exists());
        QList<FileOrganizer::Move> back;
        for (const FileOrganizer::Move &move : done)
            back.append({move.to, move.from});
        FileOrganizer::apply(back, {root});
        QVERIFY(QFile::exists(root + u"/Old/a.m4a"_s));
        QVERIFY(QFile::exists(root + u"/Old/cover.jpg"_s));
        QVERIFY(!QDir(root + u"/New_ One"_s).exists());
    }

    void oneSongLeavesTheOthersAndTheRootStays()
    {
        QTemporaryDir dir;
        const QString root = dir.path();
        touch(root + u"/Old/a.m4a"_s);
        touch(root + u"/Old/b.m4a"_s);
        touch(root + u"/Old/cover.jpg"_s);
        touch(root + u"/loose.m4a"_s);
        run({{root + u"/Old/a.m4a"_s, {}, u"New"_s}, {root + u"/loose.m4a"_s, {}, u"Loose"_s}}, root);
        QVERIFY(QFile::exists(root + u"/New/a.m4a"_s));
        QVERIFY(QFile::exists(root + u"/Old/cover.jpg"_s));
        QVERIFY(QFile::exists(root + u"/Loose/loose.m4a"_s));
        QVERIFY(QDir(root).exists());
    }
};

QTEST_GUILESS_MAIN(TestFileOrganizer)
#include "tst_fileorganizer.moc"
