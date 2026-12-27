#pragma once

#include "audio/AudioEngine.h"
#include "core/Lyrics.h"
#include "core/StatsDatabase.h"
#include "models/Track.h"

#include <QDateTime>
#include <QElapsedTimer>
#include <QList>
#include <QObject>
#include <QUrl>
#include <QVariantList>
#include <QtQml/qqmlregistration.h>

class LibraryDatabase;
class LyricsFetcher;
class QJSEngine;
class QQmlEngine;
class QTimer;

// Playback state for QML: the play queue (next/previous, shuffle, repeat) and
// the bridge from playback to listening stats.
// One instance, created in main.cpp before the QML engine (see StatsController).
class PlayerController : public QObject
{
    Q_OBJECT
    QML_ELEMENT
    QML_SINGLETON
    Q_PROPERTY(bool hasTrack READ hasTrack NOTIFY trackChanged FINAL)
    Q_PROPERTY(QString title READ title NOTIFY trackChanged FINAL)
    Q_PROPERTY(QString artist READ artist NOTIFY trackChanged FINAL)
    Q_PROPERTY(QString album READ album NOTIFY trackChanged FINAL)
    Q_PROPERTY(QString coverUrl READ coverUrl NOTIFY trackChanged FINAL)
    Q_PROPERTY(QUrl url READ url NOTIFY trackChanged FINAL)
    Q_PROPERTY(qint64 durationMs READ durationMs NOTIFY trackChanged FINAL)
    Q_PROPERTY(bool playing READ playing NOTIFY playingChanged FINAL)
    Q_PROPERTY(qint64 positionMs READ positionMs NOTIFY positionChanged FINAL)
    Q_PROPERTY(double volume READ volume WRITE setVolume NOTIFY volumeChanged FINAL)
    // Settings → Playback: the volume goes up to 200 %.
    Q_PROPERTY(bool volumeBoost READ volumeBoost WRITE setVolumeBoost NOTIFY volumeBoostChanged FINAL)
    // Settings → Playback → Clean limiter (on by default); saved at once.
    Q_PROPERTY(bool cleanLimiter READ cleanLimiter WRITE setCleanLimiter NOTIFY cleanLimiterChanged FINAL)
    // The sidebar's lock: nothing goes to Discord or Last.fm. Never saved: a restart ends it.
    Q_PROPERTY(bool privateSession READ privateSession WRITE setPrivateSession NOTIFY privateSessionChanged FINAL)
    // Settings → Playback → Mono; saved at once.
    Q_PROPERTY(bool mono READ mono WRITE setMono NOTIFY monoChanged FINAL)
    // Output device name; empty = system default. Saved at once.
    Q_PROPERTY(QString outputDevice READ outputDevice WRITE setOutputDevice NOTIFY outputDeviceChanged FINAL)
    // [{time, text}] from the file's LYRICS tag or a sidecar .lrc; time is -1 when unsynced.
    Q_PROPERTY(QVariantList lyrics READ lyrics NOTIFY lyricsChanged FINAL)
    Q_PROPERTY(bool lyricsSynced READ lyricsSynced NOTIFY lyricsChanged FINAL)
    // True while lyrics are being looked up online for the current track.
    Q_PROPERTY(bool lyricsLoading READ lyricsLoading NOTIFY lyricsChanged FINAL)
    // Line being sung now, -1 before the first one or when unsynced.
    Q_PROPERTY(int lyricIndex READ lyricIndex NOTIFY lyricIndexChanged FINAL)
    // False while the lyrics card is hidden: lyricIndex then stops following playback
    // (and catches up when shown again).
    Q_PROPERTY(bool lyricsShown READ lyricsShown WRITE setLyricsShown NOTIFY lyricsShownChanged FINAL)
    // Effects (Settings → Effects), as heard: speed 1 = normal (0.8 = slowed: slower and lower,
    // 1.2 = faster and higher), reverb 0 = none .. 1.
    Q_PROPERTY(double speed READ speed WRITE setSpeed NOTIFY effectsChanged FINAL)
    Q_PROPERTY(double reverb READ reverb WRITE setReverb NOTIFY effectsChanged FINAL)
    // Graphic equalizer: 16 gains in dB (31 Hz … 16 kHz), as heard; all zero = off.
    Q_PROPERTY(QList<double> equalizer READ equalizer WRITE setEqualizer NOTIFY effectsChanged FINAL)
    Q_PROPERTY(bool shuffle READ shuffle WRITE setShuffle NOTIFY shuffleChanged FINAL)
    Q_PROPERTY(Repeat repeat READ repeat WRITE setRepeat NOTIFY repeatChanged FINAL)
    // A-B loop inside the current track (-1 = not set); playback jumps back to the start at the end.
    // The tracks after the current one, in play order (shuffle included), as file:// URLs.
    Q_PROPERTY(QList<QUrl> upNext READ upNext NOTIFY queueChanged FINAL)
    // The song previous() goes back to before its restart threshold; empty at the start with repeat off.
    Q_PROPERTY(QUrl previousUrl READ previousUrl NOTIFY queueChanged FINAL)
    Q_PROPERTY(qint64 loopStartMs READ loopStartMs NOTIFY loopChanged FINAL)
    Q_PROPERTY(qint64 loopEndMs READ loopEndMs NOTIFY loopChanged FINAL)

public:
    enum Repeat {
        RepeatOff,
        RepeatAll, // wrap around at the end of the queue
        RepeatOne, // play the current track again
    };
    Q_ENUM(Repeat)

    explicit PlayerController(StatsDatabase &stats, QObject *parent = nullptr);
    ~PlayerController() override;

    static PlayerController *create(QQmlEngine *qmlEngine, QJSEngine *jsEngine);

    bool hasTrack() const;
    QString title() const;
    QString artist() const;
    QString album() const;
    QString coverUrl() const;
    QUrl url() const;
    qint64 durationMs() const;
    bool playing() const;
    qint64 positionMs() const;
    double volume() const;
    void setVolume(double volume);
    bool volumeBoost() const;
    void setVolumeBoost(bool boost);
    bool cleanLimiter() const;
    void setCleanLimiter(bool on);
    // Around a rename: the loaded song is let go of, then picked up again where it was.
    void releaseForMove(const QStringList &paths);
    void finishMove(const QStringList &from, const QStringList &to);
    bool privateSession() const { return m_privateSession; }
    void setPrivateSession(bool on);
    bool mono() const;
    void setMono(bool mono);
    QString outputDevice() const { return m_outputDevice; }
    void setOutputDevice(const QString &name);
    // Listed fresh on each call (devices come and go).
    Q_INVOKABLE QStringList outputDevices() const;
    Q_INVOKABLE void openOutputPicker() const; // Android's output switcher (Android only)
    Q_INVOKABLE int headphoneBattery() const; // Bluetooth headphones' battery %, +1000 for earbuds, -1 if unknown (Android only)
    QVariantList lyrics() const;
    bool lyricsSynced() const;
    bool lyricsLoading() const;
    // Remembers volume, shuffle, repeat, and the queue, track and position for restoreLastTrack().
    // Runs on quit, and from main.cpp when Windows shuts down or logs off.
    void saveLastTrack() const;
    // Look up lyrics on lrclib.net when the file has none (Settings → Lyrics).
    void setOnlineLyrics(bool enabled);
    // Overlap at automatic track changes, in ms; 0 = off (Settings → Playback).
    void setCrossfadeMs(int ms);
    // A song's own volume adjustment in dB (right-click → "Volume adjustment…") comes from `songGains`.
    void setSongGains(const LibraryDatabase *songGains);
    // Applies the current settings to the playing track again (a song's dB value changed).
    void refreshReplayGain();
    void setScrobbleAfterMs(qint64 ms);
    // Lyrics editor: the current lyrics as LRC text, and saving edited text as the track's sidecar .lrc.
    Q_INVOKABLE QString lyricsText() const;
    Q_INVOKABLE bool saveLyrics(const QString &text);

    int lyricIndex() const;
    bool lyricsShown() const;
    void setLyricsShown(bool shown);
    double speed() const;
    void setSpeed(double speed);
    double reverb() const;
    void setReverb(double amount);
    QList<double> equalizer() const;
    // Equalizer preset files (JSON): save the given gains, or read them back (empty on failure).
    Q_INVOKABLE bool exportEqualizer(const QUrl &fileUrl, const QList<double> &gainsDb) const;
    Q_INVOKABLE QList<double> importEqualizer(const QUrl &fileUrl) const;
    void setEqualizer(const QList<double> &gainsDb);
    bool shuffle() const;
    void setShuffle(bool shuffle);
    Repeat repeat() const;
    void setRepeat(Repeat repeat);

    // Replaces the queue with these local files and plays the one at startIndex.
    Q_INVOKABLE void playQueue(const QList<QUrl> &fileUrls, int startIndex);
    // A click on a track row: plays it with this queue, or, if it is the loaded track,
    // pauses/resumes it instead of starting it over (the queue still becomes this list).
    Q_INVOKABLE void playTrack(const QList<QUrl> &fileUrls, int index);
    // Plays a single file (queue of one).
    Q_INVOKABLE void open(const QUrl &fileUrl);
    // Loads, paused, the queue and track (at its position) that were playing when the app last quit.
    void restoreLastTrack();
    // These files are about to be deleted: stops playing them (current or queued for gapless),
    // so they are not held open, and takes them out of the queue.
    void releaseFiles(const QStringList &paths);
    QList<QUrl> upNext() const;
    QUrl previousUrl() const;
    // "Play next": inserts these files right after the current track; `atEnd` ("Add to queue") appends them.
    Q_INVOKABLE void enqueue(const QList<QUrl> &fileUrls, bool atEnd);
    // Positions are indices into upNext.
    Q_INVOKABLE void moveUpNext(int from, int to);
    Q_INVOKABLE void removeUpNext(int position);
    // Takes every track after the current one out; playback stops after it.
    Q_INVOKABLE void clearUpNext();
    Q_INVOKABLE void playUpNext(int position);
    Q_INVOKABLE void togglePlay();
    Q_INVOKABLE void next();
    // Restarts the track if more than 3 s in; otherwise goes to the previous one.
    Q_INVOKABLE void previous();
    Q_INVOKABLE void seek(qint64 positionMs);

    qint64 loopStartMs() const;
    qint64 loopEndMs() const;
    // Sets the loop start (clearing an end before it) or end (swapped with the start if earlier).
    // A new track clears the loop.
    Q_INVOKABLE void setLoopStart(qint64 positionMs);
    Q_INVOKABLE void setLoopEnd(qint64 positionMs);
    Q_INVOKABLE void clearLoop();

signals:
    void trackChanged();
    void playingChanged();
    void aboutToPlay(); // before the output starts: iOS needs its audio session active by then
    void positionChanged();
    void volumeChanged();
    void volumeBoostChanged();
    void cleanLimiterChanged();
    void monoChanged();
    void privateSessionChanged();
    void outputDeviceChanged();
    void shuffleChanged();
    void repeatChanged();
    void loopChanged();
    void queueChanged();
    void lyricIndexChanged();
    void lyricsShownChanged();
    void effectsChanged();
    void lyricsChanged();
    void lyricsSaved(const QString &songPath); // edited by the user
    // A new listening session began (Last.fm "now playing").
    void sessionStarted(const Track &track);
    // Once per session, when listening time passes scrobbleAfterMs (Last.fm scrobble).
    void listenedLongEnough(const Track &track, const QDateTime &startedUtc);

private:
    void poll();
    // Loads m_queue[m_order[orderPosition]] and starts playing it (or only loads it, paused).
    void playAt(int orderPosition, int crossfadeMs = 0, bool autoplay = true);
    // Reads the newly loaded track's tags and lyrics and announces it.
    void trackLoaded(const QString &path, const Track *read = nullptr);
    // Gapless: near the end of a track, has the engine queue the next one.
    void queueNextIfDue(qint64 positionMs);
    // next() with an optional crossfade; false at the end of the queue without repeat.
    bool advance(int crossfadeMs);
    // Rebuilds the play order; with shuffle the current track stays first.
    void rebuildOrder();
    void play();
    void pause();
    void setPlaying(bool playing);
    void updateLyricIndex();
    // File tag / sidecar .lrc first, then the online cache, then an online lookup.
    void loadLyrics();
    void fetchLyrics(const QString &path, int attempt);
    // Adds time since the last resume to the current session.
    void stopClock();
    // Writes the current session's listening time so far (inserted once, then updated).
    void saveSession();
    // Saves and closes the current session; the next play starts a new one.
    void finishSession();

    static inline PlayerController *s_instance = nullptr;

    StatsDatabase &m_stats;
    // Opens the chosen output again, keeping the track, its position and play/pause.
    void reopenOutput();

    AudioEngine m_engine;
    QTimer *m_pollTimer;
    QTimer *m_saveTimer;

    QList<QString> m_queue; // file paths
    QList<int> m_order;     // indices into m_queue in play order
    int m_orderPosition = -1;
    bool m_shuffle = false;
    Repeat m_repeat = RepeatOff;

    Track m_track;
    bool m_movedPlaying = false;
    qint64 m_movedPositionMs = -1; // -1: the loaded track is not being moved
    QList<Lyrics::Line> m_lyrics;
    int m_lyricIndex = -1;
    // A seek reaches the engine on its next mix: until then it still reports the old position,
    // which would flick the lyrics back for a moment. Polls left to ignore such stale positions.
    qint64 m_seekTargetMs = 0;
    int m_seekPollsLeft = 0;
    // A track opening off the GUI thread (Android): newer playAt() calls bump it, so stale loads are dropped.
    quint64 m_loadTicket = 0;
    bool m_loadPending = false;
    bool m_pendingAutoplay = false;
    bool m_queueTried = false; // this track already asked the engine to queue the next one
    qint64 m_loopStartMs = -1;
    qint64 m_loopEndMs = -1;
    bool loopActive() const { return m_loopStartMs >= 0 && m_loopEndMs > m_loopStartMs; }
    void applyLoop(qint64 startMs, qint64 endMs);
    float replayGainFactor(const QString &path) const;
    bool m_lyricsShown = true;
    double m_speed = 1;
    double m_reverb = 0;
    QList<double> m_equalizer = QList<double>(16, 0.0);
    LyricsFetcher *m_lyricsFetcher;
    bool m_onlineLyrics = true;
    bool m_listenReported = false; // listenedLongEnough sent for this session
    qint64 m_scrobbleAfterMs = 15000;
    int m_crossfadeMs = 0;
    const LibraryDatabase *m_songGains = nullptr;
    bool m_lyricsLoading = false;
    bool m_playing = false;
    qint64 m_positionMs = 0;
    double m_volume = 1.0;
    bool m_volumeBoost = false;
    bool m_cleanLimiter = true;
    bool m_mono = false;
    bool m_privateSession = false;
    QString m_outputDevice;

    // Current listening session: wall-clock time actually spent playing,
    // so pauses and seeks never inflate it.
    QDateTime m_sessionStart;
    QElapsedTimer m_playClock;
    qint64 m_listenedMs = 0;
    qint64 m_playId = 0; // stats row of this session, 0 until first saved
};
