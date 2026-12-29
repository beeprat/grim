#pragma once

#include <QObject>
#include <QStringList>
#include <QTimer>

class QFileSystemWatcher;

// Tells when files under the music folders change (added, removed, renamed, rewritten), once they have
// settled. Files and folders starting with a dot (grim.'s sidecar and backups) do not count.
class LibraryWatcher : public QObject
{
    Q_OBJECT

public:
    explicit LibraryWatcher(int settleMs = 3000, QObject *parent = nullptr);
    ~LibraryWatcher() override;

    void setRoots(const QStringList &roots);

signals:
    void changed();

private:
    void check();
    size_t snapshot();

    QStringList m_roots;
    QTimer m_settle;
    size_t m_seen = 0;
    bool m_pending = false;
#ifdef Q_OS_WIN
    // One recursive handle per root: QFileSystemWatcher on every subfolder would stop Windows renaming them.
    void closeHandles();
    QList<std::pair<void *, QObject *>> m_handles; // change handle, its notifier
#else
    QFileSystemWatcher *m_watcher;
#endif
};
