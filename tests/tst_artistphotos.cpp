#include "controllers/StatsController.h"

#include <QDir>
#include <QImage>
#include <QSettings>
#include <QSignalSpy>
#include <QStandardPaths>
#include <QTemporaryDir>
#include <QTest>

using namespace Qt::StringLiterals;

// The user's own artist photos as Wi-Fi sync and backups carry them.
class TestArtistPhotos : public QObject
{
    Q_OBJECT

private slots:
    void ownPhotoReachesTheOtherDevice()
    {
        QStandardPaths::setTestModeEnabled(true);
        QCoreApplication::setOrganizationName(u"grimTests"_s);
        QCoreApplication::setApplicationName(u"tst_artistphotos"_s);
        QTemporaryDir dir;
        QSettings::setDefaultFormat(QSettings::IniFormat);
        QSettings::setPath(QSettings::IniFormat, QSettings::UserScope, dir.path());
        QDir appData(QStandardPaths::writableLocation(QStandardPaths::AppDataLocation));
        QVERIFY(appData.path().contains("grimTests"_L1));

        StatsDatabase database;
        StatsController stats(database);
        QImage picture(40, 20, QImage::Format_RGB32);
        picture.fill(Qt::red);
        const QString file = dir.filePath(u"own.png"_s);
        QVERIFY(picture.save(file));
        stats.changeArtistImageFile(u"AC/DC"_s, QUrl::fromLocalFile(file));
        const QJsonObject sent = stats.artistPhotos();
        QCOMPARE(sent.size(), 1);

        // The other device: nothing there yet.
        QSettings().clear();
        QVERIFY(appData.removeRecursively());
        QVERIFY(stats.artistPhotos().isEmpty());
        QSignalSpy shown(&stats, &StatsController::artistImageReady);
        stats.applyArtistPhotos(sent, true);
        QCOMPARE(shown.size(), 1);
        QCOMPARE(QImage(stats.artistImage(u"AC/DC"_s).toLocalFile()).size(), QSize(40, 20));
        QCOMPARE(stats.artistPhotos(), sent);
        stats.applyArtistPhotos(sent, true); // the next sync leaves it alone
        QCOMPARE(shown.size(), 1);
        appData.removeRecursively();
    }
};

QTEST_GUILESS_MAIN(TestArtistPhotos)
#include "tst_artistphotos.moc"
