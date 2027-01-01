#include "controllers/LibraryController.h"

#include "controllers/SettingsController.h"
#include "core/DropImport.h"
#include "core/CoverFetcher.h"
#include "core/DownloadTagger.h"
#include "core/LibraryCheck.h"
#include "core/LibraryDatabase.h"
#include "core/LibraryFiles.h"
#include "core/ReplayGain.h"
#include "core/SearchQuery.h"
#include "core/TagEditor.h"
#include "providers/CoverImageProvider.h"
#include "core/TagReader.h"

#include <QDateTime>
#include <QCryptographicHash>
#include <QDir>
#include <QSet>
#ifndef Q_OS_WIN
#include <QDesktopServices>
#endif
#if !defined(Q_OS_WIN) && !defined(Q_OS_ANDROID) && !defined(Q_OS_IOS)
#include <QDBusConnection>
#include <QDBusMessage>
#endif
#include <QFile>
#include <QDirIterator>
#include <QFileInfo>
#include <QHash>
#include <QBuffer>
#include <QImage>
#include <QImageReader>
#include <QProcess>
#include <algorithm>
#include <QSettings>
#include <QStandardPaths>
#include <QJSEngine>
#ifdef Q_OS_ANDROID
#include <QGuiApplication>
#include <QJniObject>
#endif
#include <QTimer>
#include <QtConcurrentRun>


namespace {

// Paths reach us with either separator and, on Windows, any case.
QString unseenKey(const QString &path)
{
    return QDir::fromNativeSeparators(path).toLower();
}

} // namespace

LibraryController::LibraryController(SettingsController &settings, LibraryDatabase &database, QObject *parent)
    : QObject(parent)
    , m_settings(settings)
    , m_database(database)
    , m_tracks(new LibraryModel(this))
    , m_pickerTracks(new LibraryModel(this))
    , m_albums(new AlbumsModel(*m_tracks, [&database](const QString &path) { return database.rating(path); }, this))
{
    m_covers = new CoverFetcher(this);
    showCollection();
    Q_ASSERT(!s_instance);
    s_instance = this;
    m_tracks->setRatingSource([&database](const QString &path) { return database.rating(path); });
    for (const QString &key : QSettings().value(QStringLiteral("library/unseen")).toStringList())
        m_unseen.insert(key);
    for (const QString &key : QSettings().value(QStringLiteral("library/updated")).toStringList())
        m_updated.insert(key);

    m_filterDelay = new QTimer(this);
    m_filterDelay->setSingleShot(true);
    m_filterDelay->setInterval(150);
    connect(m_filterDelay, &QTimer::timeout, this, &LibraryController::applyFilter);
    connect(&m_lyricsScan, &QFutureWatcher<QHash<QString, LyricsSearch::Text>>::finished, this, [this] {
        const QHash<QString, LyricsSearch::Text> read = m_lyricsScan.result();
        for (auto it = read.cbegin(); it != read.cend(); ++it) {
            m_lyrics.insert(it.key(), it->folded);
            m_lyricText.insert(it.key(), it->plain);
        }
        ++m_lyricsRevision;
        emit lyricsIndexed();
        emit lyricsStateChanged();
        if (!m_filterDelay->isActive())
            applyFilter();
    });

    connect(&m_scan, &QFutureWatcher<LibraryIndex::ScanResult>::finished, this, [this] {
        if (m_rescanPending) {
            m_rescanPending = false;
            rescan();
            return;
        }
        const LibraryIndex::ScanResult result = m_scan.result();
        // Files copied in by hand get the "New" badge like Soulseek imports; addFile() ones already had it.
        if (!result.added.isEmpty()) {
            QSet<QString> listed;
            for (const Track &track : m_tracks->tracks())
                listed.insert(unseenKey(track.path));
            const qsizetype before = m_unseen.size();
            for (const QString &path : result.added) {
                if (!listed.contains(unseenKey(path)))
                    m_unseen.insert(unseenKey(path));
            }
            if (m_unseen.size() != before) {
                QSettings().setValue(QStringLiteral("library/unseen"), QStringList(m_unseen.begin(), m_unseen.end()));
                emit unseenChanged();
            }
        }
        if (!result.updated.isEmpty()) {
            for (const QString &path : result.updated)
                m_lyrics.remove(path); // its tag may hold other lyrics now
            for (const QString &path : result.updated) {
                if (!m_unseen.contains(unseenKey(path)))
                    m_updated.insert(unseenKey(path));
            }
            QSettings().setValue(QStringLiteral("library/updated"), QStringList(m_updated.begin(), m_updated.end()));
            emit unseenChanged();
        }
        // Unchanged since the index was shown: no model reset, so views keep their scroll position.
        if (result.changed) {
            const QList<Track> tracks = LibraryIndex::tracksOf(result.entries);
            m_tracks->setTracks(tracks);
            m_pickerTracks->setTracks(tracks);
        }
        emit scanningChanged();
    });
    connect(&m_settings, &SettingsController::libraryFolderChanged, this, &LibraryController::rescan);
    connect(&m_settings, &SettingsController::extraFoldersChanged, this, &LibraryController::rescan);

    // Show the library as last indexed right away, then check the folder for changes.
    m_indexFile = QStandardPaths::writableLocation(QStandardPaths::CacheLocation) + QStringLiteral("/library-index.bin");
    QList<LibraryIndex::Entry> entries;
    for (const QString &folder : scanFolders())
        entries += LibraryIndex::load(indexFileFor(folder), folder).values();
    if (!entries.isEmpty()) {
        const QList<Track> tracks = LibraryIndex::tracksOf(entries);
        m_tracks->setTracks(tracks); // sorts them
        m_pickerTracks->setTracks(tracks);
    }
    startScan(false);
#if !defined(Q_OS_ANDROID) && !defined(Q_OS_IOS)
    connect(&m_watcher, &LibraryWatcher::changed, this, [this] { startScan(false); });
    connect(&m_settings, &SettingsController::libraryFolderChanged, this, &LibraryController::watchFolders);
    connect(&m_settings, &SettingsController::extraFoldersChanged, this, &LibraryController::watchFolders);
    watchFolders();
#endif
}

#if !defined(Q_OS_ANDROID) && !defined(Q_OS_IOS)
void LibraryController::watchFolders()
{
    m_watcher.setRoots(scanFolders());
}
#endif

LibraryController::~LibraryController()
{
    // The scan only reads files; let it finish rather than destroy state under it.
    m_scan.waitForFinished();
    m_lyricsScan.waitForFinished();
    s_instance = nullptr;
}

LibraryController *LibraryController::create(QQmlEngine *, QJSEngine *)
{
    Q_ASSERT_X(s_instance, "LibraryController::create", "construct LibraryController before loading QML");
    // Owned by main.cpp; stop the QML engine from deleting it.
    QJSEngine::setObjectOwnership(s_instance, QJSEngine::CppOwnership);
    return s_instance;
}

LibraryModel *LibraryController::tracks() const
{
    return m_tracks;
}

AlbumsModel *LibraryController::albums() const
{
    return m_albums;
}

QString LibraryController::filter() const
{
    return m_filter;
}

void LibraryController::setFilter(const QString &text)
{
    if (text == m_filter)
        return;
    m_filter = text;
    // Typing restarts the delay, so the models filter once per pause, not once per key.
    // Clearing applies at once: openAlbumOf() clears the search and looks the album up right after.
    if (text.isEmpty()) {
        m_filterDelay->stop();
        applyFilter();
    } else {
        m_filterDelay->start();
    }
    emit filterChanged();
}

QString LibraryController::genreFilter() const
{
    return m_genreFilter;
}

void LibraryController::setGenreFilter(const QString &key)
{
    if (key == m_genreFilter)
        return;
    m_genreFilter = key;
    m_albums->setGenreFilter(key);
    emit genreFilterChanged();
}

QString LibraryController::artistFilter() const
{
    return m_artistFilter;
}

void LibraryController::setArtistFilter(const QString &artist)
{
    if (artist == m_artistFilter)
        return;
    m_artistFilter = artist;
    m_albums->setArtistFilter(artist);
    emit artistFilterChanged();
}

LibraryModel *LibraryController::pickerTracks() const
{
    return m_pickerTracks;
}

int LibraryController::metaRevision() const
{
    return m_metaRevision;
}

double LibraryController::rating(const QUrl &fileUrl) const
{
    return m_database.rating(fileUrl.toLocalFile());
}

void LibraryController::setRatings(const QList<QUrl> &fileUrls, double stars)
{
    bool changed = false;
    for (const QUrl &url : fileUrls)
        changed |= m_database.setRating(url.toLocalFile(), stars);
    if (changed) {
        ++m_metaRevision;
        emit metaChanged();
        m_albums->ratingsChanged();
        m_tracks->ratingsChanged();
    }
}

double LibraryController::replayGainDb(const QUrl &fileUrl) const
{
    return m_database.replayGainDb(fileUrl.toLocalFile()).value_or(qQNaN());
}

double LibraryController::tagGainDb(const QUrl &fileUrl) const
{
    return ReplayGain::read(fileUrl.toLocalFile()).trackGainDb.value_or(qQNaN());
}

void LibraryController::setReplayGainDb(const QList<QUrl> &fileUrls, double db)
{
    const std::optional<double> value = qIsNaN(db) ? std::nullopt : std::optional(db);
    bool changed = false;
    for (const QUrl &url : fileUrls)
        changed = m_database.setReplayGainDb(url.toLocalFile(), value) || changed;
    if (changed) {
        ++m_metaRevision;
        emit metaChanged();
    }
}

bool LibraryController::isFavorite(const QUrl &fileUrl) const
{
    return m_database.isFavorite(fileUrl.toLocalFile());
}



int LibraryController::unseenCount() const
{
    return int(m_unseen.size());
}

bool LibraryController::anyUnseen(const QList<QUrl> &fileUrls) const
{
    return std::any_of(fileUrls.begin(), fileUrls.end(),
                       [this](const QUrl &url) { return m_unseen.contains(unseenKey(url.toLocalFile())); });
}

int LibraryController::albumBadge(int row) const
{
    if (m_unseen.isEmpty() && m_updated.isEmpty())
        return 0;
    bool updated = false;
    for (const QString &path : m_albums->pathsOf(row)) {
        const QString key = unseenKey(path);
        if (m_unseen.contains(key))
            return 1;
        updated = updated || m_updated.contains(key);
    }
    return updated ? 2 : 0;
}

int LibraryController::updatedCount() const
{
    return int(m_updated.size());
}

bool LibraryController::anyUpdated(const QList<QUrl> &fileUrls) const
{
    return std::any_of(fileUrls.begin(), fileUrls.end(),
                       [this](const QUrl &url) { return m_updated.contains(unseenKey(url.toLocalFile())); });
}

void LibraryController::clearUpdated()
{
    if (m_updated.isEmpty())
        return;
    m_updated.clear();
    QSettings().remove(QStringLiteral("library/updated"));
    emit unseenChanged();
}

void LibraryController::markSeen(const QList<QUrl> &fileUrls)
{
    bool changed = false;
    bool updated = false;
    for (const QUrl &url : fileUrls) {
        changed |= m_unseen.remove(unseenKey(url.toLocalFile()));
        updated |= m_updated.remove(unseenKey(url.toLocalFile()));
    }
    if (updated)
        QSettings().setValue(QStringLiteral("library/updated"), QStringList(m_updated.begin(), m_updated.end()));
    if (!changed) {
        if (updated)
            emit unseenChanged();
        return;
    }
    // shortcut: a file deleted or renamed before it is seen stays listed, harmless; prune if it grows.
    QSettings().setValue(QStringLiteral("library/unseen"), QStringList(m_unseen.begin(), m_unseen.end()));
    emit unseenChanged();
}

void LibraryController::addUnseen(const QString &path)
{
    m_unseen.insert(unseenKey(path));
    QSettings().setValue(QStringLiteral("library/unseen"), QStringList(m_unseen.begin(), m_unseen.end()));
    emit unseenChanged();
}

namespace {

QVariantMap tile(const QString &path, const Track &track)
{
    return {{QStringLiteral("title"), track.title.isEmpty() ? QFileInfo(path).completeBaseName() : track.title},
            {QStringLiteral("artist"), track.artist},
            {QStringLiteral("durationMs"), track.durationMs},
            {QStringLiteral("coverUrl"), CoverImageProvider::urlFor(path)},
            {QStringLiteral("url"), QUrl::fromLocalFile(path)}};
}

} // namespace

QVariantList LibraryController::favoriteTracks(int limit) const
{
    QVariantList result;
    for (const QString &path : m_database.favorites()) {
        if (result.size() >= limit)
            break;
        if (const Track *track = m_tracks->findTrack(path))
            result.append(tile(path, *track));
    }
    return result;
}

QVariantList LibraryController::tracksFor(const QList<QUrl> &fileUrls) const
{
    QVariantList result;
    for (const QUrl &url : fileUrls) {
        const QString path = url.toLocalFile();
        const Track *track = m_tracks->findTrack(path);
        result.append(tile(path, track ? *track : Track{}));
    }
    return result;
}

void LibraryController::applyFilter()
{
    if (!m_filter.isEmpty())
        indexLyrics();
    m_lyricHits = LyricsSearch::find(m_lyrics, m_filter); // before the models reset: their rows ask
    m_albums->setFilter(m_filter); // names only: lyric matches are listed as songs
    m_tracks->setFilter(m_filter, m_lyricHits);
    emit lyricsStateChanged();
}

void LibraryController::indexLyrics()
{
    if (m_lyricsScan.isRunning())
        return;
    QList<Track> unread;
    for (const Track &track : m_tracks->tracks()) {
        if (!m_lyrics.contains(track.path))
            unread.append(track);
    }
    if (unread.isEmpty())
        return;
    m_lyricsScan.setFuture(QtConcurrent::run([unread, cached = m_cachedLyrics] {
        QHash<QString, LyricsSearch::Text> texts;
        for (const Track &track : unread)
            texts.insert(track.path, LyricsSearch::textOf(track, cached));
        return texts;
    }));
    emit lyricsStateChanged();
}

bool LibraryController::lyricsScanning() const
{
    return m_lyricsScan.isRunning();
}

int LibraryController::lyricMatchCount() const
{
    return int(m_lyricHits.size());
}

QVariantList LibraryController::lyricSongs() const
{
    QVariantList songs;
    if (m_lyricHits.isEmpty())
        return songs;
    for (const Track &track : m_tracks->tracks()) {
        if (m_lyricHits.contains(track.path))
            songs.append(tile(track.path, track));
    }
    return songs;
}

QString LibraryController::lyricPreview(const QUrl &fileUrl) const
{
    return LyricsSearch::excerpt(m_lyricText.value(fileUrl.toLocalFile()), m_filter);
}

bool LibraryController::isLyricsQuery(const QString &text) const
{
    return !LyricsSearch::phrase(text).isEmpty();
}

bool LibraryController::lyricsMatch(const QList<QUrl> &fileUrls) const
{
    for (const QUrl &url : fileUrls) {
        if (m_lyricHits.contains(url.toLocalFile()))
            return true;
    }
    return false;
}

void LibraryController::setCachedLyrics(LyricsSearch::Cached cached)
{
    m_cachedLyrics = std::move(cached);
}

void LibraryController::forgetLyrics(const QString &path)
{
    m_lyrics.remove(path);
}

int LibraryController::lyricsRevision() const
{
    return m_lyricsRevision;
}

QVariantMap LibraryController::search(const QString &text)
{
    const SearchQuery query(text);
    QList<std::pair<int, QVariantMap>> artists;
    QList<std::pair<int, QVariantMap>> songs;
    QSet<QString> seen;
    if (!query.isEmpty()) {
        indexLyrics();
        const QSet<QString> lyricHits = LyricsSearch::find(m_lyrics, text);
        for (const Track &track : m_tracks->tracks()) {
            if (const QString key = track.artist.toLower(); !key.isEmpty() && !seen.contains(key)) {
                seen.insert(key);
                if (const int rank = query.rank(track.artist); rank >= 0)
                    artists.append({rank, {{QStringLiteral("title"), track.artist},
                                           {QStringLiteral("coverUrl"), CoverImageProvider::urlFor(track.path)},
                                           {QStringLiteral("url"), QUrl::fromLocalFile(track.path)}}});
            }
            int rank = query.rank(track.title, track.artist + u' ' + track.album + u' ' + track.composer);
            if (rank < 0 && query.rank(track.composer) >= 0)
                rank = 4;
            if (rank < 0 && lyricHits.contains(track.path))
                rank = 5;
            if (rank >= 0)
            {
                QVariantMap song = tile(track.path, track);
                if (lyricHits.contains(track.path))
                    song.insert(QStringLiteral("preview"), LyricsSearch::excerpt(m_lyricText.value(track.path), text));
                songs.append({rank, song});
            }
        }
    }
    const auto sorted = [](auto &found) {
        std::stable_sort(found.begin(), found.end(), [](const auto &a, const auto &b) { return a.first < b.first; });
        QVariantList list;
        for (const auto &[rank, entry] : found)
            list.append(entry);
        return list;
    };
    return {{QStringLiteral("artists"), sorted(artists)}, {QStringLiteral("songs"), sorted(songs)},
            {QStringLiteral("albums"), query.isEmpty() ? QVariantList() : m_albums->search(query)}};
}

qint64 LibraryController::durationOf(const QList<QUrl> &fileUrls) const
{
    qint64 total = 0;
    for (const QUrl &url : fileUrls)
        if (const Track *track = m_tracks->findTrack(url.toLocalFile()))
            total += track->durationMs;
    return total;
}

QVariantList LibraryController::formatSizes(const QList<QUrl> &fileUrls) const
{
    QHash<QString, qint64> bytes;
    for (const QUrl &url : fileUrls) {
        const QFileInfo info(url.toLocalFile());
        QString format = info.suffix().toUpper();
        if (format == QStringLiteral("M4A"))
            format = QStringLiteral("AAC");
        bytes[format] += info.size();
    }
    QVariantList out;
    for (auto it = bytes.cbegin(); it != bytes.cend(); ++it)
        out.append(QVariantMap{{QStringLiteral("format"), it.key()}, {QStringLiteral("bytes"), it.value()}});
    std::sort(out.begin(), out.end(), [](const QVariant &a, const QVariant &b) {
        return a.toMap().value(QStringLiteral("bytes")).toLongLong() > b.toMap().value(QStringLiteral("bytes")).toLongLong();
    });
    return out;
}

void LibraryController::checkLibrary()
{
    struct Report
    {
        QList<LibraryCheck::Gap> gaps;
        QList<QStringList> duplicates;
    };
    const QList<Track> tracks = m_tracks->tracks();
    QtConcurrent::run([tracks] {
        return Report{LibraryCheck::missingTags(tracks, [](const QString &path) { return !TagReader::readCover(path).isEmpty(); }),
                      LibraryCheck::duplicates(tracks, [](const QString &path) { return QFileInfo(path).size(); },
                                                [](const QString &path) {
                                                    QFile file(path);
                                                    QCryptographicHash hash(QCryptographicHash::Sha1);
                                                    return file.open(QIODevice::ReadOnly) && hash.addData(&file)
                                                               ? hash.result() : QByteArray();
                                                })};
    }).then(this, [this](const Report &report) {
        QVariantList missing;
        for (const LibraryCheck::Gap &gap : report.gaps) {
            QStringList what;
            if (gap.cover)
                what << tr("cover");
            if (gap.year)
                what << tr("year");
            if (gap.genre)
                what << tr("genre");
            if (gap.trackNumber)
                what << tr("track number");
            QList<QUrl> urls;
            for (const QString &path : gap.paths)
                urls.append(QUrl::fromLocalFile(path));
            missing.append(QVariantMap{{QStringLiteral("album"), gap.album.isEmpty() ? tr("Unknown album") : gap.album},
                                       {QStringLiteral("artist"), gap.artist},
                                       {QStringLiteral("coverUrl"), CoverImageProvider::urlFor(gap.paths.first())},
                                       {QStringLiteral("missing"), what.join(QStringLiteral(", "))},
                                       {QStringLiteral("urls"), QVariant::fromValue(urls)}});
        }
        // The copy to keep goes first: the one whose folder holds the most library songs (its album folder).
        QHash<QString, int> perFolder;
        for (const Track &track : m_tracks->tracks())
            ++perFolder[QFileInfo(track.path).path()];
        QVariantList duplicates;
        for (QStringList paths : report.duplicates) {
            std::stable_sort(paths.begin(), paths.end(), [&perFolder](const QString &a, const QString &b) {
                return perFolder.value(QFileInfo(a).path()) > perFolder.value(QFileInfo(b).path());
            });
            const Track *first = m_tracks->findTrack(paths.first());
            QVariantList files;
            for (const QString &path : paths)
                files.append(QVariantMap{{QStringLiteral("url"), QUrl::fromLocalFile(path)},
                                         {QStringLiteral("folder"), QDir::toNativeSeparators(QFileInfo(path).path())}});
            duplicates.append(QVariantMap{{QStringLiteral("title"), first ? first->title : QFileInfo(paths.first()).completeBaseName()},
                                          {QStringLiteral("artist"), first ? first->artist : QString()},
                                          {QStringLiteral("files"), files}});
        }
        emit libraryChecked(missing, duplicates);
    });
}

void LibraryController::toggleFavorite(const QUrl &fileUrl)
{
    const QString path = fileUrl.toLocalFile();
    if (m_database.setFavorite(path, !m_database.isFavorite(path))) {
        ++m_metaRevision;
        emit metaChanged();
    }
}

void LibraryController::showInFolder(const QUrl &fileUrl) const
{
    const QString path = QDir::toNativeSeparators(fileUrl.toLocalFile());
    if (path.isEmpty())
        return;
#ifdef Q_OS_WIN
    // explorer.exe wants `/select,"<path>"` as one raw argument; QProcess quoting would break it.
    QProcess explorer;
    explorer.setProgram(QStringLiteral("explorer.exe"));
    explorer.setNativeArguments(QStringLiteral("/select,\"%1\"").arg(path));
    explorer.startDetached();
#elif defined(Q_OS_ANDROID) || defined(Q_OS_IOS)
    QDesktopServices::openUrl(QUrl::fromLocalFile(QFileInfo(path).absolutePath()));
#else
    // Ask the file manager to open the folder with the file selected; just the folder if none answers.
    QDBusMessage call = QDBusMessage::createMethodCall(
        QStringLiteral("org.freedesktop.FileManager1"), QStringLiteral("/org/freedesktop/FileManager1"),
        QStringLiteral("org.freedesktop.FileManager1"), QStringLiteral("ShowItems"));
    call << QStringList{fileUrl.toString()} << QString();
    if (QDBusConnection::sessionBus().call(call, QDBus::Block, 3000).type() != QDBusMessage::ReplyMessage)
        QDesktopServices::openUrl(QUrl::fromLocalFile(QFileInfo(path).absolutePath()));
#endif
}

const Track *LibraryController::findTrack(const QString &path) const
{
    return m_pickerTracks->findTrack(path);
}

bool LibraryController::scanning() const
{
    return m_scan.isRunning();
}

bool LibraryController::undoDelete()
{
    bool restored = false;
    // Newest first: an emptied folder went to the bin after its songs, so it comes back before them.
    for (qsizetype i = m_trashed.size() - 1; i >= 0; --i) {
        const auto &[original, inTrash] = m_trashed.at(i);
        if (inTrash.isEmpty() || QFileInfo::exists(original) || !QFileInfo::exists(inTrash))
            continue;
        QDir().mkpath(QFileInfo(original).absolutePath());
        if (!QDir().rename(inTrash, original))
            continue;
        restored = true;
        // Drop the bin's record of it, or the bin lists an entry it cannot restore.
        const QFileInfo trashed(inTrash);
#ifdef Q_OS_WIN
        if (trashed.fileName().startsWith(u"$R"))
            QFile::remove(trashed.absolutePath() + QStringLiteral("/$I") + trashed.fileName().mid(2));
#else
        QFile::remove(trashed.absolutePath() + QStringLiteral("/../info/") + trashed.fileName() + QStringLiteral(".trashinfo"));
#endif
    }
    m_trashed.clear();
    if (restored)
        startScan(false);
    return restored;
}

QList<QUrl> LibraryController::audioFiles(const QList<QUrl> &urls) const
{
    QList<QUrl> files;
    for (const QString &path : DropImport::audioFiles(urls))
        files.append(QUrl::fromLocalFile(path));
    return files;
}

void LibraryController::importFiles(const QList<QUrl> &fileUrls)
{
    const QStringList files = DropImport::audioFiles(fileUrls);
    QtConcurrent::run([files, library = m_settings.libraryFolder(), folders = scanFolders()] {
        return DropImport::copyInto(files, library, &TagReader::read, folders);
    }).then(this, [this](const DropImport::Result &result) {
        if (result.added > 0)
            startScan(false);
        emit imported(result.added, result.skipped, result.failed);
    });
}

namespace {
// QSettings: name -> the albumIdOf() keys in it.
QVariantMap storedCollections()
{
    return QSettings().value(QStringLiteral("library/collections")).toMap();
}
} // namespace

QStringList LibraryController::collections() const
{
    return storedCollections().keys();
}

QString LibraryController::collection() const
{
    const QString name = QSettings().value(QStringLiteral("library/collection")).toString();
    return storedCollections().contains(name) ? name : QString();
}

void LibraryController::setCollection(const QString &name)
{
    if (name == collection())
        return;
    QSettings().setValue(QStringLiteral("library/collection"), name);
    showCollection();
}

void LibraryController::showCollection()
{
    const QString name = collection();
    std::optional<QSet<QString>> only;
    if (!name.isEmpty()) {
        const QStringList albums = collectionAlbums(name);
        only = QSet<QString>(albums.cbegin(), albums.cend());
    }
    m_tracks->setOnly(std::move(only));
    m_albums->refilter();
    emit collectionsChanged();
}

QVariantList LibraryController::albumChoices() const
{
    return m_albums->choices();
}

QString LibraryController::albumKeyFor(const QUrl &fileUrl) const
{
    const Track *track = findTrack(fileUrl.toLocalFile());
    return track ? albumIdOf(*track) : QString();
}

QStringList LibraryController::collectionAlbums(const QString &name) const
{
    return storedCollections().value(name).toStringList();
}

bool LibraryController::saveCollection(const QString &oldName, const QString &name, const QStringList &albums)
{
    const QString trimmed = name.trimmed();
    QVariantMap all = storedCollections();
    if (trimmed.isEmpty() || (trimmed != oldName && all.contains(trimmed)))
        return false;
    all.remove(oldName);
    all.insert(trimmed, albums);
    QSettings settings;
    settings.setValue(QStringLiteral("library/collections"), all);
    settings.setValue(QStringLiteral("library/collection"), trimmed);
    showCollection();
    return true;
}

QVariantMap LibraryController::syncCollections() const
{
    QVariantMap all = storedCollections();
    for (auto it = all.begin(); it != all.end(); ++it) {
        QStringList albums = it->toStringList();
        // shortcut: untagged albums are keyed by this computer's folder path, so they are left out; send the
        // path inside the music folder if anyone misses them.
        albums.removeIf([](const QString &key) { return !key.contains(u'\x1f'); });
        *it = albums;
    }
    return all;
}

void LibraryController::setCollections(const QVariantMap &collections)
{
    QSettings().setValue(QStringLiteral("library/collections"), collections);
    showCollection();
}

void LibraryController::deleteCollection(const QString &name)
{
    QVariantMap all = storedCollections();
    all.remove(name);
    QSettings().setValue(QStringLiteral("library/collections"), all);
    showCollection();
}

void LibraryController::changeCollection(const QString &name, const QList<QUrl> &fileUrls, bool add)
{
    QVariantMap all = storedCollections();
    if (!all.contains(name))
        return;
    QStringList albums = all.value(name).toStringList();
    for (const QUrl &url : fileUrls) {
        const Track *track = findTrack(url.toLocalFile());
        if (!track)
            continue;
        const QString key = albumIdOf(*track);
        albums.removeAll(key);
        if (add)
            albums.append(key);
    }
    all.insert(name, albums);
    QSettings().setValue(QStringLiteral("library/collections"), all);
    showCollection();
}

QStringList LibraryController::albumKeys(const QStringList &paths) const
{
    QStringList keys;
    for (const QString &path : paths) {
        const Track *track = findTrack(path);
        keys.append(track ? albumIdOf(*track) : QString());
    }
    return keys;
}

void LibraryController::followAlbums(const QStringList &paths, const QStringList &before,
                                     const QList<FileOrganizer::Move> &moves)
{
    QStringList now = paths;
    for (const FileOrganizer::Move &move : moves) {
        if (const qsizetype at = now.indexOf(move.from); at >= 0)
            now[at] = move.to;
    }
    const QStringList after = albumKeys(now);
    QSet<QString> used;
    for (const Track &track : m_tracks->tracks())
        used.insert(albumIdOf(track));
    QVariantMap all = storedCollections();
    bool changed = false;
    for (auto it = all.begin(); it != all.end(); ++it) {
        QStringList albums = it->toStringList();
        for (qsizetype i = 0; i < before.size(); ++i) {
            const QString &was = before.at(i);
            if (was.isEmpty() || after.at(i).isEmpty() || was == after.at(i) || !it->toStringList().contains(was))
                continue;
            if (!albums.contains(after.at(i)))
                albums.append(after.at(i));
            if (!used.contains(was))
                albums.removeAll(was);
            changed = true;
        }
        *it = albums;
    }
    if (changed) {
        QSettings().setValue(QStringLiteral("library/collections"), all);
        showCollection();
    }
}

QStringList LibraryController::scanFolders() const
{
    QStringList folders{m_settings.libraryFolder()};
    for (const QString &folder : m_settings.enabledExtraFolders())
        if (!folders.contains(folder))
            folders.append(folder);
    return folders;
}

// The main folder keeps the old name; each extra folder gets its own index.
QString LibraryController::indexFileFor(const QString &folder) const
{
    if (folder == m_settings.libraryFolder())
        return m_indexFile;
    return QString(m_indexFile).replace(QStringLiteral(".bin"), QStringLiteral("-%1.bin").arg(qHash(folder), 0, 16));
}

int LibraryController::songCountIn(const QString &folder) const
{
    const QString prefix = folder + u'/';
    int count = 0;
    for (const Track &track : m_tracks->tracks())
        count += track.path.startsWith(prefix, Qt::CaseInsensitive) ? 1 : 0;
    return count;
}

bool LibraryController::requestSystemAccess(const QList<QUrl> &fileUrls, bool remove)
{
#ifdef Q_OS_ANDROID
    QStringList paths;
    for (const QUrl &url : fileUrls)
        if (QFileInfo::exists(url.toLocalFile()))
            paths.append(url.toLocalFile());
    if (paths.isEmpty()
        || !QJniObject::callStaticMethod<jboolean>("io/github/beeprat/grim/GrimMedia", "requestAccess",
                                                   QNativeInterface::QAndroidApplication::context(), paths,
                                                   jboolean(remove)))
        return false;
    // The prompt is another app's window: back in grim, what's gone shows the answer.
    auto *wait = new QObject(this);
    connect(qApp, &QGuiApplication::applicationStateChanged, wait, [this, wait, paths, remove](Qt::ApplicationState state) {
        if (state != Qt::ApplicationActive)
            return;
        wait->deleteLater();
        if (remove) {
            QStringList gone;
            for (const QString &path : paths)
                if (!QFileInfo::exists(path))
                    gone.append(path);
            if (!gone.isEmpty()) {
                m_tracks->removeTracks(gone);
                m_pickerTracks->removeTracks(gone);
                emit deleted(int(gone.size()));
            }
        }
        emit systemPromptClosed();
    });
    return true;
#else
    Q_UNUSED(fileUrls);
    Q_UNUSED(remove);
    return false;
#endif
}

QVariantList LibraryController::duplicates() const
{
    QHash<QString, QList<const Track *>> byName;
    for (const Track &track : m_tracks->tracks())
        if (!track.title.trimmed().isEmpty())
            byName[track.artist.simplified().toCaseFolded() + u'\n' + track.title.simplified().toCaseFolded()]
                .append(&track);
    QVariantList groups;
    for (auto &same : byName) {
        if (same.size() < 2)
            continue;
        std::sort(same.begin(), same.end(), [](const Track *a, const Track *b) { return a->durationMs < b->durationMs; });
        // A run of lengths each within 3 s of the one before is one song; an unknown length (0) joins the next.
        QList<const Track *> run;
        const auto flush = [&] {
            if (run.size() > 1) {
                QVariantList urls;
                QStringList paths;
                for (const Track *t : std::as_const(run)) {
                    urls.append(QUrl::fromLocalFile(t->path));
                    paths.append(t->path);
                }
                groups.append(QVariantMap{{QStringLiteral("title"), run.first()->title}, {QStringLiteral("artist"), run.first()->artist},
                                          {QStringLiteral("urls"), urls}, {QStringLiteral("paths"), paths}});
            }
            run.clear();
        };
        for (const Track *t : std::as_const(same)) {
            if (!run.isEmpty() && run.last()->durationMs > 0 && t->durationMs - run.last()->durationMs > 3000)
                flush();
            run.append(t);
        }
        flush();
    }
    return groups;
}

void LibraryController::rescan()
{
    startScan(true);
}

void LibraryController::startScan(bool full)
{
    // QtConcurrent::run cannot be cancelled; restart once the running scan ends.
    if (m_scan.isRunning()) {
        m_rescanPending = true;
        return;
    }
    QList<std::pair<QString, QString>> folders; // folder, its index file
    for (const QString &folder : scanFolders())
        folders.append({folder, indexFileFor(folder)});
    m_scan.setFuture(QtConcurrent::run([folders, full] {
#ifdef Q_OS_ANDROID
        if (full) { // a pull to rescan, a new folder: files Android has not indexed yet stay hidden otherwise
            QStringList list;
            for (const auto &entry : folders)
                list.append(entry.first);
            QJniObject::callStaticMethod<void>("io/github/beeprat/grim/GrimMedia", "indexFolders",
                                               QNativeInterface::QAndroidApplication::context(), list);
        }
#endif
        LibraryIndex::ScanResult all;
        for (const auto &[folder, indexFile] : folders) {
            const LibraryIndex::Known known = LibraryIndex::load(indexFile, folder);
            const LibraryIndex::ScanResult result = LibraryIndex::scan(folder, known, &TagReader::read, !full);
            if (result.changed || full)
                LibraryIndex::save(indexFile, folder, result.entries);
            all.entries += result.entries;
            all.changed = all.changed || result.changed;
            all.added += result.added;
            all.updated += result.updated;
        }
        // A full scan always replaces the shown tracks (they may have been edited in place). An extra folder
        // switched off changes nothing in any index, so its songs leave through this too.
        all.changed = all.changed || full;
        return all;
    }));
    emit scanningChanged();
}

QString LibraryController::deleteAlbum(const QList<QUrl> &fileUrls)
{
    QStringList paths;
    for (const QUrl &url : fileUrls)
        paths.append(url.toLocalFile());
    if (paths.isEmpty())
        return {};
    emit aboutToDelete(paths);

    m_trashed.clear();
    const QStringList failed = LibraryFiles::deleteAlbum(paths, m_settings.libraryFolder(), [this](const QString &path) {
        // Recycle Bin: a wrong click can be undone from there (or with undoDelete).
        QString inTrash;
#ifdef Q_OS_ANDROID
        return QFile::remove(path); // Android has no trash for apps: gone for good (the UI asks first)
#endif
        if (!QFile::moveToTrash(path, &inTrash))
            return false;
        m_trashed.append({path, inTrash});
        return true;
    });
    QStringList gone;
    for (const QString &path : paths) {
        if (!QFileInfo::exists(path))
            gone.append(path);
    }
    m_tracks->removeTracks(gone);
    m_pickerTracks->removeTracks(gone);
    if (!gone.isEmpty())
        emit deleted(static_cast<int>(gone.size()));
    if (failed.isEmpty())
        return {};
    return tr("Could not delete %1").arg(QDir::toNativeSeparators(failed.first()))
           + (failed.size() > 1 ? tr(" and %1 more").arg(failed.size() - 1) : QString());
}

QVariantMap LibraryController::tagsOf(const QList<QUrl> &fileUrls) const
{
    QVariantMap common;
    QStringList mixed;
    bool hasCover = false;
    bool first = true;
    for (const QUrl &url : fileUrls) {
        QVariantMap tags = TagEditor::read(url.toLocalFile());
        hasCover = hasCover || tags.take(QStringLiteral("hasCover")).toBool();
        if (first) {
            common = tags;
            first = false;
            continue;
        }
        for (auto it = tags.cbegin(); it != tags.cend(); ++it) {
            if (!mixed.contains(it.key()) && common.value(it.key()) != it.value()) {
                mixed.append(it.key());
                common.insert(it.key(), QString());
            }
        }
    }
    common.insert(QStringLiteral("mixed"), mixed);
    common.insert(QStringLiteral("hasCover"), hasCover);
    // The first file's cover, for the dialog's preview.
    common.insert(QStringLiteral("coverUrl"),
                  fileUrls.isEmpty() ? QString() : CoverImageProvider::urlFor(fileUrls.first().toLocalFile()));
    return common;
}

void LibraryController::findCover(const QList<QUrl> &fileUrls)
{
    QStringList missing;
    for (const QUrl &url : fileUrls)
        if (TagReader::readCover(url.toLocalFile()).isEmpty())
            missing.append(url.toLocalFile());
    if (missing.isEmpty()) {
        emit coverSearchFinished(0);
        return;
    }
    // The album's name and artist from its first song without a cover.
    const Track first = TagReader::read(missing.first());
    m_covers->fetch(first.artist, first.album, [this, missing](const QByteArray &cover) {
        QStringList written;
        for (const QString &path : missing)
            if (!cover.isEmpty() && TagEditor::write(path, {}, TagEditor::Cover::Replace, cover).isEmpty())
                written.append(path);
        if (!written.isEmpty()) {
            CoverImageProvider::bumpRevision();
            m_tracks->removeTracks(written);
            m_pickerTracks->removeTracks(written);
            for (const QString &path : std::as_const(written))
                addFile(path);
        }
        emit coverSearchFinished(int(written.size()));
    });
}

bool LibraryController::albumCoverDiffers(const QList<QUrl> &fileUrls, const QList<QUrl> &albumUrls) const
{
    QStringList album;
    for (const QUrl &url : albumUrls)
        album.append(url.toLocalFile());
    const QByteArray cover = DownloadTagger::majorityCover(album);
    return !cover.isEmpty() && std::any_of(fileUrls.begin(), fileUrls.end(), [&cover](const QUrl &url) {
        return TagReader::readCover(url.toLocalFile()) != cover;
    });
}

void LibraryController::useAlbumCover(const QList<QUrl> &fileUrls, const QList<QUrl> &albumUrls)
{
    QStringList album;
    for (const QUrl &url : albumUrls)
        album.append(url.toLocalFile());
    const QByteArray cover = DownloadTagger::majorityCover(album);
    if (cover.isEmpty())
        return;
    QStringList written;
    for (const QUrl &url : fileUrls) {
        const QString path = url.toLocalFile();
        if (TagReader::readCover(path) != cover && TagEditor::write(path, {}, TagEditor::Cover::Replace, cover).isEmpty())
            written.append(path);
    }
    if (written.isEmpty())
        return;
    CoverImageProvider::bumpRevision();
    m_tracks->removeTracks(written);
    m_pickerTracks->removeTracks(written);
    for (const QString &path : std::as_const(written))
        addFile(path);
}

QString LibraryController::writeTags(const QList<QUrl> &fileUrls, const QVariantMap &fields, int cover,
                                     const QUrl &coverUrl)
{
    QByteArray coverData;
    const auto coverAction = static_cast<TagEditor::Cover>(std::clamp(cover, 0, 2));
    if (coverAction == TagEditor::Cover::Replace) {
        // JPEG and PNG go in as they are; anything else is converted to JPEG.
        // Android's picker hands out content:// URLs, which QFile opens as they are.
        const QString coverPath = coverUrl.isLocalFile() ? coverUrl.toLocalFile() : coverUrl.toString();
        QFile file(coverPath);
        if (!file.open(QIODevice::ReadOnly) || (coverData = file.readAll()).isEmpty())
            return tr("This picture could not be used.");
        const QByteArray format = QImageReader(coverPath).format();
        if (format != "jpeg" && format != "png") {
            const QImage image = QImage::fromData(coverData);
            coverData.clear();
            QBuffer buffer(&coverData);
            if (image.isNull() || !image.save(&buffer, "JPG", 90))
                return tr("This picture could not be used.");
        }
    }

    QString error;
    QStringList written;
    QList<FileOrganizer::Edit> edits; // songs whose title or album really changes
    // The loaded song is held open, which blocks writing its tags: let go of it, pick it up again below.
    QStringList paths;
    for (const QUrl &url : fileUrls)
        paths.append(url.toLocalFile());
    const QStringList albumsBefore = albumKeys(paths);
    QList<FileOrganizer::Move> moved;
    emit aboutToMove(paths);
    for (const QUrl &url : fileUrls) {
        const QString path = url.toLocalFile();
        rememberForUndo(path, coverAction != TagEditor::Cover::Keep);
        const QVariantMap before = TagEditor::read(path);
        error = TagEditor::write(path, fields, coverAction, coverData);
        if (!error.isEmpty())
            break;
        written.append(path);
        const auto changed = [&](const QString &key) {
            const QString value = fields.value(key).toString();
            return fields.contains(key) && value != before.value(key).toString() ? value : QString();
        };
        const FileOrganizer::Edit edit{path, changed(QStringLiteral("title")), changed(QStringLiteral("album"))};
        if (!edit.title.isEmpty() || !edit.album.isEmpty())
            edits.append(edit);
    }
    reloadFiles(written, coverAction != TagEditor::Cover::Keep);
// Phones leave names alone: Wi-Fi sync would take a renamed song for another one and fetch it again.
#if !defined(Q_OS_ANDROID) && !defined(Q_OS_IOS)
    moved = moveFiles(FileOrganizer::plan(edits, libraryRoots()));
    m_moveUndo += moved;
#endif
    followAlbums(paths, albumsBefore, moved);
    emit filesMoved({}, {}); // the player takes the song back (already done if it was renamed)
    ++m_metaRevision;
    emit metaChanged();
    return error;
}

void LibraryController::startTagUndo()
{
    m_tagUndo.clear();
    m_moveUndo.clear();
}

void LibraryController::rememberForUndo(const QString &path, bool cover)
{
    auto it = std::find_if(m_tagUndo.begin(), m_tagUndo.end(), [&path](const TagUndo &u) { return u.path == path; });
    if (it == m_tagUndo.end()) {
        QVariantMap fields = TagEditor::read(path);
        if (fields.isEmpty())
            return;
        fields.remove(QStringLiteral("hasCover"));
        m_tagUndo.append({path, fields});
        it = std::prev(m_tagUndo.end());
    }
    if (cover && !it->coverSaved) {
        it->cover = TagReader::readCover(path);
        it->coverSaved = true;
    }
}

QString LibraryController::undoTagEdit()
{
    QString error;
    QStringList written;
    bool coverChanged = false;
    QStringList paths;
    for (const TagUndo &undo : std::as_const(m_tagUndo))
        paths.append(undo.path);
    const QStringList albumsBefore = albumKeys(paths);
    emit aboutToMove(paths);
    for (const TagUndo &undo : std::as_const(m_tagUndo)) {
        const auto cover = !undo.coverSaved ? TagEditor::Cover::Keep
                           : undo.cover.isEmpty() ? TagEditor::Cover::Remove : TagEditor::Cover::Replace;
        const QString failed = TagEditor::write(undo.path, undo.fields, cover, undo.cover);
        if (!failed.isEmpty()) {
            error = failed;
            continue;
        }
        coverChanged |= undo.coverSaved;
        written.append(undo.path);
    }
    m_tagUndo.clear();
    reloadFiles(written, coverChanged);
    QList<FileOrganizer::Move> back;
    for (const FileOrganizer::Move &move : std::as_const(m_moveUndo))
        back.prepend({move.to, move.from});
    m_moveUndo.clear();
    followAlbums(paths, albumsBefore, moveFiles(back));
    emit filesMoved({}, {});
    ++m_metaRevision;
    emit metaChanged();
    return error;
}

QStringList LibraryController::libraryRoots() const
{
    QStringList roots{m_settings.libraryFolder()};
    for (const QVariant &folder : m_settings.extraFolders())
        roots.append(folder.toMap().value(QStringLiteral("path")).toString());
    return roots;
}

QList<FileOrganizer::Move> LibraryController::moveFiles(const QList<FileOrganizer::Move> &moves)
{
    if (moves.isEmpty())
        return {};
    QStringList sources;
    for (const FileOrganizer::Move &move : moves)
        sources.append(move.from);
    emit aboutToMove(sources);
    const QList<FileOrganizer::Move> done = FileOrganizer::apply(moves, libraryRoots());

    QStringList from, to;
    for (const FileOrganizer::Move &move : done) {
        from.append(move.from);
        to.append(move.to);
        m_database.movePath(move.from, move.to);
        if (m_unseen.remove(unseenKey(move.from)))
            m_unseen.insert(unseenKey(move.to));
        if (m_updated.remove(unseenKey(move.from)))
            m_updated.insert(unseenKey(move.to));
        for (TagUndo &undo : m_tagUndo) {
            if (undo.path == move.from)
                undo.path = move.to;
        }
    }
    QSettings().setValue(QStringLiteral("library/unseen"), QStringList(m_unseen.begin(), m_unseen.end()));
    QSettings().setValue(QStringLiteral("library/updated"), QStringList(m_updated.begin(), m_updated.end()));

    // The same songs under new names: not "recently added" again.
    QHash<QString, qint64> added;
    for (const Track &track : m_tracks->tracks())
        added.insert(track.path, track.addedMs);
    m_tracks->removeTracks(from);
    m_pickerTracks->removeTracks(from);
    for (const FileOrganizer::Move &move : done) {
        Track track = TagReader::read(move.to);
        track.changedMs = QDateTime::currentMSecsSinceEpoch();
        track.addedMs = added.value(move.from, track.changedMs);
        m_tracks->addTrack(track);
        m_pickerTracks->addTrack(track);
    }
    if (m_scan.isRunning())
        m_rescanPending = true;
    emit filesMoved(from, to);
    ++m_metaRevision;
    emit metaChanged();
    return done;
}

void LibraryController::reloadFiles(const QStringList &paths, bool coverChanged)
{
    if (paths.isEmpty())
        return;
    if (coverChanged)
        CoverImageProvider::bumpRevision();
    m_tracks->removeTracks(paths);
    m_pickerTracks->removeTracks(paths);
    for (const QString &path : paths)
        addFile(path);
}

QString LibraryController::renumberTracks(const QList<QUrl> &fileUrlsInOrder)
{
    startTagUndo();
    QList<Track> tracks;
    for (const QUrl &url : fileUrlsInOrder)
        tracks.append(TagReader::read(url.toLocalFile()));
    const bool multiDisc = std::any_of(tracks.begin(), tracks.end(), [](const Track &t) { return t.discNumber > 0; });
    const QList<int> discs = discsAfterMove(tracks);

    QHash<int, int> nextNumber; // per disc
    QString error;
    QStringList written;
    for (qsizetype i = 0; i < tracks.size(); ++i) {
        const QString path = fileUrlsInOrder[i].toLocalFile();
        const int number = ++nextNumber[discs[i]];
        QVariantMap fields;
        if (tracks[i].trackNumber != number)
            fields.insert(QLatin1StringView(TagEditor::kTrack), QString::number(number));
        if (multiDisc && tracks[i].discNumber != discs[i])
            fields.insert(QLatin1StringView(TagEditor::kDisc), QString::number(discs[i]));
        if (fields.isEmpty())
            continue;
        rememberForUndo(path, false);
        error = TagEditor::write(path, fields);
        if (!error.isEmpty())
            break;
        written.append(path);
    }
    reloadFiles(written, false);
    if (!written.isEmpty()) {
        ++m_metaRevision;
        emit metaChanged();
    }
    return error;
}

void LibraryController::addFile(const QString &path)
{
    if (!LibraryFiles::isPlayable(path))
        return;
    Track track = TagReader::read(path);
    track.addedMs = QDateTime::currentMSecsSinceEpoch(); // a file already listed keeps its own (addTrack)
    track.changedMs = track.addedMs;
    m_tracks->addTrack(track);
    m_pickerTracks->addTrack(track);
    // A running scan may have passed this folder already; its result would drop the file.
    if (m_scan.isRunning())
        m_rescanPending = true;
}
