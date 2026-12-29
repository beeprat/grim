#include "controllers/WindowFrame.h"

#include <QCoreApplication>
#include <QGuiApplication>
#include <QSettings>
#include <QQuickWindow>

#ifdef Q_OS_WIN
#include <qt_windows.h>
#endif

using namespace Qt::StringLiterals;

WindowFrame::WindowFrame(QObject *parent)
    : QObject(parent)
{
}

WindowFrame::~WindowFrame()
{
#ifdef Q_OS_WIN
    if (m_hwnd)
        QCoreApplication::instance()->removeNativeEventFilter(this);
#endif
}

void WindowFrame::attach(QQuickWindow *window)
{
#ifdef Q_OS_WIN
    m_window = window;
    const HWND hwnd = reinterpret_cast<HWND>(window->winId());
    m_hwnd = reinterpret_cast<quintptr>(hwnd);
    QCoreApplication::instance()->installNativeEventFilter(this);
    // Caption, resizable frame and maximize box make the window snappable: dragging it by the title bar
    // (startSystemMove) to a screen edge or corner snaps it like any window. WM_NCCALCSIZE below keeps
    // the frame from being drawn (the whole window stays client area).
    const LONG_PTR style = GetWindowLongPtrW(hwnd, GWL_STYLE);
    SetWindowLongPtrW(hwnd, GWL_STYLE, style | WS_CAPTION | WS_THICKFRAME | WS_MAXIMIZEBOX | WS_MINIMIZEBOX);
    SetWindowPos(hwnd, nullptr, 0, 0, 0, 0,
                 SWP_FRAMECHANGED | SWP_NOMOVE | SWP_NOSIZE | SWP_NOZORDER | SWP_NOACTIVATE | SWP_NOOWNERZORDER);
    noteNormalRect();
    restorePlacement();
    connect(qGuiApp, &QCoreApplication::aboutToQuit, this, &WindowFrame::savePlacement);
    connect(qGuiApp, &QGuiApplication::commitDataRequest, this, &WindowFrame::savePlacement); // shutdown, logoff
#else
    Q_UNUSED(window)
#endif
}

#ifdef Q_OS_WIN
// Qt maximizes a frameless window by resizing it, so Windows' own "normal position" is lost: the last
// size that was not maximized is noted here (screen coordinates).
void WindowFrame::noteNormalRect()
{
    const HWND hwnd = reinterpret_cast<HWND>(m_hwnd);
    RECT r{};
    MONITORINFO monitor{sizeof(MONITORINFO)};
    if (IsIconic(hwnd) || IsZoomed(hwnd) || !GetWindowRect(hwnd, &r)
        || !GetMonitorInfoW(MonitorFromWindow(hwnd, MONITOR_DEFAULTTONEAREST), &monitor)
        || EqualRect(&r, &monitor.rcWork))
        return;
    m_normal = QRect(r.left, r.top, r.right - r.left, r.bottom - r.top);
}

// Where the window was (its monitor, size, maximized), kept as "left top width height maximized".
void WindowFrame::savePlacement()
{
    const HWND hwnd = reinterpret_cast<HWND>(m_hwnd);
    if (m_normal.isEmpty() || !IsWindow(hwnd))
        return;
    WINDOWPLACEMENT placement{sizeof(WINDOWPLACEMENT)};
    const bool maximized = (m_window && (m_window->windowStates() & Qt::WindowMaximized)) || IsZoomed(hwnd)
                           || (IsIconic(hwnd) && GetWindowPlacement(hwnd, &placement)
                               && (placement.flags & WPF_RESTORETOMAXIMIZED));
    QSettings().setValue(u"window/placement"_s, u"%1 %2 %3 %4 %5"_s.arg(m_normal.x()).arg(m_normal.y())
                             .arg(m_normal.width()).arg(m_normal.height()).arg(int(maximized)));
}

void WindowFrame::restorePlacement()
{
    const QStringList saved = QSettings().value(u"window/placement"_s).toString().split(u' ');
    if (saved.size() != 5)
        return;
    const RECT rect{saved[0].toInt(), saved[1].toInt(), saved[0].toInt() + saved[2].toInt(),
                    saved[1].toInt() + saved[3].toInt()};
    // Its monitor is gone: keep the default place.
    if (rect.right <= rect.left || rect.bottom <= rect.top || !MonitorFromRect(&rect, MONITOR_DEFAULTTONULL))
        return;
    const HWND hwnd = reinterpret_cast<HWND>(m_hwnd);
    WINDOWPLACEMENT placement{sizeof(WINDOWPLACEMENT)};
    if (!GetWindowPlacement(hwnd, &placement))
        return;
    placement.rcNormalPosition = rect;
    SetWindowPlacement(hwnd, &placement); // keeps it minimized or shown, as it is
    m_normal = QRect(rect.left, rect.top, rect.right - rect.left, rect.bottom - rect.top);
    if (saved[4] == u"1")
        m_window->setWindowStates(m_window->windowStates() | Qt::WindowMaximized);
}
#endif

bool WindowFrame::nativeEventFilter(const QByteArray &eventType, void *message, qintptr *result)
{
#ifdef Q_OS_WIN
    if (eventType != "windows_generic_MSG")
        return false;
    MSG *msg = static_cast<MSG *>(message);
    if (reinterpret_cast<quintptr>(msg->hwnd) != m_hwnd || !m_window)
        return false;

    // Closing the window destroys it before aboutToQuit, too late to ask where it was.
    if (msg->message == WM_DESTROY)
        savePlacement();
    else if (msg->message == WM_WINDOWPOSCHANGED)
        noteNormalRect();
    if (msg->message == WM_NCCALCSIZE && msg->wParam) {
        // No frame: the client area is the whole window. Maximized, Windows places the window a
        // frame's width past the screen edges; keep the client area on the work area.
        if (IsZoomed(msg->hwnd)) {
            auto *params = reinterpret_cast<NCCALCSIZE_PARAMS *>(msg->lParam);
            // The monitor it is going to: restoring from minimized, the window itself is still off screen.
            MONITORINFO monitor{sizeof(MONITORINFO)};
            if (GetMonitorInfoW(MonitorFromRect(&params->rgrc[0], MONITOR_DEFAULTTONEAREST), &monitor))
                params->rgrc[0] = monitor.rcWork;
        }
        *result = 0;
        return true;
    }
    return false;
#else
    Q_UNUSED(eventType)
    Q_UNUSED(message)
    Q_UNUSED(result)
    return false;
#endif
}
