#pragma once

#include <QDate>
#include <QHash>
#include <QList>
#include <QSqlDatabase>
#include <QString>
#include <QStringList>

#include <optional>

struct Playlist
{
    qint64 id = 0;
    QString name;
    int trackCount = 0;
    qint64 modifiedAt = 0; // ms since epoch of the last song change; sync keeps the newer song list
    QString uid; // the same playlist on every device, whatever its name
    // Phone: modifiedAt and name as of the last sync with the computer (PlaylistSync); empty name = never synced.
    qint64 syncedAt = 0;
    QString syncedName;
};

// The user's own data about tracks: star ratings, favorites and playlists,
// in library.sqlite, keyed by absolute file path (forward slashes).
// Ratings and favorites are cached in memory, so lookups are cheap enough for
// every visible row. Not thread-safe: use it only from the thread that opened it.
class LibraryDatabase
{
public:
    LibraryDatabase();
    ~LibraryDatabase();
    LibraryDatabase(const LibraryDatabase &) = delete;
    LibraryDatabase &operator=(const LibraryDatabase &) = delete;

    // Opens or creates the file and migrates the schema. Call once.
    bool open(const QString &filePath);
    // Every path under `from` moves under `to` (both end in '/'): iOS gives the app a new container
    // folder on updates. Where both paths exist, the one already under `to` wins.
    bool moveFolder(const QString &from, const QString &to);
    // moveFolder() from every other ".../Documents/" folder found in the paths to `documents`.
    void moveDocuments(const QString &documents);
    bool isOpen() const;
    // Copies the database into `backupDir` as library-<today>.sqlite, once a day, and keeps the newest 7.
    // Call before open(): a copy of the old schema is what an older version of the app can still read.
    static bool backupDaily(const QString &filePath, const QString &backupDir, const QDate &today);
    // Names this database: a new or restored one has another id, so sync does not take what it lacks for deletes.
    QString uid() const;

    double rating(const QString &path) const; // 0 = not rated, else 0.5..5 in halves
    // A renamed or moved song keeps its rating, favorite, volume adjustment and playlist places.
    bool movePath(const QString &oldPath, const QString &newPath);
    bool setRating(const QString &path, double stars);
    bool isFavorite(const QString &path) const;
    bool setFavorite(const QString &path, bool favorite);
    QStringList favorites() const; // most recently favorited first
    // The song's own volume adjustment in dB (replaces its ReplayGain tags); none = use the tags.
    std::optional<double> replayGainDb(const QString &path) const;
    bool setReplayGainDb(const QString &path, std::optional<double> db);

    // Every song with a rating, favorite or volume adjustment stored.
    QStringList metaPaths() const;

    QList<Playlist> playlists() const; // by name
    // 0 on failure. uid: the other device's, from sync; empty makes a new one.
    qint64 createPlaylist(const QString &name, const QStringList &paths, const QString &uid = {});
    // Brings a deleted playlist back as it was, with its old id if that is still free. 0 on failure.
    qint64 restorePlaylist(const Playlist &playlist, const QStringList &paths);
    // Sync: takes over the computer's uid and remembers what both sides now have.
    bool setPlaylistSynced(qint64 id, const QString &uid, qint64 syncedAt, const QString &syncedName);
    bool renamePlaylist(qint64 id, const QString &name);
    bool deletePlaylist(qint64 id);
    QStringList playlistTracks(qint64 id) const; // in playlist order
    bool addToPlaylist(qint64 id, const QStringList &paths);
    bool removeFromPlaylist(qint64 id, int position);
    bool insertIntoPlaylist(qint64 id, int position, const QString &path); // undo of a removal
    // Replaces the songs (sync: the other device's newer list), stamped with that device's change time.
    bool setPlaylistTracks(qint64 id, const QStringList &paths, qint64 modifiedAt);

private:
    struct Meta
    {
        double rating = 0;
        bool favorite = false;
        std::optional<double> replayGainDb;
    };

    QSqlDatabase database() const;
    bool migrate();
    bool saveMeta(const QString &path, const Meta &meta);
    bool touchPlaylist(qint64 id, qint64 modifiedAt);

    QString m_connectionName;
    QHash<QString, Meta> m_meta;
};
