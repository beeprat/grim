#pragma once

#include <QFile>
#include <QFuture>
#include <QJsonObject>
#include <QObject>
#include <QDateTime>
#include <QPointer>
#include <QSettings>
#include <QStringList>
#include <QtQml/qqmlregistration.h>

#include <atomic>
#include <functional>
#include <memory>

class QJSEngine;
class QQmlEngine;
class QTcpServer;
class QTcpSocket;
class QTimer;
class QUdpSocket;
class WifiSyncChannel;

// Wi-Fi sync (core/WifiSyncProtocol), as in MiniMoon: grim. on the computer serves its library
// (Settings → Sync to phone → "Let phones sync"); the phone (More → Sync) connects to the computer's
// address, Prepare compares both libraries, Sync downloads what is missing or newer, deletes songs
// the computer no longer has and takes over ratings, favorites and playlists. The phone's music
// folder becomes a copy of the computer's. A phone pairs once, with the code the computer shows.
class WifiSyncController : public QObject
{
    Q_OBJECT
    QML_ELEMENT
    QML_SINGLETON
    // Computer side.
    Q_PROPERTY(bool serving READ serving WRITE setServing NOTIFY servingChanged FINAL)
    Q_PROPERTY(QString address READ address NOTIFY servingChanged FINAL)
    // The code a new phone types in; empty after too many wrong ones, until newPairingCode().
    Q_PROPERTY(QString pairingCode READ pairingCode NOTIFY pairingChanged FINAL)
    Q_PROPERTY(QVariantList pairedPhones READ pairedPhones NOTIFY pairingChanged FINAL) // [{id, name}]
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
    // The songs Sync will delete, for a look before it runs.
    Q_PROPERTY(QStringList deleteList READ deleteList NOTIFY stateChanged FINAL)
    Q_PROPERTY(bool prepared READ prepared NOTIFY stateChanged FINAL)
    Q_PROPERTY(bool busy READ busy NOTIFY stateChanged FINAL)
    // A Sync is running (busy also covers Prepare).
    Q_PROPERTY(bool syncing READ syncing NOTIFY stateChanged FINAL)
    Q_PROPERTY(qreal progress READ progress NOTIFY progressChanged FINAL)
    // Top-level folders (artists) of the computer's library from the last Prepare: [{name, bytes, files}].
    Q_PROPERTY(QVariantList folders READ folders NOTIFY stateChanged FINAL)
    // The folders to keep on the phone (sync/folders); empty = all. Songs outside them are removed.
    Q_PROPERTY(QStringList selectedFolders READ selectedFolders WRITE setSelectedFolders NOTIFY selectedFoldersChanged FINAL)
    // The computer's playlists from the last Prepare: [{id, name, bytes, files}], Favorites first.
    Q_PROPERTY(QVariantList playlists READ playlists NOTIFY stateChanged FINAL)
    // Playlists (ids) whose songs to keep too (sync/playlists). Without chosen folders, only their songs are kept.
    Q_PROPERTY(QStringList selectedPlaylists READ selectedPlaylists WRITE setSelectedPlaylists NOTIFY selectedPlaylistsChanged FINAL)
    // Space the planned sync takes (adds and updates minus what it deletes; can be negative) and the
    // phone's free space, from the last Prepare. Sync refuses a plan that does not fit.
    Q_PROPERTY(double bytesNeeded READ bytesNeeded NOTIFY stateChanged FINAL)
    Q_PROPERTY(double bytesFree READ bytesFree NOTIFY stateChanged FINAL)
    // Prepare and sync by themselves every 15 minutes while charging on Wi-Fi (sync/auto, phone only).
    Q_PROPERTY(bool autoSync READ autoSync WRITE setAutoSync NOTIFY autoSyncChanged FINAL)
    // Songs that did not come from the computer (put on the phone some other way) stay when it lacks them.
    Q_PROPERTY(bool keepLocal READ keepLocal WRITE setKeepLocal NOTIFY keepLocalChanged FINAL)
    // Both sides: what is happening or how the last step ended.
    Q_PROPERTY(QString status READ status NOTIFY stateChanged FINAL)
    // When this phone last finished a sync (invalid: never).
    Q_PROPERTY(QDateTime lastSynced READ lastSynced NOTIFY lastSyncedChanged FINAL)

public:
    static constexpr auto kLastSyncedKey = "sync/lastSynced";

    struct Hooks
    {
        std::function<QString()> libraryFolder;
        // Ratings, favorites and playlists (core/PlaylistSync): what each side sends, and taking the other's.
        std::function<QJsonObject()> computerMeta;
        std::function<void(const QJsonObject &doc)> takePhoneMeta;
        std::function<QJsonObject()> phoneMeta;
        std::function<void(const QJsonObject &doc, const QJsonObject &sent)> takeComputerMeta;
        std::function<void()> rescan;
        // Listening history (StatsDatabase export/import JSON); main thread only.
        std::function<QByteArray()> exportStats;
        std::function<void(const QByteArray &)> importStats;
        // Whether auto-sync may run now (Android: charging and on Wi-Fi); unset = never.
        std::function<bool()> canAutoSync;
        // Tests only: serve on and connect to this port, on this machine only (no Find, no firewall prompt).
        quint16 testPort = 0;
    };

    WifiSyncController(Hooks hooks, QObject *parent = nullptr);
    ~WifiSyncController() override;

    // Starts an auto-sync if it is on and the phone charges on Wi-Fi. busy() afterwards if one started.
    void autoCheck();
    static WifiSyncController *create(QQmlEngine *, QJSEngine *);

    bool serving() const { return m_server != nullptr; }
    void setServing(bool on);
    QString address() const { return m_address; }
    QString pairingCode() const { return m_pairingCode; }
    QVariantList pairedPhones() const;
    Q_INVOKABLE void newPairingCode();
    Q_INVOKABLE void unpair(const QString &phoneId);
    QString host() const { return m_host; }
    void setHost(const QString &host);
    QString computerName() const { return m_computerName; }
    int computerFiles() const { return m_computerFiles; }
    int phoneFiles() const { return m_phoneFiles; }
    // What is still left: they count down while Sync runs (deletions first, to free space, then added
    // files, then updated ones).
    QStringList deleteList() const { return m_delete; }
    int toDelete() const { return int(m_delete.size()) - qMin(m_done, int(m_delete.size())); }
    int toAdd() const { return qMax(0, m_toAdd - fetched()); }
    int toUpdate() const { return int(m_fetch.size()) - qMax(m_toAdd, qMin(fetched(), int(m_fetch.size()))); }
    bool prepared() const { return m_prepared; }
    QVariantList computers() const;
    bool searching() const { return m_finder != nullptr; }
    bool busy() const { return m_busy; }
    bool syncing() const { return m_syncing; }
    int syncDone() const { return m_done; }
    QDateTime lastSynced() const { return QSettings().value(kLastSyncedKey).toDateTime(); }
    int syncTotal() const { return int(m_fetch.size() + m_delete.size()); }
    QVariantList folders() const { return m_folders; }
    QStringList selectedFolders() const { return m_selectedFolders; }
    void setSelectedFolders(const QStringList &folders);
    QVariantList playlists() const { return m_playlists; }
    QStringList selectedPlaylists() const { return m_selectedPlaylists; }
    void setSelectedPlaylists(const QStringList &ids);
    double bytesNeeded() const { return double(m_bytesNeeded); }
    double bytesFree() const { return double(m_bytesFree); }
    bool autoSync() const { return m_autoSync; }
    void setAutoSync(bool on);
    bool keepLocal() const { return m_keepLocal; }
    void setKeepLocal(bool on);
    qreal progress() const { return m_progress; }
    QString status() const { return m_status; }

    // Phone side.
    Q_INVOKABLE void prepare();
    Q_INVOKABLE void pair(const QString &code); // answers pairingNeeded; then prepares
    void lyricsEdited(const QString &songPath); // its .lrc goes to the computer before the next sync compares files
    Q_INVOKABLE void sync();
    Q_INVOKABLE void cancel();
    // Ask the network for serving computers for a few seconds, then stop by itself.
    Q_INVOKABLE void findComputers();
    Q_INVOKABLE void stopFinding();

signals:
    void servingChanged();
    void pairingChanged();
    void pairingNeeded(const QString &message); // phone: the computer wants its code
    void hostChanged();
    void computersChanged();
    void stateChanged();
    void progressChanged();
    void selectedFoldersChanged();
    void selectedPlaylistsChanged();
    void autoSyncChanged();
    void keepLocalChanged();
    // A Sync (not a Prepare) ended, with its status ("Synced." …), for the phone's toast.
    void syncFinished(const QString &status);
    void lastSyncedChanged();
    void songsAdded(int count); // an auto-sync brought new songs
    void deletesWaiting(int count); // an auto-sync left songs to delete for the user to check
    // All saved equalizer presets (Effects.equalizerPresets JSON), with the other side's changes merged in.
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
        QStringList synced; // every song the computer gives the phone: what keepLocal may delete later
        QVariantList folders;
        QVariantList playlists;
        qint64 bytesNeeded = 0;
        qint64 bytesFreed = 0; // by `remove`, already taken off bytesNeeded
        qint64 bytesFree = 0;
    };

    int fetched() const { return qMax(0, m_done - int(m_delete.size())); }

    void setStatus(const QString &status);
    // Computer side.
    void acceptClient();
    void readClient();
    void handle(const QJsonObject &message);
    void sendMore();
    void dropClient();
    // Phone side, on the worker thread.
    void runPrepare(const QString &host, const QString &folder, const QStringList &selection,
                    const QStringList &chosenPlaylists, const QString &code);
    struct Link; // the connection to the computer
    // Both empty once connected, encrypted and let in, else a message; asks for the code if one is needed.
    QString connectTo(Link &link, const QString &host, const QString &code);
    QString authenticate(Link &link, const QString &code);
    void sendEditedLyrics(Link &link, const QString &folder);
    void runSync(const QString &host, const QString &folder, const Plan &plan, const QByteArray &phoneStats,
                 const QJsonObject &phoneMeta,
                 const QVariantMap &deletedAt, const QStringList &fromComputer);
    // done: files fetched + deleted so far, -1 = unchanged.
    void report(const QString &status, qreal progress, bool finished, int done = -1);

    quint16 port() const;

    static WifiSyncController *s_instance;
    Hooks m_hooks;

    QTcpServer *m_server = nullptr;
    QUdpSocket *m_responder = nullptr; // answers Find while serving
    QPointer<QTcpSocket> m_client;
    std::unique_ptr<WifiSyncChannel> m_channel; // of m_client
    QByteArray m_wire; // received, not yet decrypted
    QByteArray m_buffer; // decrypted, not yet handled
    QFile m_sending; // the file being streamed to the phone
    QString m_address;
    QString m_pairingCode;
    int m_wrongCodes = 0;
    bool m_authorized = false;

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
    QVariantList m_folders;
    QStringList m_selectedFolders;
    QVariantList m_playlists;
    QStringList m_selectedPlaylists;
    qint64 m_bytesNeeded = 0;
    qint64 m_bytesFree = 0;
    bool m_autoSync = false;
    bool m_keepLocal = false;
    QStringList m_synced;
    QStringList m_withheld; // songs an auto-sync did not delete
    QString m_code; // typed, for the next Prepare
    bool m_autoRun = false; // the running Prepare was started by auto-sync: sync if it fits
    bool m_autoSyncing = false; // the running sync was started by auto-sync
    int m_syncAdded = 0; // new songs the running sync brings
    QTimer *m_autoTimer = nullptr;
    QStringList m_fetch;
    QStringList m_delete;
    bool m_prepared = false;
    bool m_busy = false;
    qreal m_progress = 0;
    std::atomic_bool m_cancel{false};
    QFuture<void> m_worker; // waited for on destruction: it reports to this object

    QString m_status;
};
