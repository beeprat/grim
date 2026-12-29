#include "core/LibraryWatcher.h"

#include <QDateTime>
#include <QDir>
#include <QDirIterator>
#include <QFileInfo>

#ifdef Q_OS_WIN
#include <QWinEventNotifier>
#include <qt_windows.h>
#else
#include <QFileSystemWatcher>
#endif

using namespace Qt::StringLiterals;

LibraryWatcher::LibraryWatcher(int settleMs, QObject *parent)
    : QObject(parent)
{
    m_settle.setSingleShot(true);
    m_settle.setInterval(settleMs);
    connect(&m_settle, &QTimer::timeout, this, &LibraryWatcher::check);
#ifndef Q_OS_WIN
    m_watcher = new QFileSystemWatcher(this);
    connect(m_watcher, &QFileSystemWatcher::directoryChanged, &m_settle, qOverload<>(&QTimer::start));
#endif
}

LibraryWatcher::~LibraryWatcher()
{
#ifdef Q_OS_WIN
    closeHandles();
#endif
}

#ifdef Q_OS_WIN
void LibraryWatcher::closeHandles()
{
    for (const auto &[handle, notifier] : std::as_const(m_handles)) {
        delete notifier; // before its handle
        FindCloseChangeNotification(handle);
    }
    m_handles.clear();
}
#endif

void LibraryWatcher::setRoots(const QStringList &roots)
{
    m_roots = roots;
    m_settle.stop();
    m_pending = false;
#ifdef Q_OS_WIN
    closeHandles();
    for (const QString &root : roots) {
        const HANDLE handle = FindFirstChangeNotificationW(
            reinterpret_cast<const wchar_t *>(QDir::toNativeSeparators(root).utf16()), TRUE,
            FILE_NOTIFY_CHANGE_FILE_NAME | FILE_NOTIFY_CHANGE_DIR_NAME | FILE_NOTIFY_CHANGE_SIZE
                | FILE_NOTIFY_CHANGE_LAST_WRITE);
        if (handle == INVALID_HANDLE_VALUE)
            continue;
        auto *notifier = new QWinEventNotifier(handle, this);
        connect(notifier, &QWinEventNotifier::activated, this, [this](HANDLE signaled) {
            FindNextChangeNotification(signaled);
            m_settle.start();
        });
        m_handles.append({handle, notifier});
    }
#else
    if (const QStringList watched = m_watcher->directories(); !watched.isEmpty())
        m_watcher->removePaths(watched);
#endif
    m_seen = snapshot();
}

// Names, sizes and times of everything that counts; also watches the folders found (not on Windows).
size_t LibraryWatcher::snapshot()
{
    size_t hash = 0;
#ifndef Q_OS_WIN
    QStringList folders = m_roots;
#endif
    for (const QString &root : std::as_const(m_roots)) {
        QDirIterator it(root, QDir::AllEntries | QDir::NoDotAndDotDot, QDirIterator::Subdirectories);
        while (it.hasNext()) {
            const QFileInfo info = it.nextFileInfo();
            const QString path = info.filePath();
            if (QStringView(path).sliced(root.size()).contains(u"/."_s))
                continue;
            if (info.isDir()) {
#ifndef Q_OS_WIN
                folders.append(path);
#endif
                continue;
            }
            // Summed: the walk order does not matter.
            hash += qHashMulti(0, path, info.size(), info.lastModified().toMSecsSinceEpoch());
        }
    }
#ifndef Q_OS_WIN
    if (!folders.isEmpty())
        m_watcher->addPaths(folders);
#endif
    return hash;
}

void LibraryWatcher::check()
{
    // An unplugged drive or a missing share is not "every song was deleted".
    for (const QString &root : std::as_const(m_roots)) {
        if (!QFileInfo::exists(root))
            return;
    }
    // A file still being copied: wait until two looks agree.
    if (const size_t now = snapshot(); now != m_seen) {
        m_seen = now;
        m_pending = true;
        m_settle.start();
    } else if (m_pending) {
        m_pending = false;
        emit changed();
    }
}
