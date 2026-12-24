#pragma once

#include <QElapsedTimer>
#include <QObject>

class PlayerController;

// iOS: shows the playing song on the lock screen and in Control Center (MPNowPlayingInfoCenter), and routes
// their buttons, headphone keys and seeks back to the player (MPRemoteCommandCenter). Also sets the audio
// session to playback, so music keeps going in the background and with the silent switch on.
class IosMediaSession : public QObject
{
    Q_OBJECT

public:
    explicit IosMediaSession(PlayerController &player, QObject *parent = nullptr);
    // On power and on Wi-Fi, for auto-sync. Needs an IosMediaSession made before: it turns battery reports on.
    static bool canAutoSync();

private:
    void publish();
    void checkSeek();

    PlayerController &m_player;
    QString m_coverPath;          // file whose cover is shown
    qint64 m_publishedMs = 0;     // position last sent
    QElapsedTimer m_sincePublish; // iOS moves the shown position on by itself while playing
};
