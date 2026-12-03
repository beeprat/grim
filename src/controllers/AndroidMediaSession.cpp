#include "AndroidMediaSession.h"

#include <QCoreApplication>
#include <QEvent>
#include <QVariant>
#include <QQuickWindow>
#include <QJniEnvironment>
#include <QJniObject>
#include <QPointer>

#include "PlayerController.h"

namespace {

constexpr auto kClass = "io/github/beeprat/grim/GrimMedia";
// GrimMedia.COMMAND_*
constexpr int kPlay = 0, kPause = 1, kNext = 2, kPrevious = 3, kShuffle = 4, kRepeat = 5;

QPointer<PlayerController> s_player;

// Called on Android's main thread: hand over to the player's (Qt main) thread.
void JNICALL onCommand(JNIEnv *, jclass, jint command)
{
    QMetaObject::invokeMethod(s_player, [command] {
        if (!s_player)
            return;
        switch (command) {
        case kPlay: if (!s_player->playing()) s_player->togglePlay(); break;
        case kPause: if (s_player->playing()) s_player->togglePlay(); break;
        case kNext: s_player->next(); break;
        case kPrevious: s_player->previous(); break;
        case kShuffle: s_player->setShuffle(!s_player->shuffle()); break;
        case kRepeat:
            s_player->setRepeat(PlayerController::Repeat((s_player->repeat() + 1) % 3)); // off, all, one
            break;
        }
    }, Qt::QueuedConnection);
}

void JNICALL onSeek(JNIEnv *, jclass, jlong positionMs)
{
    QMetaObject::invokeMethod(s_player, [positionMs] {
        if (s_player)
            s_player->seek(positionMs);
    }, Qt::QueuedConnection);
}

QJniObject context()
{
    return QJniObject(QNativeInterface::QAndroidApplication::context());
}

} // namespace

AndroidMediaSession::AndroidMediaSession(PlayerController &player, QObject *parent)
    : QObject(parent)
    , m_player(player)
{
    s_player = &player;
    const JNINativeMethod methods[] = {
        {"onCommand", "(I)V", reinterpret_cast<void *>(onCommand)},
        {"onSeek", "(J)V", reinterpret_cast<void *>(onSeek)},
    };
    QJniEnvironment().registerNativeMethods(kClass, methods, 2);

    connect(&player, &PlayerController::trackChanged, this, &AndroidMediaSession::publish);
    connect(&player, &PlayerController::playingChanged, this, &AndroidMediaSession::publish);
    connect(&player, &PlayerController::shuffleChanged, this, &AndroidMediaSession::publish);
    connect(&player, &PlayerController::repeatChanged, this, &AndroidMediaSession::publish);
    connect(&player, &PlayerController::positionChanged, this, &AndroidMediaSession::checkSeek);
    if (player.hasTrack())
        publish();
    QCoreApplication::instance()->installEventFilter(this);
}

bool AndroidMediaSession::eventFilter(QObject *watched, QEvent *event)
{
    if (event->type() != QEvent::Close || !qobject_cast<QQuickWindow *>(watched))
        return false;
    QVariant handled; // a QML function returns a QVariant
    QMetaObject::invokeMethod(watched, "handleBack", Q_RETURN_ARG(QVariant, handled));
    if (!handled.toBool())
        QJniObject::callStaticMethod<void>(kClass, "toBackground", "(Landroid/content/Context;)V", context().object());
    event->ignore();
    return true;
}

void AndroidMediaSession::publish()
{
    if (!m_player.hasTrack()) {
        QJniObject::callStaticMethod<void>(kClass, "stop", "(Landroid/content/Context;)V", context().object());
        return;
    }
    m_publishedMs = m_player.positionMs();
    m_sincePublish.start();
    QJniObject::callStaticMethod<void>(
        kClass, "update",
        "(Landroid/content/Context;Ljava/lang/String;Ljava/lang/String;Ljava/lang/String;Ljava/lang/String;ZJJZI)V",
        context().object(), QJniObject::fromString(m_player.title()).object<jstring>(),
        QJniObject::fromString(m_player.artist()).object<jstring>(),
        QJniObject::fromString(m_player.album()).object<jstring>(),
        QJniObject::fromString(m_player.url().toLocalFile()).object<jstring>(), jboolean(m_player.playing()),
        jlong(m_player.durationMs()), jlong(m_publishedMs),
        jboolean(m_player.shuffle()), jint(m_player.repeat()));
}

// Only a jump (a seek) needs sending: while playing Android advances the position on its own.
void AndroidMediaSession::checkSeek()
{
    const qint64 expected = m_publishedMs + (m_player.playing() ? m_sincePublish.elapsed() : 0);
    if (qAbs(m_player.positionMs() - expected) > 2000)
        publish();
}
