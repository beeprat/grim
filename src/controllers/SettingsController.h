#pragma once

#include "core/StringsTranslator.h"

#include <QObject>
#include <QString>
#include <QStringList>
#include <QUrl>
#include <QtQml/qqmlregistration.h>

#include <QPoint>
#include <QWindow>

class QJSEngine;
class QQmlEngine;

// App preferences shown on the Settings page, stored in QSettings.
// One instance, created in main.cpp before the QML engine.
class SettingsController : public QObject
{
    Q_OBJECT
    QML_ELEMENT
    QML_SINGLETON
    Q_PROPERTY(QString libraryFolder READ libraryFolder NOTIFY libraryFolderChanged FINAL)
    Q_PROPERTY(QVariantList extraFolders READ extraFolders NOTIFY extraFoldersChanged FINAL)
    Q_PROPERTY(bool startWithWindows READ startWithWindows WRITE setStartWithWindows NOTIFY startWithWindowsChanged FINAL)
    Q_PROPERTY(bool minimizeToTray READ minimizeToTray WRITE setMinimizeToTray NOTIFY minimizeToTrayChanged FINAL)
    // Translation file name without ".txt"; empty = English (the texts in the code).
    Q_PROPERTY(QString language READ language WRITE setLanguage NOTIFY languageChanged FINAL)
    // Built-in translations (resources/translations).
    Q_PROPERTY(QStringList languages READ languages NOTIFY languagesChanged FINAL)
    // Look up lyrics on lrclib.net for songs without them (sends artist, title, album, length).
    Q_PROPERTY(bool onlineLyrics READ onlineLyrics WRITE setOnlineLyrics NOTIFY onlineLyricsChanged FINAL)
    // Windows: Ctrl+Shift+F8 shows the song over a borderless game.
    Q_PROPERTY(bool gameOverlay READ gameOverlay WRITE setGameOverlay NOTIFY gameOverlayChanged FINAL)
    // Seconds the end of a track overlaps the next one; 0 = off.
    Q_PROPERTY(double crossfadeSeconds READ crossfadeSeconds WRITE setCrossfadeSeconds NOTIFY crossfadeSecondsChanged FINAL)
    // Disk space used by album cover thumbnails, artist photos and online lyrics, in bytes. Re-read on
    // refreshCacheSize() and after clearCache().
    Q_PROPERTY(qint64 cacheBytes READ cacheBytes NOTIFY cacheChanged FINAL)

public:
    // No default argument on purpose: a default-constructible QML_SINGLETON is built by the
    // QML engine itself instead of through create(), giving a second instance.
    explicit SettingsController(QObject *parent);
    ~SettingsController() override;

    static SettingsController *create(QQmlEngine *qmlEngine, QJSEngine *jsEngine);

    // Where the library is scanned from and converted downloads are moved to.
    // Defaults to the user's Music folder.
    QString libraryFolder() const;
    // Takes the file:// URL a QML FolderDialog returns.
    // Both return why a folder was refused, or "" when taken.
    Q_INVOKABLE QString setLibraryFolder(const QUrl &folderUrl);
    // More folders scanned into the library; sync never touches them. Each {path, enabled}.
    QVariantList extraFolders() const { return m_extraFolders; }
    QStringList enabledExtraFolders() const;
    Q_INVOKABLE QString addExtraFolder(const QUrl &folderUrl);
    Q_INVOKABLE void removeExtraFolder(int index);
    Q_INVOKABLE void setExtraFolderEnabled(int index, bool enabled);

    // Windows: grim. is in the user's Run key (read from there, so Task Manager's list and this agree).
    bool startWithWindows() const;
    void setStartWithWindows(bool enabled);
    bool minimizeToTray() const;
    void setMinimizeToTray(bool enabled);

    bool onlineLyrics() const;
    void setOnlineLyrics(bool enabled);
    bool gameOverlay() const;
    void setGameOverlay(bool enabled);

    // 0 (off) to 12 s, in tenths of a second.
    double crossfadeSeconds() const;
    void setCrossfadeSeconds(double seconds);

    QString language() const;
    void setLanguage(const QString &language);
    QStringList languages() const;

    qint64 cacheBytes() const;
    // The game overlay is a fixed-size see-through window: only this part of it is drawn and takes the mouse.
    Q_INVOKABLE void clipWindow(QWindow *window, int x, int y, int width, int height) const;
    // For dragging the overlay: positions local to a window jitter while the window itself moves.
    Q_INVOKABLE QPoint cursorPos() const;
    Q_INVOKABLE void refreshCacheSize();
    // Deletes the cached cover thumbnails, artist photos and online lyrics; they are rebuilt or
    // downloaded again when next needed. Covers and lyrics already in memory stay until restart.
    Q_INVOKABLE void clearCache();

    // Copies a picture into the data folder (background-<time>.<ext>, so a new one is never served from
    // the image cache) and removes the previous copies. Returns its file:// URL, or "" if it can't be read.
    // An empty URL only removes them (Settings → Appearance → Remove).
    Q_INVOKABLE QString importBackground(const QUrl &imageUrl);

signals:
    void libraryFolderChanged();
    void extraFoldersChanged();
    void startWithWindowsChanged();
    void minimizeToTrayChanged();
    void languageChanged();
    void onlineLyricsChanged();
    void gameOverlayChanged();
    void crossfadeSecondsChanged();
    void languagesChanged();
    void cacheChanged();
    // The installed translation changed; main.cpp calls QQmlEngine::retranslate().
    void translationApplied();

private:
    static inline SettingsController *s_instance = nullptr;

    void loadLanguages();
    void applyLanguage();

    void saveExtraFolders();

    QString m_libraryFolder;
    QVariantList m_extraFolders;
    qint64 m_cacheBytes = 0; // counted on a worker: walking every cache file froze the page for seconds
    bool m_minimizeToTray = false;
    bool m_onlineLyrics = true;
    bool m_gameOverlay = false;
    double m_crossfadeSeconds = 0;
    QString m_language;
    QStringList m_languages;
    StringsTranslator m_translator;
};
