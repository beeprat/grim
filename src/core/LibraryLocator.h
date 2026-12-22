#pragma once

#include <QDir>
#include <QDirIterator>
#include <QFileInfo>
#include <QHash>
#include <QString>

// Finds a song of an export or sidecar in this computer's library folder, also when the folder chosen here
// sits above or below the one the paths were written from (Music vs Music/Music), or they are another
// computer's absolute paths.
class LibraryLocator
{
public:
    explicit LibraryLocator(const QString &libraryFolder) : m_folder(libraryFolder) {}

    // The existing file for a relative or absolute path, empty if there is none.
    QString find(const QString &path)
    {
        const QString clean = QDir::cleanPath(QString(path).replace(u'\\', u'/'));
        if (m_folder.isEmpty() || clean.isEmpty())
            return {};
        const QString direct = QDir::isAbsolutePath(clean) ? clean : QDir::cleanPath(QDir(m_folder).filePath(clean));
        if (QFileInfo::exists(direct))
            return direct;
        if (!m_indexed) {
            m_indexed = true;
            QDirIterator it(m_folder, QDir::Files, QDirIterator::Subdirectories);
            while (it.hasNext()) {
                it.next();
                m_files.insert(it.fileName().toLower(), it.filePath());
            }
        }
        // The file whose path ends most like the wanted one: at least its folder and name.
        const QStringList wanted = clean.split(u'/', Qt::SkipEmptyParts);
        if (wanted.isEmpty())
            return {};
        QString best;
        qsizetype bestSame = 1;
        for (const QString &file : m_files.values(wanted.last().toLower())) {
            const QStringList parts = file.split(u'/', Qt::SkipEmptyParts);
            qsizetype same = 0;
            while (same < qMin(parts.size(), wanted.size())
                   && parts.at(parts.size() - 1 - same).compare(wanted.at(wanted.size() - 1 - same), Qt::CaseInsensitive) == 0)
                ++same;
            if (same > bestSame) {
                bestSame = same;
                best = file;
            }
        }
        return best;
    }

private:
    QString m_folder;
    QMultiHash<QString, QString> m_files; // lower-case file name → full path
    bool m_indexed = false;
};
