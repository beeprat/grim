#pragma once

#include <QList>
#include <QString>
#include <QStringList>

// Keeps files named like their tags after "Edit info": the file after the title, its folder after the album.
namespace FileOrganizer {

// What an edit changed; an empty title or album = that one was not changed.
struct Edit
{
    QString path; // absolute, forward slashes
    QString title;
    QString album;
};

struct Move
{
    QString from;
    QString to;
};

// Where the edited songs belong. An album folder sits where the old one did (songs loose in a library folder
// get one inside it). Nothing outside `roots` changes folder, and neither does a "CD1" / "Disc 2" folder.
QList<Move> plan(const QList<Edit> &edits, const QStringList &roots);

// Moves them, with each song's .lrc. A folder left without songs hands its covers and other files over and is
// removed (never a root). Never overwrites. Returns the moves that happened; reversing them undoes it.
QList<Move> apply(const QList<Move> &moves, const QStringList &roots);

} // namespace FileOrganizer
