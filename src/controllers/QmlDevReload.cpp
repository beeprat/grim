#include "QmlDevReload.h"

#include <QEventLoop>
#include <QGuiApplication>
#include <QNetworkAccessManager>
#include <QNetworkReply>
#include <QQmlApplicationEngine>
#include <QTimer>

QmlDevReload::QmlDevReload(QQmlApplicationEngine &engine, const QUrl &rootUrl, QObject *parent)
    : QObject(parent), m_engine(engine), m_rootUrl(rootUrl)
{
}

bool QmlDevReload::serverUp()
{
    QNetworkRequest request(m_rootUrl.resolved(QUrl(QStringLiteral("/rev"))));
    request.setTransferTimeout(1000);
    QNetworkReply *reply = m_engine.networkAccessManager()->get(request);
    QEventLoop loop; // debug-only startup check, so a short nested loop is fine
    connect(reply, &QNetworkReply::finished, &loop, &QEventLoop::quit);
    loop.exec();
    reply->deleteLater();
    if (reply->error() != QNetworkReply::NoError)
        return false;
    m_revision = reply->readAll();
    return true;
}

void QmlDevReload::start()
{
    // A QML error while editing must not end the app: keep running with no window until the next save.
    disconnect(&m_engine, &QQmlApplicationEngine::objectCreationFailed, nullptr, nullptr);
    QGuiApplication::setQuitOnLastWindowClosed(false);
    m_engine.load(m_rootUrl);
    auto *timer = new QTimer(this);
    connect(timer, &QTimer::timeout, this, &QmlDevReload::poll);
    timer->start(700);
}

void QmlDevReload::poll()
{
    if (m_polling)
        return;
    m_polling = true;
    QNetworkRequest request(m_rootUrl.resolved(QUrl(QStringLiteral("/rev"))));
    request.setTransferTimeout(2000);
    QNetworkReply *reply = m_engine.networkAccessManager()->get(request);
    connect(reply, &QNetworkReply::finished, this, [this, reply] {
        reply->deleteLater();
        m_polling = false;
        if (reply->error() != QNetworkReply::NoError)
            return; // server stopped: keep the current window
        const QByteArray revision = reply->readAll();
        if (revision != m_revision) {
            m_revision = revision;
            reload();
        }
    });
}

void QmlDevReload::reload()
{
    const QList<QObject *> roots = m_engine.rootObjects();
    for (QObject *root : roots)
        root->deleteLater();
    // After the old window is gone, so its types are released and re-fetched.
    QTimer::singleShot(0, this, [this] {
        m_engine.clearComponentCache();
        m_engine.load(m_rootUrl);
    });
}
