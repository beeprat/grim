#pragma once

#include "core/PanelLayout.h"

#include <QJsonDocument>
#include <QObject>
#include <QQmlEngine>
#include <QVariantMap>

// core/PanelLayout for Main.qml: trees travel as JSON text, which is also how they are stored.
class PanelArranger : public QObject
{
    Q_OBJECT
    QML_ELEMENT
    QML_SINGLETON

public:
    // {"panels": {id: rect}, "dividers": [{path, before, after, vertical, rect}]}; empty if the text is no layout.
    Q_INVOKABLE QVariantMap place(const QString &tree, const QRectF &area, const QStringList &hidden) const
    {
        const QJsonObject parsed = parse(tree);
        if (!PanelLayout::isValid(parsed))
            return {};
        const PanelLayout::Placement placed = PanelLayout::place(parsed, area, hidden);
        QVariantMap panels;
        for (auto it = placed.panels.begin(); it != placed.panels.end(); ++it)
            panels.insert(it.key(), it.value());
        QVariantList dividers;
        for (const PanelLayout::Divider &d : placed.dividers) {
            dividers.append(QVariantMap{{QStringLiteral("path"), d.path},
                                        {QStringLiteral("before"), d.before},
                                        {QStringLiteral("after"), d.after},
                                        {QStringLiteral("vertical"), d.vertical},
                                        {QStringLiteral("rect"), d.rect}});
        }
        return {{QStringLiteral("panels"), panels}, {QStringLiteral("dividers"), dividers}};
    }

    Q_INVOKABLE QString move(const QString &tree, const QString &id, const QString &target, const QString &zone,
                             const QRectF &area, const QStringList &hidden) const
    {
        return text(PanelLayout::move(parse(tree), id, target, zone, area, hidden));
    }

    Q_INVOKABLE QString resize(const QString &tree, const QString &path, int before, int after, qreal delta,
                               const QRectF &area, const QStringList &hidden) const
    {
        return text(PanelLayout::resize(parse(tree), path, before, after, delta, area, hidden));
    }

private:
    static QJsonObject parse(const QString &tree) { return QJsonDocument::fromJson(tree.toUtf8()).object(); }
    static QString text(const QJsonObject &tree)
    {
        return QString::fromUtf8(QJsonDocument(tree).toJson(QJsonDocument::Compact));
    }
};
