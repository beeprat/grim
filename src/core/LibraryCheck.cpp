#include "core/LibraryCheck.h"

#include <QFileInfo>
#include <QHash>

namespace LibraryCheck {

QList<Gap> missingTags(const QList<Track> &tracks, const std::function<bool(const QString &path)> &hasCover)
{
    QList<Gap> gaps;
    QHash<QString, qsizetype> byAlbum; // album key -> index in gaps
    for (const Track &track : tracks) {
        const QString key = track.album.toLower() + u'\n' + track.artist.toLower();
        auto it = byAlbum.constFind(key);
        if (it == byAlbum.cend()) {
            Gap gap;
            gap.album = track.album;
            gap.artist = track.artist;
            gap.cover = !hasCover(track.path);
            it = byAlbum.insert(key, gaps.size());
            gaps.append(gap);
        }
        Gap &gap = gaps[*it];
        gap.paths.append(track.path);
        gap.year = gap.year || track.year <= 0;
        gap.genre = gap.genre || track.genre.isEmpty();
        gap.trackNumber = gap.trackNumber || track.trackNumber <= 0;
    }
    gaps.removeIf([](const Gap &gap) { return !gap.cover && !gap.year && !gap.genre && !gap.trackNumber; });
    return gaps;
}

QList<QStringList> duplicates(const QList<Track> &tracks, const std::function<qint64(const QString &path)> &sizeOf,
                              const std::function<QByteArray(const QString &path)> &hashOf)
{
    // Size first: hashing every file would read the whole library.
    QHash<qint64, QStringList> bySize;
    QList<qint64> sizes; // in library order, so groups come out stable
    for (const Track &track : tracks) {
        const qint64 size = sizeOf(track.path);
        QStringList &paths = bySize[size];
        if (paths.isEmpty())
            sizes.append(size);
        paths.append(track.path);
    }
    QList<QStringList> groups;
    for (const qint64 size : sizes) {
        const QStringList &sameSize = bySize.value(size);
        if (size <= 0 || sameSize.size() < 2)
            continue;
        QHash<QByteArray, QStringList> byHash;
        QList<QByteArray> hashes;
        for (const QString &path : sameSize) {
            const QByteArray hash = hashOf(path);
            if (hash.isEmpty())
                continue; // unreadable
            QStringList &paths = byHash[hash];
            if (paths.isEmpty())
                hashes.append(hash);
            paths.append(path);
        }
        for (const QByteArray &hash : hashes)
            if (byHash.value(hash).size() > 1)
                groups.append(byHash.value(hash));
    }
    return groups;
}

} // namespace LibraryCheck
