#pragma once

#include "models/Track.h"

#include <QHash>
#include <QSet>
#include <QString>

#include <functional>

// Finding songs by a line of their lyrics, among those kept on this computer (.lrc, tag, or fetched before).
namespace LyricsSearch {

// The cached online lyrics of a track, empty if none.
using Cached = std::function<QString(const Track &)>;

struct Text
{
    QString folded; // for find()
    QString plain;  // the lines without timestamps, for excerpt()
};

// The track's lyrics, both empty if it has none. Reads files: not for the GUI thread.
Text textOf(const Track &track, const Cached &cached);

// Folds LRC or plain lyrics: no timestamps, accents, punctuation or line breaks.
QString fold(const QString &lyrics);

// The query as find() looks for it; empty under four letters, which would be in almost every song.
QString phrase(const QString &query);

// Paths whose folded lyrics hold the query as a phrase.
QSet<QString> find(const QHash<QString, QString> &texts, const QString &query);

// The lines of `plain` where find() matched the query, as StyledText with the match in bold; empty if it
// is not there.
QString excerpt(const QString &plain, const QString &query);

} // namespace LyricsSearch
