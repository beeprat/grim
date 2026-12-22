#pragma once

#include <QByteArray>
#include <QJsonObject>
#include <QString>

// Wi-Fi sync between grim. on a computer (server) and grim. on a phone (client), as in MiniMoon.
// The phone connects to the computer's address over TCP and sends frames: a 4-byte big-endian
// length, then that many bytes of JSON. Every command gets one JSON frame back: {"ok": true, ...}
// or {"error": "..."}; a "get" answer is followed by the file's raw bytes.
//   hello      -> {name, v, id, challenge}; since v3 the phone then proves it is paired, or nothing below answers:
//   auth {id, proof}      -> proof() of the pairing's token and this connection's challenge
//   pair {id, name, code} -> {token}: the code the computer shows, typed on the phone once
//                 shortcut: nothing is encrypted, so someone recording the Wi-Fi traffic still sees it; use TLS if
//                 that matters. Pairing keeps everyone else on the network out.
//   lyrics {p, text} -> {}: lyrics edited on the phone, saved as that .lrc
//   list       -> {files: [{p: relative path, s: size, m: mtime ms}]}
//   get {p}    -> {s, m} + s bytes of the file
//   meta {doc} -> {doc, eqPresets}: ratings, favorites, playlists (LibrarySidecar JSON plus core/PlaylistSync's
//                 ids and bases) and equalizer presets. The phone's changes go into the computer's, which answers
//                 with the result; without a doc nothing is merged (Prepare reads the playlists to choose from).
//   stats {doc} -> {doc}: listening history both ways (StatsDatabase export JSON as text); each side
//                 imports the other's, which skips plays it already has. Older computers answer an error.
//   done       ends the session
// The phone may send the next "get" before the current file arrives; the computer answers in order
// and reads no command while a file streams. Computers before 0.4.7 need one get at a time.
namespace WifiSyncProtocol {

inline constexpr quint16 kTcpPort = 52741;
// Discovery: the phone broadcasts kQuery to this UDP port; a computer that is serving answers the
// sender with announcement(its name). The sender of the answer is the address to connect to.
inline constexpr quint16 kUdpPort = 52742;
inline constexpr char kQuery[] = "grim-sync?";
inline constexpr quint32 kMaxFrame = 64 * 1024 * 1024; // the meta reply can be large, not more

QByteArray frame(const QJsonObject &message);
// A path sent by the other side, made safe to join to the music folder: forward slashes, no
// "..", no absolute or drive paths, no empty parts. Empty if it cannot be made safe.
QString safeRelativePath(const QString &path);
// Songs and their lyrics are synced; nothing else (covers, the sidecar, half-written files).
bool isSynced(const QString &relativePath);
// Whether the computer's copy should replace the phone's: missing, other size, or newer.
bool needsSend(qint64 size, qint64 mtimeMs, qint64 phoneSize, qint64 phoneMtimeMs);
QString proof(const QString &token, const QString &challenge);
QByteArray announcement(const QString &deviceName);
// The device name in an announcement; empty if it is not one.
QString announcedName(const QByteArray &datagram);

} // namespace WifiSyncProtocol
