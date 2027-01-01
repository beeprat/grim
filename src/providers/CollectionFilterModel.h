#pragma once

#include <QSet>
#include <QSortFilterProxyModel>
#include <QStringList>
#include <QUrl>
#include <QtQml/qqmlregistration.h>

#include "providers/AlbumsModel.h"

// The phone's Albums grid: AlbumsModel as it is, or only one collection's albums. A model of its own, because rows of
// AlbumsModel address albums everywhere (album pages, Home, search) and must not change with the chosen collection.
class CollectionFilterModel : public QSortFilterProxyModel
{
    Q_OBJECT
    QML_ELEMENT
    Q_PROPERTY(AlbumsModel *albums READ albums WRITE setAlbums NOTIFY albumsChanged FINAL)
    Q_PROPERTY(bool narrowed READ narrowed WRITE setNarrowed NOTIFY narrowedChanged FINAL) // false = all albums
    Q_PROPERTY(QStringList keys READ keys WRITE setKeys NOTIFY keysChanged FINAL) // albumIdOf() of the albums to show

public:
    explicit CollectionFilterModel(QObject *parent = nullptr);

    AlbumsModel *albums() const;
    void setAlbums(AlbumsModel *albums);
    bool narrowed() const;
    void setNarrowed(bool narrowed);
    QStringList keys() const;
    void setKeys(const QStringList &keys);

    Q_INVOKABLE int albumRow(int row) const; // the AlbumsModel row of a row here
    Q_INVOKABLE QList<QUrl> urls() const;    // the songs of the shown albums, in order

signals:
    void albumsChanged();
    void narrowedChanged();
    void keysChanged();

protected:
    bool filterAcceptsRow(int sourceRow, const QModelIndex &sourceParent) const override;

private:
    bool m_narrowed = false;
    QStringList m_keys;
    QSet<QString> m_keySet;
};
