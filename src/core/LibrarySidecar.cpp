#include "core/LibrarySidecar.h"

#include "core/LibraryDatabase.h"
#include "core/LibraryLocator.h"

#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>
#include <QSaveFile>
#include <QSet>

using namespace Qt::StringLiterals;

QString LibrarySidecar::root(const QString &libraryFolder)
{
    return QDir::cleanPath(QDir::fromNativeSeparators(libraryFolder)) + u'/';
}

namespace {

// Path relative to the folder, empty if outside it. The database keys use forward slashes.
QString relative(const QString &path, const QString &prefix)
{
    const QString clean = QDir::cleanPath(QDir::fromNativeSeparators(path));
    return clean.startsWith(prefix, Qt::CaseInsensitive) ? clean.mid(prefix.size()) : QString();
}

} // namespace

// Drops names that would leave the folder ("../") or are absolute.
QString LibrarySidecar::absolute(const QString &relativePath, const QString &prefix)
{
    const QString clean = QDir::cleanPath(relativePath);
    if (clean.isEmpty() || clean.startsWith(u"../"_s) || clean == u".."_s || QDir::isAbsolutePath(clean))
        return {};
    return prefix + clean;
}

QJsonObject LibrarySidecar::toJson(const LibraryDatabase &data, const QString &libraryFolder)
{
    const QString prefix = root(libraryFolder);

    QJsonObject songs;
    for (const QString &path : data.metaPaths()) {
        const QString file = relative(path, prefix);
        if (file.isEmpty())
            continue;
        QJsonObject song;
        if (const double stars = data.rating(path); stars > 0)
            song[u"rating"_s] = stars;
        if (const std::optional<double> db = data.replayGainDb(path))
            song[u"volumeDb"_s] = *db;
        if (!song.isEmpty())
            songs[file] = song;
    }
    QJsonArray favorites; // most recent first, as LibraryDatabase::favorites()
    for (const QString &path : data.favorites())
        if (const QString file = relative(path, prefix); !file.isEmpty())
            favorites.append(file);
    QJsonArray playlists;
    for (const Playlist &playlist : data.playlists()) {
        QJsonArray tracks;
        for (const QString &path : data.playlistTracks(playlist.id))
            if (const QString file = relative(path, prefix); !file.isEmpty())
                tracks.append(file);
        playlists.append(QJsonObject{{u"name"_s, playlist.name}, {u"uid"_s, playlist.uid}, {u"tracks"_s, tracks},
                                     {u"modified"_s, playlist.modifiedAt}});
    }

    return QJsonObject{{u"version"_s, 1}, {u"songs"_s, songs}, {u"favorites"_s, favorites}, {u"playlists"_s, playlists}};
}

bool LibrarySidecar::write(const LibraryDatabase &data, const QString &libraryFolder)
{
    if (libraryFolder.isEmpty() || !QDir(libraryFolder).exists())
        return false;
    QSaveFile out(root(libraryFolder) + QLatin1StringView(kFileName));
    if (!out.open(QIODevice::WriteOnly))
        return false;
    out.write(QJsonDocument(toJson(data, libraryFolder)).toJson());
    return out.commit();
}

bool LibrarySidecar::read(LibraryDatabase &data, const QString &libraryFolder)
{
    if (libraryFolder.isEmpty())
        return false;
    const QString prefix = root(libraryFolder);
    QFile file(prefix + QLatin1StringView(kFileName));
    if (!file.open(QIODevice::ReadOnly))
        return false;
    return merge(data, QJsonDocument::fromJson(file.readAll()).object(), libraryFolder);
}

bool LibrarySidecar::merge(LibraryDatabase &data, const QJsonObject &doc, const QString &libraryFolder, bool overwrite)
{
    if (libraryFolder.isEmpty())
        return false;
    const QString prefix = root(libraryFolder);
    bool changed = false;
    // The doc's path, or where that song really is under this folder.
    LibraryLocator locator(libraryFolder);
    const auto local = [&](const QString &relativePath) {
        const QString path = absolute(relativePath, prefix);
        if (path.isEmpty() || QFileInfo::exists(path))
            return path;
        const QString found = locator.find(relativePath);
        return found.isEmpty() ? path : found;
    };

    const QJsonObject songs = doc.value(u"songs"_s).toObject();
    for (auto it = songs.begin(); it != songs.end(); ++it) {
        const QString path = local(it.key());
        if (path.isEmpty())
            continue;
        const QJsonObject song = it.value().toObject();
        const double stars = song.value(u"rating"_s).toDouble();
        if (stars >= 0.5 && stars <= 5 && data.rating(path) != stars && (overwrite || data.rating(path) == 0))
            changed |= data.setRating(path, stars);
        if (song.contains(u"volumeDb"_s) && (overwrite || !data.replayGainDb(path)))
            changed |= data.setReplayGainDb(path, song.value(u"volumeDb"_s).toDouble());
    }

    // Oldest first, so the newest ends up first in Favorites.
    // shortcut: same-second favorites sort by path, not file order; store timestamps if order matters.
    const QJsonArray favorites = doc.value(u"favorites"_s).toArray();
    for (qsizetype i = favorites.size() - 1; i >= 0; --i) {
        const QString path = local(favorites.at(i).toString());
        if (!path.isEmpty() && !data.isFavorite(path))
            changed |= data.setFavorite(path, true);
    }

    // Same playlist (by id, else by name) on both sides: the newer song list wins (adds, removes and order). Older docs carry no
    // "modified" (0) and never replace a list.
    // shortcut: compares the two devices' clocks; a clock far off picks the wrong side, add a sync counter if seen.
    QHash<QString, Playlist> mine;
    QHash<QString, Playlist> byUid;
    for (const Playlist &playlist : data.playlists()) {
        mine.insert(playlist.name.toCaseFolded(), playlist);
        byUid.insert(playlist.uid, playlist);
    }
    for (const QJsonValue &value : doc.value(u"playlists"_s).toArray()) {
        const QJsonObject playlist = value.toObject();
        const QString name = playlist.value(u"name"_s).toString().trimmed();
        if (name.isEmpty())
            continue;
        const qint64 modified = playlist.value(u"modified"_s).toInteger();
        QStringList paths;
        for (const QJsonValue &track : playlist.value(u"tracks"_s).toArray())
            if (const QString path = local(track.toString()); !path.isEmpty())
                paths.append(path);
        const QString uid = playlist.value(u"uid"_s).toString(); // older docs have none
        auto it = byUid.constFind(uid);
        if (it == byUid.cend())
            it = mine.constFind(name.toCaseFolded());
        if (it != byUid.cend() && it != mine.cend()) {
            if (it->id != 0 && modified > it->modifiedAt) {
                if (data.playlistTracks(it->id) != paths)
                    changed |= data.setPlaylistTracks(it->id, paths, modified);
                else
                    data.setPlaylistTracks(it->id, paths, modified); // same songs: only the time moves
            }
            continue;
        }
        if (const qint64 id = data.createPlaylist(name, paths, uid)) {
            if (modified > 0)
                data.setPlaylistTracks(id, paths, modified); // keeps their time, so the lists compare equal
            mine.insert(name.toCaseFolded(), {id, name, int(paths.size()), modified, uid, 0, {}});
            changed = true;
        }
    }
    return changed;
}

// Only for computers that know playlists by name (0.5.0 and older); PlaylistSync goes by ids.
QJsonArray LibrarySidecar::deletesToSend(const QVariantMap &deletedAt, const QStringList &fromComputer,
                                         const QJsonArray &computerPlaylists)
{
    QHash<QString, qint64> modified; // newest of each name: the computer deletes by name, so all of them go
    for (const QJsonValue &playlist : computerPlaylists) {
        qint64 &time = modified[playlist[u"name"_s].toString().trimmed().toLower()];
        time = qMax(time, playlist[u"modified"_s].toInteger());
    }
    QJsonArray names;
    for (auto it = deletedAt.begin(); it != deletedAt.end(); ++it)
        if (fromComputer.contains(it.key(), Qt::CaseInsensitive) && modified.value(it.key()) <= it.value().toLongLong())
            names.append(it.key());
    return names;
}
