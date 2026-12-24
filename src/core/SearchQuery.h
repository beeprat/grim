#pragma once

#include <QString>
#include <QStringList>

// What the user typed, matched word by word, in any order. Case, accents and punctuation do not count:
// "acdc" finds "AC/DC", "sesir" finds "Šešir".
class SearchQuery
{
public:
    explicit SearchQuery(const QString &text);

    bool isEmpty() const { return m_words.isEmpty(); }
    // How well a thing called `name` matches, 0 best: the whole name, its start, the start of a word, inside one.
    // -1: a word is in neither `name` nor `others` (its artist, album …), or none is in `name`.
    int rank(const QString &name, const QString &others = {}) const;

    static QString fold(const QString &text);

private:
    QString m_text;
    QStringList m_words;
};
