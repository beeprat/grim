#pragma once

#include "core/LibraryDatabase.h"

#include <QImage>
#include <QList>
#include <QObject>
#include <QRectF>
#include <QUrl>
#include <QVariantList>
#include <QtQml/qqmlregistration.h>

class LibraryController;
class QJsonObject;
class QJSEngine;
class QQmlEngine;

// Playlists page backend. Id 0 is the built-in "Favorites" list (hearted tracks);
// real playlists have ids > 0. One instance, created in main.cpp.
class PlaylistController : public QObject
{
    Q_OBJECT
    QML_ELEMENT
    QML_SINGLETON
    // [{id, name, trackCount, covers, image}], Favorites first, then playlists by name.
    Q_PROPERTY(QVariantList playlists READ playlists NOTIFY playlistsChanged FINAL)
    Q_PROPERTY(qint64 currentId READ currentId WRITE setCurrentId NOTIFY currentChanged FINAL)
    Q_PROPERTY(QString currentName READ currentName NOTIFY currentChanged FINAL)
    // The current playlist's own picture (file URL), else its first cover, else empty.
    Q_PROPERTY(QString currentCover READ currentCover NOTIFY currentChanged FINAL)
    // [{title, artist, album, durationMs, url, coverUrl}] of the current playlist, in order.
    Q_PROPERTY(QVariantList currentTracks READ currentTracks NOTIFY currentChanged FINAL)

public:
    static constexpr qint64 kFavoritesId = 0;

    PlaylistController(LibraryDatabase &database, LibraryController &library, QObject *parent = nullptr);
    ~PlaylistController() override;

    static PlaylistController *create(QQmlEngine *qmlEngine, QJSEngine *jsEngine);

    QVariantList playlists() const;
    qint64 currentId() const;
    void setCurrentId(qint64 id);
    QString currentName() const;
    QVariantList currentTracks() const;
    QString currentCover() const;

    // Returns the new playlist's id (0 if the name is empty) and selects it.
    Q_INVOKABLE qint64 createPlaylist(const QString &name, const QList<QUrl> &fileUrls);
    Q_INVOKABLE void renamePlaylist(qint64 id, const QString &name);
    Q_INVOKABLE void deletePlaylist(qint64 id) { deletePlaylists({id}); }
    Q_INVOKABLE void deletePlaylists(const QList<qint64> &ids);
    // Brings back what the last delete took (until the app closes).
    Q_INVOKABLE void undoDelete();
    // A picture for the playlist (scaled, copied into the app data); an empty URL removes it.
    // `crop`: the part to keep, in fractions of the picture's width and height; empty = all of it.
    Q_INVOKABLE bool setImage(qint64 id, const QUrl &imageUrl, const QRectF &crop = {});
    // Wi-Fi sync: {playlist name: {ms, jpeg (base64)}}, and taking the other side's (the newer picture wins).
    QJsonObject syncImages() const;
    void takeSyncImages(const QJsonObject &images);
    // All songs of every playlist and Favorites, each once: the Playlists page's Shuffle.
    Q_INVOKABLE QList<QUrl> allUrls() const;
    Q_INVOKABLE void addTracks(qint64 id, const QList<QUrl> &fileUrls);
    // Removes one entry of the current playlist (for Favorites: un-hearts it).
    Q_INVOKABLE void removeTrack(int position);
    // Puts a removed song back where it was (for Favorites: hearts it again).
    Q_INVOKABLE void insertTrack(qint64 id, int position, const QUrl &fileUrl);
    // The current playlist's files, for PlayerController.playQueue().
    Q_INVOKABLE QList<QUrl> currentUrls() const;

signals:
    void playlistsChanged();
    void currentChanged();

private:
    QStringList currentPaths() const;
    static QString imageOf(qint64 id);
    bool storeImage(qint64 id, const QImage &image, qint64 ms);
    void refresh();

    static inline PlaylistController *s_instance = nullptr;

    LibraryDatabase &m_database;
    LibraryController &m_library;
    qint64 m_currentId = kFavoritesId;

    struct Deleted
    {
        Playlist playlist;
        QStringList paths;
        QImage image;
        qint64 imageMs = 0; // when the picture was set or removed
    };
    QList<Deleted> m_deleted;
};
