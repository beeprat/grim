#include "WifiSyncProtocol.h"

#include "core/LibraryFiles.h"

#include <QFileInfo>
#include <QJsonDocument>
#include <QMessageAuthenticationCode>
#include <QtEndian>

using namespace Qt::StringLiterals;

namespace WifiSyncProtocol {

QByteArray frame(const QJsonObject &message)
{
    const QByteArray json = QJsonDocument(message).toJson(QJsonDocument::Compact);
    QByteArray out(4, Qt::Uninitialized);
    qToBigEndian<quint32>(quint32(json.size()), out.data());
    return out + json;
}

QString safeRelativePath(const QString &path)
{
    QString p = path;
    p.replace(u'\\', u'/');
    if (p.startsWith(u'/') || p.contains(u':'))
        return {};
    const QStringList parts = p.split(u'/');
    for (const QString &part : parts)
        if (part.isEmpty() || part == "."_L1 || part == ".."_L1)
            return {};
    return p;
}

bool isSynced(const QString &relativePath)
{
    const QString name = QFileInfo(relativePath).fileName();
    if (name.startsWith(u'.') || name.contains(".converting."_L1) || name.contains(".part."_L1))
        return false;
    return LibraryFiles::isPlayable(name) || name.endsWith(".lrc"_L1, Qt::CaseInsensitive);
}

bool needsSend(qint64 size, qint64 mtimeMs, qint64 phoneSize, qint64 phoneMtimeMs)
{
    if (phoneSize < 0)
        return true;
    // File systems round times (FAT: 2 s), so only a clearly newer file counts.
    return size != phoneSize || mtimeMs > phoneMtimeMs + 2000;
}

QString proof(const QString &token, const QString &challenge)
{
    return QString::fromLatin1(
        QMessageAuthenticationCode::hash(challenge.toUtf8(), token.toUtf8(), QCryptographicHash::Sha256).toHex());
}

QByteArray announcement(const QString &deviceName)
{
    return "grim-sync\n" + deviceName.left(64).toUtf8();
}

QString announcedName(const QByteArray &datagram)
{
    if (!datagram.startsWith("grim-sync\n") || datagram.size() > 300)
        return {};
    const QString name = QString::fromUtf8(datagram.mid(10)).simplified();
    return name.isEmpty() ? QStringLiteral("Computer") : name;
}

} // namespace WifiSyncProtocol
