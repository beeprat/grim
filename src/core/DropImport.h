#pragma once

#include "models/Track.h"

#include <QList>
#include <QString>
#include <QStringList>
#include <QUrl>

// Songs dropped onto the window: which ones they are, and copying them into the library.
namespace DropImport {

struct Result {
    int added = 0;
    int skipped = 0; // already in the library
    int failed = 0;
};

// The playable files among `urls`, folders walked, in name order.
// shortcut: walks on the calling (GUI) thread, move to a worker if huge dropped folders stall the window.
QStringList audioFiles(const QList<QUrl> &urls);
// Copies them (and their .lrc) into <library>/<Artist>/<Album> by their tags, reusing folders, without ever
// overwriting; a song with no artist goes into the library folder itself. The originals stay. Songs already in
// `library` or one of the `otherFolders` are skipped.
Result copyInto(const QStringList &files, const QString &library, Track (*read)(const QString &path),
                const QStringList &otherFolders = {});

} // namespace DropImport
