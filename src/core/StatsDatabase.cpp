#include "core/StatsDatabase.h"

#include "core/LibraryLocator.h"

#include <QDir>
#include <QFileInfo>
#include <QHash>
#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>

#include <QSqlError>
#include <QSqlQuery>
#include <QtLogging>

#include <algorithm>
#include <atomic>

using namespace Qt::StringLiterals;

namespace {

constexpr int kSchemaVersion = 3;

std::atomic<int> s_connectionCounter{0};

bool logFailure(const QSqlQuery &query)
{
    qWarning().noquote() << "StatsDatabase:" << query.lastError().text() << "in" << query.lastQuery();
    return false;
}

bool logFailure(const QSqlDatabase &db)
{
    qWarning().noquote() << "StatsDatabase:" << db.lastError().text();
    return false;
}

// Runs the statements in one transaction; each `?` gets the next of `values`, in order.
bool runAll(QSqlDatabase db, const QList<std::pair<QString, QVariantList>> &statements)
{
    if (!db.transaction())
        return logFailure(db);
    for (const auto &[sql, values] : statements) {
        QSqlQuery query(db);
        query.prepare(sql);
        for (const QVariant &value : values)
            query.addBindValue(value);
        if (!query.exec()) {
            logFailure(query);
            db.rollback();
            return false;
        }
    }
    return db.commit() || logFailure(db);
}

} // namespace

StatsDatabase::StatsDatabase()
    : m_connectionName(u"stats_%1"_s.arg(++s_connectionCounter))
{
}

StatsDatabase::~StatsDatabase()
{
    if (!QSqlDatabase::contains(m_connectionName))
        return;
    // The QSqlDatabase handle must be gone before removeDatabase().
    {
        QSqlDatabase db = database();
        db.close();
    }
    QSqlDatabase::removeDatabase(m_connectionName);
}

void StatsDatabase::moveDocuments(const QString &documents)
{
    QSqlQuery query(database());
    if (!query.exec(u"SELECT substr(path, 1, instr(path, '/Documents/') + 10) FROM tracks"_s))
        return void(logFailure(query));
    QStringList old;
    while (query.next())
        if (const QString folder = query.value(0).toString(); folder.endsWith(u"/Documents/"_s) && folder != documents)
            old.append(folder);
    query.finish();
    for (const QString &folder : std::as_const(old))
        moveFolder(folder, documents);
}

bool StatsDatabase::moveFolder(const QString &from, const QString &to)
{
    const qsizetype n = from.size();
    // o = the track at the old path, t = the same file's track at the new one (if it has one).
    const QString pair = u"FROM tracks o JOIN tracks t ON t.path = ? || substr(o.path, %1) "
                         "WHERE substr(o.path, 1, %2) = ?"_s.arg(n + 1).arg(n);
    return runAll(database(), {
        {u"UPDATE plays SET track_id = (SELECT t.id %1 AND o.id = plays.track_id) "
         "WHERE track_id IN (SELECT o.id %1)"_s.arg(pair), {to, from, to, from}},
        {u"DELETE FROM tracks WHERE id IN (SELECT o.id %1)"_s.arg(pair), {to, from}},
        {u"UPDATE tracks SET path = ? || substr(path, %1) WHERE substr(path, 1, %2) = ?"_s.arg(n + 1).arg(n),
         {to, from}},
        // A play stored under both paths (synced back from the computer) is kept once.
        {u"DELETE FROM plays WHERE id NOT IN (SELECT MIN(id) FROM plays GROUP BY track_id, started_at)"_s, {}},
    });
}

QSqlDatabase StatsDatabase::database() const
{
    return QSqlDatabase::database(m_connectionName, false);
}

bool StatsDatabase::open(const QString &filePath)
{
    QSqlDatabase db = QSqlDatabase::addDatabase(u"QSQLITE"_s, m_connectionName);
    db.setDatabaseName(filePath);
    if (!db.open()) {
        qWarning().noquote() << "StatsDatabase: cannot open" << filePath << db.lastError().text();
        return false;
    }

    QSqlQuery query(db);
    if (!query.exec(u"PRAGMA foreign_keys = ON"_s) || !query.exec(u"PRAGMA journal_mode = WAL"_s))
        return logFailure(query);
    query.finish(); // journal_mode returns a row; an active statement blocks COMMIT
    return migrate();
}

bool StatsDatabase::isOpen() const
{
    return database().isOpen();
}

bool StatsDatabase::migrate()
{
    QSqlDatabase db = database();
    QSqlQuery query(db);
    if (!query.exec(u"PRAGMA user_version"_s) || !query.next())
        return logFailure(query);
    const int version = query.value(0).toInt();
    query.finish();

    if (version == kSchemaVersion)
        return true;
    if (version > kSchemaVersion) {
        qWarning() << "StatsDatabase: schema version" << version << "is newer than this build supports";
        return false;
    }

    // One list of statements per version step. Never edit a shipped step; append a new one.
    const QList<QStringList> steps = {
        // 0 -> 1
        {
            uR"(CREATE TABLE tracks (
                    id          INTEGER PRIMARY KEY,
                    path        TEXT    NOT NULL UNIQUE,
                    title       TEXT    NOT NULL DEFAULT '',
                    artist      TEXT    NOT NULL DEFAULT '',
                    album       TEXT    NOT NULL DEFAULT '',
                    duration_ms INTEGER NOT NULL DEFAULT 0
                ))"_s,
            uR"(CREATE TABLE plays (
                    id          INTEGER PRIMARY KEY,
                    track_id    INTEGER NOT NULL REFERENCES tracks(id) ON DELETE CASCADE,
                    started_at  INTEGER NOT NULL,
                    listened_ms INTEGER NOT NULL CHECK (listened_ms > 0),
                    counted     INTEGER NOT NULL CHECK (counted IN (0, 1))
                ))"_s,
            u"CREATE INDEX plays_track_id ON plays(track_id)"_s,
        },
        // 1 -> 2: play rule changed from "half the track or 4 min" to countsAsPlay()'s 30 s rule.
        {
            uR"(UPDATE plays SET counted = (listened_ms >= (
                    SELECT CASE WHEN t.duration_ms > 0 AND t.duration_ms / 2 < 30000 THEN t.duration_ms / 2
                                ELSE 30000 END
                    FROM tracks t WHERE t.id = plays.track_id)))"_s,
        },
        // 2 -> 3: plays longer than their song (a stalled clock once logged 56.8 h) cut to the song's length.
        {
            uR"(UPDATE plays SET listened_ms = (SELECT t.duration_ms FROM tracks t WHERE t.id = plays.track_id)
                WHERE listened_ms > (SELECT t.duration_ms FROM tracks t WHERE t.id = plays.track_id)
                  AND (SELECT t.duration_ms FROM tracks t WHERE t.id = plays.track_id) > 0)"_s,
        },
    };

    if (!db.transaction())
        return logFailure(db);
    for (int step = version; step < kSchemaVersion; ++step) {
        for (const QString &statement : steps.at(step)) {
            if (!query.exec(statement)) {
                logFailure(query);
                db.rollback();
                return false;
            }
        }
    }
    if (!query.exec(u"PRAGMA user_version = %1"_s.arg(kSchemaVersion))) {
        logFailure(query);
        db.rollback();
        return false;
    }
    return db.commit() || logFailure(db);
}

bool StatsDatabase::countsAsPlay(qint64 durationMs, qint64 listenedMs)
{
    constexpr qint64 kPlayThresholdMs = 30 * 1000;
    if (durationMs > 0 && durationMs / 2 < kPlayThresholdMs)
        return listenedMs >= durationMs / 2; // very short tracks: half of it
    return listenedMs >= kPlayThresholdMs;
}

bool StatsDatabase::recordPlay(const Track &track, const QDateTime &startedAt, qint64 listenedMs, qint64 *playId)
{
    if (track.path.isEmpty() || listenedMs <= 0 || !startedAt.isValid())
        return false;
    const int counted = countsAsPlay(track.durationMs, listenedMs) ? 1 : 0;

    // Later saves of the same session only move its listening time forward.
    if (playId && *playId > 0) {
        QSqlQuery update(database());
        update.prepare(u"UPDATE plays SET listened_ms = ?, counted = ? WHERE id = ?"_s);
        update.addBindValue(listenedMs);
        update.addBindValue(counted);
        update.addBindValue(*playId);
        return update.exec() || logFailure(update);
    }

    QSqlDatabase db = database();
    if (!db.transaction())
        return logFailure(db);

    QSqlQuery upsert(db);
    upsert.prepare(uR"(INSERT INTO tracks (path, title, artist, album, duration_ms)
                       VALUES (?, COALESCE(?, ''), COALESCE(?, ''), COALESCE(?, ''), ?)
                       ON CONFLICT(path) DO UPDATE SET
                           title = excluded.title, artist = excluded.artist,
                           album = excluded.album, duration_ms = excluded.duration_ms
                       RETURNING id)"_s);
    upsert.addBindValue(track.path);
    upsert.addBindValue(track.title);
    upsert.addBindValue(track.artist);
    upsert.addBindValue(track.album);
    upsert.addBindValue(track.durationMs);
    if (!upsert.exec() || !upsert.next()) {
        logFailure(upsert);
        db.rollback();
        return false;
    }
    const qint64 trackId = upsert.value(0).toLongLong();
    upsert.finish(); // an unfinished RETURNING statement blocks COMMIT

    QSqlQuery insert(db);
    insert.prepare(u"INSERT INTO plays (track_id, started_at, listened_ms, counted) VALUES (?, ?, ?, ?)"_s);
    insert.addBindValue(trackId);
    insert.addBindValue(startedAt.toSecsSinceEpoch());
    insert.addBindValue(listenedMs);
    insert.addBindValue(counted);
    if (!insert.exec()) {
        logFailure(insert);
        db.rollback();
        return false;
    }
    if (playId)
        *playId = insert.lastInsertId().toLongLong();
    return db.commit() || logFailure(db);
}

StatsTotals StatsDatabase::totals(qint64 since) const
{
    QSqlQuery query(database());
    query.prepare(uR"(SELECT COALESCE(SUM(p.counted), 0), COALESCE(SUM(p.listened_ms), 0),
                             COUNT(DISTINCT NULLIF(t.artist, '')),
                             COUNT(DISTINCT CASE WHEN t.album <> '' THEN t.album || char(31) || t.artist END)
                      FROM plays p JOIN tracks t ON t.id = p.track_id
                      WHERE p.started_at >= ?)"_s);
    query.addBindValue(since);
    if (!query.exec() || !query.next()) {
        logFailure(query);
        return {};
    }
    return {query.value(0).toLongLong(), query.value(1).toLongLong(), query.value(2).toInt(), query.value(3).toInt()};
}

// All rankings order by time actually listened; play counts are shown alongside.
QList<TrackStat> StatsDatabase::topTracks(int limit, qint64 since) const
{
    QSqlQuery query(database());
    query.prepare(uR"(SELECT t.path, t.title, t.artist, t.album, t.duration_ms,
                             SUM(p.counted) AS play_count, SUM(p.listened_ms) AS listened
                      FROM plays p JOIN tracks t ON t.id = p.track_id
                      WHERE p.started_at >= ?
                      GROUP BY t.id
                      ORDER BY listened DESC, play_count DESC
                      LIMIT ?)"_s);
    query.addBindValue(since);
    query.addBindValue(limit);
    if (!query.exec()) {
        logFailure(query);
        return {};
    }

    QList<TrackStat> result;
    while (query.next()) {
        Track track;
        track.path = query.value(0).toString();
        track.title = query.value(1).toString();
        track.artist = query.value(2).toString();
        track.album = query.value(3).toString();
        track.durationMs = query.value(4).toLongLong();
        result.append({track, query.value(5).toLongLong(), query.value(6).toLongLong()});
    }
    return result;
}

QList<ArtistStat> StatsDatabase::topArtists(int limit, qint64 since) const
{
    QSqlQuery query(database());
    query.prepare(uR"(SELECT t.artist, SUM(p.counted) AS play_count, SUM(p.listened_ms) AS listened
                      FROM plays p JOIN tracks t ON t.id = p.track_id
                      WHERE t.artist <> '' AND p.started_at >= ?
                      GROUP BY t.artist
                      ORDER BY listened DESC, play_count DESC
                      LIMIT ?)"_s);
    query.addBindValue(since);
    query.addBindValue(limit);
    if (!query.exec()) {
        logFailure(query);
        return {};
    }

    QList<ArtistStat> result;
    while (query.next())
        result.append({query.value(0).toString(), query.value(1).toLongLong(), query.value(2).toLongLong()});
    return result;
}

QList<QPair<QString, qint64>> StatsDatabase::listenedByPath(qint64 since) const
{
    QSqlQuery query(database());
    query.prepare(uR"(SELECT t.path, SUM(p.listened_ms) FROM plays p JOIN tracks t ON t.id = p.track_id
                      WHERE p.started_at >= ? GROUP BY t.id)"_s);
    query.addBindValue(since);
    if (!query.exec()) {
        logFailure(query);
        return {};
    }
    QList<QPair<QString, qint64>> result;
    while (query.next())
        result.append({query.value(0).toString(), query.value(1).toLongLong()});
    return result;
}

QList<QPair<qint64, qint64>> StatsDatabase::listenedByDay(qint64 since, int utcOffsetSecs) const
{
    // Integer division: started_at is never before 1970, so no negative rounding.
    QSqlQuery query(database());
    query.prepare(uR"(SELECT (started_at + ?) / 86400 AS day, SUM(listened_ms) FROM plays
                      WHERE started_at >= ? GROUP BY day ORDER BY day)"_s);
    query.addBindValue(utcOffsetSecs);
    query.addBindValue(since);
    if (!query.exec()) {
        logFailure(query);
        return {};
    }
    QList<QPair<qint64, qint64>> result;
    while (query.next())
        result.append({query.value(0).toLongLong(), query.value(1).toLongLong()});
    return result;
}

QSet<QString> StatsDatabase::playedAlbums() const
{
    QSqlQuery query(database());
    if (!query.exec(u"SELECT DISTINCT album, artist FROM tracks WHERE album <> ''"_s)) {
        logFailure(query);
        return {};
    }
    QSet<QString> result;
    while (query.next())
        result.insert(query.value(0).toString() + u'\n' + query.value(1).toString());
    return result;
}

ArtistStat StatsDatabase::artistStat(const QString &artist) const
{
    QSqlQuery query(database());
    query.prepare(uR"(SELECT SUM(p.counted), SUM(p.listened_ms)
                      FROM plays p JOIN tracks t ON t.id = p.track_id
                      WHERE t.artist = ? COLLATE NOCASE)"_s);
    query.addBindValue(artist);
    if (!query.exec()) {
        logFailure(query);
        return {artist, 0, 0};
    }
    if (!query.next())
        return {artist, 0, 0};
    return {artist, query.value(0).toLongLong(), query.value(1).toLongLong()};
}

QList<AlbumStat> StatsDatabase::topAlbums(int limit, bool byRecent, qint64 since) const
{
    // An album is its name plus artist: two artists' "Greatest Hits" are two albums.
    QSqlQuery query(database());
    query.prepare(uR"(SELECT t.album, t.artist, MIN(t.path), SUM(p.counted) AS play_count, SUM(p.listened_ms) AS listened
                      FROM plays p JOIN tracks t ON t.id = p.track_id
                      WHERE t.album <> '' AND p.started_at >= ?
                      GROUP BY t.album, t.artist
                      ORDER BY %1
                      LIMIT ?)"_s.arg(byRecent ? u"MAX(p.started_at) DESC"_s : u"listened DESC, play_count DESC"_s));
    query.addBindValue(since);
    query.addBindValue(limit);
    if (!query.exec()) {
        logFailure(query);
        return {};
    }

    QList<AlbumStat> result;
    while (query.next()) {
        result.append({query.value(0).toString(), query.value(1).toString(), query.value(2).toString(),
                       query.value(3).toLongLong(), query.value(4).toLongLong()});
    }
    // The cover comes from the sample file: after a move, one of the album's paths may be gone.
    QSqlQuery paths(database());
    paths.prepare(u"SELECT path FROM tracks WHERE album = ? AND artist = ? ORDER BY path"_s);
    for (AlbumStat &album : result) {
        if (QFileInfo::exists(album.samplePath))
            continue;
        paths.addBindValue(album.album);
        paths.addBindValue(album.artist);
        if (!paths.exec())
            break;
        while (paths.next()) {
            if (QFileInfo::exists(paths.value(0).toString())) {
                album.samplePath = paths.value(0).toString();
                break;
            }
        }
        paths.finish();
    }
    return result;
}

namespace {

// Where an exported play's file is on this computer (see importJson).
QString resolveImported(const QJsonObject &play, const QString &libraryFolder, LibraryLocator &locator,
                        QHash<QString, QString> &cache)
{
    const QString path = play.value("path"_L1).toString();
    if (libraryFolder.isEmpty())
        return path;
    const QString file = play.value("file"_L1).toString();
    const QString key = file + u'\n' + path;
    if (const auto known = cache.constFind(key); known != cache.cend())
        return known.value();
    QString found = file.isEmpty() ? QString() : locator.find(file);
    if (found.isEmpty())
        found = locator.find(path);
    if (found.isEmpty()) // not here (yet): where the export says it belongs
        found = file.isEmpty() ? path : QDir::cleanPath(QDir(libraryFolder).filePath(file));
    cache.insert(key, found);
    return found;
}

} // namespace

QList<TrackStat> StatsDatabase::missingTracks() const
{
    QList<TrackStat> result;
    for (const TrackStat &stat : topTracks(-1, 0))
        if (!QFileInfo::exists(stat.track.path))
            result.append(stat);
    return result;
}

bool StatsDatabase::relink(const QString &oldPath, const QString &newPath)
{
    if (oldPath == newPath || newPath.isEmpty())
        return false;
    QSqlDatabase db = database();
    if (!db.transaction())
        return false;
    // The new file's row (made from the old one's tags if unknown), the plays moved onto it, the old row gone.
    const QStringList steps{
        u"INSERT OR IGNORE INTO tracks (path, title, artist, album, duration_ms) "
        "SELECT :new, title, artist, album, duration_ms FROM tracks WHERE path = :old"_s,
        u"UPDATE plays SET track_id = (SELECT id FROM tracks WHERE path = :new) "
        "WHERE track_id = (SELECT id FROM tracks WHERE path = :old)"_s,
        u"DELETE FROM tracks WHERE path = :old AND path <> :new"_s,
    };
    for (const QString &step : steps) {
        QSqlQuery query(db);
        query.prepare(step);
        query.bindValue(u":new"_s, newPath);
        query.bindValue(u":old"_s, oldPath);
        if (!query.exec()) {
            logFailure(query);
            db.rollback();
            return false;
        }
    }
    return db.commit();
}

QByteArray StatsDatabase::exportJson(const QString &libraryFolder) const
{
    const QString library = libraryFolder.isEmpty() ? QString() : QDir::cleanPath(libraryFolder) + u'/';
    QSqlQuery query(database());
    if (!query.exec(uR"(SELECT t.path, t.title, t.artist, t.album, t.duration_ms,
                               p.started_at, p.listened_ms, p.counted
                        FROM plays p JOIN tracks t ON t.id = p.track_id
                        ORDER BY p.started_at, p.id)"_s)) {
        logFailure(query);
        return {};
    }
    QJsonArray plays;
    while (query.next()) {
        const QString path = query.value(0).toString();
        QJsonObject play{
            {u"path"_s, path},
            {u"title"_s, query.value(1).toString()},
            {u"artist"_s, query.value(2).toString()},
            {u"album"_s, query.value(3).toString()},
            {u"durationMs"_s, query.value(4).toLongLong()},
            {u"startedAt"_s, query.value(5).toLongLong()},
            {u"listenedMs"_s, query.value(6).toLongLong()},
            {u"counted"_s, query.value(7).toInt() == 1},
        };
        const QString clean = QDir::cleanPath(QString(path).replace(u'\\', u'/'));
        if (!library.isEmpty() && clean.startsWith(library, Qt::CaseInsensitive))
            play.insert(u"file"_s, clean.mid(library.size()));
        plays.append(play);
    }
    return QJsonDocument(QJsonObject{{u"format"_s, u"grim-stats"_s}, {u"version"_s, 2}, {u"plays"_s, plays}})
        .toJson(QJsonDocument::Indented);
}

int StatsDatabase::importJson(const QByteArray &json, const QString &libraryFolder, bool capToTrack)
{
    const QJsonObject root = QJsonDocument::fromJson(json).object();
    const int version = root.value("version"_L1).toInt();
    if (root.value("format"_L1).toString() != "grim-stats"_L1 || version < 1 || version > 2
        || !root.value("plays"_L1).isArray())
        return -1;
    const QJsonArray plays = root.value("plays"_L1).toArray();
    QHash<QString, QString> resolved; // exported path → file here
    LibraryLocator locator(libraryFolder);

    QSqlDatabase db = database();
    if (!db.transaction()) {
        logFailure(db);
        return -1;
    }
    const auto fail = [&](const QSqlQuery &query) {
        logFailure(query);
        db.rollback();
        return -1;
    };

    QSqlQuery upsert(db);
    // A track already known keeps its current tags; the export only fills in unknown ones.
    upsert.prepare(uR"(INSERT INTO tracks (path, title, artist, album, duration_ms)
                       VALUES (?, COALESCE(?, ''), COALESCE(?, ''), COALESCE(?, ''), ?)
                       ON CONFLICT(path) DO UPDATE SET path = excluded.path
                       RETURNING id)"_s);
    QSqlQuery exists(db);
    exists.prepare(u"SELECT 1 FROM plays WHERE track_id = ? AND started_at = ?"_s);
    QSqlQuery insert(db);
    insert.prepare(u"INSERT INTO plays (track_id, started_at, listened_ms, counted) VALUES (?, ?, ?, ?)"_s);

    // The same play imported before onto a file that is not there (wrong library folder at the time): move it
    // to the file found now instead of counting it twice.
    QSqlQuery stray(db);
    stray.prepare(uR"(SELECT p.id, t.path FROM plays p JOIN tracks t ON t.id = p.track_id
                      WHERE p.started_at = ? AND t.id != ? AND ((t.title = COALESCE(?, '') AND t.artist = COALESCE(?, '')) OR t.duration_ms = ?))"_s);
    QSqlQuery repoint(db);
    repoint.prepare(u"UPDATE plays SET track_id = ? WHERE id = ?"_s);

    int added = 0;
    for (const QJsonValue &value : plays) {
        const QJsonObject play = value.toObject();
        const QString path = resolveImported(play, libraryFolder, locator, resolved);
        const qint64 startedAt = play.value("startedAt"_L1).toInteger();
        qint64 listenedMs = play.value("listenedMs"_L1).toInteger();
        if (const qint64 durationMs = play.value("durationMs"_L1).toInteger(); capToTrack && durationMs > 0)
            listenedMs = qMin(listenedMs, durationMs);
        if (path.isEmpty() || listenedMs <= 0) {
            db.rollback();
            return -1; // not a play this database could have written
        }
        upsert.addBindValue(path);
        upsert.addBindValue(play.value("title"_L1).toString());
        upsert.addBindValue(play.value("artist"_L1).toString());
        upsert.addBindValue(play.value("album"_L1).toString());
        upsert.addBindValue(play.value("durationMs"_L1).toInteger());
        if (!upsert.exec() || !upsert.next())
            return fail(upsert);
        const qint64 trackId = upsert.value(0).toLongLong();
        upsert.finish();

        exists.addBindValue(trackId);
        exists.addBindValue(startedAt);
        if (!exists.exec())
            return fail(exists);
        const bool known = exists.next();
        exists.finish();
        if (known)
            continue;

        stray.addBindValue(startedAt);
        stray.addBindValue(trackId);
        stray.addBindValue(play.value("title"_L1).toString());
        stray.addBindValue(play.value("artist"_L1).toString());
        stray.addBindValue(play.value("durationMs"_L1).toInteger());
        if (!stray.exec())
            return fail(stray);
        const bool twin = stray.next();
        const bool twinThere = twin && QFileInfo::exists(stray.value(1).toString());
        const qint64 strayId = twin && !twinThere && QFileInfo::exists(path) ? stray.value(0).toLongLong() : 0;
        stray.finish();
        // The same play, already on a file that is there, and the export's file is not: it was renamed since.
        if (twinThere && !QFileInfo::exists(path))
            continue;
        if (strayId) {
            repoint.addBindValue(trackId);
            repoint.addBindValue(strayId);
            if (!repoint.exec())
                return fail(repoint);
            continue;
        }

        insert.addBindValue(trackId);
        insert.addBindValue(startedAt);
        insert.addBindValue(listenedMs);
        insert.addBindValue(play.value("counted"_L1).toBool() ? 1 : 0);
        if (!insert.exec())
            return fail(insert);
        ++added;
    }
    if (!db.commit()) {
        logFailure(db);
        return -1;
    }
    return added;
}
