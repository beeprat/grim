#include "core/LibraryDatabase.h"
#include "core/ReplayGain.h"

#include <QDateTime>
#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QSqlError>
#include <QSqlQuery>
#include <QUuid>
#include <QtLogging>

#include <algorithm>
#include <cmath>
#include <atomic>

using namespace Qt::StringLiterals;

namespace {

constexpr int kSchemaVersion = 5;

std::atomic<int> s_connectionCounter{0};

bool logFailure(const QSqlQuery &query)
{
    qWarning().noquote() << "LibraryDatabase:" << query.lastError().text() << "in" << query.lastQuery();
    return false;
}

bool logFailure(const QSqlDatabase &db)
{
    qWarning().noquote() << "LibraryDatabase:" << db.lastError().text();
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

LibraryDatabase::LibraryDatabase()
    : m_connectionName(u"library_%1"_s.arg(++s_connectionCounter))
{
}

LibraryDatabase::~LibraryDatabase()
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

QSqlDatabase LibraryDatabase::database() const
{
    return QSqlDatabase::database(m_connectionName, false);
}

bool LibraryDatabase::open(const QString &filePath)
{
    QSqlDatabase db = QSqlDatabase::addDatabase(u"QSQLITE"_s, m_connectionName);
    db.setDatabaseName(filePath);
    if (!db.open()) {
        qWarning().noquote() << "LibraryDatabase: cannot open" << filePath << db.lastError().text();
        return false;
    }

    QSqlQuery query(db);
    if (!query.exec(u"PRAGMA foreign_keys = ON"_s) || !query.exec(u"PRAGMA journal_mode = WAL"_s))
        return logFailure(query);
    query.finish(); // journal_mode returns a row; an active statement blocks COMMIT
    if (!migrate())
        return false;

    if (!query.exec(u"SELECT path, rating, favorite, replaygain_db FROM track_meta"_s))
        return logFailure(query);
    while (query.next()) {
        const QVariant ownDb = query.value(3);
        m_meta.insert(query.value(0).toString(), {query.value(1).toDouble(), query.value(2).toBool(),
                                                  ownDb.isNull() ? std::nullopt : std::optional(ownDb.toDouble())});
    }
    return true;
}

bool LibraryDatabase::isOpen() const
{
    return database().isOpen();
}

bool LibraryDatabase::backupDaily(const QString &filePath, const QString &backupDir, const QDate &today)
{
    constexpr int kKept = 7;
    const QDir dir(backupDir);
    const QString target = dir.filePath(u"library-%1.sqlite"_s.arg(today.toString(Qt::ISODate)));
    if (!QFileInfo::exists(filePath) || QFileInfo::exists(target))
        return false;
    QDir().mkpath(backupDir);
    const QString part = target + u".part"_s; // a copy that broke off never counts as a backup
    QFile::remove(part);
    const QString connection = u"library_backup"_s;
    bool ok = false;
    {
        QSqlDatabase db = QSqlDatabase::addDatabase(u"QSQLITE"_s, connection);
        db.setDatabaseName(filePath);
        if (db.open()) { // VACUUM INTO, not a file copy: that would miss what is still in the -wal file
            QSqlQuery query(db);
            query.prepare(u"VACUUM INTO ?"_s);
            query.addBindValue(QDir::toNativeSeparators(part));
            ok = query.exec() || logFailure(query);
        }
        db.close();
        if (ok) { // another id, see uid(); a copy of an older schema gets one when it is migrated
            db.setDatabaseName(part);
            ok = db.open();
            if (ok && db.tables().contains(u"library_info"_s)) {
                QSqlQuery query(db);
                ok = query.exec(u"UPDATE library_info SET uid = lower(hex(randomblob(16)))"_s) || logFailure(query);
            }
            db.close();
        }
    }
    QSqlDatabase::removeDatabase(connection);
    if (!ok || !QFile::rename(part, target)) {
        QFile::remove(part);
        return false;
    }
    const QStringList copies = dir.entryList({u"library-*.sqlite"_s}, QDir::Files, QDir::Name);
    for (qsizetype i = 0; i < copies.size() - kKept; ++i)
        QFile::remove(dir.filePath(copies.at(i)));
    return true;
}

QString LibraryDatabase::uid() const
{
    QSqlQuery query(database());
    if (!query.exec(u"SELECT uid FROM library_info"_s) || !query.next())
        return {};
    return query.value(0).toString();
}

bool LibraryDatabase::migrate()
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
        qWarning() << "LibraryDatabase: schema version" << version << "is newer than this build supports";
        return false;
    }

    // One list of statements per version step. Never edit a shipped step; append a new one.
    const QList<QStringList> steps = {
        // 0 -> 1
        {
            uR"(CREATE TABLE track_meta (
                    path         TEXT    PRIMARY KEY,
                    rating       INTEGER NOT NULL DEFAULT 0 CHECK (rating BETWEEN 0 AND 5),
                    favorite     INTEGER NOT NULL DEFAULT 0 CHECK (favorite IN (0, 1)),
                    favorited_at INTEGER NOT NULL DEFAULT 0
                ))"_s,
            uR"(CREATE TABLE playlists (
                    id         INTEGER PRIMARY KEY,
                    name       TEXT    NOT NULL,
                    created_at INTEGER NOT NULL
                ))"_s,
            uR"(CREATE TABLE playlist_tracks (
                    playlist_id INTEGER NOT NULL REFERENCES playlists(id) ON DELETE CASCADE,
                    position    INTEGER NOT NULL,
                    path        TEXT    NOT NULL,
                    PRIMARY KEY (playlist_id, position)
                ))"_s,
        },
        // 1 -> 2: per-song ReplayGain mode, -1 = follow the setting
        {
            u"ALTER TABLE track_meta ADD COLUMN replaygain INTEGER NOT NULL DEFAULT -1 CHECK (replaygain BETWEEN -1 AND 2)"_s,
        },
        // 2 -> 3: the per-song mode became a per-song volume adjustment in dB, NULL = use the tags
        {
            u"ALTER TABLE track_meta DROP COLUMN replaygain"_s,
            u"ALTER TABLE track_meta ADD COLUMN replaygain_db REAL"_s,
        },
        // 3 -> 4: when a playlist's songs last changed, so sync keeps the newer list
        {
            u"ALTER TABLE playlists ADD COLUMN modified_at INTEGER NOT NULL DEFAULT 0"_s,
        },
        // 4 -> 5: ids for sync, so renames and deletes do not go by name, and what the last sync left
        {
            u"ALTER TABLE playlists ADD COLUMN uid TEXT NOT NULL DEFAULT ''"_s,
            u"UPDATE playlists SET uid = lower(hex(randomblob(16)))"_s,
            u"ALTER TABLE playlists ADD COLUMN synced_at INTEGER NOT NULL DEFAULT 0"_s,
            u"ALTER TABLE playlists ADD COLUMN synced_name TEXT NOT NULL DEFAULT ''"_s,
            u"CREATE TABLE library_info (uid TEXT NOT NULL)"_s,
            u"INSERT INTO library_info (uid) VALUES (lower(hex(randomblob(16))))"_s,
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

double LibraryDatabase::rating(const QString &path) const
{
    return m_meta.value(path).rating;
}

bool LibraryDatabase::isFavorite(const QString &path) const
{
    return m_meta.value(path).favorite;
}

bool LibraryDatabase::movePath(const QString &oldPath, const QString &newPath)
{
    QSqlDatabase db = QSqlDatabase::database(m_connectionName);
    if (!db.transaction())
        return false;
    // A row left over at the new path (a song that was there before) gives way.
    const QStringList steps{
        u"DELETE FROM track_meta WHERE path = :new AND :new <> :old"_s,
        u"UPDATE track_meta SET path = :new WHERE path = :old"_s,
        u"UPDATE playlist_tracks SET path = :new WHERE path = :old"_s,
    };
    for (const QString &step : steps) {
        QSqlQuery query(db);
        query.prepare(step);
        if (step.contains(u":new"_s))
            query.bindValue(u":new"_s, newPath);
        query.bindValue(u":old"_s, oldPath);
        if (!query.exec()) {
            db.rollback();
            return false;
        }
    }
    return db.commit();
}

bool LibraryDatabase::setRating(const QString &path, double stars)
{
    if (path.isEmpty() || stars < 0 || stars > 5 || stars * 2 != std::floor(stars * 2))
        return false;
    Meta meta = m_meta.value(path);
    meta.rating = stars;
    return saveMeta(path, meta);
}

bool LibraryDatabase::setFavorite(const QString &path, bool favorite)
{
    if (path.isEmpty())
        return false;
    Meta meta = m_meta.value(path);
    meta.favorite = favorite;
    return saveMeta(path, meta);
}

std::optional<double> LibraryDatabase::replayGainDb(const QString &path) const
{
    return m_meta.value(path).replayGainDb;
}

bool LibraryDatabase::setReplayGainDb(const QString &path, std::optional<double> db)
{
    if (path.isEmpty() || (db && !(std::abs(*db) <= ReplayGain::kMaxAdjustDb)))
        return false;
    Meta meta = m_meta.value(path);
    meta.replayGainDb = db;
    return saveMeta(path, meta);
}

bool LibraryDatabase::saveMeta(const QString &path, const Meta &meta)
{
    QSqlQuery query(database());
    query.prepare(uR"(INSERT INTO track_meta (path, rating, favorite, favorited_at, replaygain_db) VALUES (?, ?, ?, ?, ?)
                      ON CONFLICT(path) DO UPDATE SET
                          rating = excluded.rating,
                          favorite = excluded.favorite,
                          replaygain_db = excluded.replaygain_db,
                          favorited_at = CASE WHEN excluded.favorite AND NOT track_meta.favorite
                                              THEN excluded.favorited_at ELSE track_meta.favorited_at END)"_s);
    query.addBindValue(path);
    query.addBindValue(meta.rating);
    query.addBindValue(meta.favorite ? 1 : 0);
    query.addBindValue(QDateTime::currentSecsSinceEpoch());
    query.addBindValue(meta.replayGainDb ? QVariant(*meta.replayGainDb) : QVariant(QMetaType::fromType<double>()));
    if (!query.exec())
        return logFailure(query);
    m_meta.insert(path, meta);
    return true;
}

QStringList LibraryDatabase::favorites() const
{
    QSqlQuery query(database());
    if (!query.exec(u"SELECT path FROM track_meta WHERE favorite = 1 ORDER BY favorited_at DESC, path"_s)) {
        logFailure(query);
        return {};
    }
    QStringList paths;
    while (query.next())
        paths.append(query.value(0).toString());
    return paths;
}

QStringList LibraryDatabase::metaPaths() const
{
    return m_meta.keys();
}

QList<Playlist> LibraryDatabase::playlists() const
{
    QSqlQuery query(database());
    if (!query.exec(uR"(SELECT p.id, p.name, COUNT(t.path), p.modified_at, p.uid, p.synced_at, p.synced_name
                        FROM playlists p LEFT JOIN playlist_tracks t ON t.playlist_id = p.id
                        GROUP BY p.id
                        ORDER BY p.name COLLATE NOCASE)"_s)) {
        logFailure(query);
        return {};
    }
    QList<Playlist> result;
    while (query.next())
        result.append({query.value(0).toLongLong(), query.value(1).toString(), query.value(2).toInt(),
                       query.value(3).toLongLong(), query.value(4).toString(), query.value(5).toLongLong(),
                       query.value(6).toString()});
    return result;
}

qint64 LibraryDatabase::createPlaylist(const QString &name, const QStringList &paths, const QString &uid)
{
    if (name.trimmed().isEmpty())
        return 0;
    QSqlDatabase db = database();
    if (!db.transaction()) {
        logFailure(db);
        return 0;
    }
    QSqlQuery insert(db);
    // The time as the id: SQLite would give the last one's again after a delete, and pictures are stored by id.
    insert.prepare(u"INSERT INTO playlists (id, name, created_at, uid)"
                   " VALUES (max(?, (SELECT ifnull(max(id), 0) + 1 FROM playlists)), ?, ?, ?)"_s);
    insert.addBindValue(QDateTime::currentMSecsSinceEpoch());
    insert.addBindValue(name.trimmed());
    insert.addBindValue(QDateTime::currentSecsSinceEpoch());
    insert.addBindValue(uid.isEmpty() ? QString::fromLatin1(QUuid::createUuid().toRfc4122().toHex()) : uid);
    if (!insert.exec()) {
        logFailure(insert);
        db.rollback();
        return 0;
    }
    const qint64 id = insert.lastInsertId().toLongLong();
    if (!db.commit()) {
        logFailure(db);
        return 0;
    }
    if (!paths.isEmpty() && !addToPlaylist(id, paths))
        return 0;
    return id;
}

qint64 LibraryDatabase::restorePlaylist(const Playlist &playlist, const QStringList &paths)
{
    const qint64 made = createPlaylist(playlist.name, {}, playlist.uid);
    if (made == 0)
        return 0;
    qint64 id = made;
    QSqlQuery query(database());
    query.prepare(u"UPDATE OR IGNORE playlists SET id = ? WHERE id = ?"_s); // taken meanwhile: keeps the new one
    query.addBindValue(playlist.id);
    query.addBindValue(made);
    if (query.exec() && query.numRowsAffected() > 0)
        id = playlist.id;
    if (!setPlaylistTracks(id, paths, playlist.modifiedAt)
        || !setPlaylistSynced(id, playlist.uid, playlist.syncedAt, playlist.syncedName))
        return 0;
    return id;
}

bool LibraryDatabase::setPlaylistSynced(qint64 id, const QString &uid, qint64 syncedAt, const QString &syncedName)
{
    QSqlQuery query(database());
    query.prepare(u"UPDATE playlists SET uid = ?, synced_at = ?, synced_name = ? WHERE id = ?"_s);
    query.addBindValue(uid);
    query.addBindValue(syncedAt);
    query.addBindValue(syncedName.isNull() ? u""_s : syncedName);
    query.addBindValue(id);
    return query.exec() || logFailure(query);
}

bool LibraryDatabase::renamePlaylist(qint64 id, const QString &name)
{
    if (name.trimmed().isEmpty())
        return false;
    QSqlQuery query(database());
    query.prepare(u"UPDATE playlists SET name = ? WHERE id = ?"_s);
    query.addBindValue(name.trimmed());
    query.addBindValue(id);
    return query.exec() || logFailure(query);
}

void LibraryDatabase::moveDocuments(const QString &documents)
{
    QSqlQuery query(database());
    if (!query.exec(u"SELECT substr(path, 1, instr(path, '/Documents/') + 10) FROM track_meta UNION SELECT substr(path, 1, instr(path, '/Documents/') + 10) FROM playlist_tracks"_s))
        return void(logFailure(query));
    QStringList old;
    while (query.next())
        if (const QString folder = query.value(0).toString(); folder.endsWith(u"/Documents/"_s) && folder != documents)
            old.append(folder);
    query.finish();
    for (const QString &folder : std::as_const(old))
        moveFolder(folder, documents);
}

bool LibraryDatabase::moveFolder(const QString &from, const QString &to)
{
    const qsizetype n = from.size();
    const QString moved = u"? || substr(path, %1)"_s.arg(n + 1);
    const QString under = u"substr(path, 1, %1) = ?"_s.arg(n);
    return runAll(database(), {
        {u"UPDATE OR IGNORE track_meta SET path = %1 WHERE %2"_s.arg(moved, under), {to, from}},
        {u"DELETE FROM track_meta WHERE %1"_s.arg(under), {from}},
        {u"UPDATE playlist_tracks SET path = %1 WHERE %2"_s.arg(moved, under), {to, from}},
    });
}

bool LibraryDatabase::deletePlaylist(qint64 id)
{
    QSqlQuery query(database());
    query.prepare(u"DELETE FROM playlists WHERE id = ?"_s); // tracks go with ON DELETE CASCADE
    query.addBindValue(id);
    return query.exec() || logFailure(query);
}

QStringList LibraryDatabase::playlistTracks(qint64 id) const
{
    QSqlQuery query(database());
    query.prepare(u"SELECT path FROM playlist_tracks WHERE playlist_id = ? ORDER BY position"_s);
    query.addBindValue(id);
    if (!query.exec()) {
        logFailure(query);
        return {};
    }
    QStringList paths;
    while (query.next())
        paths.append(query.value(0).toString());
    return paths;
}

bool LibraryDatabase::addToPlaylist(qint64 id, const QStringList &paths)
{
    QSqlDatabase db = database();
    if (!db.transaction())
        return logFailure(db);

    QSqlQuery next(db);
    next.prepare(u"SELECT COALESCE(MAX(position) + 1, 0) FROM playlist_tracks WHERE playlist_id = ?"_s);
    next.addBindValue(id);
    if (!next.exec() || !next.next()) {
        logFailure(next);
        db.rollback();
        return false;
    }
    qint64 position = next.value(0).toLongLong();
    next.finish();

    QSqlQuery insert(db);
    insert.prepare(u"INSERT INTO playlist_tracks (playlist_id, position, path) VALUES (?, ?, ?)"_s);
    for (const QString &path : paths) {
        insert.addBindValue(id);
        insert.addBindValue(position++);
        insert.addBindValue(path);
        if (!insert.exec()) {
            logFailure(insert);
            db.rollback();
            return false;
        }
    }
    return (db.commit() || logFailure(db)) && touchPlaylist(id, QDateTime::currentMSecsSinceEpoch());
}

bool LibraryDatabase::touchPlaylist(qint64 id, qint64 modifiedAt)
{
    QSqlQuery query(database());
    query.prepare(u"UPDATE playlists SET modified_at = ? WHERE id = ?"_s);
    query.addBindValue(modifiedAt);
    query.addBindValue(id);
    return query.exec() || logFailure(query);
}

bool LibraryDatabase::setPlaylistTracks(qint64 id, const QStringList &paths, qint64 modifiedAt)
{
    QSqlDatabase db = database();
    if (!db.transaction())
        return logFailure(db);
    QSqlQuery query(db);
    query.prepare(u"DELETE FROM playlist_tracks WHERE playlist_id = ?"_s);
    query.addBindValue(id);
    if (!query.exec()) {
        logFailure(query);
        db.rollback();
        return false;
    }
    query.prepare(u"INSERT INTO playlist_tracks (playlist_id, position, path) VALUES (?, ?, ?)"_s);
    for (qsizetype i = 0; i < paths.size(); ++i) {
        query.addBindValue(id);
        query.addBindValue(i);
        query.addBindValue(paths.at(i));
        if (!query.exec()) {
            logFailure(query);
            db.rollback();
            return false;
        }
    }
    query.prepare(u"UPDATE playlists SET modified_at = ? WHERE id = ?"_s);
    query.addBindValue(modifiedAt);
    query.addBindValue(id);
    if (!query.exec()) {
        logFailure(query);
        db.rollback();
        return false;
    }
    return db.commit() || logFailure(db);
}

bool LibraryDatabase::insertIntoPlaylist(qint64 id, int position, const QString &path)
{
    // Append, then rotate it into place: positions stay dense (0..n-1).
    if (!addToPlaylist(id, {path}))
        return false;
    QSqlDatabase db = database();
    QSqlQuery last(db);
    last.prepare(u"SELECT MAX(position) FROM playlist_tracks WHERE playlist_id = ?"_s);
    last.addBindValue(id);
    if (!last.exec() || !last.next())
        return logFailure(last);
    const int end = last.value(0).toInt();
    last.finish();
    const int at = qBound(0, position, end);
    if (at == end)
        return true;
    if (!db.transaction())
        return logFailure(db);
    // Via negative numbers, as removeFromPlaylist: p -> -p-2 for p >= at, then the new row (last) takes `at`.
    QSqlQuery query(db);
    const auto run = [&](const QString &sql, const QList<QVariant> &values) {
        query.prepare(sql);
        for (const QVariant &value : values)
            query.addBindValue(value);
        return query.exec();
    };
    if (!run(u"UPDATE playlist_tracks SET position = -position - 2 WHERE playlist_id = ? AND position >= ?"_s, {id, at})
        || !run(u"UPDATE playlist_tracks SET position = ? WHERE playlist_id = ? AND position = ?"_s, {at, id, -end - 2})
        || !run(u"UPDATE playlist_tracks SET position = -position - 1 WHERE playlist_id = ? AND position < 0"_s, {id})) {
        logFailure(query);
        db.rollback();
        return false;
    }
    return db.commit() || logFailure(db);
}

bool LibraryDatabase::removeFromPlaylist(qint64 id, int position)
{
    // Positions stay dense (0..n-1): delete, then shift everything after it down by one.
    QSqlDatabase db = database();
    if (!db.transaction())
        return logFailure(db);
    QSqlQuery query(db);
    query.prepare(u"DELETE FROM playlist_tracks WHERE playlist_id = ? AND position = ?"_s);
    query.addBindValue(id);
    query.addBindValue(position);
    if (!query.exec()) {
        logFailure(query);
        db.rollback();
        return false;
    }
    // Shift via negative numbers: a direct "position - 1" can hit the primary key mid-update.
    // Pass 1: p -> -p for everything after the removed row. Pass 2: -p -> p - 1.
    query.prepare(u"UPDATE playlist_tracks SET position = -position WHERE playlist_id = ? AND position > ?"_s);
    query.addBindValue(id);
    query.addBindValue(position);
    const bool negated = query.exec();
    query.prepare(u"UPDATE playlist_tracks SET position = -position - 1 WHERE playlist_id = ? AND position < 0"_s);
    query.addBindValue(id);
    if (!negated || !query.exec()) {
        logFailure(query);
        db.rollback();
        return false;
    }
    return (db.commit() || logFailure(db)) && touchPlaylist(id, QDateTime::currentMSecsSinceEpoch());
}
