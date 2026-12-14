#pragma once

#include <QJsonObject>
#include <QString>

class LibraryDatabase;
class QSettings;
struct Playlist;

// What Wi-Fi sync does with ratings, favorites and playlists on each side (the "meta" command).
// A playlist has the same uid on both. The phone remembers each one as the last sync left it (the "base": its
// change time and name) and sends that along, so the computer sees which side changed, and which side deleted,
// without comparing clocks: only when both changed the songs does the later change win.
// Computers and phones up to 0.5.0 know playlists by name only; their docs carry no "computerId".
namespace PlaylistSync {

// Settings. Lower-case names of playlists deleted here, for a device that goes by name; making one with that
// name again takes it off.
inline constexpr auto kDeletedKey = "sync/deletedPlaylists";
inline constexpr auto kDeletedAtKey = "sync/deletedPlaylistTimes"; // the same names -> ms since epoch
// Phone: uid -> base time of the synced playlists deleted here, until the computer has heard of it.
inline constexpr auto kDeletedIdsKey = "sync/deletedPlaylistIds";
// Phone: names of the playlists a computer that goes by name sent last (deleted there = deleted here).
inline constexpr auto kComputerPlaylistsKey = "sync/computerPlaylists";
inline constexpr auto kComputerIdKey = "sync/computerId"; // the library the bases are from

void markDeleted(QSettings &settings, const Playlist &playlist);
// Made, or brought back. False if the computer has already been told that this one was deleted.
bool unmarkDeleted(QSettings &settings, const Playlist &playlist);

// Computer: what it answers.
QJsonObject computerDoc(const LibraryDatabase &data, const QString &folder, const QSettings &settings);
// Computer: takes what the phone changed. True if anything changed here.
bool takePhone(LibraryDatabase &data, const QJsonObject &doc, const QString &folder, QSettings &settings);

// Phone: what it sends. For a computer that goes by name "deletedPlaylists" still has to be added.
QJsonObject phoneDoc(const LibraryDatabase &data, const QString &folder, const QSettings &settings);
// Phone: takes the computer's answer to `sent`. What changed here since `sent` was made stays.
bool takeComputer(LibraryDatabase &data, const QJsonObject &doc, const QJsonObject &sent, const QString &folder,
                  QSettings &settings);

// Equalizer presets (JSON [{name, gains}]) the same way: the phone's changes since `base` go into the computer's,
// deletes and renames too. A change beats a delete; changed on both sides, the phone's stays. Sorted by name.
QString mergePresets(const QString &computer, const QString &phone, const QString &base);

} // namespace PlaylistSync
