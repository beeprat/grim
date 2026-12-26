#pragma once

#include <QHash>
#include <QJsonObject>
#include <QRectF>
#include <QSizeF>
#include <QString>
#include <QStringList>

// The arranged Library panels as a tree of rows and columns, so they always fill the area and never overlap.
// A node is {id} (a panel) or {dir: "row"|"column", items: [...]}; either may have `size` (pixels along its
// parent's direction, kept when the window changes) or else shares the free space by `weight`.
namespace PanelLayout {

constexpr qreal kGap = 12;

struct Divider
{
    QString path;       // the split, as child indexes from the root ("", "0", "1/0")
    int before = 0;     // the children on its two sides
    int after = 0;
    bool vertical = false; // a vertical line, dragged sideways
    QRectF rect;
};

struct Placement
{
    QHash<QString, QRectF> panels;
    QList<Divider> dividers;
};

// Smallest size a panel is given while the window has room for it.
QSizeF minimumSize(const QString &id);
// Thickness of the panels that are bars (seek, controls, rating, volume), else -1.
qreal barThickness(const QString &id);

// Every panel exactly once, splits well formed.
bool isValid(const QJsonObject &tree);
QStringList panelIds();

Placement place(const QJsonObject &tree, const QRectF &area, const QStringList &hidden);

// Moves panel `id` to `zone` ("left", "right", "top", "bottom", "center" = trade places) of panel `target`,
// or, with an empty target, along that whole side of the area. Returns the tree unchanged if nothing applies.
QJsonObject move(const QJsonObject &tree, const QString &id, const QString &target, const QString &zone,
                 const QRectF &area, const QStringList &hidden);

// Drags a divider by `delta` pixels, taking from one side what it gives the other.
QJsonObject resize(const QJsonObject &tree, const QString &path, int before, int after, qreal delta,
                   const QRectF &area, const QStringList &hidden);

} // namespace PanelLayout
