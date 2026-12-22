#include "controllers/StatsController.h"

#include "core/ArtistImageFetcher.h"
#include "core/SpotifyMatch.h"
#include "providers/CoverImageProvider.h"

#include <QDate>
#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QBuffer>
#include <QCryptographicHash>
#include <QImage>
#include <QJsonObject>
#include <QSet>
#include <QSettings>
#include <QJsonDocument>
#include <QSaveFile>
#include <QJSEngine>
#include <QStandardPaths>

using namespace Qt::StringLiterals;

namespace {

constexpr int kTopCount = 10;
constexpr int kGenreSlices = 7; // the rest go into "Other"
constexpr int kMaxGraphDays = 365;

QVariantMap highlight(const StatsListModel::Entry &entry, const QString &image)
{
    return {{u"title"_s, entry.title},
            {u"subtitle"_s, entry.subtitle},
            {u"listenedMs"_s, entry.listenedMs},
            {u"playCount"_s, entry.playCount},
            {u"url"_s, entry.url},
            {u"image"_s, image}};
}

// Where the user's photo source for an artist is kept: not in the cache, which can be cleared.
// Encoded, since a "/" in a name ("AC/DC") would make a settings group.
QString imageSourceKey(const QString &artist)
{
    return u"artistPhotos/"_s + QString::fromLatin1(QUrl::toPercentEncoding(artist.trimmed().toLower()));
}

ArtistImageFetcher::Source imageSource(const QString &name)
{
    return name == "deezer"_L1    ? ArtistImageFetcher::Source::Deezer
           : name == "youtube"_L1 ? ArtistImageFetcher::Source::YouTubeMusic
                                  : ArtistImageFetcher::Source::Automatic;
}

ArtistImageFetcher::Source savedImageSource(const QString &artist)
{
    return imageSource(QSettings().value(imageSourceKey(artist)).toString());
}

// The user's own picture for an artist: app data, not the cache.
QString ownImagePath(const QString &artist)
{
    const QByteArray hash =
        QCryptographicHash::hash(artist.trimmed().toLower().toUtf8(), QCryptographicHash::Sha1).toHex();
    return QStandardPaths::writableLocation(QStandardPaths::AppDataLocation) + u"/artist-photos/"_s
           + QString::fromLatin1(hash) + u".jpg"_s;
}

QUrl ownImageUrl(const QString &artist)
{
    QUrl url = QUrl::fromLocalFile(ownImagePath(artist));
    url.setQuery(u"t=%1"_s.arg(QFileInfo(ownImagePath(artist)).lastModified().toMSecsSinceEpoch()));
    return url;
}

bool saveOwnImage(const QString &artist, const QImage &picture)
{
    if (picture.isNull())
        return false;
    QDir().mkpath(QFileInfo(ownImagePath(artist)).path());
    const QImage small = picture.width() > 1600 ? picture.scaledToWidth(1600, Qt::SmoothTransformation) : picture;
    if (!small.save(ownImagePath(artist), "JPG", 85))
        return false;
    QSettings().setValue(imageSourceKey(artist), u"file"_s);
    return true;
}

} // namespace

StatsController::StatsController(StatsDatabase &database, QObject *parent)
    : QObject(parent)
    , m_database(database)
    , m_topTracks(new StatsListModel(this))
    , m_topArtists(new StatsListModel(this))
    , m_topAlbums(new StatsListModel(this))
    , m_artistImages(new ArtistImageFetcher(
          QStandardPaths::writableLocation(QStandardPaths::CacheLocation) + u"/artist-photos"_s, this))
{
    Q_ASSERT(!s_instance);
    s_instance = this;
    // Square Deezer photos from before the YouTube Music banners.
    QDir(QStandardPaths::writableLocation(QStandardPaths::CacheLocation) + u"/artists"_s).removeRecursively();
}

StatsController::~StatsController()
{
    s_instance = nullptr;
}

StatsController *StatsController::create(QQmlEngine *, QJSEngine *)
{
    Q_ASSERT_X(s_instance, "StatsController::create", "construct StatsController before loading QML");
    // Owned by main.cpp; stop the QML engine from deleting it.
    QJSEngine::setObjectOwnership(s_instance, QJSEngine::CppOwnership);
    return s_instance;
}

QVariantMap StatsController::artistStats(const QString &artist) const
{
    const ArtistStat stat = m_database.isOpen() ? m_database.artistStat(artist) : ArtistStat{};
    return {{u"playCount"_s, stat.playCount}, {u"listenedMs"_s, stat.listenedMs}};
}

QUrl StatsController::artistImage(const QString &artist)
{
    if (artist.isEmpty())
        return {};
    bool known = false;
    const QUrl image = cachedImage(artist, &known);
    if (!known)
        m_artistImages->fetch(artist, [this, artist](const QUrl &file) { emit artistImageReady(artist, file); },
                              savedImageSource(artist));
    return image;
}

QUrl StatsController::cachedImage(const QString &artist, bool *known) const
{
    if (QSettings().value(imageSourceKey(artist)).toString() == "file"_L1 && QFileInfo::exists(ownImagePath(artist))) {
        *known = true;
        return ownImageUrl(artist);
    }
    return m_artistImages->cached(artist, known);
}

void StatsController::showArtistImage(const QString &artist, const QUrl &file)
{
    emit artistImageReady(artist, file);
    if (artist.compare(m_imageArtist, Qt::CaseInsensitive) == 0) {
        m_artistImage = file;
        m_topArtist[u"image"_s] = file.toString();
        emit highlightsChanged();
    }
}

void StatsController::changeArtistImageFile(const QString &artist, const QUrl &fileUrl)
{
    if (saveOwnImage(artist, QImage(fileUrl.toLocalFile())))
        showArtistImage(artist, ownImageUrl(artist));
    else
        emit artistImageNotFound(artist);
}

QJsonObject StatsController::artistPhotos() const
{
    QJsonObject photos;
    QSettings settings;
    settings.beginGroup(u"artistPhotos"_s);
    for (const QString &key : settings.childKeys()) {
        QJsonObject photo{{u"source"_s, settings.value(key).toString()}};
        if (photo.value(u"source"_s) == u"file"_s) {
            QFile file(ownImagePath(QUrl::fromPercentEncoding(key.toLatin1())));
            if (!file.open(QIODevice::ReadOnly))
                continue;
            photo.insert(u"image"_s, QString::fromLatin1(file.readAll().toBase64()));
        }
        photos.insert(key, photo);
    }
    return photos;
}

void StatsController::applyArtistPhotos(const QJsonObject &photos, bool overwrite)
{
    for (auto it = photos.begin(); it != photos.end(); ++it) {
        const QString artist = QUrl::fromPercentEncoding(it.key().toLatin1());
        const QString saved = QSettings().value(imageSourceKey(artist)).toString();
        const QString source = it.value()[u"source"_s].toString();
        if (artist.isEmpty() || (!overwrite && !saved.isEmpty()))
            continue;
        if (source == "file"_L1) {
            const QByteArray bytes = QByteArray::fromBase64(it.value()[u"image"_s].toString().toLatin1());
            QFile mine(ownImagePath(artist));
            if (saved == source && mine.open(QIODevice::ReadOnly) && mine.readAll() == bytes)
                continue;
            mine.close();
            // As it came, not encoded again: the check above then skips it next time.
            if (QImage::fromData(bytes).isNull() || !QDir().mkpath(QFileInfo(mine.fileName()).path()))
                continue;
            QSaveFile copy(mine.fileName());
            if (!copy.open(QIODevice::WriteOnly) || copy.write(bytes) != bytes.size() || !copy.commit())
                continue;
            QSettings().setValue(imageSourceKey(artist), source);
            showArtistImage(artist, ownImageUrl(artist));
        } else if ((source == "youtube"_L1 || source == "deezer"_L1) && source != saved) {
            changeArtistImage(artist, source);
        }
    }
}

void StatsController::backupTo(const QString &libraryFolder)
{
    // Nothing played: a new installation must not push real backups out.
    if (libraryFolder.isEmpty() || !QDir(libraryFolder).exists() || !m_database.isOpen()
        || m_database.topTracks(1, 0).isEmpty())
        return;
    QDir dir(libraryFolder + u"/.grim-backup"_s);
    if (!dir.mkpath(u"."_s))
        return;
    const QString name = u"grim-%1.json"_s.arg(QDate::currentDate().toString(Qt::ISODate));
    if (!exportTo(QUrl::fromLocalFile(dir.filePath(name)), libraryFolder).isEmpty())
        return;
    // Keep the last seven days and the largest one.
    const QFileInfoList bySize = dir.entryInfoList({u"grim-*.json"_s}, QDir::Files, QDir::Size);
    const QStringList byDate = dir.entryList({u"grim-*.json"_s}, QDir::Files, QDir::Name | QDir::Reversed);
    for (const QString &old : byDate.mid(7))
        if (old != bySize.first().fileName())
            dir.remove(old);
}

QString StatsController::restoreBackup(const QString &libraryFolder)
{
    const QDir dir(libraryFolder + u"/.grim-backup"_s);
    const QFileInfoList bySize = dir.entryInfoList({u"grim-*.json"_s}, QDir::Files, QDir::Size);
    if (libraryFolder.isEmpty() || bySize.isEmpty())
        return tr("No backup in the music folder");
    return importFrom(QUrl::fromLocalFile(bySize.first().filePath()), libraryFolder);
}

QVariantList StatsController::missingSongs() const
{
    QVariantList songs;
    if (!m_database.isOpen())
        return songs;
    QSet<QString> listed; // a song moved twice has two dead paths: one row
    for (const TrackStat &stat : m_database.missingTracks()) {
        const QString key = stat.track.artist.toLower() + u'\n' + stat.track.title.toLower();
        if (listed.contains(key))
            continue;
        listed.insert(key);
        songs.append(QVariantMap{{u"path"_s, stat.track.path}, {u"title"_s, stat.track.title}, {u"artist"_s, stat.track.artist},
                                 {u"listenedMs"_s, stat.listenedMs}});
    }
    return songs;
}

int StatsController::findMissingSongs()
{
    if (!m_libraryTracks || !m_database.isOpen())
        return 0;
    const Spotify::Matcher matcher(m_libraryTracks());
    int found = 0;
    for (const TrackStat &stat : m_database.missingTracks()) {
        Spotify::RemoteTrack song;
        song.title = stat.track.title;
        song.artists = {stat.track.artist};
        song.album = stat.track.album;
        song.durationMs = stat.track.durationMs;
        const QString path = matcher.match(song);
        if (!path.isEmpty() && QFileInfo::exists(path) && m_database.relink(stat.track.path, path))
            ++found;
    }
    if (found)
        refresh();
    return found;
}

bool StatsController::relinkSong(const QString &oldPath, const QUrl &fileUrl)
{
    // Every dead path of that song moves to the chosen file.
    const QList<TrackStat> missing = m_database.missingTracks();
    const auto chosen = std::find_if(missing.cbegin(), missing.cend(),
                                     [&](const TrackStat &stat) { return stat.track.path == oldPath; });
    bool moved = false;
    for (const TrackStat &stat : missing)
        if (chosen != missing.cend() && stat.track.artist.compare(chosen->track.artist, Qt::CaseInsensitive) == 0
            && stat.track.title.compare(chosen->track.title, Qt::CaseInsensitive) == 0)
            moved |= m_database.relink(stat.track.path, fileUrl.toLocalFile());
    if (!moved)
        return false;
    refresh();
    return true;
}

void StatsController::changeArtistImage(const QString &artist, const QString &source)
{
    m_artistImages->fetch(artist, [this, artist, source](const QUrl &file) {
        if (file.isEmpty()) {
            emit artistImageNotFound(artist);
            return;
        }
        QSettings().setValue(imageSourceKey(artist), source);
        showArtistImage(artist, file);
    }, imageSource(source));
}

qint64 StatsController::totalPlays() const
{
    return m_totals.playCount;
}

qint64 StatsController::allTimeListenedMs() const
{
    return m_allTimeListenedMs;
}

qint64 StatsController::totalListenedMs() const
{
    return m_totals.listenedMs;
}

StatsListModel *StatsController::topTracks() const
{
    return m_topTracks;
}

StatsListModel *StatsController::topArtists() const
{
    return m_topArtists;
}

StatsListModel *StatsController::topAlbums() const
{
    return m_topAlbums;
}

QVariantMap StatsController::topTrack() const
{
    return m_topTrack;
}

QVariantMap StatsController::topArtist() const
{
    return m_topArtist;
}

QVariantMap StatsController::topAlbum() const
{
    return m_topAlbum;
}

int StatsController::rangeDays() const
{
    return m_rangeDays;
}

void StatsController::setRangeDays(int days)
{
    if (days == m_rangeDays || days < 0)
        return;
    m_rangeDays = days;
    emit rangeDaysChanged();
    refresh();
}

QVariantList StatsController::genreShares() const
{
    return m_genreShares;
}

QVariantList StatsController::dailyListening() const
{
    return m_dailyListening;
}

void StatsController::setGenreLookup(std::function<QString(const QString &)> lookup)
{
    m_genreOf = std::move(lookup);
}

void StatsController::setLibraryData(std::function<QJsonObject(const QString &)> save,
                                     std::function<void(const QJsonObject &, const QString &)> load)
{
    m_saveLibrary = std::move(save);
    m_loadLibrary = std::move(load);
}

QVariantList StatsController::neverPlayed(const QVariantList &albums, int limit) const
{
    const QSet<QString> played = m_database.isOpen() ? m_database.playedAlbums() : QSet<QString>();
    QVariantList result;
    for (const QVariant &entry : albums) {
        if (result.size() >= limit)
            break;
        const QVariantMap album = entry.toMap();
        if (!played.contains(album.value(u"title"_s).toString() + u'\n' + album.value(u"artist"_s).toString()))
            result.append(album);
    }
    return result;
}

QString StatsController::exportTo(const QUrl &fileUrl, const QString &libraryFolder)
{
    QByteArray json = m_database.exportJson(libraryFolder);
    if (!json.isEmpty() && m_saveLibrary && !libraryFolder.isEmpty()) {
        QJsonObject root = QJsonDocument::fromJson(json).object();
        root.insert(u"library"_s, m_saveLibrary(libraryFolder));
        root.insert(u"artistPhotos"_s, artistPhotos());
        json = QJsonDocument(root).toJson(QJsonDocument::Indented);
    }
    if (!fileUrl.isLocalFile()) { // Android's file picker: content://, which has no temporary file beside it
        QFile file(fileUrl.toString());
        if (json.isEmpty() || !file.open(QIODevice::WriteOnly | QIODevice::Truncate) || file.write(json) != json.size()
            || !file.flush())
            return tr("Could not write the backup.");
        return {};
    }
    QSaveFile file(fileUrl.toLocalFile());
    if (json.isEmpty() || !file.open(QIODevice::WriteOnly) || file.write(json) != json.size() || !file.commit())
        return tr("Could not export to %1").arg(QDir::toNativeSeparators(fileUrl.toLocalFile()));
    return {};
}

QString StatsController::importFrom(const QUrl &fileUrl, const QString &libraryFolder)
{
    QFile file(fileUrl.isLocalFile() ? fileUrl.toLocalFile() : fileUrl.toString());
    if (!file.open(QIODevice::ReadOnly))
        return tr("Could not open %1").arg(QDir::toNativeSeparators(fileUrl.toLocalFile()));
    const QByteArray json = file.readAll();
    const int added = m_database.importJson(json, libraryFolder);
    if (added < 0)
        return tr("%1 is not a grim. statistics export").arg(QFileInfo(file).fileName());
    // Ratings, favorites and playlists the export carries (versions before 0.4.1 have none).
    const QJsonObject library = QJsonDocument::fromJson(json).object().value("library"_L1).toObject();
    if (m_loadLibrary && !library.isEmpty())
        m_loadLibrary(library, libraryFolder);
    applyArtistPhotos(QJsonDocument::fromJson(json).object().value("artistPhotos"_L1).toObject(), false);
    refresh();
    return added == 1 ? tr("Imported 1 play") : tr("Imported %1 plays").arg(added);
}

QVariantList StatsController::homeAlbums(bool recent, int limit) const
{
    QVariantList result;
    // One tile per album folder: a song once saved with another spelling of the artist (old tags) would
    // otherwise show the album twice, the stray copy without its library cover and link.
    QSet<QString> folders;
    // Asks for extra rows: albums deleted since they were played are skipped.
    for (const AlbumStat &stat : m_database.topAlbums(limit * 3, recent)) {
        if (result.size() >= limit)
            break;
        const QFileInfo file(stat.samplePath);
        if (!file.exists() || folders.contains(file.path()))
            continue;
        folders.insert(file.path());
        result.append(QVariantMap{{u"title"_s, stat.album},
                                  {u"artist"_s, stat.artist},
                                  {u"coverUrl"_s, CoverImageProvider::urlFor(stat.samplePath)},
                                  {u"url"_s, QUrl::fromLocalFile(stat.samplePath)}});
    }
    return result;
}

void StatsController::refresh()
{
    // A failed open is already logged once; don't repeat a warning per query.
    if (!m_database.isOpen())
        return;

    const QDate today = QDate::currentDate();
    // Range starts at local midnight, so "7 days" is today and the 6 before.
    const qint64 since = m_rangeDays > 0 ? QDateTime(today.addDays(1 - m_rangeDays), QTime(0, 0)).toSecsSinceEpoch() : 0;

    m_totals = m_database.totals(since);
    m_allTimeListenedMs = since > 0 ? m_database.totals().listenedMs : m_totals.listenedMs;
    emit totalsChanged();

    // Genre slices.
    QHash<QString, qint64> byGenre;
    for (const auto &[path, ms] : m_database.listenedByPath(since)) {
        const QString genre = m_genreOf ? m_genreOf(path).trimmed() : QString();
        byGenre[genre] += ms; // empty: no genre tag, named "Unknown" below
    }
    QList<QPair<QString, qint64>> genres(byGenre.keyValueBegin(), byGenre.keyValueEnd());
    std::sort(genres.begin(), genres.end(), [](const auto &a, const auto &b) { return a.second > b.second; });
    m_genreShares.clear();
    qint64 other = 0;
    QVariantList otherGenres; // what "Other" holds, listed when it is clicked
    for (qsizetype i = 0; i < genres.size(); ++i) {
        // The library's genre filter key; "\x01" is its "no genre" entry (AlbumsModel's kUnknownGenre).
        const QVariantMap share{{u"genre"_s, genres[i].first.isEmpty() ? tr("Unknown") : genres[i].first},
                                {u"key"_s, genres[i].first.isEmpty() ? u"\x01"_s : genres[i].first.toLower()},
                                {u"ms"_s, genres[i].second}};
        if (i < kGenreSlices) {
            m_genreShares.append(share);
        } else {
            other += genres[i].second;
            otherGenres.append(share);
        }
    }
    if (other > 0)
        m_genreShares.append(QVariantMap{{u"genre"_s, tr("Other")}, {u"key"_s, QString()}, {u"ms"_s, other},
                                         {u"genres"_s, otherGenres}});

    // Daily bars, zero-filled. All time starts at the first day listened.
    // shortcut: today's UTC offset is used for every day, so days across a DST change shift by an hour; fine for a chart.
    const int offset = QDateTime::currentDateTime().offsetFromUtc();
    const auto days = m_database.listenedByDay(since, offset);
    const qint64 todayNumber = (QDateTime::currentSecsSinceEpoch() + offset) / 86400;
    qint64 first = m_rangeDays > 0 ? todayNumber - m_rangeDays + 1 : (days.isEmpty() ? todayNumber : days.first().first);
    first = std::max(first, todayNumber - kMaxGraphDays + 1);
    QHash<qint64, qint64> msByDay;
    for (const auto &[day, ms] : days)
        msByDay.insert(day, ms);
    m_dailyListening.clear();
    for (qint64 day = first; day <= todayNumber; ++day)
        m_dailyListening.append(QVariantMap{{u"date"_s, today.addDays(day - todayNumber)}, {u"ms"_s, msByDay.value(day)}});
    emit chartsChanged();

    QList<StatsListModel::Entry> tracks;
    for (const TrackStat &stat : m_database.topTracks(kTopCount, since)) {
        const QString title = stat.track.title.isEmpty() ? QFileInfo(stat.track.path).completeBaseName()
                                                         : stat.track.title;
        tracks.append({title, stat.track.artist, stat.playCount, stat.listenedMs, QUrl::fromLocalFile(stat.track.path)});
    }

    QList<StatsListModel::Entry> artists;
    for (const ArtistStat &stat : m_database.topArtists(kTopCount, since))
        artists.append({stat.artist, QString(), stat.playCount, stat.listenedMs, QUrl()});

    QList<StatsListModel::Entry> albums;
    for (const AlbumStat &stat : m_database.topAlbums(kTopCount, false, since))
        albums.append({stat.album, stat.artist, stat.playCount, stat.listenedMs, QUrl::fromLocalFile(stat.samplePath)});

    // Highlights: covers come from the cover provider; the artist photo from the cache or Deezer,
    // looked up once per artist (refresh runs every few seconds).
    m_topTrack = tracks.isEmpty() ? QVariantMap()
                                  : highlight(tracks.first(), CoverImageProvider::urlFor(tracks.first().url.toLocalFile()));
    m_topAlbum = albums.isEmpty() ? QVariantMap()
                                  : highlight(albums.first(), CoverImageProvider::urlFor(albums.first().url.toLocalFile()));
    const QString artist = artists.isEmpty() ? QString() : artists.first().title;
    if (artist != m_imageArtist) {
        m_imageArtist = artist;
        bool known = false;
        m_artistImage = artist.isEmpty() ? QUrl() : cachedImage(artist, &known);
        if (!artist.isEmpty() && !known) {
            m_artistImages->fetch(artist, [this, artist](const QUrl &file) {
                if (artist != m_imageArtist)
                    return; // the top artist changed meanwhile
                m_artistImage = file;
                m_topArtist[u"image"_s] = file.toString();
                emit highlightsChanged();
            }, savedImageSource(artist));
        }
    }
    m_topArtist = artists.isEmpty() ? QVariantMap() : highlight(artists.first(), m_artistImage.toString());
    m_topTracks->setEntries(std::move(tracks));
    m_topArtists->setEntries(std::move(artists));
    m_topAlbums->setEntries(std::move(albums));
    emit highlightsChanged();
}
