#include "controllers/PlaylistController.h"

#include "controllers/LibraryController.h"
#include "core/LibraryDatabase.h"
#include "providers/CoverImageProvider.h"

#include <QDateTime>
#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QImage>
#include <QImageReader>
#include <QJsonObject>
#include <QStandardPaths>
#include <QSet>
#include <QSettings>
#include <QJSEngine>

using namespace Qt::StringLiterals;

namespace {

QStringList toPaths(const QList<QUrl> &fileUrls)
{
    QStringList paths;
    for (const QUrl &url : fileUrls) {
        if (url.isLocalFile())
            paths.append(url.toLocalFile());
    }
    return paths;
}

} // namespace

PlaylistController::PlaylistController(LibraryDatabase &database, LibraryController &library, QObject *parent)
    : QObject(parent)
    , m_database(database)
    , m_library(library)
{
    Q_ASSERT(!s_instance);
    s_instance = this;

    // Hearts change the Favorites list and its count.
    connect(&m_library, &LibraryController::metaChanged, this, &PlaylistController::refresh);
    // Track titles/covers come from the library; show them once the scan is done.
    connect(&m_library, &LibraryController::scanningChanged, this, &PlaylistController::currentChanged);
}

PlaylistController::~PlaylistController()
{
    s_instance = nullptr;
}

PlaylistController *PlaylistController::create(QQmlEngine *, QJSEngine *)
{
    Q_ASSERT_X(s_instance, "PlaylistController::create", "construct PlaylistController before loading QML");
    // Owned by main.cpp; stop the QML engine from deleting it.
    QJSEngine::setObjectOwnership(s_instance, QJSEngine::CppOwnership);
    return s_instance;
}

void PlaylistController::refresh()
{
    emit playlistsChanged();
    emit currentChanged();
}

QVariantList PlaylistController::playlists() const
{
    // Up to four covers of different albums (the folder stands for the album): the phone's 2x2 tiles.
    const auto coversOf = [](const QStringList &paths) {
        QStringList covers;
        QSet<QString> folders;
        for (const QString &path : paths) {
            if (covers.size() == 4)
                break;
            const QString folder = path.left(path.lastIndexOf(u'/'));
            if (!folders.contains(folder)) {
                folders.insert(folder);
                covers.append(CoverImageProvider::urlFor(path));
            }
        }
        return covers;
    };
    const QStringList favorites = m_database.favorites();
    QVariantList result{QVariantMap{
        {u"id"_s, kFavoritesId},
        {u"name"_s, tr("Favorites")},
        {u"trackCount"_s, static_cast<int>(favorites.size())},
        {u"covers"_s, coversOf(favorites)},
    }};
    for (const Playlist &playlist : m_database.playlists())
        result.append(QVariantMap{{u"id"_s, playlist.id}, {u"name"_s, playlist.name}, {u"trackCount"_s, playlist.trackCount},
                                  {u"covers"_s, coversOf(m_database.playlistTracks(playlist.id))}});
    for (QVariant &entry : result) { // its own picture stands in for the covers (one tile, as one cover)
        QVariantMap map = entry.toMap();
        if (const QString image = imageOf(map.value(u"id"_s).toLongLong()); !image.isEmpty()) {
            map.insert(u"image"_s, image);
            map.insert(u"covers"_s, QStringList{image});
            entry = map;
        }
    }
    return result;
}

qint64 PlaylistController::currentId() const
{
    return m_currentId;
}

void PlaylistController::setCurrentId(qint64 id)
{
    if (id == m_currentId)
        return;
    m_currentId = id;
    emit currentChanged();
}

QString PlaylistController::currentName() const
{
    if (m_currentId == kFavoritesId)
        return tr("Favorites");
    for (const Playlist &playlist : m_database.playlists()) {
        if (playlist.id == m_currentId)
            return playlist.name;
    }
    return {};
}

QStringList PlaylistController::currentPaths() const
{
    return m_currentId == kFavoritesId ? m_database.favorites() : m_database.playlistTracks(m_currentId);
}

QVariantList PlaylistController::currentTracks() const
{
    QVariantList tracks;
    for (const QString &path : currentPaths()) {
        // Tags come from the library scan; a file outside the library shows its name.
        const Track *track = m_library.findTrack(path);
        tracks.append(QVariantMap{
            {u"title"_s, track ? track->title : QFileInfo(path).completeBaseName()},
            {u"artist"_s, track ? track->artist : QString()},
            {u"album"_s, track ? track->album : QString()},
            {u"durationMs"_s, track ? track->durationMs : 0},
            {u"url"_s, QUrl::fromLocalFile(path)},
            {u"coverUrl"_s, CoverImageProvider::urlFor(path)},
        });
    }
    return tracks;
}

QList<QUrl> PlaylistController::currentUrls() const
{
    QList<QUrl> urls;
    for (const QString &path : currentPaths())
        urls.append(QUrl::fromLocalFile(path));
    return urls;
}

namespace {

void markDeleted(const QString &name, bool deleted)
{
    QSettings settings;
    QStringList names = settings.value(PlaylistController::kDeletedKey).toStringList();
    const QString key = name.trimmed().toLower();
    names.removeAll(key);
    if (deleted)
        names.append(key);
    settings.setValue(PlaylistController::kDeletedKey, names);
}

} // namespace

qint64 PlaylistController::createPlaylist(const QString &name, const QList<QUrl> &fileUrls)
{
    markDeleted(name, false);
    const qint64 id = m_database.createPlaylist(name, toPaths(fileUrls));
    if (id > 0) {
        m_currentId = id;
        refresh();
    }
    return id;
}

void PlaylistController::renamePlaylist(qint64 id, const QString &name)
{
    QString old;
    for (const Playlist &playlist : m_database.playlists())
        if (playlist.id == id)
            old = playlist.name;
    if (id != kFavoritesId && m_database.renamePlaylist(id, name)) {
        // Wi-Fi sync sees a rename as the old name deleted and the new one made.
        if (old.trimmed().compare(name.trimmed(), Qt::CaseInsensitive) != 0)
            markDeleted(old, true);
        markDeleted(name, false);
        refresh();
    }
}

QString PlaylistController::imageOf(qint64 id)
{
    const QString name = QSettings().value(u"playlists/image%1"_s.arg(id)).toString();
    const QString path = QDir(QStandardPaths::writableLocation(QStandardPaths::AppDataLocation)).filePath(name);
    return name.isEmpty() || !QFileInfo::exists(path) ? QString() : QUrl::fromLocalFile(path).toString();
}

QString PlaylistController::currentCover() const
{
    if (const QString image = imageOf(m_currentId); !image.isEmpty())
        return image;
    const QStringList paths = currentPaths();
    return paths.isEmpty() ? QString() : CoverImageProvider::urlFor(paths.first());
}

bool PlaylistController::setImage(qint64 id, const QUrl &imageUrl)
{
    if (!imageUrl.isEmpty()) {
        // Android's picker gives a content:// URL, which QFile opens by its string.
        QFile file(imageUrl.isLocalFile() ? imageUrl.toLocalFile() : imageUrl.toString());
        if (!file.open(QIODevice::ReadOnly))
            return false;
        QImageReader reader(&file);
        reader.setAutoTransform(true);
        QImage image = reader.read();
        if (image.isNull())
            return false;
        if (qMin(image.width(), image.height()) > 800) // shown square: short side 800, small enough to ride along with Wi-Fi sync
            image = image.scaled(800, 800, Qt::KeepAspectRatioByExpanding, Qt::SmoothTransformation);
        return storeImage(id, image, QDateTime::currentMSecsSinceEpoch());
    }
    return storeImage(id, {}, QDateTime::currentMSecsSinceEpoch()); // the time lets the removal sync too
}

// Writes `image` (none: removes it) as `playlist-images/<id>-<ms>.jpg`: a new name each time, since QML caches
// pictures by URL, and the time says which side's picture is newer.
bool PlaylistController::storeImage(qint64 id, const QImage &image, qint64 ms)
{
    const QDir data(QStandardPaths::writableLocation(QStandardPaths::AppDataLocation));
    QString name;
    if (!image.isNull()) {
        name = u"playlist-images/%1-%2.jpg"_s.arg(id).arg(ms);
        data.mkpath(u"playlist-images"_s);
        if (!image.save(data.filePath(name), "JPG", 85))
            return false;
    }
    QSettings settings;
    if (const QString old = settings.value(u"playlists/image%1"_s.arg(id)).toString(); !old.isEmpty())
        QFile::remove(data.filePath(old));
    if (name.isEmpty())
        settings.remove(u"playlists/image%1"_s.arg(id));
    else
        settings.setValue(u"playlists/image%1"_s.arg(id), name);
    // When the picture was removed, so an older picture on the other side does not come back.
    if (image.isNull() && ms > 0)
        settings.setValue(u"playlists/imageRemoved%1"_s.arg(id), ms);
    else
        settings.remove(u"playlists/imageRemoved%1"_s.arg(id));
    refresh();
    return true;
}

namespace {

qint64 imageTime(const QString &fileUrl) // "<id>-<ms>.jpg"
{
    return QFileInfo(QUrl(fileUrl).toLocalFile()).completeBaseName().section(u'-', 1).toLongLong();
}

qint64 removedTime(qint64 id)
{
    return QSettings().value(u"playlists/imageRemoved%1"_s.arg(id)).toLongLong();
}

} // namespace

QJsonObject PlaylistController::syncImages() const
{
    QJsonObject images;
    for (const QVariant &entry : playlists()) {
        const QVariantMap map = entry.toMap();
        const QString image = map.value(u"image"_s).toString();
        const qint64 id = map.value(u"id"_s).toLongLong();
        const QString key = id == kFavoritesId ? u"\x01favorites"_s : map.value(u"name"_s).toString();
        QFile file(QUrl(image).toLocalFile());
        if (!image.isEmpty() && file.open(QIODevice::ReadOnly))
            images.insert(key, QJsonObject{{u"ms"_s, imageTime(image)},
                                           {u"jpeg"_s, QString::fromLatin1(file.readAll().toBase64())}});
        else if (const qint64 removed = removedTime(id); removed > 0)
            images.insert(key, QJsonObject{{u"ms"_s, removed}}); // removed: no "jpeg"
    }
    return images;
}

void PlaylistController::takeSyncImages(const QJsonObject &images)
{
    bool changed = false;
    for (const QVariant &entry : playlists()) {
        const QVariantMap map = entry.toMap();
        const qint64 id = map.value(u"id"_s).toLongLong();
        const QString key = id == kFavoritesId ? u"\x01favorites"_s : map.value(u"name"_s).toString();
        const QJsonObject theirs = images.value(key).toObject();
        const qint64 ms = theirs.value(u"ms"_s).toInteger();
        if (ms <= qMax(imageTime(map.value(u"image"_s).toString()), removedTime(id)))
            continue; // none there, or ours is as new
        if (!theirs.contains(u"jpeg"_s)) { // removed there, after ours was set
            QSignalBlocker blocker(this);
            changed |= storeImage(id, {}, ms);
            continue;
        }
        const QImage image = QImage::fromData(QByteArray::fromBase64(theirs.value(u"jpeg"_s).toString().toLatin1()), "JPG");
        if (!image.isNull() && image.width() <= 2000 && image.height() <= 2000) {
            QSignalBlocker blocker(this);
            changed |= storeImage(id, image, ms);
        }
    }
    if (changed)
        refresh();
}

QList<QUrl> PlaylistController::allUrls() const
{
    QStringList paths = m_database.favorites();
    for (const Playlist &playlist : m_database.playlists())
        paths += m_database.playlistTracks(playlist.id);
    paths.removeDuplicates();
    QList<QUrl> urls;
    for (const QString &path : std::as_const(paths))
        urls.append(QUrl::fromLocalFile(path));
    return urls;
}

void PlaylistController::deletePlaylist(qint64 id)
{
    QString name;
    for (const Playlist &playlist : m_database.playlists())
        if (playlist.id == id)
            name = playlist.name;
    if (id == kFavoritesId || !m_database.deletePlaylist(id))
        return;
    markDeleted(name, true);
    storeImage(id, {}, 0); // its picture goes too (ids are not reused, but the file would stay)
    if (m_currentId == id)
        m_currentId = kFavoritesId;
    refresh();
}

void PlaylistController::addTracks(qint64 id, const QList<QUrl> &fileUrls)
{
    if (id == kFavoritesId) {
        for (const QUrl &url : fileUrls) {
            if (!m_library.isFavorite(url))
                m_library.toggleFavorite(url); // emits metaChanged -> refresh
        }
        return;
    }
    if (m_database.addToPlaylist(id, toPaths(fileUrls)))
        refresh();
}

void PlaylistController::removeTrack(int position)
{
    if (m_currentId == kFavoritesId) {
        const QStringList favorites = m_database.favorites();
        if (position >= 0 && position < favorites.size())
            m_library.toggleFavorite(QUrl::fromLocalFile(favorites.at(position)));
        return;
    }
    if (m_database.removeFromPlaylist(m_currentId, position))
        refresh();
}
