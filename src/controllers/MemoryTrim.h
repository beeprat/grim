#pragma once

#include <QObject>
#include <QTimer>

class QQmlEngine;
class QQuickWindow;

// Gives memory back after a quiet spell: every page not in use goes (they come back as they are touched), 10 s
// after the last input or song change, or 5 s after the window is minimized or hidden, which also drops spare QML
// objects. Playback, keys, tray and the overlay keep running in the same process.
class MemoryTrim : public QObject
{
    Q_OBJECT

public:
    explicit MemoryTrim(QObject *parent = nullptr);

    void watch(QQuickWindow *window, QQmlEngine *engine);
    void arm(); // (re)starts the countdown: something happened

protected:
    bool eventFilter(QObject *object, QEvent *event) override;

private:
    bool outOfSight() const;
    void trim();

    QTimer m_delay;
    QQuickWindow *m_window = nullptr;
    QQmlEngine *m_engine = nullptr;
};
