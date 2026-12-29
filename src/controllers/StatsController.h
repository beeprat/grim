#pragma once

#include "core/StatsDatabase.h"
#include "providers/StatsListModel.h"

#include <QJsonObject>
#include "models/Track.h"

#include <QJsonObject>
#include <QObject>
#include <QUrl>
#include <QVariantList>
#include <functional>
#include <QVariantMap>
#include <QtQml/qqmlregistration.h>

class ArtistImageFetcher;
class QJSEngine;
class QQmlEngine;

// Exposes listening statistics to QML. One instance, created in main.cpp
// before the QML engine and handed to QML through create().
class StatsController : public QObject
{
    Q_OBJECT
    QML_ELEMENT
    QML_SINGLETON
    Q_PROPERTY(qint64 totalPlays READ totalPlays NOTIFY totalsChanged FINAL)
    Q_PROPERTY(qint64 totalListenedMs READ totalListenedMs NOTIFY totalsChanged FINAL)
    // Ignores rangeDays: milestones count all listening ever.
    Q_PROPERTY(qint64 allTimeListenedMs READ allTimeListenedMs NOTIFY totalsChanged FINAL)
    // Different artists and albums heard in the range.
    Q_PROPERTY(int uniqueArtists READ uniqueArtists NOTIFY totalsChanged FINAL)
    Q_PROPERTY(int uniqueAlbums READ uniqueAlbums NOTIFY totalsChanged FINAL)
    Q_PROPERTY(StatsListModel *topTracks READ topTracks CONSTANT FINAL)
    Q_PROPERTY(StatsListModel *topArtists READ topArtists CONSTANT FINAL)
    Q_PROPERTY(StatsListModel *topAlbums READ topAlbums CONSTANT FINAL)
    // The number one of each list for the highlight cards: {title, subtitle, listenedMs, playCount,
    // url, image}; empty maps when nothing was played. The artist's image is a photo from Deezer.
    Q_PROPERTY(QVariantMap topTrack READ topTrack NOTIFY highlightsChanged FINAL)
    Q_PROPERTY(QVariantMap topArtist READ topArtist NOTIFY highlightsChanged FINAL)
    Q_PROPERTY(QVariantMap topAlbum READ topAlbum NOTIFY highlightsChanged FINAL)
    // Days the totals, lists, highlights and charts cover, counting today: 7, 30, 90; 0 is all time.
    Q_PROPERTY(int rangeDays READ rangeDays WRITE setRangeDays NOTIFY rangeDaysChanged FINAL)
    // Time listened per genre, most first, small ones merged into "Other": [{genre, key, ms}]; key is the
    // library's genre filter key, empty for "Unknown" and "Other" (nothing to open).
    Q_PROPERTY(QVariantList genreShares READ genreShares NOTIFY chartsChanged FINAL)
    // Time listened per day over the range, oldest first, quiet days included: [{date, ms}].
    Q_PROPERTY(QVariantList dailyListening READ dailyListening NOTIFY chartsChanged FINAL)

public:
    explicit StatsController(StatsDatabase &database, QObject *parent = nullptr);
    ~StatsController() override;

    static StatsController *create(QQmlEngine *qmlEngine, QJSEngine *jsEngine);

    qint64 totalPlays() const;
    qint64 totalListenedMs() const;
    int uniqueArtists() const { return m_totals.artists; }
    int uniqueAlbums() const { return m_totals.albums; }
    qint64 allTimeListenedMs() const;
    StatsListModel *topTracks() const;
    StatsListModel *topArtists() const;
    StatsListModel *topAlbums() const;
    QVariantMap topTrack() const;
    QVariantMap topArtist() const;
    QVariantMap topAlbum() const;
    int rangeDays() const;
    void setRangeDays(int days);
    QVariantList genreShares() const;
    QVariantList dailyListening() const;
    // How a played file's genre is found (the library knows it, the stats database does not).
    void setGenreLookup(std::function<QString(const QString &path)> lookup);
    // What the export adds besides plays (ratings, favorites, playlists), and how an import adds it back.
    void setLibraryData(std::function<QJsonObject(const QString &libraryFolder)> save,
                        std::function<void(const QJsonObject &, const QString &libraryFolder)> load);

    // {playCount, listenedMs} of one artist.
    Q_INVOKABLE QVariantMap artistStats(const QString &artist) const;
    // The artist's cached photo, or empty; a missing one is fetched and artistImageReady follows.
    Q_INVOKABLE QUrl artistImage(const QString &artist);
    // Replaces the artist's photo with the one from `source` ("youtube" or "deezer") and remembers the
    // choice; artistImageReady follows, or artistImageNotFound (the old photo stays).
    Q_INVOKABLE void changeArtistImage(const QString &artist, const QString &source);

    // The user's own picture for an artist.
    Q_INVOKABLE void changeArtistImageFile(const QString &artist, const QUrl &fileUrl);
    // How the artist banner frames the photo: [x, y] = which part of the overflow shows (0..1), then the zoom.
    Q_INVOKABLE QVariantList artistFraming(const QString &artist) const;
    Q_INVOKABLE void setArtistFraming(const QString &artist, double x, double y, double zoom);
    // Photo choices (and own pictures) for Wi-Fi sync and backups. `overwrite`: theirs replace ours.
    QJsonObject artistPhotos() const;
    void applyArtistPhotos(const QJsonObject &photos, bool overwrite);
    // Daily copy of an export in the music folder; Import can read any of them.
    void backupTo(const QString &libraryFolder);
    // Songs in the statistics whose file is gone: [{path, title, artist, listenedMs}].
    void setLibraryTracks(std::function<QList<Track>()> tracks) { m_libraryTracks = std::move(tracks); }

    // Re-reads everything from the database.
    Q_INVOKABLE void refresh();
    // Home page rows: albums last played, or most listened. [{title, artist, coverUrl, url}]
    Q_INVOKABLE QVariantList homeAlbums(bool recent, int limit) const;
    // The first `limit` of `albums` (entries with title and artist) never listened to.
    Q_INVOKABLE QVariantList neverPlayed(const QVariantList &albums, int limit) const;
    // Writes the listening history to a JSON file, paths also relative to the music folder so it
    // imports on any system. Empty on success, else a message for the user.
    Q_INVOKABLE QString exportTo(const QUrl &fileUrl, const QString &libraryFolder);
    // Adds the plays of an exported file (ones already here are skipped). A message for the user.
    Q_INVOKABLE QString importFrom(const QUrl &fileUrl, const QString &libraryFolder);

signals:
    void totalsChanged();
    void highlightsChanged();
    void rangeDaysChanged();
    void chartsChanged();
    void artistImageReady(const QString &artist, const QUrl &image);
    void artistFramingChanged(const QString &artist);
    void artistImageNotFound(const QString &artist);

private:
    static inline StatsController *s_instance = nullptr;

    StatsDatabase &m_database;
    std::function<QJsonObject(const QString &)> m_saveLibrary;
    std::function<void(const QJsonObject &, const QString &)> m_loadLibrary;
    StatsTotals m_totals;
    qint64 m_allTimeListenedMs = 0;
    StatsListModel *m_topTracks;
    StatsListModel *m_topArtists;
    StatsListModel *m_topAlbums;
    QVariantMap m_topTrack;
    QVariantMap m_topArtist;
    QVariantMap m_topAlbum;
    ArtistImageFetcher *m_artistImages;
    QString m_imageArtist; // whose photo m_artistImage is (or is being fetched)
    QUrl m_artistImage;
    int m_rangeDays = 0;
    QVariantList m_genreShares;
    QVariantList m_dailyListening;
    std::function<QString(const QString &)> m_genreOf;
    QUrl cachedImage(const QString &artist, bool *known) const;
    void showArtistImage(const QString &artist, const QUrl &file);
    void fetchArtistImage(const QString &artist, const QString &source, bool resetFraming);
    std::function<QList<Track>()> m_libraryTracks;
};
