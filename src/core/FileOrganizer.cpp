#include "core/FileOrganizer.h"

#include "core/DownloadTagger.h"
#include "core/LibraryFiles.h"

#include <QDir>
#include <QDirIterator>
#include <QFile>
#include <QFileInfo>
#include <QRegularExpression>

using namespace Qt::StringLiterals;

namespace {

bool same(const QString &a, const QString &b)
{
    return a.compare(b, Qt::CaseInsensitive) == 0;
}

bool isRoot(const QString &folder, const QStringList &roots)
{
    return std::any_of(roots.begin(), roots.end(), [&](const QString &r) { return same(QDir::cleanPath(r), folder); });
}

bool isInside(const QString &folder, const QStringList &roots)
{
    return isRoot(folder, roots) || std::any_of(roots.begin(), roots.end(), [&](const QString &r) {
               return folder.startsWith(QDir::cleanPath(r) + u'/', Qt::CaseInsensitive);
           });
}

bool hasSongs(const QString &folder)
{
    QDirIterator it(folder, QDir::Files, QDirIterator::Subdirectories);
    while (it.hasNext()) {
        if (LibraryFiles::isPlayable(it.next()))
            return true;
    }
    return false;
}

// rename() that also changes only the case of a name, which Windows otherwise reports as "exists".
bool rename(const QString &from, const QString &to)
{
    if (from == to)
        return true;
    if (same(from, to)) {
        const QString between = from + u".renaming"_s;
        if (!QDir().rename(from, between))
            return false;
        if (QDir().rename(between, to))
            return true;
        QDir().rename(between, from);
        return false;
    }
    return !QFileInfo::exists(to) && QDir().rename(from, to);
}

QString lrcOf(const QString &song)
{
    const QFileInfo info(song);
    return info.path() + u'/' + info.completeBaseName() + u".lrc"_s;
}

} // namespace

namespace FileOrganizer {

QList<Move> plan(const QList<Edit> &edits, const QStringList &roots)
{
    static const QRegularExpression kDisc(u"^(cd|dis[ck])\\s*\\d+$"_s, QRegularExpression::CaseInsensitiveOption);
    QList<Move> moves;
    QStringList taken;
    for (const Edit &edit : edits) {
        const QFileInfo source(edit.path);
        const QString folder = source.path();
        QString target = folder;
        const QString album = DownloadTagger::safeName(edit.album);
        if (!album.isEmpty() && isInside(folder, roots) && !kDisc.match(QDir(folder).dirName()).hasMatch()) {
            target = (isRoot(folder, roots) ? folder : QFileInfo(folder).path()) + u'/' + album;
            // Only the case differs: the folder itself is renamed, so every song in it has to be part of the edit.
            if (same(target, folder) && target != folder) {
                const QStringList songs = QDir(folder).entryList(QDir::Files);
                for (const QString &name : songs) {
                    const QString path = folder + u'/' + name;
                    if (LibraryFiles::isPlayable(path)
                        && std::none_of(edits.begin(), edits.end(), [&](const Edit &e) { return same(e.path, path); })) {
                        target = folder;
                        break;
                    }
                }
            }
        }
        const QString title = DownloadTagger::safeName(edit.title);
        const QString base = title.isEmpty() ? source.completeBaseName() : title;
        QString to = target + u'/' + base + u'.' + source.suffix();
        for (int n = 2; !same(to, edit.path) && (QFileInfo::exists(to) || taken.contains(to, Qt::CaseInsensitive)); ++n)
            to = u"%1/%2 (%3).%4"_s.arg(target, base).arg(n).arg(source.suffix());
        if (to == edit.path)
            continue;
        taken.append(to);
        moves.append({edit.path, to});
    }
    return moves;
}

QList<Move> apply(const QList<Move> &moves, const QStringList &roots)
{
    QList<Move> done;
    QList<Move> folders; // left behind → where their songs went
    for (const Move &move : moves) {
        const QString oldFolder = QFileInfo(move.from).path();
        const QString newFolder = QFileInfo(move.to).path();
        QString from = move.from;
        if (oldFolder != newFolder && same(oldFolder, newFolder)) {
            rename(oldFolder, newFolder); // fails harmlessly once an earlier song did it
            from = newFolder + u'/' + QFileInfo(from).fileName();
        }
        if (!QDir().mkpath(newFolder) || !rename(from, move.to))
            continue;
        if (QFileInfo::exists(lrcOf(from)))
            rename(lrcOf(from), lrcOf(move.to));
        done.append(move);
        if (!same(oldFolder, newFolder))
            folders.append({oldFolder, newFolder});
    }
    for (const Move &folder : std::as_const(folders)) {
        if (!QFileInfo(folder.from).isDir() || isRoot(folder.from, roots) || !isInside(folder.from, roots)
            || hasSongs(folder.from))
            continue;
        const QStringList left =
            QDir(folder.from).entryList(QDir::AllEntries | QDir::Hidden | QDir::System | QDir::NoDotAndDotDot);
        for (const QString &name : left)
            rename(folder.from + u'/' + name, folder.to + u'/' + name);
        QDir().rmdir(folder.from); // only if nothing stayed behind
    }
    return done;
}

} // namespace FileOrganizer
