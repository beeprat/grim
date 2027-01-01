# MusicPlayer

Native Windows (and Linux) music player shown as **grim.** (exe `GRIM.exe`). C++20, Qt 6 (>= 6.8), QML, CMake.
CMake target and QML module stay `MusicPlayer`. Settings page signature is a plain string, never `qsTr`.

- Display name via `QApplication::setApplicationDisplayName("grim.")`; User-Agent `GRIM/0.1`.
- Org/app name `grimPlayer`: QSettings `HKCU\Software\grimPlayer\grimPlayer`, data `%APPDATA%\grimPlayer\grimPlayer`,
  caches `%LOCALAPPDATA%\grimPlayer\grimPlayer\cache`. Before 2026-10 it was `MusicPlayer`; `core/UserDataMigration`
  moves that once at startup, never overwriting new data.

## Build

Toolchain: Qt `C:\Qt\6.10.3\msvc2022_64`, VS 2022 Build Tools (MSVC 14.44), Ninja (winget). Run from an x64 Native
Tools prompt or call `vcvars64.bat` first; put Ninja on PATH *before* vcvars (a later `set PATH=...;%PATH%` on the
same cmd line expands too early and drops the compiler).

```powershell
$env:CMAKE_PREFIX_PATH = "C:\Qt\6.10.3\msvc2022_64"
cmake --preset debug; cmake --build --preset debug   # build/debug, POST_BUILD runs windeployqt
ctest --test-dir build/debug --output-on-failure
```

Linux (Mint 22 / Ubuntu 24.04): Qt 6.10.3 from aqtinstall (`aqt install-qt linux desktop 6.10.3 linux_gcc_64 -O ~/Qt`),
plus `sudo apt install cmake ninja-build pkg-config libavformat-dev libavcodec-dev libswresample-dev libavutil-dev
libgl1-mesa-dev libxkbcommon-dev libxcb-cursor0` (without `libxcb-cursor0` the xcb platform plugin fails to load).

```bash
export CMAKE_PREFIX_PATH=~/Qt/6.10.3/gcc_64
cmake --preset debug && cmake --build --preset debug   # run ./build/debug/GRIM
QT_QPA_PLATFORM=offscreen ctest --test-dir build/debug --output-on-failure
```

Windows-only code (tray thumb buttons, MediaKeys, Media Foundation, Credential Manager, updater install) is checked only
by the Windows CI (`.github/workflows/windows.yml`); test it by hand on Windows before tagging a release.

- QTest exit code = failed test count. Warnings: run the test exe with `-o out.txt,txt` (`QWARN` lines).
- Always use the Ninja presets (clangd needs `build/debug/compile_commands.json`).
- MSVC: `/wd4702` on the app target only (qmlcachegen output triggers C4702 in Qt headers).

Distribution (`dist/`): release preset, copy `GRIM.exe` to `dist/GRIM/`, then
`windeployqt --release --qmldir qml --no-translations --no-opengl-sw --no-system-d3d-compiler dist/GRIM/GRIM.exe`.
Delete: `dxcompiler.dll`, `dxil.dll`, `qmltooling/`, `generic/`, SQL drivers except `qsqlite.dll`, Controls styles
Fusion/Imagine/Universal/FluentWinUI3/Windows (dirs + DLLs; keep Material and Basic),
`qml/QtQuick/{NativeStyle,Particles,LocalStorage,VectorImage,tooling}`, `qml/QtQml/XmlListModel`. Copy the CRT
app-locally (`msvcp140*.dll`, `vcruntime140*.dll` from `VC/Redist/MSVC/<ver>/x64/Microsoft.VC143.CRT`).
Pack `7z a -t7z -mx=9 -md=64m -ms=on GRIM-win64.7z GRIM`; check `dumpbin /dependents` and run with only System32 on
PATH. Installer: `makensis installer\grim.nsi` (per-user, `%LOCALAPPDATA%\Programs\grim`) -> `dist/grim-setup.exe`.
`installer/grim.iss` is the older Inno version. CI (`.github/workflows/windows.yml`, windows-2022) does all of this on every push and attaches the 7z and installer to `v*` tag releases. Bump the version in `CMakeLists.txt`, `grim.nsi` and `grim.iss`.

## Project structure

- `src/{controllers,core,models,providers,audio}`, `qml/{components,pages}`, `tests/tst_<class>.cpp` (one exe per
  class, `add_test`).
- No `.qrc`: `qt_add_qml_module` lists every QML file and QML-registered C++ source. Other C++ goes into the
  `musicplayer_core` static library so tests can link it.
- Generated `*_qmltyperegistrations.cpp` includes headers by bare name: each `src/` folder holding them must be in
  `target_include_directories(MusicPlayer ...)`. QML in `components/`/`pages/` needs `import MusicPlayer`.
- Do not edit generated files: `build/` (incl. `_deps/`), `compile_commands.json`, moc/qrc/rcc output,
  `*_qmltyperegistrations.cpp`, `*.qmltypes`, `qmldir`, `.qmlls.ini`, `.cache/`. `CMakeUserPresets.json` is per-developer.

## Rules

- MVC: C++ owns state and logic; QML only displays and forwards intent (view state only).
- `src/audio/` includes no Qt Quick/QML. DSP on the audio thread: no allocation, locks, signals or logging; parameters
  via atomics. Never call `AudioEngine` from more than one thread.
- Network: one shared `QNetworkAccessManager`, async only; `reply->deleteLater()` in `finished`.
- Naming: `PascalCase` types, `camelCase` functions, `m_`/`s_` members, `kPascalCase` constants; one class per file;
  `#pragma once`; includes own header, Qt, std, third-party; `QStringLiteral`/`u"..."_s`.
- Every QObject has a parent or smart-pointer owner; `deleteLater()`, no naked delete. Objects returned to QML without
  a parent become JS-owned.
- QML registration is declarative (`QML_ELEMENT`/`QML_SINGLETON`). `Q_PROPERTY` has `NOTIFY` (or `CONSTANT`) and
  `FINAL`; setters compare before emitting. Lists are `QAbstractListModel` with `roleNames()`.
- Main-owned singletons must NOT be default-constructible, or the QML engine builds a second instance instead of
  calling `create()`. They get `static T *create(QQmlEngine *, QJSEngine *)` returning the `main.cpp` instance with
  `CppOwnership`.
- Delegates use `required property`.
- Every dialog or modal popup darkens what is behind it: `Overlay.modal: Rectangle { color: Qt.rgba(0, 0, 0, 0.6) }`; on the desktop leave the title bar lit and usable (`PatchNotes.qml`).
- Desktop questions and notices use `ConfirmDialog.qml`.
- No tooltips anywhere (QML or tray), removed on request; `IconButton.tip` is only its `Accessible.name`.

## Pitfalls

- SQLite: `QSqlQuery::finish()` before `commit()` on any query that returned rows (PRAGMAs, `RETURNING`), or
  "SQL statements in progress". A null `QString` binds as `NULL`: use `COALESCE(?, '')`.
- QML bindings on `LibraryController.metaRevision` must keep the dependency: `metaRevision >= 0 ? rating(url) : 0`.
  The comma form `(metaRevision, rating(url))` loses it in compiled QML.
- Compare file URLs decoded and lower-cased (`decodeURIComponent(u.toString())`); models differ in encoding.
- The library grid and track list keep `model:` always bound, never by `visible` or view mode (re-attaching resets
  the scroll position and rebuilds every delegate).
- A nested layout inherits `fillWidth` from children: fixed side columns need `Layout.fillWidth: false` + `maximumWidth`.
- Material's highlighted `Button` always has white text; use `AccentButton.qml` on light accents.
- moc: a `#...` line inside a C++ raw string makes moc write an empty `.moc`. Build test input from normal literals.
- `qsTr()`/`tr()` take exactly one string literal (the extractor sees only the first part of `"a" + "b"`); use `.arg()`.
- Paths to TagLib/miniaudio/FFmpeg go through `QFileInfo::filesystemFilePath()`, never `toStdWString()`.
- `BusyIndicator`: bind `running`, then `visible: running`. Hidden with only `visible` bound, Material's keeps
  redrawing the window nonstop (over a CPU core, fixed after 0.5.9).
- Tray minimize: hide the window through a queued call; a synchronous hide during minimize is undone by Windows.
- Windows will not delete open files: `LibraryController::aboutToDelete` makes `PlayerController::releaseFiles`
  unload them first.

## Data files

- `stats.sqlite` (`core/StatsDatabase`): schema version in `PRAGMA user_version`; `migrate()` has one step list per
  version. To change it, bump `kSchemaVersion` and append a step; never edit a shipped step. `listened_ms` is
  wall-clock playing time; `counted` = 30 s, or half of a track under a minute. Sessions under 1 s are not stored.
  Export/import JSON `format: grim-stats` v2 (v1 still imports): each play also has `file`, its path inside the
  music folder, so exports move between systems; v1 paths are matched by their tail. Import skips plays with the
  same path + start time. `core/LibraryLocator` finds songs under another folder layout (stats import and sidecar);
  importing again moves plays that landed on missing files.
- `library.sqlite` (`core/LibraryDatabase`): ratings (0.5–5 in halves, `double`; the INTEGER column keeps halves as REAL), favorites, per-song volume adjustment in dB
  (`replaygain_db`, NULL = none; schema v3), playlists, keyed by absolute path with forward slashes. Playlist id 0 is
  the built-in Favorites list. Older builds refuse a newer schema (no ratings shown) rather than downgrade it.
- `<music folder>/.grim-library.json` (`core/LibrarySidecar`): the same meta and playlists keyed by path relative to
  the music folder, so a backup carries them to another machine. Read at start and on folder change (fills only what
  the DB lacks, never overwrites), rewritten 2 s after `metaChanged`/`playlistsChanged` and on quit. Audio files are
  never written. A song renamed or moved outside grim. loses its entry.
- `<music folder>/.grim-backup/grim-<date>.json` (`StatsController::backupTo`, desktop): a daily full export (plays,
  ratings, playlists, artist photos); seven kept plus the largest; Statistics' Import reads any of them.
- A playlist picture is framed in `ImageCropper.qml` (drag, zoom); `setImage`'s `crop` is in fractions of the picture,
  and only the cropped square is stored.
- `cache/library-index.bin` (`core/LibraryIndex`): bump `kVersion` when `Track` changes (`kOldestVersion` and later still load: tags re-read once, added dates kept).
- `cache/covers` (`core/CoverCache`: one JPEG (q80) per cover picture + size, `refs/<sha1 of path+mtime+size>` names the picture; `.nocover` = no cover, written only when the file opened (old `.none` markers are deleted on start); a folder without `refs/` has old per-track thumbnails, deleted on start), `cache/artist-photos` (YouTube Music header banners via its web API, Deezer as fallback; the old square `cache/artists` is deleted on start),
  `cache/lyrics` (LRCLIB; `.none` retried after 7 days). Network failures are never cached. Safe to delete.
- Key files (`core/KeyFile`, `key = value`, `#` comments): `lastfm.txt` (`api_key`, `shared_secret`), `discord.txt`
  (`application_id`, `imgur_client_id`; empty values fall back to `kDefaultApplicationId`/`kDefaultImgurClientId`).
- `scrobble-queue.json`, `imgur-covers.json`.
- Languages: built-in only, `resources/translations/<Language>.txt` (`"English" = "Translated";`, `core/StringsTranslator`) bundled as `:/translations`; Settings lists them after English (`ui/language`). New `qsTr` texts need a line in each file.
- QSettings: `player/volume|shuffle|repeat` and `player/last*` (queue, track, position) saved on quit and on
  `QGuiApplication::commitDataRequest` (Windows shutdown/logoff may kill the process before destructors run);
  `slskd/username|managedApiKey`, `slskd/downloadFormat`, `playback/crossfadeSeconds`, `library/*`,
  `layout/tree`. QML-side settings use QtCore `Settings` categories (`theme`, `effects`, `library`, `nowPlaying`).

## Audio

- `audio/AudioEngine`: miniaudio 0.11.25 (FetchContent, pinned URL + SHA-256; change both to upgrade), `ma_engine` +
  two `ma_sound` slots (current, fading/queued). Only `AudioEngine.cpp` includes `miniaudio.h`.
- Decoders: WAV/FLAC/MP3 via miniaudio; M4A/AAC via `AacSource` = `MfAudioSource` (Media Foundation) on Windows,
  `FfmpegAudioSource` on Linux. Decoding runs on the mixing thread (documented shortcut).
- Output device: rail button above Settings (`player/outputDevice`, name; empty or missing = system default). Switching reopens the `ma_engine` on its own `ma_context` and reloads the track at its position. `play()` restarts a device Windows stopped while idle. Windows: the engine runs on our own `ma_device` with miniaudio's stream routing off (it crashed on headphone unplug/plug); `PlayerController::reopenOutput` follows `QMediaDevices::audioOutputsChanged`.
- Engine volume = user slider; per-sound volume is the song's own dB value (right-click → "Volume adjustment…",
  dialog in `Main.qml`, ±20 dB, `core/ReplayGain::fromDb`), 1 without one. ReplayGain tags are not applied (removed
  on request); the dialog only shows the tag as a hint. A gapless track gets its gain when queued; `LibraryController::metaChanged` reapplies it.
- Equalizer (`audio/Equalizer`): 16 peaking biquads, 31 Hz–16 kHz 0.6 octave apart, ±12 dB, always on, first in
  `EffectsNode` (before the reverb). No preamp: while a band is boosted, peaks above 0.8 are soft-limited (tanh).
  Gains stored as JSON text in `effects/equalizerGains`.
- Effects: only in the popup by the volume, and applied only while Settings → Effects → "Show effects button" is
  on (`Effects.showInNowPlaying`). Speed (0.5–1.5, pitch follows) = `ma_sound_set_pitch`; Reverb (Freeverb) in a custom
  `EffectsNode`, which also does Mono (Settings → Playback, `player/mono`: both channels = their average, after the
  reverb). Speed slider: marks at 80 % / 120 %, snaps to them and to 100 % within 3 % while dragging; effect sliders
  step once per wheel notch. Gapless timing and Discord timestamps divide by the speed. Speed is stored under the old
  `effects/slowed`, `effects/slowedSpeed` keys. Pitch shift (SoundTouch) was removed on request.
- Android: `PlayerController::playAt` (no crossfade) opens the decoder (`AudioEngine::prepare`) and reads tags on a
  worker, then attaches on the GUI thread (`m_loadTicket` drops stale loads); the old track is unloaded, not paused
  (pausing stops the AAudio device, ~50 ms to restart). Old NDK codecs are freed on a detached thread.
- `PlayerController` polls every 200 ms (15 ms while an A-B loop is set); `positionChanged` fires once per second.
- Crossfade: only automatic track changes (not manual next/prev, repeat one, or tracks shorter than two fades).
- Gapless (crossfade off): 5 s before the end, `queueNext` schedules the next track with
  `ma_sound_set_start_time_in_pcm_frames`; pause/seek/load/repeat/crossfade/order changes drop it, re-queued when due.
- A-B loop (Ctrl+click/drag on `SeekBar`, Shift while dragging = 10x finer, time shown as m:ss.t; right-click clears;
  while dragging, playback follows: the start plays from it, the end plays its last second, m:ss.mmm rides above;
  Ctrl+drag on a marker of a complete loop moves it): gapless and crossfade are off inside it; a new track
  clears it; not persisted.

- Volume boost (Settings → Playback, `player/volumeBoost`): volume up to 200 %. The engine volume stops at 1; the rest
  is applied in `EffectsNode`, then `audio/Limiter.h` (Settings → Playback → Clean limiter, `player/cleanLimiter`, on by default: a stereo-linked peak limiter on everything; off: `Equalizer::softLimit` on the boost only). `SliderDot.qml` marks 100 % (volume, speed, reverb).
- Lyrics search (`core/LyricsSearch`): the library search (and the phone's) also matches a word or phrase (4+ letters, from the start of a word)
  in lyrics already local: sidecar, tag or LRCLIB cache. Read once per file on a worker; nothing is downloaded.

## Integrations

- "Run slskd for me" (`core/SlskdRunner`, owned by `SlskdController`): downloads slskd 0.26.2 (pinned URL + SHA-256
  per platform, win-x64/linux-x64; change version and hashes together) to `%LOCALAPPDATA%/grimPlayer/grimPlayer/slskd/
  <version>`, unpacks with `QZipReader` (Qt6::CorePrivate), runs it hidden with `--app-dir .../slskd/data` (never the
  user's own slskd folder; `APP_DIR` env is ignored) and settings as `SLSKD_*` env vars: 127.0.0.1:5031, no HTTPS,
  auth on with a random key (`slskd/managedApiKey`, cidr 127.0.0.1/32). Dies with grim. (job object / PDEATHSIG);
  unexpected exits retried 3 times. Login: `slskd/username`, password via `core/CredentialStore` (Credential Manager
  `grimPlayer/slskd-password`; Linux 0600 file). Settings → Soulseek is only that login; nothing runs until a
  username is set. Connecting to a slskd the user runs themselves was removed on request. The title bar's
  start/stop button (`managedRunning`) starts it; it never starts at launch (saves RAM). Saving the login or a Spotify download starts it.
- slskd (`core/SlskdClient`, API v0, `X-API-Key`, endpoints follow llehouerou/waves `client.go`): callbacks only on
  success, every failure once via `errorOccurred`. Status (`GET application`) is checked only at startup, after a
  failure and on click; no background polling. The API reports no local paths: find downloads by name under
  `directories.downloads` from `GET options`.
- Download import (`SlskdController::importToLibrary`, `core/DownloadTagger`): the title loses edition notes
  ("(Remastered 2009)", "[Deluxe Edition]", " - 2015 Remaster", "(50th Anniversary)": anniversary editions join the
  original album), and a leading track number leaves the file name (`cleanFileName`: only the tag's number or a
  zero-padded one, so "99 Problems" stays), as do trailing format/catalog tags (" - [ECLEC 22495] [CD]", "[FLAC]").
  `albumKey` also drops release extras ("(Super Deluxe Edition)", "[CD]", "LP", "Vinyl",
  "- Bonus Track Version", or such words trailing unbracketed) so those join the original album. If the library already has the album (same album and
  artist after `albumKey`/`artistKey`: case, "The ", punctuation and edition notes ignored), the file gets the folder
  most of those tracks are in, their most common artist / album name / year, and their most common cover, then moves
  there (`LibraryFiles::moveIntoFolder`); otherwise it goes in by its download folder as before. Library tracks come
  from `setLibraryTracks` (main.cpp).
- Edition notes never show: `TagReader::read` runs `DownloadTagger::cleanTitle` on every title and album name
  ("(Remastered 2009)", "[Deluxe Edition]", "(Special Edition)", "(50th Anniversary)"). The files keep their tags.
- Spotify import (`PlaylistsPage` → `SpotifyController`): `ImportPicker.qml` when songs are missing (left: cover, formats, playlist switch; right: search, sort, ticks, size,
  Download; per-song covers from Spotify oEmbed), one card otherwise (link, progress);
  at first only the link field (Enter imports, Escape or
  a click outside closes); the embed page is fetched once more on a network error (the first request after start
  often fails). Missing songs have checkboxes, all ticked after an import: "Download all", or "Download selected" once some are unticked
  (`downloadMissing(…, missingRows)`). Downloads go on with the popup closed: the import button turns into a progress
  ring (`SpotifyController::progress`: finished songs count whole, a download by its bytes). `Main.qml`'s toast shows each song added (`SlskdController::songAdded`) and the
  end of a Spotify batch.
- Library: albums sorted by genre show a grid of genre tiles (2×2 cover mosaic, `AlbumsModel::genres` `covers`);
  opening an artist (now playing, album page) clears the genre filter, so in genre sort it shows that artist's genres.
  The album page scrolls as one (all tracks listed, no inner scroll) and ends with "More by <artist>" (`AlbumsModel::albumsBy`, newest first, ignoring filters;
  the mouse wheel scrolls it sideways).
- A download whose album is not in the library goes to `<library>/<Artist>/<Album>` (`DownloadTagger::
  libraryFolderFor`, existing folders reused by artist/album key, "3. Album (1971)" folders included).
- Missing covers (`core/CoverFetcher`, Deezer `/search/album`, exact artistKey + albumKey match only, answers kept for
  the session): Soulseek imports with no cover in the file, folder or joined album get one before `trackImported`;
  "Find cover online" in the track menu adds it to songs that have none (`LibraryController::findCover`).
- Download conversion (`core/DownloadConverter`, owned by `SlskdController`, wraps `core/AudioConverter`): grim.'s own ffmpeg (`core/FfmpegInstaller`, Gyan essentials build
  pinned by SHA-256, Windows x64, only `ffmpeg.exe` + licence kept in `<AppLocalData>/ffmpeg/<version>`), else PATH.
  Missing ffmpeg: downloads wait, `SlskdController::ffmpegNeeded` opens one dialog (Main.qml) per batch; "Keep
  original" imports them unconverted and stops asking for the session. Writes `<name>.converting.<ext>` (skipped by scans),
  copies tags with TagLib, then renames. Original goes to the Recycle Bin.
- YouTube links (`core/YtDlp`, `SlskdController::downloadYoutube`): a YouTube link pasted in the Soulseek search box
  (works without slskd) downloads with yt-dlp as m4a (`bestaudio[ext=m4a]`, no re-encode when YouTube has AAC), artist
  from the metadata/uploader or an "Artist - Song" title, video notes ("(Official Video)") dropped, renamed to its title,
  then `importToLibrary` like a Soulseek download (folder, Deezer cover, toast). One at a time, queued. A
  `/playlist?list=` link is listed (`--flat-playlist`) and its videos queued in order; when the last is done
  The Playlists popup, and both fields once yt-dlp is there, instead list the link in
  `ImportPicker` (a single video too, `--no-playlist`, never made a playlist:
  `SpotifyController::listYoutube`, owned songs matched from video titles, per-song progress, Cancel
  stops yt-dlp); `youtubePlaylistDone` makes a grim. playlist (YouTube's name) of those that reached the library (main.cpp). A
  `watch?v=…&list=` link is one video. Also accepted by the Playlists page import popup. A download failing with HTTP 403 runs `yt-dlp --rm-cache-dir -U` and retries once. Missing yt-dlp
  or ffmpeg: `ytDlpNeeded` opens one dialog (Main.qml); Download fetches the latest release's `yt-dlp.exe` /
  `yt-dlp_linux` checked against its `SHA2-256SUMS` into `<AppLocalData>/yt-dlp` (else PATH), then ffmpeg where
  `FfmpegInstaller` can. Not on iOS (no QProcess). yt-dlp warns without a JS runtime (deno); audio still resolved in
  2026-12, but YouTube may start requiring it.
- deno (`YtDlp::installDeno`): yt-dlp needs a JavaScript runtime for YouTube; fetched (latest release, SHA-256 checked)
  into `<AppLocalData>/deno` in the same dialog, passed as `--js-runtimes`.
- FLAC quality: search results drop FLACs whose size/length is under 500 kbps (`Slskd::parseSearchResponses`).
  A finished FLAC is checked first (`SlskdController::checkFlac`, ffmpeg band levels 16.5–19 kHz vs 13–15.5 kHz,
  > 25 dB quieter = MP3 in FLAC; misses 256–320 kbps fakes): it goes to the Recycle Bin and, if started from the
  Soulseek page, another user's copy downloads (`findReplacement`, shared with the queue switch, max 3 switches).
- Queue switch: a Soulseek-page download queued at its uploader for 2 min moves to another user with a free slot
  (`checkWatched`/`switchSource`).
- Last.fm (`core/LastFmClient`): signature = md5 of sorted params (no `format`) + secret. Queue sent in batches of
  50, removed only once accepted, tried again every minute while any wait (offline); refused plays (older than about
  two weeks) are counted in Settings, on phones also a toast; errors -1, 4, 10, 11, 13, 16, 26, 29 keep it, 9 disconnects but keeps it, others
  drop the batch. Scrobble after 15 s of actual listening. The session key is in `core/CredentialStore`
  (`lastfm-session`); one left in QSettings by an older version moves there on start.
- Discord (`core/DiscordIpc`, no SDK): pipe `discord-ipc-0..9` (Unix socket in `$XDG_RUNTIME_DIR` on Linux), frames
  op + int32 LE length + JSON. Updates debounced 1.5 s. Covers uploaded to imgur, keyed by sha1 of the JPEG.
  The cover links to the GitHub page (`large_url`).
- Private session (title-bar lock, shown by Settings → Experimental, `PlayerController.privateSession`, not saved): no Discord presence, no Last.fm now-playing
  or scrobble, including a play it only partly covered. grim.'s own statistics still count it.
- Lyrics: a synced sidecar `.lrc` first, else the tag, else an unsynced sidecar, then cache, then LRCLIB (`/api/get`,
  then `/api/search`). `lyricIndex` updates only while the lyrics panel is visible (`PlayerController.lyricsShown`).
  The panel's pencil edits them (`lyricsText`/`saveLyrics`): Save writes only the sidecar `.lrc` (UTF-8), never the tag.
- Wi-Fi sync (`controllers/WifiSyncController`, `core/WifiSyncProtocol`, MiniMoon style): Settings → Sync to phone →
  "Let phones sync" (`sync/serve`) makes the computer serve its library on TCP 52741. A phone pairs
  once with the 6-digit code shown there (`pair` -> random token, `sync/pairedPhones` / `sync/pairTokens`; 5 wrong codes
  switch the code off until New code), then both prove they hold that token (HMAC) on every connection. Everything after `hello` is encrypted
  (`core/WifiSyncChannel`: Monocypher X25519 + XChaCha20-Poly1305, new keys per connection). Both sides need `v` 4; older
  ones are refused with a text telling them to update. The phone (More → Sync) saves the computer's address (`sync/host`); Prepare lists both sides and counts
  To Add/To Update/To Delete, Sync downloads (`.part.<ext>`, renamed, mtime kept), deletes phone songs/`.lrc` the computer
  lacks (never if its list is empty), merges ratings/favorites/playlists overwriting, swaps listening history both
  ways (`stats` command, StatsDatabase export/import, duplicates skipped), rescans. The `meta` reply also carries the computer's
  equalizer presets (`eqPresets`, merged into the phone's by name). The phone asks for files ahead. While syncing, `GrimSyncService` (foreground, wake + Wi-Fi lock) keeps it
  alive in the background, the tab bar shows a progress ring with the songs left, and a toast reports the end.
  "Music on this phone" (`sync/folders`, top-level folders, empty = all) limits what the phone keeps; songs outside
  it are deleted. Prepare also reports `bytesNeeded`/`bytesFree`; Sync refuses a plan that does not fit and deletes
  before downloading. The phone sends its own meta with `meta` (v2): the computer merges it without overwriting
  (new playlists, favorites, missing ratings), then replies. "Auto-sync while charging" (`sync/auto`) prepares and
  syncs every 15 min while the app runs, charging on Wi-Fi (`GrimSyncService.canAutoSync`; iPhone: `IosMediaSession::canAutoSync`); it never deletes songs, a
  notification (`deletesWaiting`; a toast on iPhone) asks the user to check them. Lyrics edited on the phone (`sync/editedLyrics`) go to the
  computer (`lyrics` command) before the files are compared. The notification shows
  "done / total" with a bar.
- Windows: the window's place and maximized state are kept (`window/placement`, `WindowFrame`); opened from
  the tray or the overlay tab, grim. returns to where it was minimized.
- Overlay (Windows, `GameOverlay.qml`, Settings → Playback, `overlay/enabled`, off by default): Ctrl+Shift+F8
  switches on a topmost window that takes no focus: a tab in a screen edge (`overlay`), which slides out from it on
  hover into the player; a click on it opens grim., a drag slides it along the nearest of the four edges, turning as the mouse changes edge (QML `overlay`
  settings `edge`, `along`, `screenName`). Minimizing grim. also brings the tab out, and the window coming back slides it in. Borderless games only.
  The drawer moves inside a fixed see-through window (resizing it stutters), masked by
  `SettingsController::clipWindow`. `MediaKeys` reads its keys and the media keys as Raw Input too, for games that switch hotkeys off.
- Media keys: `RegisterHotKey` (`controllers/MediaKeys`) on Windows, `controllers/Mpris` on Linux. `MediaKeys` also
  adds the taskbar thumbnail buttons (previous / play-pause / next, `ITaskbarList3`), re-added on every
  `TaskbarButtonCreated` (first show, back from the tray, Explorer restart); clicks arrive as `WM_COMMAND`.
- Single instance: `QLocalSocket`/`QLocalServer` named `grimPlayer-<user>`; a second start hands over its file
  argument and exits before touching data.
- Update check: `controllers/UpdateController` asks `api.github.com/repos/beeprat/grim/releases/latest` once at
  startup and compares its tag with `GRIM_VERSION` (= CMake `PROJECT_VERSION`, so bump that per release); a newer one
  shows a pill in the middle of `TitleBar.qml`. Clicking it (`install()`) downloads the release's `grim-setup.exe`
  (only from `github.com/beeprat/grim/releases/download/`, must start with `MZ`) to TEMP, runs it with `/S` and quits;
  `grim.nsi` waits up to 10 s for `GRIM.exe` to be deletable, replaces the folder and (silent only) starts the new
  version. Copies outside `%LOCALAPPDATA%\Programs\grim` (7z, Linux) and failed downloads open the release page.
  No signature check: the trust is the same as downloading from the repo by hand. Check failures are silent.

- Patch notes (`PatchNotes.qml`, `UpdateController::notes`): after an update, the GitHub release body of the installed
  tag, shown once (`update/notesSeen`); retried at the next start while offline or the release has no notes yet.
  Write the notes as `## date:`, `### SECTION:` and `- item` lines: the window parses exactly those.
- Spotify/YouTube matching (`Spotify::Matcher`): another length (15 s, YouTube 45 s) or a live/demo/remix marker on one
  side only means not owned, unless the album is the same. Owned songs can still be ticked and downloaded.

## UI
- Background: `core/WallpaperBlur` blurs and darkens on the CPU (640 px wide when blurred) and Main.qml only
  stretches the result: pictures via `image://wallpaper/<blur‰>/<url>`, videos (webm/mp4) via
  `providers/WallpaperVideo` (FFmpeg + libdav1d on Linux, Qt Multimedia on Windows; paused while the window is
  hidden). No GPU blur: it glitched on resize.
- Renaming (`core/FileOrganizer`, desktop only): a changed title renames the file (and `.lrc`), a changed album moves it
  to a folder of that name beside the old one; ratings, playlists, history, queue and "added" dates follow, and Undo
  moves it back. Only "Edit info" edits do this, never scans, cover changes or renumbering.
- Edit info (track menu): `core/TagEditor` writes title, artist, album artist, album, genre, year, track number,
  composer, label and the front cover; `LibraryController::writeTags` re-reads the files and bumps
  `CoverImageProvider`'s URL revision so QML drops cached covers.
- Library artist page: `artistFilter` set → photo header (`StatsController::artistImage`) with album count, plays
  and time listened (`artistStats`). Its pencil picks the photo's source (`changeArtistImage`: YouTube Music or
  Deezer, or the user's own file kept in AppData/artist-photos; Wi-Fi sync and backups carry the choices), kept per artist in QSettings `artistPhotos/<name>` so it survives clearing the cache. "Adjust picture" drags and zooms it on the banner (`artistFraming/<name>`: position and zoom, the file is untouched). `FramedImage.qml` shows it on the banner, the top-artist tile and the phone; backups and Wi-Fi sync carry it. The rail's Library button is Back while an album or artist is open.
- iPhone sync (Settings, Linux only, hidden until a code is typed; only its SHA-256 is in the source, unlocked
  until grim closes): `core/PhoneSync` mirrors songs and `.lrc` into MiniMoon's Documents mounted with `ifuse
  --documents com.plastaq.music1`. Names compared in NFC (iOS stores NFD); updated = size differs or the library
  file is newer. MiniMoon lists new files after it is restarted.

- `qml/Theme.qml` singleton: use `Theme.*`, never literal colors. Panels use `Theme.panel` (the card color, 72 %
  opaque when a background image is set); `Theme.card`/`Theme.window` stay opaque for popups and icon colors.
  `themes` are presets of background + accent indexes (append to `accents`/`backgrounds`, never reorder: the
  indexes are stored). Background image: `SettingsController::importBackground` copies it to
  `%APPDATA%/grimPlayer/grimPlayer/background-<ms>.<ext>`; `Main.qml`'s window background blurs it (`MultiEffect`, `Theme.backgroundBlur` 0..1 from the Blur slider; `Theme.backgroundFill` is the `Image.fillMode`:
  crop, fit or stretch). `Theme.panel` is see-through then: never overlap two panel-colored items (`tabBridge` in
  `PlaylistsPage` meets its row and the tracks card edge to edge).
- Popups live in the window overlay, outside the Ctrl+wheel zoom: give each `scale: Theme.uiScale`, a
  `transformOrigin` (`TopLeft` with `centerIn`, which already counts the scale) and opacity-only `enter`/`exit` (Material's default ones animate `scale`).
- Menus: `CompactMenu`/`CompactMenuItem`/`CompactComboBox` with `PopupBackground`. One `TrackContextMenu` in `Main`,
  opened via `ApplicationWindow.window.openTrackMenu([urls])`.
- Pages: 0 Library, 1 Playlists, 2 Statistics, 3 Soulseek, 4 Settings, 5 Home (start page, first rail button).
  Pages 1–4 are `LazyPage` loaders (built async 2 s after start). Home reloads only when its data changed. Home (`HomePage.qml`): greeting, "grim <version>" (`Qt.application.version`), count chips; album tiles show the "New" badge until opened; right-click opens the shared track menu, then rows (a divider line above each) Recently added (`AlbumsModel::recentlyAdded`, newest
  `Track::addedMs` first: when a scan or import first saw the file, kept in the library index; also the "Recently added" sort), Recently played / Most played (`StatsController::homeAlbums`), Favorites
  (`LibraryController::favoriteTracks`), Top rated (`AlbumsModel::topRated`), Never played (`StatsController::neverPlayed`: albums with no listening at
  all); a tile opens it in the Library, right-click opens the track menu (song, or the album's tracks).
- Statistics: range buttons set `StatsController::rangeDays` (7, 30, 90, 0 = all time; local-midnight start) for totals,
  lists, highlights and charts. Charts are QML Canvas: per-day bars (`dailyListening`, zero-filled, all time capped at
  365 days; hover names the day) and a genre pie (`genreShares`, top 7 + Other; genre comes from the library through
  `setGenreLookup` in main.cpp, since the stats DB has none). "Unknown" opens the library's no-genre entry, "Other" a menu of its genres (`genres` in its share). A genre opened from the pie remembers it (`LibraryPage.statsGenre`);
  clearing that genre chip returns to Statistics. Leaving the library for any page drops it. Home and Statistics scroll with `EdgeFade` like the library. Milestones card: one medal per set (`medalSets` in Main.qml:
  listening hours 24/50/100/150/250 via `allTimeListenedMs`, ignores the range; library songs
  100/250/500/1000/2000), showing the highest tier won;
  click lists every tier and its goal. Tier colors by rarity: `Theme.medalColors` (bronze .. diamond). New tiers toast once (`milestones/<set>` setting = tiers announced).
- "New" badge: every Soulseek import (`trackImported`) goes into `LibraryController`'s unseen set (`library/unseen`);
  the album grid badges albums holding one, and opening the album (`showAlbum`) marks them seen.
- Auto scan (desktop, `core/LibraryWatcher`): file changes under the music folders rescan 3 s after they settle.
  Windows uses one recursive change handle per folder (per-subfolder watches block renaming).
- Drag and drop (`Main.qml`, `core/DropImport`): songs or folders dropped on the window play, or are copied into
  the music folder by their tags (never moved or overwritten). The queue panel's Save makes a playlist of it.
- Collections (desktop, `LibraryController`, QSettings `library/collections` / `library/collection`): named sets of
  albums (`albumIdOf`) that narrow the Library's grid and track list (`LibraryModel::setOnly`). Search, Home,
  Statistics and playlists stay on all music. `CollectionDialog.qml` edits them; not backed up.
  Wi-Fi sync hands them to the phone, one way (untagged albums left out); its Albums page switches between them with
  a menu on its title (`CollectionFilterModel`, that grid only; `phone/collection`), never by setting the phone's `collection`, which would narrow every screen.
- Dragging a song row onto the queue button plays it next (`QueueDragHandler.qml`, not Qt's Drag).
- Sidebar buttons: hold one and drag to reorder (`Main.qml` `rail`, saved as `layoutSettings.rail`); "Reset panel
  layout" restores it.
- New playlist / Add songs: `NewPlaylistDialog.qml`, a popup over the player (desktop).
- Memory (`controllers/MemoryTrim`, Windows): empties the working set once, 10 s after the last input or song
  change; 5 s after minimize or hide it also collects QML garbage. The scene graph is kept: dropping it made restoring 10x slower. Cover decode sizes go in steps (`CoverArt.qml`).
- "Updated" badge: known files whose size or mtime changed in a scan (`ScanResult::updated`) go into
  `LibraryController`'s updated set (`library/updated`, never for unseen files); album tiles, Home tiles and track rows
  show it. Opening/playing marks them seen; the Library's Albums/Tracks buttons clear all (`clearUpdated`).
- Play queue (`QueuePanel.qml`, now-playing queue button): opens left of the now-playing card; now playing on top,
  then the first 200 of "Up next" (count and total over all, `LibraryController::durationOf`). Drag by the number
  (the list scrolls at its edges), Clear = `PlayerController::clearUpNext` (index bookkeeping in `core/QueueOrder.h`).
- Album page: clicking the cover opens it full size (`coverViewer` popup). Track menu "Use album cover" (shown only
  when a selected song's cover differs) writes the album's most common cover (`DownloadTagger::majorityCover`).
- Arranged panels (`Main.qml` + `core/PanelLayout`, `controllers/PanelArranger`; every page but Statistics and Settings): a tree of rows and
  columns in `layout/tree` (empty = classic pixel layout), so panels always fill the area and never overlap. Drag a panel
  to a side of another (insert), its centre (swap) or an outer edge (dock); drag a gap to resize. Panel components
  reshape to their own width/height (seek and volume turn upright). The sidebar sits on any edge (`layout/sidebar`, all pages).
- Debug builds: `GRIM_PROFILE=dev` runs a second copy beside the installed one, with its own settings, data and logins,
  and the media keys go to whichever copy
  starts first.
- Frameless window: `TitleBar.qml` (drag, buttons, slskd dot; `SlskdController::currentDownload` centered while Soulseek downloads, unless the update pill shows), `ResizeEdge.qml`; DWM rounded corners on Windows 11.
  The title bar is outside the Ctrl+wheel zoom area.
- Track order inside an album: disc, track number, file name (`albumOrderLess`). `LibraryModel::tracks()` stays in
  artist order (`AlbumsModel` and `findTrack` index into it).

## Linux

- Release AppImage built on GitHub Actions (`.github/workflows/linux-appimage.yml`, public repo `beeprat/grim`): Ubuntu 22.04,
  Qt 6.10.3, g++-12, static audio-only FFmpeg 7.1.2 (cached), tests offscreen, linuxdeploy -> `grim-x86_64.AppImage`.
  A `v*` tag publishes a release. Local Linux builds: see Build.
- The workflow copies Qt's `plugins/wayland-*` folders, or Qt Quick aborts on Wayland. Only `qsqlite` is kept.
- `main.cpp` loads Selawik fonts (`resources/fonts`) as the Segoe UI stand-in. Window corners stay square.

## Android (port in progress)

Toolchain (Windows): JDK 17 `%LOCALAPPDATA%\Programs\jdk-17.0.21.1+2`, SDK `%LOCALAPPDATA%\Android\Sdk`
(platform android-35, build-tools 35.0.0, NDK `27.2.12479018`), Qt kits `C:\Qt\6.10.3\android_x86_64` (emulator) and
`android_arm64_v8a` (phones), both with `qtmultimedia` (aqt `-m qtmultimedia`).

```bash
export JAVA_HOME="$LOCALAPPDATA/Programs/jdk-17.0.21.1+2" SDK="$LOCALAPPDATA/Android/Sdk"
/c/Qt/6.10.3/android_x86_64/bin/qt-cmake.bat -S . -B build/android-x86_64 -G Ninja -DCMAKE_BUILD_TYPE=Debug \
  -DQT_HOST_PATH=C:/Qt/6.10.3/msvc2022_64 -DANDROID_SDK_ROOT="$SDK" -DANDROID_NDK_ROOT="$SDK/ndk/27.2.12479018"
cmake --build build/android-x86_64 --target apk   # build/android-x86_64/android-build/MusicPlayer.apk
```

Emulator AVD `grim` (Pixel 7, android-35 google_apis x86_64; needs Windows Hypervisor Platform, now on):
`"$SDK/emulator/emulator.exe" -avd grim`, then `adb install -r <apk>`, launch with
`adb shell monkey -p io.github.beeprat.grim 1`, read `adb logcat`. Bash loops on `adb` need a timeout.

- `if(ANDROID)` in CMake: no D-Bus, no pkg-config FFmpeg, no Mpris, no tests (`return()` before them); background
  video via Qt Multimedia like Windows; permissions `READ_MEDIA_AUDIO` (+ `READ_EXTERNAL_STORAGE` max SDK 32).
  C++ guards use `Q_OS_ANDROID`. Tray, updater, slskd runner, FfmpegInstaller still compiled in (unused on Android).
- Live QML reload (debug only): `python scripts/qml-dev-server.py` (serves `qml/`, runs `adb reverse tcp:8000`),
  then start the app: `controllers/QmlDevReload` loads `PhoneMain.qml` from it and reloads the window when a file
  changes. Server off = compiled QML. Live: files loaded by URL (`PhoneMain`, `import "phone" as Phone`); types from
  `import MusicPlayer` stay compiled. C++ changes still need an APK rebuild.
- Playback notification: `controllers/AndroidMediaSession` (JNI) drives `android/src/io/github/beeprat/grim/GrimMedia.java`
  (MediaSession + MediaStyle notification, cover from the file's tag or cover.jpg) and `GrimMediaService` (foreground
  service while playing, so music survives in the background). Buttons, headset keys and system controls call the
  native `onCommand`/`onSeek`, queued to `PlayerController`. Java lives in `android/src` (`QT_ANDROID_PACKAGE_SOURCE_DIR`).
- Phone search (`PhoneSearch.qml`): the fields on Albums and Tracks only open it. `LibraryController::search` matches with
  `core/SearchQuery` (any word order; case, accents, punctuation ignored); opened results are the recents
  (`phone/recentSearches`, 20). "Show all" lists the songs as a normal track list, where they can be selected.
- Home screen widget: `GrimWidget.java` (`res/layout/widget.xml`), updated by `GrimMedia.publish`; with the app ended its
  buttons open the app.
- Phone backup: More → Settings → Back up / Restore, `StatsController::exportTo`/`importFrom` with a picked file
  (`content://` on Android; the music folder takes no .json there, so no daily backup).
- Back key: `AndroidMediaSession` catches the window's Close and calls `PhoneMain.handleBack()` (popups, pages, Home
  tab); at the root `GrimMedia.toBackground` hides the app instead of quitting, so music keeps playing. Android kills
  backgrounded apps without quitting: the last track and `QSettings` are saved whenever the app leaves the screen.
- `GrimMedia` also pauses on headphone unplug (`AUDIO_BECOMING_NOISY`), holds audio focus (pause for calls, resume
  after a short interruption) and asks for `POST_NOTIFICATIONS`.
- AAC/M4A on Android: `audio/NdkAudioSource` (NDK `AMediaExtractor` + `AMediaCodec`, links `mediandk`).
- Open: the app shows the splash then quits (`main() returned 0`, then a hwui SIGABRT at teardown). Untested fix
  attempt: `Main.qml` drops `FramelessWindowHint` and the 800x500 minimum on Android.
- Planned: a phone UI (new QML pages, bottom tabs, mini player, full-screen now playing), similar in layout to
  MiniMoon on iPhone; C++ controllers reused.
- Package id `io.github.beeprat.grim`, versionCode = major*10000 + minor*100 + patch (never change the id or lower the
  code: updates stop). Updates: `UpdateController` downloads the release's `grim.apk` to `<AppData>/updates` and opens it
  (Qt's `qtprovider` FileProvider, `REQUEST_INSTALL_PACKAGES`); the user confirms Android's prompt.
- Release key: `%USERPROFILE%\grim-release.jks` (alias `grim`, password in `grim-release-password.txt` next to it), never
  in the repo; CI (`.github/workflows/android.yml`) gets it from the secrets `ANDROID_KEYSTORE` (base64) and
  `ANDROID_KEYSTORE_PASSWORD`, builds a signed Release APK and attaches `grim.apk` to `v*` releases. Losing the key
  means users must uninstall (losing app data) to install a newer build. Local signed build: set
  `QT_ANDROID_KEYSTORE_PATH/ALIAS/STORE_PASS/KEY_PASS` and `-DQT_ANDROID_SIGN_APK=ON`.

## iOS (port planned, branch `ios`, worktree `C:\Users\sarke\grim-ios`)

Work on iOS only in this worktree (the Android session uses `C:\Users\sarke\musicplayer` on `android`); merge
`android`/`main` into `ios` from time to time. Goal: grim. on iPhone with the phone UI (`PhoneMain.qml`, `qml/phone/`).

There is no Mac. Plan:
1. Build on GitHub Actions `macos-latest` (free for the public repo): Qt 6.10.3 `ios` kit + host `macos` kit via
   aqtinstall (`-m qtmultimedia`), `qt-cmake -G Xcode`, unsigned build (`CODE_SIGNING_ALLOWED=NO`), zip
   `Payload/GRIM.app` into `grim.ipa`, upload as artifact; attach to `v*` releases. New `.github/workflows/ios.yml`,
   like `android.yml`.
2. Sign + install from Windows: xtool (in WSL), Sideloadly or AltStore with the user's Apple ID. A free Apple ID's
   apps expire after 7 days (max 3 sideloaded apps); a paid account (99 USD/yr) lasts a year. xtool alone cannot
   build grim.: it builds SwiftPM projects only, and Qt for iOS needs Xcode.

CMake/code work (mirror the `if(ANDROID)` pieces; C++ guards use `Q_OS_IOS`):
- `if(IOS)`: no D-Bus, no pkg-config FFmpeg, no Mpris, no tests; bundle id `io.github.beeprat.grim`; `Info.plist` with
  `UIFileSharingEnabled` + `LSSupportsOpeningDocumentsInPlace` (music copied into Documents via Files/Finder),
  `UIBackgroundModes: audio`, app icon (`ios/Assets.xcassets`, 1024 px star made by `resources/make_icon.ps1`).
- Qt on iOS is static: QML plugins come in through qmlimportscanner (automatic with `qt_add_qml_module`); check for
  missing ones at runtime.
- M4A/AAC: new `audio/AppleAudioSource` (AudioToolbox `ExtAudioFile`), like `NdkAudioSource`. miniaudio uses Core
  Audio; set the `AVAudioSession` category to playback (Objective-C++ `.mm`).
- Unused on iOS: tray, updater install (iOS forbids self-install: hide the pill), slskd runner, FfmpegInstaller,
  Discord IPC, MediaKeys. Lock screen / Control Center: `controllers/IosMediaSession.mm` (ARC;
  `MPNowPlayingInfoCenter` + `MPRemoteCommandCenter`, cover via `TagReader::readCover`), which also sets the
  `AVAudioSession` category to playback.
- Library folder = the app's Documents folder.
- Wi-Fi sync: needs `NSLocalNetworkUsageDescription`; UDP broadcast (Find) needs Apple's
  `com.apple.developer.networking.multicast` entitlement, so on iOS typing the host may be the only way.

## Planned

libebur128 (ReplayGain scan), via `find_package`/`FetchContent` when the feature lands.
