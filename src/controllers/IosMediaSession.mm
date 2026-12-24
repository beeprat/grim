#include "controllers/IosMediaSession.h"

#include "controllers/PlayerController.h"
#include "core/TagReader.h"

#include <QNetworkInterface>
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
    UIDevice.currentDevice.batteryMonitoringEnabled = YES; // canAutoSync; the state is unknown right after this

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

    // A call, Siri or another app's sound: iOS silences grim and switches its session off without the player
    // knowing, so the lock screen kept saying "playing".
    [[NSNotificationCenter defaultCenter]
        addObserverForName:AVAudioSessionInterruptionNotification object:session queue:[NSOperationQueue mainQueue]
                usingBlock:^(NSNotification *note) {
        static bool resume = false; // only what the interruption paused starts again
        const NSUInteger type = [note.userInfo[AVAudioSessionInterruptionTypeKey] unsignedIntegerValue];
        const NSUInteger options = [note.userInfo[AVAudioSessionInterruptionOptionKey] unsignedIntegerValue];
        if (type == AVAudioSessionInterruptionTypeBegan) {
            onPlayer([](PlayerController &p) {
                resume = p.playing();
                if (resume)
                    p.togglePlay();
            });
        } else {
            const bool allowed = options & AVAudioSessionInterruptionOptionShouldResume;
            onPlayer([allowed](PlayerController &p) {
                if (resume && allowed && !p.playing())
                    p.togglePlay();
                resume = false;
            });
        }
    }];
    // Headphones unplugged or Bluetooth gone: pause instead of playing out loud (as on Android).
    [[NSNotificationCenter defaultCenter]
        addObserverForName:AVAudioSessionRouteChangeNotification object:session queue:[NSOperationQueue mainQueue]
                usingBlock:^(NSNotification *note) {
        if ([note.userInfo[AVAudioSessionRouteChangeReasonKey] unsignedIntegerValue]
            == AVAudioSessionRouteChangeReasonOldDeviceUnavailable)
            onPlayer([](PlayerController &p) { if (p.playing()) p.togglePlay(); });
    }];
    connect(&player, &PlayerController::aboutToPlay, this, [] {
        NSError *failure = nil;
        if (![[AVAudioSession sharedInstance] setActive:YES error:&failure])
            qWarning("IosMediaSession: audio session: %s", failure.localizedDescription.UTF8String);
    });

    connect(&player, &PlayerController::trackChanged, this, &IosMediaSession::publish);
    connect(&player, &PlayerController::playingChanged, this, &IosMediaSession::publish);
    connect(&player, &PlayerController::effectsChanged, this, &IosMediaSession::publish); // the speed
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
    info[MPNowPlayingInfoPropertyPlaybackRate] = @(m_player.playing() ? m_player.speed() : 0.0);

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
    const qint64 expected = m_publishedMs + (m_player.playing() ? qint64(m_sincePublish.elapsed() * m_player.speed()) : 0);
    if (qAbs(m_player.positionMs() - expected) > 2000)
        publish();
}

bool IosMediaSession::canAutoSync()
{
    const UIDeviceBatteryState battery = UIDevice.currentDevice.batteryState;
    if (battery != UIDeviceBatteryStateCharging && battery != UIDeviceBatteryStateFull)
        return false;
    const QNetworkInterface wifi = QNetworkInterface::interfaceFromName(QStringLiteral("en0")); // Wi-Fi on every iPhone
    if (!wifi.flags().testFlags(QNetworkInterface::IsUp | QNetworkInterface::IsRunning))
        return false;
    for (const QNetworkAddressEntry &entry : wifi.addressEntries())
        if (entry.ip().protocol() == QAbstractSocket::IPv4Protocol)
            return true;
    return false;
}
