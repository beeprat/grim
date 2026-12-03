#pragma once

#include <QFile>
#include <QFuture>
#include <QJsonObject>
#include <QObject>
#include <QPointer>
#include <QStringList>
#include <QtQml/qqmlregistration.h>

#include <atomic>
#include <functional>

class QJSEngine;
class QQmlEngine;
class QTcpServer;
class QTcpSocket;
class QTimer;
class QUdpSocket;

// Wi-Fi sync (core/WifiSyncProtocol), as in MiniMoon: grim. on the computer serves its library
// (Settings → Sync to phone → "Let phones sync"); the phone (More → Sync) connects to the computer's
// address, Prepare compares both libraries, Sync downloads what is missing or newer, deletes songs
// the computer no longer has and takes over ratings, favorites and playlists. The phone's music
// folder becomes a copy of the computer's. No pairing: anyone on the same network can download the
// library while serving is on.
class WifiSyncController : public QObject
{
    Q_OBJECT
    QML_ELEMENT
    QML_SINGLETON
    // Computer side.
    Q_PROPERTY(bool serving READ serving WRITE setServing NOTIFY servingChanged FINAL)
    Q_PROPERTY(QString address READ address NOTIFY servingChanged FINAL)
    // Phone side. host is saved; the counts are from the last Prepare (-1 before one).
    Q_PROPERTY(QString host READ host WRITE setHost NOTIFY hostChanged FINAL)
    // Computers that answered the last Find: [{name, address}].
    Q_PROPERTY(QVariantList computers READ computers NOTIFY computersChanged FINAL)
    Q_PROPERTY(bool searching READ searching NOTIFY computersChanged FINAL)
    Q_PROPERTY(QString computerName READ computerName NOTIFY stateChanged FINAL)
    Q_PROPERTY(int computerFiles READ computerFiles NOTIFY stateChanged FINAL)
    Q_PROPERTY(int phoneFiles READ phoneFiles NOTIFY stateChanged FINAL)
    Q_PROPERTY(int toAdd READ toAdd NOTIFY stateChanged FINAL)
    Q_PROPERTY(int toUpdate READ toUpdate NOTIFY stateChanged FINAL)
    Q_PROPERTY(int toDelete READ toDelete NOTIFY stateChanged FINAL)
    Q_PROPERTY(bool prepared READ prepared NOTIFY stateChanged FINAL)
    Q_PROPERTY(bool busy READ busy NOTIFY stateChanged FINAL)
    // A Sync is running (busy also covers Prepare).
    Q_PROPERTY(bool syncing READ syncing NOTIFY stateChanged FINAL)
    Q_PROPERTY(qreal progress READ progress NOTIFY progressChanged FINAL)
    // Both sides: what is happening or how the last step ended.
    Q_PROPERTY(QString status READ status NOTIFY stateChanged FINAL)

public:
    struct Hooks
    {
        std::function<QString()> libraryFolder;
        std::function<QJsonObject()> libraryMeta;          // LibrarySidecar::toJson
        std::function<void(const QJsonObject &)> mergeMeta; // LibrarySidecar::merge, overwriting
        std::function<void()> rescan;
        // Listening history (StatsDatabase export/import JSON); main thread only.
        std::function<QByteArray()> exportStats;
        std::function<void(const QByteArray &)> importStats;
    };

    WifiSyncController(Hooks hooks, QObject *parent = nullptr);
    ~WifiSyncController() override;
    static WifiSyncController *create(QQmlEngine *, QJSEngine *);

    bool serving() const { return m_server != nullptr; }
    void setServing(bool on);
    QString address() const { return m_address; }
    QString host() const { return m_host; }
    void setHost(const QString &host);
    QString computerName() const { return m_computerName; }
    int computerFiles() const { return m_computerFiles; }
    int phoneFiles() const { return m_phoneFiles; }
    // What is still left: they count down while Sync runs (added files come first, then updated, then deleted).
    int toAdd() const { return qMax(0, m_toAdd - m_done); }
    int toUpdate() const { return int(m_fetch.size()) - qMax(m_toAdd, qMin(m_done, int(m_fetch.size()))); }
    int toDelete() const { return int(m_delete.size()) - qMax(0, m_done - int(m_fetch.size())); }
    bool prepared() const { return m_prepared; }
    QVariantList computers() const;
    bool searching() const { return m_finder != nullptr; }
    bool busy() const { return m_busy; }
    bool syncing() const { return m_syncing; }
    qreal progress() const { return m_progress; }
    QString status() const { return m_status; }

    // Phone side.
    Q_INVOKABLE void prepare();
    Q_INVOKABLE void sync();
    Q_INVOKABLE void cancel();
    // Ask the network for serving computers for a few seconds, then stop by itself.
    Q_INVOKABLE void findComputers();
    Q_INVOKABLE void stopFinding();

signals:
    void servingChanged();
    void hostChanged();
    void computersChanged();
    void stateChanged();
    void progressChanged();
    // A Sync (not a Prepare) ended, with its status ("Synced." …), for the phone's toast.
    void syncFinished(const QString &status);
    // The computer's saved equalizer presets (Effects.equalizerPresets JSON), sent with every sync.
    void equalizerPresetsReceived(const QString &json);

private:
    struct Plan
    {
        QString computerName;
        int computerFiles = 0;
        int phoneFiles = 0;
        int toAdd = 0;
        QStringList fetch; // added first, then updated
        QStringList remove;
    };

    void setStatus(const QString &status);
    // Computer side.
    void acceptClient();
    void readClient();
    void handle(const QJsonObject &message);
    void sendMore();
    void dropClient();
    // Phone side, on the worker thread.
    void runPrepare(const QString &host, const QString &folder);
    void runSync(const QString &host, const QString &folder, const Plan &plan, const QByteArray &phoneStats);
    // done: files fetched + deleted so far, -1 = unchanged.
    void report(const QString &status, qreal progress, bool finished, int done = -1);

    static WifiSyncController *s_instance;
    Hooks m_hooks;

    QTcpServer *m_server = nullptr;
    QUdpSocket *m_responder = nullptr; // answers Find while serving
    QPointer<QTcpSocket> m_client;
    QByteArray m_buffer;
    QFile m_sending; // the file being streamed to the phone
    QString m_address;

    QString m_host;
    QUdpSocket *m_finder = nullptr;
    QTimer *m_findTimer = nullptr;
    int m_queriesLeft = 0;
    QVariantList m_computers;
    QString m_computerName;
    int m_computerFiles = -1;
    int m_phoneFiles = -1;
    int m_toAdd = 0;
    int m_done = 0; // of the running or last Sync
    bool m_syncing = false;
    QStringList m_fetch;
    QStringList m_delete;
    bool m_prepared = false;
    bool m_busy = false;
    qreal m_progress = 0;
    std::atomic_bool m_cancel{false};
    QFuture<void> m_worker; // waited for on destruction: it reports to this object

    QString m_status;
};
