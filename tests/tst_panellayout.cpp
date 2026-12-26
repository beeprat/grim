#include "core/PanelLayout.h"

#include <QJsonArray>
#include <QJsonDocument>
#include <QRandomGenerator>
#include <QTest>

using namespace Qt::StringLiterals;

namespace {

QJsonObject leaf(const QString &id, const QString &key = {}, double value = 0)
{
    QJsonObject node{{u"id"_s, id}};
    if (!key.isEmpty())
        node[key] = value;
    return node;
}

// The default arrangement, as Main.qml makes it from the classic layout.
QJsonObject defaultTree()
{
    const QJsonObject left{{u"dir"_s, u"column"_s},
                           {u"items"_s, QJsonArray{leaf(u"pages"_s), leaf(u"seek"_s, u"size"_s, 64)}}};
    const QJsonObject side{
        {u"dir"_s, u"column"_s},
        {u"size"_s, 300},
        {u"items"_s, QJsonArray{leaf(u"nowPlaying"_s, u"weight"_s, 250), leaf(u"lyrics"_s, u"weight"_s, 200),
                                leaf(u"rating"_s, u"size"_s, 52), leaf(u"volume"_s, u"size"_s, 52),
                                leaf(u"controls"_s, u"size"_s, 64)}}};
    return {{u"dir"_s, u"row"_s}, {u"items"_s, QJsonArray{left, side}}};
}

const QList<QSizeF> kAreas{{1092, 680}, {1800, 980}, {704, 436}, {352, 218}, {2500, 500}, {500, 1400}};

// Empty if every shown panel is placed, inside the area, apart from the others, and together they fill it.
QString problem(const QJsonObject &tree, const QSizeF &size, const QStringList &hidden)
{
    if (!PanelLayout::isValid(tree))
        return u"invalid tree"_s;
    const QRectF area({0, 0}, size);
    const auto placed = PanelLayout::place(tree, area, hidden);
    const int shown = int(PanelLayout::panelIds().size() - hidden.size());
    if (placed.panels.size() != shown)
        return u"panels missing"_s;
    for (auto a = placed.panels.begin(); a != placed.panels.end(); ++a) {
        if (a->width() <= 0 || a->height() <= 0)
            return a.key() + u" has no size"_s;
        if (!area.adjusted(-0.5, -0.5, 0.5, 0.5).contains(*a))
            return a.key() + u" outside"_s;
        for (auto b = std::next(a); b != placed.panels.end(); ++b) {
            if (a->adjusted(0.5, 0.5, -0.5, -0.5).intersects(*b))
                return a.key() + u" overlaps "_s + b.key();
        }
    }
    QRectF bounds;
    for (const QRectF &rect : placed.panels)
        bounds = bounds.united(rect);
    if (shown && (qAbs(bounds.width() - size.width()) > 0.5 || qAbs(bounds.height() - size.height()) > 0.5))
        return u"area not filled"_s;
    return {};
}

} // namespace

class TestPanelLayout : public QObject
{
    Q_OBJECT

private slots:
    void defaultFills()
    {
        for (const QSizeF &area : kAreas)
            QCOMPARE(problem(defaultTree(), area, {}), QString());
        const auto placed = PanelLayout::place(defaultTree(), {0, 0, 1092, 680}, {});
        QCOMPARE(placed.panels.value(u"controls"_s), QRectF(792, 616, 300, 64));
        QCOMPARE(placed.panels.value(u"seek"_s), QRectF(0, 616, 780, 64));
    }

    // Every panel onto every other panel and every outer side, in every zone, from the default.
    void everySingleMove()
    {
        const QStringList ids = PanelLayout::panelIds();
        const QStringList targets = QStringList(ids) << QString(); // empty = a whole side
        for (const QSizeF &area : kAreas) {
            for (const QString &id : ids) {
                for (const QString &target : targets) {
                    for (const QString &zone : {u"left"_s, u"right"_s, u"top"_s, u"bottom"_s, u"center"_s}) {
                        const QJsonObject tree
                            = PanelLayout::move(defaultTree(), id, target, zone, {{0, 0}, area}, {});
                        const QString found = problem(tree, area, {});
                        QVERIFY2(found.isEmpty(), qPrintable(id + u' ' + zone + u' ' + target + u": "_s + found));
                    }
                }
            }
        }
    }

    // After any one move a bar stays about as thin as a bar, and Pages stays the main panel.
    void barsStayThin()
    {
        const QStringList ids = PanelLayout::panelIds();
        const QStringList targets = QStringList(ids) << QString();
        for (const QSizeF &area : {QSizeF(1092, 680), QSizeF(1800, 980)}) {
            for (const QString &id : ids) {
                for (const QString &target : targets) {
                    for (const QString &zone : {u"left"_s, u"right"_s, u"top"_s, u"bottom"_s, u"center"_s}) {
                        const QJsonObject tree
                            = PanelLayout::move(defaultTree(), id, target, zone, {{0, 0}, area}, {});
                        const auto placed = PanelLayout::place(tree, {{0, 0}, area}, {}).panels;
                        const QString move = id + u' ' + zone + u' ' + target;
                        const QRectF pages = placed.value(u"pages"_s);
                        for (auto it = placed.begin(); it != placed.end(); ++it) {
                            const qreal thickness = PanelLayout::barThickness(it.key());
                            if (thickness > 0 && qMin(it->width(), it->height()) > 2 * thickness)
                                QFAIL(qPrintable(move + u": fat "_s + it.key()));
                            // Pages dragged into another panel's spot is where the user wants it, however small.
                            const bool tucked = !target.isEmpty() && (id == "pages"_L1 || (target == "pages"_L1 && zone == "center"_L1));
                            if (!tucked && it->width() * it->height() > pages.width() * pages.height())
                                QFAIL(qPrintable(move + u": bigger than pages "_s + it.key()));
                        }
                    }
                }
            }
        }
    }

    // Long random sessions of moving, resizing and hiding.
    void randomSessions()
    {
        QRandomGenerator random(1);
        const QStringList ids = PanelLayout::panelIds();
        const QStringList zones{u"left"_s, u"right"_s, u"top"_s, u"bottom"_s, u"center"_s};
        const auto any = [&random](const auto &list) { return list.at(random.bounded(int(list.size()))); };
        for (int session = 0; session < 100; ++session) {
            QJsonObject tree = defaultTree();
            QStringList hidden;
            for (int step = 0; step < 60; ++step) {
                const QRectF area({0, 0}, any(kAreas));
                const int action = random.bounded(10);
                if (action < 5) {
                    tree = PanelLayout::move(tree, any(ids), random.bounded(8) ? any(ids) : QString(), any(zones),
                                             area, hidden);
                } else if (action < 9) {
                    const auto dividers = PanelLayout::place(tree, area, hidden).dividers;
                    if (!dividers.isEmpty()) {
                        const auto divider = any(dividers);
                        tree = PanelLayout::resize(tree, divider.path, divider.before, divider.after,
                                                   random.bounded(1600) - 800, area, hidden);
                    }
                } else {
                    const QString id = any(ids);
                    if (!hidden.removeOne(id))
                        hidden.append(id);
                }
                const QByteArray saved = QJsonDocument(tree).toJson(QJsonDocument::Compact);
                tree = QJsonDocument::fromJson(saved).object();
                const QString found = problem(tree, area.size(), hidden);
                QVERIFY2(found.isEmpty(), qPrintable(QString::number(session) + u'.' + QString::number(step) + u": "_s
                                                     + found + u' ' + QString::fromUtf8(saved)));
            }
        }
    }

    void dividerMovesBothSides()
    {
        const QRectF area{0, 0, 1092, 680};
        const auto divider = PanelLayout::place(defaultTree(), area, {}).dividers;
        const auto side = std::find_if(divider.begin(), divider.end(),
                                       [](const auto &d) { return d.path.isEmpty(); });
        const QJsonObject tree = PanelLayout::resize(defaultTree(), {}, side->before, side->after, -100, area, {});
        const auto placed = PanelLayout::place(tree, area, {});
        QCOMPARE(placed.panels.value(u"controls"_s).width(), 400.0);
        QCOMPARE(placed.panels.value(u"seek"_s).width(), 680.0);
    }

    void brokenTreesAreRejected()
    {
        QVERIFY(!PanelLayout::isValid({}));
        QVERIFY(!PanelLayout::isValid(leaf(u"pages"_s)));
        QVERIFY(!PanelLayout::isValid({{u"dir"_s, u"row"_s}, {u"items"_s, QJsonArray{}}}));
    }
};

QTEST_GUILESS_MAIN(TestPanelLayout)
#include "tst_panellayout.moc"
