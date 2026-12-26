#pragma once

#include <QAbstractNativeEventFilter>
#include <QElapsedTimer>
#include <QHash>
#include <QList>
#include <QObject>
#include <QPoint>
#include <QSet>

#include <qt_windows.h>

class PlayerController;
class QWindow;
struct ITaskbarList3;
struct THUMBBUTTON;

// Keyboard media keys (play/pause, next, previous, stop) work while the app is in the
// background: they are registered as global Windows hotkeys on the main window.
// A key another program already owns stays with that program; while our window has
// focus, the QML shortcuts in Main.qml still handle it. It also adds previous / play-pause / next
// buttons to the taskbar thumbnail (shown when hovering the taskbar icon). Not exposed to QML.
// Games may switch hotkeys off while focused (RIDEV_NOHOTKEYS), so the same keys are also read as Raw Input
// (keyboard only, nothing is kept or logged).
class MediaKeys : public QObject, public QAbstractNativeEventFilter
{
    Q_OBJECT

public:
    explicit MediaKeys(PlayerController &player, QObject *parent = nullptr);
    ~MediaKeys() override;

    void registerFor(QWindow *window);
    // Ctrl+Shift+F8 asks for the game overlay while on. After registerFor().
    void setOverlayHotkey(bool on);

    bool nativeEventFilter(const QByteArray &eventType, void *message, qintptr *result) override;

signals:
    // The hotkey was pressed; `monitor` is the top-left of the screen the focused window is on.
    void overlayRequested(QPoint monitor);

private:
    bool trigger(int id);
    // A key press seen as a hotkey or as raw input: one press arriving both ways counts once.
    bool press(int id, bool raw);
    void readRawInput(void *handle);
    void addThumbButtons();
    void updateThumbButtons();
    void fillThumbButtons(THUMBBUTTON (&buttons)[3]) const;

    PlayerController &m_player;
    quintptr m_window = 0; // HWND the hotkeys are registered on
    QList<int> m_registered;
    QSet<quint16> m_held; // raw keys still down, to skip auto-repeat
    QHash<int, std::pair<bool, qint64>> m_lastPress; // hotkey id -> (came as raw input, when)
    QElapsedTimer m_clock;
    UINT m_taskbarButtonCreated = 0; // sent again whenever Explorer recreates our taskbar button
    ITaskbarList3 *m_taskbar = nullptr;
    bool m_thumbButtonsAdded = false;
    HICON m_previousIcon = nullptr, m_playIcon = nullptr, m_pauseIcon = nullptr, m_nextIcon = nullptr;
};
