#pragma once

#include <QByteArray>
#include <QString>

#include <monocypher.h>

#include <array>

// The encryption of one Wi-Fi sync connection (WifiSyncProtocol), without the socket. Each side makes a new
// key pair per connection and sends the public half in the clear; from both, start() derives one key per
// direction. seal() turns bytes into records ([4-byte big-endian length][ciphertext][16-byte MAC]) and open()
// turns records back. A record changed, dropped, repeated or reordered on the way does not open.
class WifiSyncChannel
{
public:
    static constexpr int kKeySize = 32;
    static constexpr int kMacSize = 16;
    static constexpr qsizetype kMaxRecord = 64 * 1024; // of plain bytes

    WifiSyncChannel();
    ~WifiSyncChannel();
    Q_DISABLE_COPY_MOVE(WifiSyncChannel)

    QByteArray publicKey() const;
    // False: that is no key.
    bool start(const QByteArray &peerKey, bool isPhone);
    bool started() const { return m_started; }

    QByteArray seal(const QByteArray &plain);
    // Moves every whole record from `wire` to the end of `plain`. False: tampered with, hang up.
    bool open(QByteArray &wire, QByteArray &plain);

    // What only the owner of a pairing's token can say, and only on this connection: someone in the middle has
    // other keys, so it cannot be passed on. Each side's differs, so it cannot be sent back either.
    QString proof(const QString &token, bool ofPhone) const;

private:
    std::array<quint8, kKeySize> m_secret;
    crypto_aead_ctx m_out;
    crypto_aead_ctx m_in;
    QByteArray m_session; // a hash of both public keys and the shared secret
    bool m_started = false;
};
