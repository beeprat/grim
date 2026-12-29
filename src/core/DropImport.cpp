#include "core/DropImport.h"

#include "core/DownloadTagger.h"
#include "core/LibraryFiles.h"

#include <QDir>
#include <QDirIterator>
#include <QFile>
#include <QFileInfo>

using namespace Qt::StringLiterals;

namespace DropImport {

QStringList audioFiles(const QList<QUrl> &urls)
{
    const QStringList &extensions = LibraryFiles::playableExtensions();
    QStringList files;
    const auto add = [&](const QString &path) {
        if (extensions.contains(QFileInfo(path).suffix(), Qt::CaseInsensitive))
            files.append(path);
    };
    for (const QUrl &url : urls) {
        const QString path = url.toLocalFile();
        if (path.isEmpty())
            continue;
        if (!QFileInfo(path).isDir()) {
            add(path);
            continue;
        }
        const qsizetype first = files.size();
        QDirIterator it(path, QDir::Files, QDirIterator::Subdirectories);
        while (it.hasNext())
            add(it.next());
        std::sort(files.begin() + first, files.end());
    }
    return files;
}

Result copyInto(const QStringList &files, const QString &library, Track (*read)(const QString &path),
                const QStringList &otherFolders)
{
    Result result;
    if (library.isEmpty() || !QDir(library).exists()) {
        result.failed = int(files.size());
        return result;
    }
    QStringList inside;
    for (const QString &folder : QStringList{library} + otherFolders)
        inside.append(QDir(folder).absolutePath() + u'/');
    for (const QString &file : files) {
        const QFileInfo source(file);
        const QString path = source.absoluteFilePath();
        if (std::any_of(inside.cbegin(), inside.cend(),
                        [&](const QString &folder) { return path.startsWith(folder, Qt::CaseInsensitive); })) {
            ++result.skipped;
            continue;
        }
        const Track track = read(file);
        QString folder = DownloadTagger::libraryFolderFor(library, track.artist, track.album);
        if (folder.isEmpty())
            folder = library;
        QString target = QDir(folder).filePath(source.fileName());
        bool there = false;
        for (int n = 2; QFileInfo::exists(target) && !there; ++n) {
            there = QFileInfo(target).size() == source.size();
            if (!there)
                target = QDir(folder).filePath(u"%1 (%2).%3"_s.arg(source.completeBaseName()).arg(n).arg(source.suffix()));
        }
        if (there) {
            ++result.skipped;
            continue;
        }
        if (!QDir().mkpath(folder) || !QFile::copy(file, target)) {
            ++result.failed;
            continue;
        }
        const auto lyrics = [](const QFileInfo &song) { return song.path() + u'/' + song.completeBaseName() + u".lrc"_s; };
        QFile::copy(lyrics(source), lyrics(QFileInfo(target))); // if it has one
        ++result.added;
    }
    return result;
}

} // namespace DropImport
