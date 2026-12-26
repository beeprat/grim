#include "core/PanelLayout.h"

#include <QJsonArray>

#include <algorithm>
#include <numeric>

using namespace Qt::StringLiterals;

namespace PanelLayout {
namespace {

bool isSplit(const QJsonObject &node) { return node.contains("items"_L1); }
bool isRow(const QJsonObject &node) { return node["dir"_L1].toString() == "row"_L1; }
qreal sizeOf(const QJsonObject &node) { return node["size"_L1].toDouble(-1); }
qreal weightOf(const QJsonObject &node) { return qMax(0.001, node["weight"_L1].toDouble(1)); }

bool isShown(const QJsonObject &node, const QStringList &hidden)
{
    if (!isSplit(node))
        return !hidden.contains(node["id"_L1].toString());
    const QJsonArray items = node["items"_L1].toArray();
    return std::any_of(items.begin(), items.end(),
                       [&](const QJsonValue &item) { return isShown(item.toObject(), hidden); });
}

QSizeF minimumOf(const QJsonObject &node, const QStringList &hidden)
{
    if (!isSplit(node))
        return minimumSize(node["id"_L1].toString());
    const bool row = isRow(node);
    qreal along = -kGap;
    qreal across = 0;
    for (const QJsonValue &item : node["items"_L1].toArray()) {
        if (!isShown(item.toObject(), hidden))
            continue;
        const QSizeF size = minimumOf(item.toObject(), hidden);
        along += (row ? size.width() : size.height()) + kGap;
        across = qMax(across, row ? size.height() : size.width());
    }
    along = qMax(0.0, along);
    return row ? QSizeF(along, across) : QSizeF(across, along);
}

// Only bars among its shown panels.
bool isBar(const QJsonObject &node, const QStringList &hidden)
{
    if (!isSplit(node))
        return barThickness(node["id"_L1].toString()) > 0;
    const QJsonArray items = node["items"_L1].toArray();
    return std::all_of(items.begin(), items.end(), [&](const QJsonValue &item) {
        return !isShown(item.toObject(), hidden) || isBar(item.toObject(), hidden);
    });
}

// What a group of bars measures along a row or column when nobody has resized it.
qreal thickness(const QJsonObject &node, bool row, const QStringList &hidden)
{
    if (!isSplit(node))
        return barThickness(node["id"_L1].toString());
    const bool along = isRow(node) == row;
    qreal result = along ? -kGap : 0;
    for (const QJsonValue &item : node["items"_L1].toArray()) {
        if (!isShown(item.toObject(), hidden))
            continue;
        const qreal child = thickness(item.toObject(), row, hidden);
        result = along ? result + child + kGap : qMax(result, child);
    }
    return result;
}

// The pixel length a child keeps, else -1. Bars never take a share of the free space.
qreal fixedLength(const QJsonObject &node, bool row, const QStringList &hidden)
{
    return sizeOf(node) >= 0 ? sizeOf(node) : isBar(node, hidden) ? thickness(node, row, hidden) : -1;
}

// The lengths of a split's shown children along its direction, summing to `room`.
QList<qreal> lengths(const QList<QJsonObject> &items, bool row, qreal room, const QStringList &hidden)
{
    const int n = int(items.size());
    QList<qreal> least(n), out(n);
    for (int i = 0; i < n; ++i) {
        const QSizeF size = minimumOf(items.at(i), hidden);
        least[i] = row ? size.width() : size.height();
        const qreal kept = fixedLength(items.at(i), row, hidden);
        out[i] = qMax(kept, least.at(i));
    }
    const qreal needed = std::accumulate(least.begin(), least.end(), 0.0);
    const qreal wanted = std::accumulate(out.begin(), out.end(), 0.0);
    if (needed >= room) { // too small a window: everything shrinks alike
        for (int i = 0; i < n; ++i)
            out[i] = needed > 0 ? least.at(i) * room / needed : room / n;
        return out;
    }
    if (wanted > room) { // the fixed ones give up what they have above their minimum
        const qreal keep = (room - needed) / (wanted - needed);
        for (int i = 0; i < n; ++i)
            out[i] = least.at(i) + (out.at(i) - least.at(i)) * keep;
        return out;
    }
    QList<int> flexible;
    for (int i = 0; i < n; ++i) {
        if (fixedLength(items.at(i), row, hidden) < 0)
            flexible.append(i);
    }
    if (flexible.isEmpty()) { // all fixed: the ones that are not bars stretch, or all of them
        QList<int> stretch;
        for (int i = 0; i < n; ++i) {
            if (!isBar(items.at(i), hidden))
                stretch.append(i);
        }
        if (stretch.isEmpty()) {
            for (int i = 0; i < n; ++i)
                stretch.append(i);
        }
        for (const int i : stretch)
            out[i] += (room - wanted) / stretch.size();
        return out;
    }
    // Shares by weight; whoever would get less than its minimum keeps the minimum instead.
    qreal share = room - wanted;
    for (const int i : flexible)
        share += out.at(i);
    while (true) {
        qreal weights = 0;
        for (const int i : flexible)
            weights += weightOf(items.at(i));
        const auto small = std::find_if(flexible.begin(), flexible.end(), [&](int i) {
            return share * weightOf(items.at(i)) / weights < least.at(i);
        });
        if (small == flexible.end()) {
            for (const int i : flexible)
                out[i] = share * weightOf(items.at(i)) / weights;
            return out;
        }
        out[*small] = least.at(*small);
        share -= least.at(*small);
        flexible.erase(small);
    }
}

void placeNode(const QJsonObject &node, const QRectF &area, const QStringList &hidden, const QString &path,
               Placement &out)
{
    if (!isSplit(node)) {
        out.panels.insert(node["id"_L1].toString(), area);
        return;
    }
    const bool row = isRow(node);
    const QJsonArray all = node["items"_L1].toArray();
    QList<QJsonObject> items;
    QList<int> at;
    for (int i = 0; i < all.size(); ++i) {
        if (isShown(all.at(i).toObject(), hidden)) {
            items.append(all.at(i).toObject());
            at.append(i);
        }
    }
    if (items.isEmpty())
        return;
    const qreal total = row ? area.width() : area.height();
    const qreal gap = items.size() > 1 ? qMin(kGap, total / items.size()) : 0;
    const QList<qreal> along = lengths(items, row, total - gap * (items.size() - 1), hidden);
    qreal offset = row ? area.x() : area.y();
    for (int i = 0; i < items.size(); ++i) {
        const QRectF child = row ? QRectF(offset, area.y(), along.at(i), area.height())
                                 : QRectF(area.x(), offset, area.width(), along.at(i));
        placeNode(items.at(i), child, hidden,
                  path.isEmpty() ? QString::number(at.at(i)) : path + u'/' + QString::number(at.at(i)), out);
        offset += along.at(i);
        if (i + 1 < items.size()) {
            out.dividers.append({path, at.at(i), at.at(i + 1), row,
                                 row ? QRectF(offset, area.y(), gap, area.height())
                                     : QRectF(area.x(), offset, area.width(), gap)});
        }
        offset += gap;
    }
}

// The node without panel `id`; splits left with one child collapse into it. Empty = nothing left.
QJsonObject without(QJsonObject node, const QString &id)
{
    if (!isSplit(node))
        return node["id"_L1].toString() == id ? QJsonObject() : node;
    QJsonArray items;
    for (const QJsonValue &item : node["items"_L1].toArray()) {
        const QJsonObject child = without(item.toObject(), id);
        if (!child.isEmpty())
            items.append(child);
    }
    if (items.size() > 1) {
        node["items"_L1] = items;
        return node;
    }
    if (items.isEmpty())
        return {};
    // The only child takes the split's place, and with it the split's share.
    QJsonObject child = items.first().toObject();
    child.remove("size"_L1);
    child.remove("weight"_L1);
    for (const QString &key : {u"size"_s, u"weight"_s}) {
        if (node.contains(key))
            child[key] = node[key];
    }
    return child;
}

// A split inside a split of the same direction dissolves into it, unless it has a size of its own to keep.
QJsonObject flattened(QJsonObject node)
{
    if (!isSplit(node))
        return node;
    QJsonArray items;
    for (const QJsonValue &item : node["items"_L1].toArray()) {
        const QJsonObject child = flattened(item.toObject());
        if (isSplit(child) && isRow(child) == isRow(node) && sizeOf(child) < 0) {
            qreal sum = 0;
            for (const QJsonValue &inner : child["items"_L1].toArray())
                sum += weightOf(inner.toObject());
            for (const QJsonValue &inner : child["items"_L1].toArray()) {
                QJsonObject moved = inner.toObject();
                moved["weight"_L1] = weightOf(moved) * weightOf(child) / sum;
                items.append(moved);
            }
        } else {
            items.append(child);
        }
    }
    node["items"_L1] = items;
    return node;
}

// A panel as it goes into a new place: bars keep their thickness where they end up as a long strip.
QJsonObject newLeaf(const QString &id, qreal longSide, qreal weight)
{
    QJsonObject leaf{{u"id"_s, id}};
    const qreal thickness = barThickness(id);
    if (thickness > 0 && longSide > 3 * thickness)
        leaf[u"size"_s] = thickness;
    else
        leaf[u"weight"_s] = weight;
    return leaf;
}

// Puts `id` beside the node `target` (a panel), on side `zone`.
bool insertBeside(QJsonObject &node, const QString &id, const QString &target, const QString &zone,
                  const QHash<QString, QRectF> &rects)
{
    if (!isSplit(node))
        return false;
    const bool wantRow = zone == "left"_L1 || zone == "right"_L1;
    const bool first = zone == "left"_L1 || zone == "top"_L1;
    QJsonArray items = node["items"_L1].toArray();
    for (int i = 0; i < items.size(); ++i) {
        QJsonObject child = items.at(i).toObject();
        if (!isSplit(child) && child["id"_L1].toString() == target) {
            const QRectF rect = rects.value(target);
            const qreal longSide = wantRow ? rect.height() : rect.width();
            if (isRow(node) == wantRow) { // a neighbour in the same direction, with half the target's room
                QJsonObject other = child;
                if (sizeOf(other) < 0)
                    other[u"weight"_s] = weightOf(other) / 2;
                const QJsonObject added = newLeaf(id, longSide, weightOf(other));
                items.replace(i, other);
                items.insert(first ? i : i + 1, added);
            } else { // a new split where the target was
                QJsonObject kept = newLeaf(target, longSide, 1);
                QJsonObject added = newLeaf(id, longSide, 1);
                QJsonObject split{{u"dir"_s, wantRow ? u"row"_s : u"column"_s}};
                // Two bars side by side stay a bar.
                if (sizeOf(child) >= 0 && barThickness(id) > 0) {
                    split[u"size"_s] = sizeOf(child);
                    kept = QJsonObject{{u"id"_s, target}};
                    added = QJsonObject{{u"id"_s, id}};
                } else {
                    split[u"weight"_s] = weightOf(child);
                }
                split[u"items"_s] = first ? QJsonArray{added, kept} : QJsonArray{kept, added};
                items.replace(i, split);
            }
            node["items"_L1] = items;
            return true;
        }
        if (insertBeside(child, id, target, zone, rects)) {
            items.replace(i, child);
            node["items"_L1] = items;
            return true;
        }
    }
    return false;
}

QJsonObject swapped(QJsonObject node, const QString &a, const QString &b)
{
    if (!isSplit(node)) {
        const QString id = node["id"_L1].toString();
        if (id == a)
            node["id"_L1] = b;
        else if (id == b)
            node["id"_L1] = a;
        return node;
    }
    QJsonArray items;
    for (const QJsonValue &item : node["items"_L1].toArray())
        items.append(swapped(item.toObject(), a, b));
    node["items"_L1] = items;
    return node;
}

bool collect(const QJsonObject &node, QStringList &ids, int depth)
{
    if (depth > 32)
        return false;
    if (!isSplit(node)) {
        ids.append(node["id"_L1].toString());
        return true;
    }
    const QString dir = node["dir"_L1].toString();
    const QJsonArray items = node["items"_L1].toArray();
    if ((dir != "row"_L1 && dir != "column"_L1) || items.isEmpty())
        return false;
    return std::all_of(items.begin(), items.end(),
                       [&](const QJsonValue &item) { return collect(item.toObject(), ids, depth + 1); });
}

QJsonObject resized(QJsonObject node, const QStringList &path, int depth, int before, int after, qreal delta,
                    const Placement &placed, const QString &prefix, const QStringList &hidden)
{
    QJsonArray items = node["items"_L1].toArray();
    if (depth < path.size()) {
        const int i = path.at(depth).toInt();
        items.replace(i, resized(items.at(i).toObject(), path, depth + 1, before, after, delta, placed, prefix,
                                 hidden));
        node["items"_L1] = items;
        return node;
    }
    const bool row = isRow(node);
    // What each child measures now: the union of the panels in it.
    const auto length = [&](const QJsonObject &child) {
        QStringList ids;
        collect(child, ids, 0);
        QRectF all;
        for (const QString &id : std::as_const(ids))
            all = all.united(placed.panels.value(id));
        return row ? all.width() : all.height();
    };
    const QSizeF leastBefore = minimumOf(items.at(before).toObject(), hidden);
    const QSizeF leastAfter = minimumOf(items.at(after).toObject(), hidden);
    const qreal a = length(items.at(before).toObject());
    const qreal b = length(items.at(after).toObject());
    const qreal low = qMin(0.0, (row ? leastBefore.width() : leastBefore.height()) - a);
    const qreal high = qMax(0.0, b - (row ? leastAfter.width() : leastAfter.height()));
    delta = qBound(low, delta, high);
    for (int i = 0; i < items.size(); ++i) {
        QJsonObject child = items.at(i).toObject();
        if (!isShown(child, hidden))
            continue;
        const qreal now = length(child) + (i == before ? delta : i == after ? -delta : 0);
        const bool dragged = i == before || i == after;
        if (fixedLength(child, row, hidden) < 0)
            child[u"weight"_s] = qMax(0.001, now);
        else if (dragged)
            child[u"size"_s] = now;
        items.replace(i, child);
    }
    node["items"_L1] = items;
    return node;
}

} // namespace

QSizeF minimumSize(const QString &id)
{
    if (id == "pages"_L1)
        return {420, 220}; // the Library header's narrow row
    if (id == "nowPlaying"_L1)
        return {110, 90};
    if (id == "lyrics"_L1)
        return {110, 60};
    return {72, 48};
}

qreal barThickness(const QString &id)
{
    if (id == "seek"_L1 || id == "controls"_L1)
        return 64;
    if (id == "rating"_L1 || id == "volume"_L1)
        return 52;
    return -1;
}

QStringList panelIds()
{
    return {u"pages"_s, u"seek"_s, u"nowPlaying"_s, u"lyrics"_s, u"rating"_s, u"volume"_s, u"controls"_s};
}

bool isValid(const QJsonObject &tree)
{
    QStringList ids;
    if (!collect(tree, ids, 0))
        return false;
    QStringList expected = panelIds();
    ids.sort();
    expected.sort();
    return ids == expected;
}

Placement place(const QJsonObject &tree, const QRectF &area, const QStringList &hidden)
{
    Placement out;
    if (area.width() > 0 && area.height() > 0 && isShown(tree, hidden))
        placeNode(tree, area, hidden, {}, out);
    return out;
}

QJsonObject move(const QJsonObject &tree, const QString &id, const QString &target, const QString &zone,
                 const QRectF &area, const QStringList &hidden)
{
    static const QStringList sides{u"left"_s, u"right"_s, u"top"_s, u"bottom"_s};
    if (!isValid(tree) || !panelIds().contains(id) || id == target)
        return tree;
    if (zone == "center"_L1) {
        if (!panelIds().contains(target))
            return tree;
        if ((barThickness(id) > 0) == (barThickness(target) > 0))
            return swapped(tree, id, target);
        // A bar and a panel can't trade places (one would balloon): it goes beside the target instead.
        const QRectF rect = place(tree, area, hidden).panels.value(target);
        return move(tree, id, target, rect.width() > rect.height() ? u"bottom"_s : u"right"_s, area, hidden);
    }
    if (!sides.contains(zone))
        return tree;
    QJsonObject rest = without(tree, id);
    if (target.isEmpty()) {
        const bool row = zone == "left"_L1 || zone == "right"_L1;
        const QJsonObject added = newLeaf(id, row ? area.height() : area.width(), 1);
        QJsonObject main = added;
        if (id == "pages"_L1)
            main[u"weight"_s] = 3;
        if (sizeOf(rest) < 0)
            rest[u"weight"_s] = id == "pages"_L1 ? 1 : 3;
        const bool first = zone == "left"_L1 || zone == "top"_L1;
        return flattened({{u"dir"_s, row ? u"row"_s : u"column"_s},
                          {u"items"_s, first ? QJsonArray{main, rest} : QJsonArray{rest, main}}});
    }
    if (!insertBeside(rest, id, target, zone, place(rest, area, hidden).panels))
        return tree;
    return flattened(rest);
}

QJsonObject resize(const QJsonObject &tree, const QString &path, int before, int after, qreal delta,
                   const QRectF &area, const QStringList &hidden)
{
    if (!isValid(tree))
        return tree;
    const QStringList steps = path.split(u'/', Qt::SkipEmptyParts);
    QJsonObject node = tree;
    for (const QString &step : steps)
        node = node["items"_L1].toArray().at(step.toInt()).toObject();
    const int count = node["items"_L1].toArray().size();
    if (before < 0 || after <= before || after >= count)
        return tree;
    return resized(tree, steps, 0, before, after, delta, place(tree, area, hidden), path, hidden);
}

} // namespace PanelLayout
