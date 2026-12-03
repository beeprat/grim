#pragma once

#include <QElapsedTimer>
#include <QObject>

class PlayerController;

// Android: shows the playing song in the notification shade, lock screen and media controls
// (android/src/.../GrimMedia.java), and routes their buttons and headset keys back to the player.
class AndroidMediaSession : public QObject
{
    Q_OBJECT

public:
    explicit AndroidMediaSession(PlayerController &player, QObject *parent = nullptr);

protected:
    // Back closes the window: ask its handleBack() (popups, pages) first; at the root, go to the
    // background instead of quitting, so the music keeps playing.
    bool eventFilter(QObject *watched, QEvent *event) override;

private:
    void publish();
    void checkSeek();

    PlayerController &m_player;
    qint64 m_publishedMs = 0;   // position last sent
    QElapsedTimer m_sincePublish; // Android moves the shown position on by itself while playing
};
