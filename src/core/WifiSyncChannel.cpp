#include "WifiSyncChannel.h"

#include <QMessageAuthenticationCode>
#include <QRandomGenerator>
#include <QtEndian>

namespace {

const quint8 *bytes(const QByteArray &data)
{
    return reinterpret_cast<const quint8 *>(data.constData());
}

quint8 *bytes(QByteArray &data)
{
    return reinterpret_cast<quint8 *>(data.data());
}

constexpr qsizetype kHeader = 4;

} // namespace

WifiSyncChannel::WifiSyncChannel()
{
    std::array<quint32, kKeySize / 4> random;
    QRandomGenerator::system()->fillRange(random.data(), qsizetype(random.size()));
    memcpy(m_secret.data(), random.data(), m_secret.size());
    crypto_wipe(random.data(), sizeof(random));
}

WifiSyncChannel::~WifiSyncChannel()
{
    crypto_wipe(m_secret.data(), m_secret.size());
    crypto_wipe(&m_out, sizeof(m_out));
    crypto_wipe(&m_in, sizeof(m_in));
}

QByteArray WifiSyncChannel::publicKey() const
{
    QByteArray key(kKeySize, Qt::Uninitialized);
    crypto_x25519_public_key(bytes(key), m_secret.data());
    return key;
}

bool WifiSyncChannel::start(const QByteArray &peerKey, bool isPhone)
{
    if (m_started || peerKey.size() != kKeySize)
        return false;
    QByteArray shared(kKeySize, Qt::Uninitialized);
    crypto_x25519(bytes(shared), m_secret.data(), bytes(peerKey));
    const QByteArray mine = publicKey();
    const QByteArray input = shared + (isPhone ? mine + peerKey : peerKey + mine);
    // To the computer, to the phone, the session: cut from separately labelled hashes.
    std::array<quint8, 2 * kKeySize> keys;
    const QByteArray keyInput = "grim-sync keys" + input;
    crypto_blake2b(keys.data(), keys.size(), bytes(keyInput), size_t(keyInput.size()));
    m_session.resize(kKeySize);
    const QByteArray sessionInput = "grim-sync session" + input;
    crypto_blake2b(bytes(m_session), size_t(m_session.size()), bytes(sessionInput), size_t(sessionInput.size()));
    // The keys are new for every connection and direction, so the nonce may start at zero.
    const std::array<quint8, 24> nonce{};
    crypto_aead_init_x(isPhone ? &m_out : &m_in, keys.data(), nonce.data());
    crypto_aead_init_x(isPhone ? &m_in : &m_out, keys.data() + kKeySize, nonce.data());
    crypto_wipe(keys.data(), keys.size());
    m_started = true;
    return true;
}

QByteArray WifiSyncChannel::seal(const QByteArray &plain)
{
    Q_ASSERT(m_started);
    const qsizetype records = (plain.size() + kMaxRecord - 1) / kMaxRecord;
    QByteArray wire(plain.size() + records * (kHeader + kMacSize), Qt::Uninitialized);
    quint8 *out = bytes(wire);
    for (qsizetype at = 0; at < plain.size(); at += kMaxRecord) {
        const qsizetype size = qMin(kMaxRecord, plain.size() - at);
        qToBigEndian<quint32>(quint32(size), out);
        crypto_aead_write(&m_out, out + kHeader, out + kHeader + size, nullptr, 0, bytes(plain) + at, size_t(size));
        out += kHeader + size + kMacSize;
    }
    return wire;
}

bool WifiSyncChannel::open(QByteArray &wire, QByteArray &plain)
{
    Q_ASSERT(m_started);
    qsizetype at = 0;
    while (wire.size() - at >= kHeader) {
        const qsizetype size = qFromBigEndian<quint32>(bytes(std::as_const(wire)) + at);
        if (size == 0 || size > kMaxRecord)
            return false;
        if (wire.size() - at < kHeader + size + kMacSize)
            break;
        const quint8 *cipher = bytes(std::as_const(wire)) + at + kHeader;
        const qsizetype end = plain.size();
        plain.resize(end + size);
        if (crypto_aead_read(&m_in, bytes(plain) + end, cipher + size, nullptr, 0, cipher, size_t(size)) != 0) {
            plain.resize(end);
            return false;
        }
        at += kHeader + size + kMacSize;
    }
    wire.remove(0, at);
    return true;
}

QString WifiSyncChannel::proof(const QString &token, bool ofPhone) const
{
    return QString::fromLatin1(QMessageAuthenticationCode::hash((ofPhone ? "phone" : "computer") + m_session,
                                                                token.toUtf8(), QCryptographicHash::Sha256).toHex());
}
