#include "controllers/IosMediaSession.h"

#include "controllers/PlayerController.h"
#include "core/TagReader.h"

#include <QPointer>

#include <functional>

#import <AVFoundation/AVFoundation.h>
#import <MediaPlayer/MediaPlayer.h>
#import <UIKit/UIKit.h>

// Compiled with ARC (-fobjc-arc, CMakeLists.txt).

namespace {

QPointer<PlayerController> s_player;

// Remote commands arrive on the main thread, which is Qt's: queued anyway, so the player never runs
// inside an iOS callback.
void onPlayer(std::function<void(PlayerController &)> action)
{
    QMetaObject::invokeMethod(s_player, [action] {
        if (s_player)
            action(*s_player);
    }, Qt::QueuedConnection);
}

void addCommand(MPRemoteCommand *command, std::function<void(PlayerController &)> action)
{
    command.enabled = YES;
    [command addTargetWithHandler:^MPRemoteCommandHandlerStatus(MPRemoteCommandEvent *) {
        onPlayer(action);
        return MPRemoteCommandHandlerStatusSuccess;
    }];
}

} // namespace

IosMediaSession::IosMediaSession(PlayerController &player, QObject *parent)
    : QObject(parent)
    , m_player(player)
{
    s_player = &player;

    AVAudioSession *session = [AVAudioSession sharedInstance];
    NSError *error = nil;
    if (![session setCategory:AVAudioSessionCategoryPlayback error:&error] || ![session setActive:YES error:&error])
        qWarning("IosMediaSession: audio session: %s", error.localizedDescription.UTF8String);

    MPRemoteCommandCenter *center = [MPRemoteCommandCenter sharedCommandCenter];
    addCommand(center.playCommand, [](PlayerController &p) { if (!p.playing()) p.togglePlay(); });
    addCommand(center.pauseCommand, [](PlayerController &p) { if (p.playing()) p.togglePlay(); });
    addCommand(center.togglePlayPauseCommand, [](PlayerController &p) { p.togglePlay(); });
    addCommand(center.nextTrackCommand, [](PlayerController &p) { p.next(); });
    addCommand(center.previousTrackCommand, [](PlayerController &p) { p.previous(); });
    center.changePlaybackPositionCommand.enabled = YES;
    [center.changePlaybackPositionCommand addTargetWithHandler:^MPRemoteCommandHandlerStatus(MPRemoteCommandEvent *event) {
        const qint64 ms = qint64(static_cast<MPChangePlaybackPositionCommandEvent *>(event).positionTime * 1000);
        onPlayer([ms](PlayerController &p) { p.seek(ms); });
        return MPRemoteCommandHandlerStatusSuccess;
    }];

    connect(&player, &PlayerController::trackChanged, this, &IosMediaSession::publish);
    connect(&player, &PlayerController::playingChanged, this, &IosMediaSession::publish);
    connect(&player, &PlayerController::positionChanged, this, &IosMediaSession::checkSeek);
    publish();
}

void IosMediaSession::publish()
{
    MPNowPlayingInfoCenter *center = [MPNowPlayingInfoCenter defaultCenter];
    if (!m_player.hasTrack()) {
        center.nowPlayingInfo = nil;
        m_coverPath.clear();
        return;
    }
    m_publishedMs = m_player.positionMs();
    m_sincePublish.restart();

    NSMutableDictionary *info = [NSMutableDictionary dictionary];
    info[MPMediaItemPropertyTitle] = m_player.title().toNSString();
    info[MPMediaItemPropertyArtist] = m_player.artist().toNSString();
    info[MPMediaItemPropertyAlbumTitle] = m_player.album().toNSString();
    info[MPMediaItemPropertyPlaybackDuration] = @(m_player.durationMs() / 1000.0);
    info[MPNowPlayingInfoPropertyElapsedPlaybackTime] = @(m_publishedMs / 1000.0);
    // shortcut: the effects speed is ignored, so the lock screen drifts while it is not 100 %.
    info[MPNowPlayingInfoPropertyPlaybackRate] = @(m_player.playing() ? 1.0 : 0.0);

    // The cover is read once per track; later updates reuse the artwork already shown.
    const QString path = m_player.url().toLocalFile();
    MPMediaItemArtwork *artwork = center.nowPlayingInfo[MPMediaItemPropertyArtwork];
    if (path != m_coverPath) {
        m_coverPath = path;
        artwork = nil;
        const QByteArray bytes = TagReader::readCover(path);
        if (UIImage *image = [UIImage imageWithData:bytes.toNSData()]) {
            artwork = [[MPMediaItemArtwork alloc] initWithBoundsSize:image.size
                                                      requestHandler:^UIImage *(CGSize) { return image; }];
        }
    }
    if (artwork)
        info[MPMediaItemPropertyArtwork] = artwork;
    center.nowPlayingInfo = info;
}

// Only a jump (a seek) needs sending: while playing iOS advances the position on its own.
void IosMediaSession::checkSeek()
{
    const qint64 expected = m_publishedMs + (m_player.playing() ? m_sincePublish.elapsed() : 0);
    if (qAbs(m_player.positionMs() - expected) > 2000)
        publish();
}
