#pragma once

#include "core/CoverCache.h"

#include <QQuickAsyncImageProvider>
#include <QThreadPool>

// Serves album art as image://cover/<percent-encoded file path>: the embedded
// picture, or else a cover/folder image next to the file. Loads on its own thread pool, several
// covers at once (a plain QQuickImageProvider gets one loader thread, so a fast scroll through a
// big library queued them up); CoverCache keeps scaled covers on disk (and the most recent
// 32 MB in memory), so scrolling the library does not re-read tags or decode full-size art.
class CoverImageProvider : public QQuickAsyncImageProvider
{
public:
    explicit CoverImageProvider(const QString &cacheDirectory);
    ~CoverImageProvider() override;

    // The image:// URL for a file's cover, for QML Image.source.
    static QString urlFor(const QString &filePath);
    // Changes every urlFor() result, so QML's image cache drops covers after a tag edit.
    static void bumpRevision();

    QQuickImageResponse *requestImageResponse(const QString &id, const QSize &requestedSize) override;

private:
    CoverCache m_cache;
    QThreadPool m_pool;
};
