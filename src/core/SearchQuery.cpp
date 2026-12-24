#include "SearchQuery.h"

#include <algorithm>

using namespace Qt::StringLiterals;

QString SearchQuery::fold(const QString &text)
{
    QString out;
    for (const QChar c : text.normalized(QString::NormalizationForm_KD).toLower()) {
        if (c.isSpace())
            out += u' ';
        else if (c == u'đ') // these have no accent to take off
            out += u'd';
        else if (c == u'ø')
            out += u'o';
        else if (c == u'ł')
            out += u'l';
        else if (c.isLetterOrNumber() || c.isSurrogate())
            out += c;
    }
    return out.simplified();
}

SearchQuery::SearchQuery(const QString &text)
    : m_text(fold(text))
    , m_words(m_text.split(u' ', Qt::SkipEmptyParts))
{
}

int SearchQuery::rank(const QString &name, const QString &others) const
{
    const QString own = fold(name);
    QString rest; // folded only when needed: most names match or fail without it
    bool inName = false;
    for (const QString &word : m_words) {
        if (own.contains(word)) {
            inName = true;
            continue;
        }
        if (rest.isEmpty())
            rest = fold(others);
        if (!rest.contains(word))
            return -1;
    }
    if (!inName)
        return -1;
    if (own == m_text)
        return 0;
    if (own.startsWith(m_text))
        return 1;
    const bool wordStart = std::any_of(m_words.cbegin(), m_words.cend(), [&own](const QString &word) {
        return own.startsWith(word) || own.contains(u' ' + word);
    });
    return wordStart ? 2 : 3;
}
