#include "controllers/MemoryTrim.h"

#include <QQmlEngine>
#include <QQuickWindow>

#ifdef Q_OS_WIN
#include <qt_windows.h>
#endif

MemoryTrim::MemoryTrim(QObject *parent)
    : QObject(parent)
{
    m_delay.setSingleShot(true);
    connect(&m_delay, &QTimer::timeout, this, &MemoryTrim::trim);
}

void MemoryTrim::watch(QQuickWindow *window, QQmlEngine *engine)
{
    m_window = window;
    m_engine = engine;
    // The scene graph stays (Qt's default): dropping it saved no working set and made restoring 10x slower.
    connect(window, &QWindow::windowStateChanged, this, &MemoryTrim::arm);
    connect(window, &QWindow::visibleChanged, this, &MemoryTrim::arm);
    window->installEventFilter(this);
    arm();
}

bool MemoryTrim::eventFilter(QObject *object, QEvent *event)
{
    switch (event->type()) {
    case QEvent::MouseMove:
    case QEvent::MouseButtonPress:
    case QEvent::MouseButtonRelease:
    case QEvent::Wheel:
    case QEvent::KeyPress:
        arm();
        break;
    default:
        break;
    }
    return QObject::eventFilter(object, event);
}

bool MemoryTrim::outOfSight() const
{
    return !m_window->isVisible() || m_window->windowStates() & Qt::WindowMinimized;
}

void MemoryTrim::arm()
{
    // Fires once per quiet spell, never repeatedly: paging back in mid-game or mid-song is not free.
    if (m_window)
        m_delay.start(outOfSight() ? 5000 : 10000);
}

void MemoryTrim::trim()
{
    if (outOfSight()) { // in view, dropping textures or collecting would show as a hitch
        m_window->releaseResources();
        m_engine->collectGarbage();
    }
#ifdef Q_OS_WIN
    HeapCompact(GetProcessHeap(), 0);
    SetProcessWorkingSetSize(GetCurrentProcess(), static_cast<SIZE_T>(-1), static_cast<SIZE_T>(-1));
#endif
}
