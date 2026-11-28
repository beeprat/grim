#pragma once

#include <QList>
#include <QString>

namespace Lyrics {

struct Line
{
    qint64 timeMs = -1; // -1 for unsynced lyrics
    QString text;
};

// Lyrics for an audio file: a synced sidecar .lrc with the same base name (what the lyrics editor
// saves), else the LYRICS tag (ID3 USLT, MP4 ©lyr, Vorbis LYRICS), else an unsynced sidecar. Empty if none.
QString read(const QString &audioPath);

// The sidecar .lrc path for an audio file.
QString sidecarPath(const QString &audioPath);

// Writes text as the file's sidecar .lrc (UTF-8, atomically). The audio file is never touched.
bool writeSidecar(const QString &audioPath, const QString &text);

// LRC text for lines: "[mm:ss.xx] text" per synced line, the bare text for unsynced ones.
QString toLrc(const QList<Line> &lines);

// Parses LRC ("[01:23.45] line"). Lines with several timestamps repeat; [offset:±ms]
// shifts every time; word timings "<01:23.45>" are dropped. Sorted by time.
// Text with no timestamps at all comes back as unsynced lines (timeMs -1).
QList<Line> parse(const QString &text);

// Index of the line being sung at positionMs, or -1 before the first one.
// Lines must be synced and sorted, as parse() returns them.
int lineAt(const QList<Line> &lines, qint64 positionMs);

} // namespace Lyrics
