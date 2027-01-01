#include "providers/CollectionFilterModel.h"

CollectionFilterModel::CollectionFilterModel(QObject *parent)
    : QSortFilterProxyModel(parent)
{
}

AlbumsModel *CollectionFilterModel::albums() const
{
    return qobject_cast<AlbumsModel *>(sourceModel());
}

void CollectionFilterModel::setAlbums(AlbumsModel *albums)
{
    if (albums == sourceModel())
        return;
    setSourceModel(albums);
    emit albumsChanged();
}

bool CollectionFilterModel::narrowed() const
{
    return m_narrowed;
}

void CollectionFilterModel::setNarrowed(bool narrowed)
{
    if (narrowed == m_narrowed)
        return;
    m_narrowed = narrowed;
    invalidateFilter();
    emit narrowedChanged();
}

QStringList CollectionFilterModel::keys() const
{
    return m_keys;
}

void CollectionFilterModel::setKeys(const QStringList &keys)
{
    if (keys == m_keys)
        return;
    m_keys = keys;
    m_keySet = QSet<QString>(keys.cbegin(), keys.cend());
    invalidateFilter();
    emit keysChanged();
}

int CollectionFilterModel::albumRow(int row) const
{
    return mapToSource(index(row, 0)).row();
}

QList<QUrl> CollectionFilterModel::urls() const
{
    QList<QUrl> all;
    for (int row = 0; row < rowCount(); ++row)
        all += albums()->urlsOf(albumRow(row));
    return all;
}

bool CollectionFilterModel::filterAcceptsRow(int sourceRow, const QModelIndex &sourceParent) const
{
    return !m_narrowed
           || m_keySet.contains(sourceModel()->index(sourceRow, 0, sourceParent).data(AlbumsModel::KeyRole).toString());
}
