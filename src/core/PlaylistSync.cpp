#include "core/PlaylistSync.h"

#include "core/LibraryDatabase.h"
#include "core/LibrarySidecar.h"

#include <QDateTime>
#include <QHash>
#include <QJsonArray>
#include <QJsonDocument>
#include <QMap>
#include <QSet>
#include <QSettings>

using namespace Qt::StringLiterals;

namespace {

struct Remote
{
    QString uid;
    QString name;
    QStringList paths;
    qint64 modified = 0;
    QJsonObject json;
};

QList<Remote> playlistsOf(const QJsonObject &doc, const QString &folder)
{
    const QString prefix = LibrarySidecar::root(folder);
    QList<Remote> result;
    for (const QJsonValue &value : doc.value(u"playlists"_s).toArray()) {
        Remote playlist{value[u"uid"_s].toString(), value[u"name"_s].toString().trimmed(), {},
                        value[u"modified"_s].toInteger(), value.toObject()};
        if (playlist.uid.isEmpty() || playlist.name.isEmpty())
            continue;
        for (const QJsonValue &track : value[u"tracks"_s].toArray())
            if (const QString path = LibrarySidecar::absolute(track.toString(), prefix); !path.isEmpty())
                playlist.paths.append(path);
        result.append(playlist);
    }
    return result;
}

// Pairs each of theirs with one of ours: by uid, then by name among those left over (made on both sides, or
// from before playlists had ids). Not paired: id 0.
QList<Playlist> pair(const QList<Remote> &theirs, const QList<Playlist> &ours)
{
    QHash<QString, Playlist> byUid;
    for (const Playlist &playlist : ours)
        byUid.insert(playlist.uid, playlist);
    QSet<QString> theirUids;
    for (const Remote &remote : theirs)
        theirUids.insert(remote.uid);
    QMultiHash<QString, Playlist> byName;
    for (const Playlist &playlist : ours)
        if (!theirUids.contains(playlist.uid))
            byName.insert(playlist.name.toCaseFolded(), playlist);
    QList<Playlist> result;
    for (const Remote &remote : theirs) {
        Playlist mine = byUid.value(remote.uid);
        if (mine.id == 0 && !remote.json.contains(u"base"_s))
            mine = byName.take(remote.name.toCaseFolded());
        result.append(mine);
    }
    return result;
}

QJsonObject withoutPlaylists(QJsonObject doc)
{
    doc.remove(u"playlists"_s);
    return doc;
}

QString nameKey(const QString &name)
{
    return name.trimmed().toLower();
}

// A phone that goes by name: not the playlists deleted here, and drop the ones deleted there.
bool takePhoneByName(LibraryDatabase &data, QJsonObject doc, const QString &folder, QSettings &settings)
{
    bool changed = false;
    const QStringList deletedHere = settings.value(PlaylistSync::kDeletedKey).toStringList();
    QStringList here;
    for (const Playlist &playlist : data.playlists())
        here.append(nameKey(playlist.name));
    QJsonArray kept;
    QStringList stillThere;
    for (const QJsonValue &playlist : doc.value(u"playlists"_s).toArray()) {
        const QString name = nameKey(playlist[u"name"_s].toString());
        stillThere.append(name);
        // "known": the phone got it from here, so if it is gone here it was deleted here
        if (!deletedHere.contains(name) && (!playlist[u"known"_s].toBool() || here.contains(name)))
            kept.append(playlist);
    }
    // The phone no longer has these: it applied the delete, so the tombstone can go.
    QStringList pruned = deletedHere;
    pruned.removeIf([&](const QString &name) { return !stillThere.contains(name); });
    if (pruned != deletedHere)
        settings.setValue(PlaylistSync::kDeletedKey, pruned);
    doc.insert(u"playlists"_s, kept);
    // and drops the ones deleted (or renamed) on the phone, so the reply does not bring them back
    const QJsonArray deletedThere = doc.value(u"deletedPlaylists"_s).toArray();
    for (const Playlist &playlist : data.playlists())
        if (deletedThere.contains(QJsonValue(nameKey(playlist.name))))
            changed |= data.deletePlaylist(playlist.id);
    return LibrarySidecar::merge(data, doc, folder) || changed;
}

// A computer that goes by name: drop playlists it deleted.
bool takeComputerByName(LibraryDatabase &data, const QJsonObject &doc, const QString &folder, QSettings &settings)
{
    bool changed = false;
    // Only ones it sent last time: one made here with a name it once deleted is not its to drop.
    QStringList theirs;
    for (const QJsonValue &playlist : doc.value(u"playlists"_s).toArray())
        theirs.append(playlist[u"name"_s].toString().trimmed());
    const QStringList before = settings.value(PlaylistSync::kComputerPlaylistsKey).toStringList();
    for (const Playlist &playlist : data.playlists())
        if (before.contains(playlist.name, Qt::CaseInsensitive) && !theirs.contains(playlist.name, Qt::CaseInsensitive))
            changed |= data.deletePlaylist(playlist.id);
    settings.setValue(PlaylistSync::kComputerPlaylistsKey, theirs);
    // The computer has answered the phone's deletes. A kept tombstone would delete a later playlist
    // of that name there.
    settings.remove(PlaylistSync::kDeletedKey);
    settings.remove(PlaylistSync::kDeletedAtKey);
    return LibrarySidecar::merge(data, doc, folder, true) || changed;
}

} // namespace

void PlaylistSync::markDeleted(QSettings &settings, const Playlist &playlist)
{
    unmarkDeleted(settings, playlist);
    const QString key = nameKey(playlist.name);
    settings.setValue(kDeletedKey, settings.value(kDeletedKey).toStringList() << key);
    QVariantMap times = settings.value(kDeletedAtKey).toMap();
    times.insert(key, QDateTime::currentMSecsSinceEpoch());
    settings.setValue(kDeletedAtKey, times);
    if (!playlist.syncedName.isEmpty()) {
        QVariantMap ids = settings.value(kDeletedIdsKey).toMap();
        ids.insert(playlist.uid, playlist.syncedAt);
        settings.setValue(kDeletedIdsKey, ids);
    }
}

bool PlaylistSync::unmarkDeleted(QSettings &settings, const Playlist &playlist)
{
    const QString key = nameKey(playlist.name);
    QStringList names = settings.value(kDeletedKey).toStringList();
    if (names.removeAll(key) > 0)
        settings.setValue(kDeletedKey, names);
    QVariantMap times = settings.value(kDeletedAtKey).toMap();
    if (times.remove(key) > 0)
        settings.setValue(kDeletedAtKey, times);
    QVariantMap ids = settings.value(kDeletedIdsKey).toMap();
    if (ids.remove(playlist.uid) == 0)
        return false;
    settings.setValue(kDeletedIdsKey, ids);
    return true;
}

QJsonObject PlaylistSync::computerDoc(const LibraryDatabase &data, const QString &folder, const QSettings &settings)
{
    const QString id = data.uid();
    if (id.isEmpty())
        return {}; // the database did not open: no playlists here must not read as all deleted
    QJsonObject doc = LibrarySidecar::toJson(data, folder);
    doc.insert(u"computerId"_s, id);
    doc.insert(u"deletedPlaylists"_s, QJsonArray::fromStringList(settings.value(kDeletedKey).toStringList()));
    return doc;
}

bool PlaylistSync::takePhone(LibraryDatabase &data, const QJsonObject &doc, const QString &folder, QSettings &settings)
{
    if (folder.isEmpty())
        return false;
    if (!doc.contains(u"computerId"_s))
        return takePhoneByName(data, doc, folder, settings);

    // Bases from another computer (or from before this one's library was restored) say nothing here.
    const bool same = doc.value(u"computerId"_s).toString() == data.uid();
    const bool firstTime = doc.value(u"computerId"_s).toString().isEmpty();
    bool changed = false;
    const QJsonObject deletedIds = doc.value(u"deletedIds"_s).toObject();
    const QJsonArray deletedNames = doc.value(u"deletedPlaylists"_s).toArray(); // from before the first sync by id
    for (const Playlist &playlist : data.playlists()) {
        // Changed here since the phone last saw it: it stays, and goes back to the phone.
        const QJsonValue base = deletedIds.value(playlist.uid);
        if ((same && base.isDouble() && base.toInteger() == playlist.modifiedAt)
            || (firstTime && deletedNames.contains(QJsonValue(nameKey(playlist.name)))))
            changed |= data.deletePlaylist(playlist.id);
    }

    QList<Remote> theirs = playlistsOf(doc, folder);
    if (!same)
        for (Remote &remote : theirs)
            remote.json.remove(u"base"_s);
    const QList<Playlist> ours = pair(theirs, data.playlists());
    for (qsizetype i = 0; i < theirs.size(); ++i) {
        const Remote &remote = theirs.at(i);
        const Playlist &mine = ours.at(i);
        const bool hasBase = remote.json.contains(u"base"_s);
        const qint64 base = remote.json.value(u"base"_s).toInteger();
        if (mine.id == 0) {
            // It was synced before and is gone: deleted here.
            if (hasBase || (firstTime && remote.json.value(u"known"_s).toBool()))
                continue;
            if (const qint64 id = data.createPlaylist(remote.name, remote.paths, remote.uid)) {
                data.setPlaylistTracks(id, remote.paths, remote.modified);
                changed = true;
            }
            continue;
        }
        const bool take = hasBase ? remote.modified != base
                                        && (mine.modifiedAt == base || remote.modified > mine.modifiedAt)
                                  : remote.modified > mine.modifiedAt;
        if (take) {
            const bool differs = data.playlistTracks(mine.id) != remote.paths;
            changed |= data.setPlaylistTracks(mine.id, remote.paths, remote.modified) && differs;
        }
        // Renamed there and not here. Renamed on both sides: the computer's name stays.
        const QString baseName = remote.json.value(u"baseName"_s).toString();
        if (hasBase && remote.name != baseName && mine.name == baseName)
            changed |= data.renamePlaylist(mine.id, remote.name);
    }
    return LibrarySidecar::merge(data, withoutPlaylists(doc), folder) || changed;
}

QJsonObject PlaylistSync::phoneDoc(const LibraryDatabase &data, const QString &folder, const QSettings &settings)
{
    QJsonObject doc = LibrarySidecar::toJson(data, folder);
    const QString computerId = settings.value(kComputerIdKey).toString();
    // Playlists the computer sent last time are its own: if it no longer has them they were deleted
    // there, so they must not go back to it as the phone's (only playlists made on the phone do).
    const QStringList fromComputer = settings.value(kComputerPlaylistsKey).toStringList();
    QHash<QString, Playlist> mine;
    for (const Playlist &playlist : data.playlists())
        mine.insert(playlist.uid, playlist);
    QJsonArray playlists;
    for (const QJsonValue &value : doc.value(u"playlists"_s).toArray()) {
        QJsonObject playlist = value.toObject();
        if (const Playlist &own = mine[playlist.value(u"uid"_s).toString()]; !own.syncedName.isEmpty()) {
            playlist.insert(u"base"_s, own.syncedAt);
            playlist.insert(u"baseName"_s, own.syncedName);
        }
        if (fromComputer.contains(playlist.value(u"name"_s).toString(), Qt::CaseInsensitive))
            playlist.insert(u"known"_s, true); // its songs may have changed here: update it, never bring it back
        playlists.append(playlist);
    }
    doc.insert(u"playlists"_s, playlists);
    doc.insert(u"computerId"_s, computerId);
    doc.insert(u"deletedIds"_s, QJsonObject::fromVariantMap(settings.value(kDeletedIdsKey).toMap()));
    return doc;
}

bool PlaylistSync::takeComputer(LibraryDatabase &data, const QJsonObject &doc, const QJsonObject &sent,
                                const QString &folder, QSettings &settings)
{
    if (folder.isEmpty() || doc.isEmpty())
        return false;
    const QString computerId = doc.value(u"computerId"_s).toString();
    if (computerId.isEmpty())
        return takeComputerByName(data, doc, folder, settings);

    const bool same = sent.value(u"computerId"_s).toString() == computerId;
    const bool firstTime = sent.value(u"computerId"_s).toString().isEmpty();
    QHash<QString, QJsonObject> before;
    for (const QJsonValue &playlist : sent.value(u"playlists"_s).toArray())
        before.insert(playlist[u"uid"_s].toString(), playlist.toObject());

    bool changed = false;
    const QList<Remote> theirs = playlistsOf(doc, folder);
    const QList<Playlist> ours = pair(theirs, data.playlists());
    QSet<qint64> paired;
    for (qsizetype i = 0; i < theirs.size(); ++i) {
        const Remote &remote = theirs.at(i);
        Playlist mine = ours.at(i);
        if (mine.id == 0) {
            if (before.contains(remote.uid))
                continue; // deleted here while the sync ran: the next one tells the computer
            mine.id = data.createPlaylist(remote.name, remote.paths, remote.uid);
            if (mine.id == 0)
                continue;
            data.setPlaylistTracks(mine.id, remote.paths, remote.modified);
            changed = true;
        } else {
            const QJsonObject was = before.value(mine.uid);
            if (mine.modifiedAt == was.value(u"modified"_s).toInteger()) {
                const bool differs = data.playlistTracks(mine.id) != remote.paths;
                changed |= data.setPlaylistTracks(mine.id, remote.paths, remote.modified) && differs;
            }
            if (mine.name != remote.name && mine.name == was.value(u"name"_s).toString())
                changed |= data.renamePlaylist(mine.id, remote.name);
        }
        data.setPlaylistSynced(mine.id, remote.uid, remote.modified, remote.name);
        paired.insert(mine.id);
    }
    // Ones synced before that the computer no longer has were deleted there.
    for (const Playlist &playlist : data.playlists()) {
        const QJsonObject was = before.value(playlist.uid);
        if (!paired.contains(playlist.id)
            && ((same && was.contains(u"base"_s)) || (firstTime && was.value(u"known"_s).toBool())))
            changed |= data.deletePlaylist(playlist.id);
    }

    QVariantMap deletedIds = settings.value(kDeletedIdsKey).toMap();
    for (const QString &uid : sent.value(u"deletedIds"_s).toObject().keys())
        deletedIds.remove(uid); // the computer has heard of these
    settings.setValue(kDeletedIdsKey, deletedIds);
    settings.setValue(kComputerIdKey, computerId);
    settings.remove(kComputerPlaylistsKey);
    settings.remove(kDeletedKey);
    settings.remove(kDeletedAtKey);
    return LibrarySidecar::merge(data, withoutPlaylists(doc), folder, true) || changed;
}

QString PlaylistSync::mergePresets(const QString &computer, const QString &phone, const QString &base)
{
    const auto read = [](const QString &json) {
        QMap<QString, QJsonValue> byName;
        for (const QJsonValue &preset : QJsonDocument::fromJson(json.toUtf8()).array())
            if (const QString name = preset[u"name"_s].toString();
                !name.isEmpty() && preset[u"gains"_s].toArray().size() == 16)
                byName.insert(name, preset[u"gains"_s]);
        return byName;
    };
    QMap<QString, QJsonValue> merged = read(computer);
    const QMap<QString, QJsonValue> theirs = read(phone);
    const QMap<QString, QJsonValue> before = read(base);
    for (auto it = theirs.begin(); it != theirs.end(); ++it)
        if (!before.contains(it.key()) || before.value(it.key()) != it.value())
            merged.insert(it.key(), it.value());
    for (auto it = before.begin(); it != before.end(); ++it)
        if (!theirs.contains(it.key()) && merged.value(it.key()) == it.value())
            merged.remove(it.key());
    QJsonArray all;
    for (auto it = merged.begin(); it != merged.end(); ++it)
        all.append(QJsonObject{{u"name"_s, it.key()}, {u"gains"_s, it.value()}});
    return QString::fromUtf8(QJsonDocument(all).toJson(QJsonDocument::Compact));
}
