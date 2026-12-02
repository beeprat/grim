#pragma once

#include <QObject>
#include <QUrl>

class QQmlApplicationEngine;

// Debug-only live QML reload (Android): loads the root QML from scripts/qml-dev-server.py on the PC (reached via
// `adb reverse`) and reloads the window whenever the server reports changed files.
class QmlDevReload : public QObject
{
    Q_OBJECT

public:
    QmlDevReload(QQmlApplicationEngine &engine, const QUrl &rootUrl, QObject *parent);

    // Blocks up to a second: true if the dev server answered (then call start()).
    bool serverUp();
    void start();

private:
    void poll();
    void reload();

    QQmlApplicationEngine &m_engine;
    QUrl m_rootUrl;
    QByteArray m_revision;
    bool m_polling = false;
};
