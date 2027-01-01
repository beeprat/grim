#pragma once

#include "core/FileOrganizer.h"
#include "core/LibraryWatcher.h"
#include "providers/AlbumsModel.h"
#include "core/LibraryIndex.h"
#include "core/LyricsSearch.h"
#include "providers/LibraryModel.h"

#include <QFutureWatcher>
#include <QSet>
#include <QObject>
#include <QtQml/qqmlregistration.h>

class CoverFetcher;
class LibraryDatabase;
class QJSEngine;
class QQmlEngine;
class SettingsController;

class QTimer;

// The music library: every playable file under the library folder.
// Scans run on a worker thread; one instance, created in main.cpp.
class LibraryController : public QObject
{
    Q_OBJECT
    QML_ELEMENT
    QML_SINGLETON
    Q_PROPERTY(LibraryModel *tracks READ tracks CONSTANT FINAL)
    Q_PROPERTY(AlbumsModel *albums READ albums CONSTANT FINAL)
    // Named sets of albums the Library can be narrowed to (desktop); `collection` "" = all music.
    Q_PROPERTY(QStringList collections READ collections NOTIFY collectionsChanged FINAL)
    Q_PROPERTY(QString collection READ collection WRITE setCollection NOTIFY collectionsChanged FINAL)
    Q_PROPERTY(bool scanning READ scanning NOTIFY scanningChanged FINAL)
    // Search text for the library page; filters both tracks and albums.
    Q_PROPERTY(QString filter READ filter WRITE setFilter NOTIFY filterChanged FINAL)
    // Albums of one artist only (from Statistics → Top artists); empty shows every album.
    Q_PROPERTY(QString artistFilter READ artistFilter WRITE setArtistFilter NOTIFY artistFilterChanged FINAL)
    // Albums of one genre only (a key from albums.genres, picked in the genre list); empty = all.
    Q_PROPERTY(QString genreFilter READ genreFilter WRITE setGenreFilter NOTIFY genreFilterChanged FINAL)
    // All tracks with their own search, for the new-playlist track picker.
    Q_PROPERTY(LibraryModel *pickerTracks READ pickerTracks CONSTANT FINAL)
    // Bumped on every rating/favorite change. Bindings that call rating() or isFavorite()
    // read it too, so they re-evaluate: `metaRevision >= 0 ? rating(url) : 0` (not a comma
    // expression: compiled QML drops the dependency of an unused comma operand).
    Q_PROPERTY(int metaRevision READ metaRevision NOTIFY metaChanged FINAL)
    // Bumped when more lyrics are searchable.
    Q_PROPERTY(int lyricsRevision READ lyricsRevision NOTIFY lyricsIndexed FINAL)
    // Lyrics are being read, so lyric matches may still be coming; and how many songs the filter matched by them.
    Q_PROPERTY(bool lyricsScanning READ lyricsScanning NOTIFY lyricsStateChanged FINAL)
    Q_PROPERTY(int lyricMatchCount READ lyricMatchCount NOTIFY lyricsStateChanged FINAL)
    // Those songs as tiles, in library order: the album view lists them above its albums.
    Q_PROPERTY(QVariantList lyricSongs READ lyricSongs NOTIFY lyricsStateChanged FINAL)
    // Downloaded songs not looked at yet (the album grid's "new" badge); bindings read it to update.
    Q_PROPERTY(int unseenCount READ unseenCount NOTIFY unseenChanged FINAL)
    // Files whose tags changed since the library last saw them ("Updated" badge until opened or played).
    Q_PROPERTY(int updatedCount READ updatedCount NOTIFY unseenChanged FINAL)

public:
    LibraryController(SettingsController &settings, LibraryDatabase &database, QObject *parent = nullptr);
    ~LibraryController() override;

    static LibraryController *create(QQmlEngine *qmlEngine, QJSEngine *jsEngine);

    LibraryModel *tracks() const;
    AlbumsModel *albums() const;
    bool scanning() const;
    QString filter() const;
    void setFilter(const QString &text);
    QString artistFilter() const;
    void setArtistFilter(const QString &artist);
    QString genreFilter() const;
    void setGenreFilter(const QString &key);
    LibraryModel *pickerTracks() const;
    int metaRevision() const;

    // Reads every file's tags again (the refresh button; the library folder changed).
    Q_INVOKABLE void rescan();
    // Songs listed from under `folder` (Settings shows it per folder).
    Q_INVOKABLE int songCountIn(const QString &folder) const;
    // Songs listed more than once: same artist and title (case and spacing ignored), lengths within 3 s.
    // Each group: {title, artist, urls: [file URLs], paths: [paths]}.
    Q_INVOKABLE QVariantList duplicates() const;
    // Android: asks the system to let grim delete (or change) files it did not make. Back in grim,
    // systemPromptClosed() fires; deleted files leave the library first (deleted() fires). False when no
    // prompt could be shown.
    Q_INVOKABLE bool requestSystemAccess(const QList<QUrl> &fileUrls, bool remove);

    // Ratings (0 = none, 1..5) and favorites for a file:// URL.
    Q_INVOKABLE double rating(const QUrl &fileUrl) const;
    Q_INVOKABLE void setRating(const QUrl &fileUrl, double stars) { setRatings({fileUrl}, stars); }
    Q_INVOKABLE void setRatings(const QList<QUrl> &fileUrls, double stars);
    Q_INVOKABLE bool isFavorite(const QUrl &fileUrl) const;
    Q_INVOKABLE void toggleFavorite(const QUrl &fileUrl);
    // Home page row: favorite songs, latest first. [{title, artist, coverUrl, url}]
    Q_INVOKABLE QVariantList favoriteTracks(int limit) const;
    // Same shape as favoriteTracks, for these files (the play queue), one entry per file (outside the library: its file name).
    Q_INVOKABLE QVariantList tracksFor(const QList<QUrl> &fileUrls) const;
    // Everything matching a typed text (core/SearchQuery), best first: {artists: [{title, coverUrl, url}],
    // songs: as favoriteTracks, albums: as AlbumsModel::albumsBy}.
    // shortcut: goes over the whole library per letter; fine for thousands of songs, index for 100 000.
    Q_INVOKABLE QVariantMap search(const QString &text);
    // Where online lyrics are cached, for the search.
    void setCachedLyrics(LyricsSearch::Cached cached);
    // Read this file's lyrics again at the next search (they were edited or fetched).
    void forgetLyrics(const QString &path);
    int lyricsRevision() const;
    bool lyricsScanning() const;
    int lyricMatchCount() const;
    QVariantList lyricSongs() const;
    // Whether this text is long enough to be looked for in lyrics.
    Q_INVOKABLE bool isLyricsQuery(const QString &text) const;
    // Whether the filter matched the lyrics of any of these songs.
    Q_INVOKABLE bool lyricsMatch(const QList<QUrl> &fileUrls) const;
    // The matched lyrics line of this song, the match in bold (StyledText).
    Q_INVOKABLE QString lyricPreview(const QUrl &fileUrl) const;
    // Total length of these songs in ms (unknown songs count 0).
    Q_INVOKABLE qint64 durationOf(const QList<QUrl> &fileUrls) const;
    // Bytes per file type (upper-case extension) over the given files: [{format, bytes}], largest first.
    Q_INVOKABLE QVariantList formatSizes(const QList<QUrl> &fileUrls) const;
    // Reads the library off the UI thread (covers come from the files), then libraryChecked().
    Q_INVOKABLE void checkLibrary();

    int unseenCount() const;
    Q_INVOKABLE bool anyUnseen(const QList<QUrl> &fileUrls) const;
    int updatedCount() const;
    Q_INVOKABLE bool anyUpdated(const QList<QUrl> &fileUrls) const;
    // Album grid badge for an AlbumsModel row: 0 none, 1 New, 2 Updated (one pass, no URLs).
    Q_INVOKABLE int albumBadge(int row) const;
    // Clears every "Updated" badge (Library's Albums/Tracks buttons).
    Q_INVOKABLE void clearUpdated();
    Q_INVOKABLE void markSeen(const QList<QUrl> &fileUrls);
    // A download just added to the library: badged until its album is opened.
    void addUnseen(const QString &path);
    // A song's own volume adjustment in dB (replaces its ReplayGain tags); NaN = none, the tags apply.
    Q_INVOKABLE double replayGainDb(const QUrl &fileUrl) const;
    // The track gain in the file's ReplayGain tags; NaN without one.
    Q_INVOKABLE double tagGainDb(const QUrl &fileUrl) const;
    // NaN removes the adjustment.
    Q_INVOKABLE void setReplayGainDb(const QList<QUrl> &fileUrls, double db);

    // Opens Explorer with the file selected.
    Q_INVOKABLE void showInFolder(const QUrl &fileUrl) const;
    // Sends these files to the Recycle Bin, with their folder once it holds no more music,
    // and drops them from the library. Empty on success, else a message for the user.
    Q_INVOKABLE QString deleteAlbum(const QList<QUrl> &fileUrls);
    // Puts back what the last deleteAlbum sent to the Recycle Bin (once) and rescans. False if nothing could.
    Q_INVOKABLE bool undoDelete();

    QStringList collections() const;
    QString collection() const;
    void setCollection(const QString &name);
    Q_INVOKABLE QVariantList albumChoices() const;
    Q_INVOKABLE QString albumKeyFor(const QUrl &fileUrl) const; // "" if not in the library
    Q_INVOKABLE QStringList collectionAlbums(const QString &name) const;
    // Makes `name` hold these albums and switches to it; `oldName` (if renamed) goes. False if the name is
    // empty or another collection's.
    Q_INVOKABLE bool saveCollection(const QString &oldName, const QString &name, const QStringList &albums);
    Q_INVOKABLE void deleteCollection(const QString &name);
    // Wi-Fi sync: {name: album keys}. The computer sends its collections, the phone takes them over.
    QVariantMap syncCollections() const;
    void setCollections(const QVariantMap &collections);
    // Adds the albums of these songs to `name`, or takes them out of it.
    Q_INVOKABLE void changeCollection(const QString &name, const QList<QUrl> &fileUrls, bool add);

    // Drag and drop: the playable files among what was dropped, and copying them into the music folder
    // (imported() answers).
    Q_INVOKABLE QList<QUrl> audioFiles(const QList<QUrl> &urls) const;
    Q_INVOKABLE void importFiles(const QList<QUrl> &fileUrls);

    // Tags of these files for the "Edit info" dialog: each field's value when all files agree,
    // else empty with its key listed in "mixed"; plus "hasCover" (any file has one) and "coverUrl"
    // (the first file's cover).
    Q_INVOKABLE QVariantMap tagsOf(const QList<QUrl> &fileUrls) const;
    // Writes the given fields (absent ones stay; empty clears) to every file. cover: 0 keep,
    // 1 replace with the picture at coverUrl, 2 remove. The files are re-read into the library.
    // Empty on success, else a message for the user.
    // Looks the album cover of these songs up online and adds it to the ones that have none. Answers with
    // coverSearchFinished.
    Q_INVOKABLE void findCover(const QList<QUrl> &fileUrls);
    // Gives `fileUrls` the cover most of `albumUrls` have (track menu "Use album cover").
    Q_INVOKABLE void useAlbumCover(const QList<QUrl> &fileUrls, const QList<QUrl> &albumUrls);
    // True if one of `fileUrls` lacks that cover.
    Q_INVOKABLE bool albumCoverDiffers(const QList<QUrl> &fileUrls, const QList<QUrl> &albumUrls) const;
    Q_INVOKABLE QString writeTags(const QList<QUrl> &fileUrls, const QVariantMap &fields, int cover,
                                  const QUrl &coverUrl);
    // Album page reorder: writes track numbers 1, 2, 3… in this order, counted per disc (a file's disc
    // number stays). Only changed numbers are written. Empty on success, else a message for the user.
    Q_INVOKABLE QString renumberTracks(const QList<QUrl> &fileUrlsInOrder);
    // Undo for Edit info and reorder: startTagUndo() begins a step, writeTags/renumberTracks remember each
    // file's tags (and cover, when it changes) before writing, undoTagEdit() writes them back. One step only.
    Q_INVOKABLE void startTagUndo();
    Q_INVOKABLE QString undoTagEdit();

    // nullptr if the file is not in the library.
    const Track *findTrack(const QString &path) const;

    // Adds one new file (e.g. a converted download) without a full rescan.
    void addFile(const QString &path);

signals:
    // findCover() is done: how many songs got the cover (0: none found, or all already had one).
    void coverSearchFinished(int added);
    void imported(int added, int skipped, int failed);
    // `missing`: [{album, artist, coverUrl, missing (e.g. "cover, year"), urls}];
    // `duplicates`: [{title, artist, files: [{url, folder}]}].
    void libraryChecked(const QVariantList &missing, const QVariantList &duplicates);
    void scanningChanged();
    void filterChanged();
    void collectionsChanged();
    void artistFilterChanged();
    void genreFilterChanged();
    void metaChanged();
    void lyricsIndexed();
    void lyricsStateChanged();
    void unseenChanged();
    // Emitted before files are deleted, so the player can let go of them (Windows refuses to
    // delete open files).
    void aboutToDelete(const QStringList &paths);
    // Around renaming edited songs: the player lets go of them, then everything keyed by path follows.
    void aboutToMove(const QStringList &paths);
    void filesMoved(const QStringList &from, const QStringList &to);
    // After deleteAlbum sent `count` songs to the Recycle Bin; undoDelete() can bring them back.
    void deleted(int count);
    void systemPromptClosed();

private:
    // Reads the lyrics not read yet, in the background.
    void indexLyrics();
    void applyFilter();
    static inline LibraryController *s_instance = nullptr;

    QList<FileOrganizer::Move> m_moveUndo;

    struct TagUndo {
        QString path;
        QVariantMap fields;
        bool coverSaved = false;
        QByteArray cover; // empty = had none
    };
    QList<TagUndo> m_tagUndo;
    void rememberForUndo(const QString &path, bool cover);
    // Re-reads written files, so the library shows the new tags (and covers).
    void reloadFiles(const QStringList &paths, bool coverChanged);
    // Renames them on disk and in the database (FileOrganizer); returns the moves that happened.
    QList<FileOrganizer::Move> moveFiles(const QList<FileOrganizer::Move> &moves);
    QStringList libraryRoots() const;

    SettingsController &m_settings;
    LibraryDatabase &m_database;
    LibraryModel *m_tracks;
    CoverFetcher *m_covers = nullptr; // created in the constructor
    LibraryModel *m_pickerTracks;
    int m_metaRevision = 0;
    QSet<QString> m_unseen; // unseenKey() of each path, saved in library/unseen
    QSet<QString> m_updated; // same, for changed tags, saved in library/updated
    AlbumsModel *m_albums;
    // Reads the folder; `full` ignores the index and reads every file's tags again.
    void startScan(bool full);
#if !defined(Q_OS_ANDROID) && !defined(Q_OS_IOS)
    void watchFolders(); // files copied in or removed by hand show up without a restart
    LibraryWatcher m_watcher;
#endif
    void showCollection(); // hands the active collection to the track list (and so the album grid)
    QStringList albumKeys(const QStringList &paths) const; // albumIdOf() of each, "" if not in the library
    // After an edit: collections holding a song's old album get its new one. `before` = albumKeys(paths) from
    // before it; the files may have moved since.
    void followAlbums(const QStringList &paths, const QStringList &before, const QList<FileOrganizer::Move> &moves);
    QStringList scanFolders() const; // the library folder, then the extra folders switched on
    QString indexFileFor(const QString &folder) const;

    QFutureWatcher<LibraryIndex::ScanResult> m_scan;
    QString m_indexFile;
    QString m_filter;
    LyricsSearch::Cached m_cachedLyrics;
    QHash<QString, QString> m_lyrics;    // path -> folded lyrics, empty if it has none
    QHash<QString, QString> m_lyricText; // path -> the same lyrics as written, for previews
    QFutureWatcher<QHash<QString, LyricsSearch::Text>> m_lyricsScan;
    int m_lyricsRevision = 0;
    QSet<QString> m_lyricHits; // for the filter
    QTimer *m_filterDelay;
    QString m_artistFilter;
    QString m_genreFilter;
    QList<QPair<QString, QString>> m_trashed; // last delete: (original path, path in the Recycle Bin)
    bool m_rescanPending = false; // folder changed mid-scan: drop that result and scan again
};
