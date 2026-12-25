#include "LyricsSearch.h"

#include "Lyrics.h"
#include "SearchQuery.h"

#include <QStringList>

#include <algorithm>

using namespace Qt::StringLiterals;

namespace LyricsSearch {

namespace {

QString plainLines(const QString &lyrics)
{
    QStringList lines;
    for (const Lyrics::Line &line : Lyrics::parse(lyrics))
        lines.append(line.text);
    return lines.join(u'\n');
}

} // namespace

Text textOf(const Track &track, const Cached &cached)
{
    QString lyrics = Lyrics::read(track.path);
    if (lyrics.isEmpty() && cached)
        lyrics = cached(track);
    return {fold(lyrics), plainLines(lyrics)};
}

QString fold(const QString &lyrics)
{
    const QString folded = SearchQuery::fold(plainLines(lyrics));
    return folded.isEmpty() ? QString() : u' ' + folded;
}

QString phrase(const QString &query)
{
    const QString folded = SearchQuery::fold(query);
    return folded.size() >= 4 ? folded : QString();
}

QSet<QString> find(const QHash<QString, QString> &texts, const QString &query)
{
    QSet<QString> paths;
    const QString text = phrase(query);
    if (text.isEmpty())
        return paths;
    const QString needle = u' ' + text; // from the start of a word
    for (auto it = texts.cbegin(); it != texts.cend(); ++it) {
        if (it.value().contains(needle))
            paths.insert(it.key());
    }
    return paths;
}

QString excerpt(const QString &plain, const QString &query)
{
    const QString needle = phrase(query);
    if (needle.isEmpty())
        return {};
    // Folded as find() sees it, remembering where each character came from.
    QString folded = u" "_s;
    QList<qsizetype> from{0};
    for (qsizetype i = 0; i < plain.size(); ++i) {
        const QString part = plain.at(i).isSpace() ? u" "_s : SearchQuery::fold(plain.mid(i, 1));
        for (const QChar c : part) {
            if (c == u' ' && folded.endsWith(u' '))
                continue;
            folded += c;
            from += i;
        }
    }
    const qsizetype at = folded.indexOf(u' ' + needle);
    if (at < 0)
        return {};
    const qsizetype start = from.at(at + 1);
    const qsizetype end = from.at(at + needle.size()) + 1;
    const qsizetype lineStart = plain.lastIndexOf(u'\n', start) + 1;
    qsizetype lineEnd = plain.indexOf(u'\n', end);
    if (lineEnd < 0)
        lineEnd = plain.size();
    const auto part = [&plain](qsizetype a, qsizetype b) {
        return plain.mid(a, b - a).replace(u'\n', u" / "_s).toHtmlEscaped();
    };
    // A long lead-in would push the match off the end of the row.
    const qsizetype shown = std::max(lineStart, start - 40);
    return (shown > lineStart ? u"…"_s : QString()) + part(shown, start) + u"<b>"_s + part(start, end)
           + u"</b>"_s + part(end, lineEnd);
}

} // namespace LyricsSearch
