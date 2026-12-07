#include "providers/CoverImageProvider.h"

#include <QQuickTextureFactory>
#include <QRunnable>
#include <QUrl>

#include <atomic>

namespace {

std::atomic_int s_revision{0}; // appended as "?r=<n>" once a cover was edited

// One cover load. cancel() is ignored on purpose: skipping the work answered with an empty image, and a
// recycled tile asking for the same URL again could be handed that empty answer, which Qt Quick then kept
// for the URL (the album stayed blank until a rescan changed its URLs).
class CoverResponse : public QQuickImageResponse, public QRunnable
{
public:
    CoverResponse(CoverCache &cache, QString path, QSize size)
        : m_cache(cache), m_path(std::move(path)), m_size(size)
    {
        setAutoDelete(false); // Qt Quick deletes the response
    }

    void run() override
    {
        m_image = m_cache.load(m_path, m_size); // empty: the QML Image shows its placeholder
        emit finished();
    }
    QQuickTextureFactory *textureFactory() const override
    {
        return QQuickTextureFactory::textureFactoryForImage(m_image);
    }

private:
    CoverCache &m_cache;
    const QString m_path;
    const QSize m_size;
    QImage m_image;
};

} // namespace

CoverImageProvider::CoverImageProvider(const QString &cacheDirectory)
    // Small: Qt Quick keeps its own copy of every cover on screen, so this only has to bridge
    // scrolling back and forth. Older covers come back from the disk thumbnails, which decode fast.
    : m_cache(cacheDirectory, 32LL * 1024 * 1024)
{
    m_pool.setMaxThreadCount(qBound(2, QThread::idealThreadCount(), 6));
}

CoverImageProvider::~CoverImageProvider()
{
    m_pool.clear();
    m_pool.waitForDone(); // running loads use m_cache
}

QString CoverImageProvider::urlFor(const QString &filePath)
{
    const QString url = QStringLiteral("image://cover/") + QString::fromUtf8(QUrl::toPercentEncoding(filePath));
    const int revision = s_revision;
    return revision > 0 ? url + QStringLiteral("?r=") + QString::number(revision) : url;
}

void CoverImageProvider::bumpRevision()
{
    ++s_revision;
}

QQuickImageResponse *CoverImageProvider::requestImageResponse(const QString &id, const QSize &requestedSize)
{
    // The path is percent-encoded, so a "?" can only start the revision.
    auto *response = new CoverResponse(m_cache, QUrl::fromPercentEncoding(id.section(u'?', 0, 0).toUtf8()),
                                       requestedSize);
    m_pool.start(response);
    return response;
}
