cmake_minimum_required(VERSION 3.22)

project(MusicPlayer VERSION 0.6.1 LANGUAGES C CXX)

set(CMAKE_CXX_STANDARD 20)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
# For clangd. Only Ninja/Makefile generators emit it; see CMakePresets.json.
set(CMAKE_EXPORT_COMPILE_COMMANDS ON)

find_package(Qt6 6.8 REQUIRED COMPONENTS Quick Sql Network Concurrent Widgets Test CorePrivate)
# Android and iOS: no D-Bus, no system FFmpeg (AAC/M4A through the platform, see AacSource.h).
if(NOT WIN32 AND NOT ANDROID AND NOT IOS)
    # Linux: MPRIS / file manager over D-Bus, AAC/M4A decoding with FFmpeg's libraries.
    find_package(Qt6 REQUIRED COMPONENTS DBus)
    find_package(PkgConfig REQUIRED)
    # Order matters for the static FFmpeg CI builds: each library before the ones it uses.
    pkg_check_modules(FFMPEG REQUIRED IMPORTED_TARGET libavformat libavcodec libswresample libavutil)
    # A static FFmpeg (the AppImage CI) also needs the libraries it uses itself, such as dav1d.
    option(GRIM_STATIC_FFMPEG "FFmpeg is linked statically" OFF)
    if(GRIM_STATIC_FFMPEG)
        target_link_libraries(PkgConfig::FFMPEG INTERFACE ${FFMPEG_STATIC_LDFLAGS})
    endif()
    find_package(Threads REQUIRED)
endif()
qt_standard_project_setup(REQUIRES 6.8)

# Strict warnings for our own targets only; third-party code keeps its defaults.
add_library(musicplayer_warnings INTERFACE)
if(MSVC)
    target_compile_options(musicplayer_warnings INTERFACE /W4 /permissive- /utf-8)
else()
    target_compile_options(musicplayer_warnings INTERFACE -Wall -Wextra -Wpedantic)
endif()

# miniaudio: audio decoding (WAV/FLAC/MP3) and WASAPI output. Only miniaudio.c is
# compiled; upstream's CMakeLists (extra nodes, Vorbis/Opus probing) is skipped.
include(FetchContent)
FetchContent_Declare(miniaudio
    URL https://github.com/mackron/miniaudio/archive/refs/tags/0.11.25.tar.gz
    URL_HASH SHA256=b900edcffe979816e2560a0580b9b1216d674b4f17fbadeca8f777a7f8ab0274
    SOURCE_SUBDIR do-not-add-subdirectory
    DOWNLOAD_EXTRACT_TIMESTAMP TRUE
)
FetchContent_MakeAvailable(miniaudio)
add_library(miniaudio STATIC ${miniaudio_SOURCE_DIR}/miniaudio.c)
target_include_directories(miniaudio SYSTEM PUBLIC ${miniaudio_SOURCE_DIR})
if(IOS)
    # miniaudio's Core Audio backend uses AVFoundation (AVAudioSession) on iOS: Objective-C only.
    enable_language(OBJC OBJCXX) # OBJCXX: controllers/IosMediaSession.mm
    set_source_files_properties(${miniaudio_SOURCE_DIR}/miniaudio.c PROPERTIES LANGUAGE OBJC)
    target_link_libraries(miniaudio PUBLIC "-framework AVFoundation" "-framework AudioToolbox" "-framework CoreAudio"
                                           "-framework CoreFoundation" "-framework Foundation")
endif()

# Monocypher: encryption of the Wi-Fi sync (core/WifiSyncChannel). One C file; TLS would need certificates.
FetchContent_Declare(monocypher
    URL https://monocypher.org/download/monocypher-4.0.3.tar.gz
    URL_HASH SHA256=8cc9bc341a66249016db9bd70e9142d8d0aef9945973744b1ac05dbc55d8ee66
    SOURCE_SUBDIR do-not-add-subdirectory
    DOWNLOAD_EXTRACT_TIMESTAMP TRUE
)
FetchContent_MakeAvailable(monocypher)
add_library(monocypher STATIC ${monocypher_SOURCE_DIR}/src/monocypher.c)
target_include_directories(monocypher SYSTEM PUBLIC ${monocypher_SOURCE_DIR}/src)
if(NOT MSVC)
    target_compile_options(monocypher PRIVATE -O2) # debug builds sync whole libraries too
endif()

# TagLib: title/artist/album/duration. Static; the release tarball bundles utfcpp.
# No zlib: only needed for rare compressed ID3v2 frames.
set(BUILD_SHARED_LIBS OFF)
set(BUILD_BINDINGS OFF)
set(WITH_ZLIB OFF)
set(BUILD_TESTING OFF) # TagLib's own CppUnit tests; ours use enable_testing() directly
FetchContent_Declare(taglib
    URL https://github.com/taglib/taglib/releases/download/v2.3.2/taglib-2.3.2.tar.gz
    URL_HASH SHA256=3ca2d8afaa7f1cf7f6ed10e511ebc368bfacd6dcaa3dbfa690b89e502e8963dc
    DOWNLOAD_EXTRACT_TIMESTAMP TRUE
)
FetchContent_MakeAvailable(taglib)
# The 'tag' target only exports include dirs for installed builds, not the build tree.
target_include_directories(tag SYSTEM INTERFACE
    $<BUILD_INTERFACE:${taglib_SOURCE_DIR}/taglib>
    $<BUILD_INTERFACE:${taglib_SOURCE_DIR}/taglib/toolkit>
    $<BUILD_INTERFACE:${taglib_BINARY_DIR}>)

# Non-UI code (core, models, audio). Shared by the app and the tests.
add_library(musicplayer_core STATIC
    src/models/Track.h
    src/core/StatsDatabase.h
    src/core/StatsDatabase.cpp
    src/core/StringsTranslator.h
    src/core/StringsTranslator.cpp
    src/core/TagReader.h
    src/core/TagReader.cpp
    src/core/SlskdClient.h
    src/core/SlskdClient.cpp
    src/core/AudioConverter.h
    src/core/AudioConverter.cpp
    src/core/DownloadConverter.h
    src/core/DownloadConverter.cpp
    src/core/FfmpegInstaller.h
    src/core/FfmpegInstaller.cpp
    src/core/YtDlp.h
    src/core/YtDlp.cpp
    src/core/LibrarySidecar.h
    src/core/LibrarySidecar.cpp
    src/core/PlaylistSync.h
    src/core/PlaylistSync.cpp
    src/core/CoverFetcher.h
    src/core/CoverFetcher.cpp
    src/core/CoverCache.h
    src/core/CoverCache.cpp
    src/core/LibraryDatabase.h
    src/core/LibraryDatabase.cpp
    src/core/FileOrganizer.h
    src/core/FileOrganizer.cpp
    src/core/LibraryFiles.h
    src/core/LibraryFiles.cpp
    src/core/LibraryIndex.h
    src/core/LibraryIndex.cpp
    src/core/LibraryWatcher.h
    src/core/LibraryWatcher.cpp
    src/core/DropImport.h
    src/core/DropImport.cpp
    src/core/UserDataMigration.h
    src/core/UserDataMigration.cpp
    src/core/KeyFile.h
    src/core/KeyFile.cpp
    src/core/Lyrics.h
    src/core/Lyrics.cpp
    src/core/LyricsSearch.h
    src/core/LyricsSearch.cpp
    src/core/ReplayGain.h
    src/core/ReplayGain.cpp
    src/core/UpdateCheck.h
    src/core/UpdateCheck.cpp
    src/core/LyricsFetcher.h
    src/core/LyricsFetcher.cpp
    src/core/ArtistImageFetcher.h
    src/core/ArtistImageFetcher.cpp
    src/core/TrackPicker.h
    src/core/TrackPicker.cpp
    src/core/SpotifyMatch.h
    src/core/SpotifyMatch.cpp
    src/core/LastFmClient.h
    src/core/LastFmClient.cpp
    src/core/DiscordIpc.h
    src/core/DiscordIpc.cpp
    src/core/ImgurUploader.h
    src/core/ImgurUploader.cpp
    src/core/SlskdRunner.h
    src/core/SlskdRunner.cpp
    src/core/CredentialStore.h
    src/core/DownloadTagger.h
    src/core/DownloadTagger.cpp
    src/core/CredentialStore.cpp
    src/core/WallpaperBlur.h
    src/core/WallpaperBlur.cpp
    src/core/PhoneSync.h
    src/core/PhoneSync.cpp
    src/core/WifiSyncProtocol.h
    src/core/WifiSyncProtocol.cpp
    src/core/WifiSyncChannel.h
    src/core/WifiSyncChannel.cpp
    src/core/LibraryCheck.h
    src/core/LibraryCheck.cpp
    src/core/PanelLayout.h
    src/core/PanelLayout.cpp
    src/core/SearchQuery.h
    src/core/SearchQuery.cpp
    src/core/TagEditor.h
    src/core/TagEditor.cpp
    src/audio/AudioEngine.h
    src/audio/AudioEngine.cpp
    src/audio/AacSource.h
    src/audio/Reverb.h
    src/audio/Reverb.cpp
    src/audio/Equalizer.h
    src/audio/Limiter.h
    src/audio/Equalizer.cpp
)
target_include_directories(musicplayer_core PUBLIC src)
# windows.h (pulled in by Media Foundation) otherwise defines min/max macros.
target_compile_definitions(musicplayer_core PRIVATE NOMINMAX WIN32_LEAN_AND_MEAN)
target_link_libraries(musicplayer_core
    PUBLIC Qt6::Core Qt6::Gui Qt6::Sql Qt6::Network
    PUBLIC miniaudio # AacSource.h exposes ma_data_source
    PUBLIC monocypher # WifiSyncChannel.h holds its state
    PRIVATE tag musicplayer_warnings
    PRIVATE Qt6::CorePrivate) # QZipReader unpacks the slskd and ffmpeg downloads
# AAC/M4A decoding: Media Foundation on Windows, FFmpeg elsewhere (picked in AacSource.h).
if(WIN32)
    target_sources(musicplayer_core PRIVATE src/audio/MfAudioSource.h src/audio/MfAudioSource.cpp)
    target_link_libraries(musicplayer_core PRIVATE mfplat mfreadwrite mfuuid advapi32) # advapi32: Credential Manager
elseif(IOS)
    target_sources(musicplayer_core PRIVATE src/audio/AppleAudioSource.h src/audio/AppleAudioSource.cpp)
    target_link_libraries(musicplayer_core PRIVATE "-framework AudioToolbox" "-framework CoreFoundation")
elseif(NOT ANDROID)
    target_sources(musicplayer_core PRIVATE src/audio/FfmpegAudioSource.h src/audio/FfmpegAudioSource.cpp)
    target_link_libraries(musicplayer_core PRIVATE PkgConfig::FFMPEG Threads::Threads m)
else()
    target_sources(musicplayer_core PRIVATE src/audio/NdkAudioSource.h src/audio/NdkAudioSource.cpp)
    target_link_libraries(musicplayer_core PRIVATE mediandk)
endif()

qt_add_executable(MusicPlayer WIN32
    src/main.cpp
    src/controllers/TrayController.h
    src/controllers/TrayController.cpp
    src/providers/CoverImageProvider.h
    src/providers/CoverImageProvider.cpp
    src/providers/WallpaperImageProvider.h
    src/providers/WallpaperImageProvider.cpp
)
if(ANDROID)
    # Live QML reload in debug builds (scripts/qml-dev-server.py); the playback notification.
    target_sources(MusicPlayer PRIVATE src/controllers/QmlDevReload.h src/controllers/QmlDevReload.cpp
                                       src/controllers/AndroidMediaSession.h src/controllers/AndroidMediaSession.cpp)
elseif(IOS)
    # Lock screen / Control Center controls and the playback audio session.
    target_sources(MusicPlayer PRIVATE src/controllers/IosMediaSession.h src/controllers/IosMediaSession.mm)
    set_source_files_properties(src/controllers/IosMediaSession.mm PROPERTIES COMPILE_OPTIONS -fobjc-arc)
    target_link_libraries(MusicPlayer PRIVATE "-framework MediaPlayer" "-framework AVFoundation" "-framework UIKit")
endif()
if(WIN32)
    target_sources(MusicPlayer PRIVATE
        resources/app.rc # exe icon (resources/app.ico, made by resources/make_icon.ps1)
        src/controllers/MediaKeys.h
        src/controllers/MediaKeys.cpp)
else()
    # Media keys and desktop playback controls (MPRIS); Selawik stands in for Segoe UI (see main.cpp).
    if(NOT ANDROID AND NOT IOS)
        target_sources(MusicPlayer PRIVATE src/controllers/Mpris.h src/controllers/Mpris.cpp)
    endif()
    qt_add_resources(MusicPlayer "fonts"
        PREFIX "/fonts"
        BASE resources/fonts
        FILES resources/fonts/selawk.ttf resources/fonts/selawksl.ttf resources/fonts/selawkl.ttf
              resources/fonts/selawksb.ttf resources/fonts/selawkb.ttf)
endif()

# Theme.qml is a QML singleton (pragma Singleton); qmldir needs to know.
set_source_files_properties(qml/Theme.qml qml/Effects.qml PROPERTIES QT_QML_SINGLETON_TYPE TRUE)

# C++ types with QML_ELEMENT / QML_SINGLETON go in SOURCES below so they are
# registered automatically. Replaces a hand-written resources.qrc.
qt_add_qml_module(MusicPlayer
    URI MusicPlayer
    VERSION 1.0
    SOURCES
        src/providers/WallpaperVideo.h
        src/providers/WallpaperVideo.cpp
        src/controllers/MemoryTrim.h
        src/controllers/MemoryTrim.cpp
        src/controllers/WindowFrame.h
        src/controllers/WindowFrame.cpp
        src/controllers/PanelArranger.h
        src/controllers/PhoneSyncController.h
        src/controllers/PhoneSyncController.cpp
        src/controllers/WifiSyncController.h
        src/controllers/WifiSyncController.cpp
        src/controllers/LibraryController.h
        src/controllers/LibraryController.cpp
        src/controllers/PlayerController.h
        src/controllers/PlayerController.cpp
        src/controllers/PlaylistController.h
        src/controllers/PlaylistController.cpp
        src/controllers/SettingsController.h
        src/controllers/SettingsController.cpp
        src/controllers/SpotifyController.h
        src/controllers/SpotifyController.cpp
        src/controllers/LastFmController.h
        src/controllers/LastFmController.cpp
        src/controllers/DiscordController.h
        src/controllers/DiscordController.cpp
        src/controllers/SlskdController.h
        src/controllers/SlskdController.cpp
        src/controllers/StatsController.h
        src/controllers/StatsController.cpp
        src/controllers/UpdateController.h
        src/controllers/UpdateController.cpp
        src/providers/AlbumsModel.h
        src/providers/AlbumsModel.cpp
        src/providers/CollectionFilterModel.h
        src/providers/CollectionFilterModel.cpp
        src/providers/DownloadsModel.h
        src/providers/DownloadsModel.cpp
        src/providers/LibraryModel.h
        src/providers/LibraryModel.cpp
        src/providers/SearchGroupsModel.h
        src/providers/SearchGroupsModel.cpp
        src/providers/SearchResultsModel.h
        src/providers/SearchResultsModel.cpp
        src/providers/PlaylistDownloadsModel.h
        src/providers/PlaylistDownloadsModel.cpp
        src/providers/StatsListModel.h
        src/providers/StatsListModel.cpp
    QML_FILES
        qml/Main.qml
        qml/PhoneMain.qml
        qml/phone/PhoneHome.qml
        qml/phone/PhoneTrackList.qml
        qml/phone/PhoneNowPlaying.qml
        qml/phone/PhoneAlbums.qml
        qml/phone/PhoneSearch.qml
        qml/phone/PhoneSearchField.qml
        qml/phone/PhoneSortButton.qml
        qml/phone/PhoneCoverMosaic.qml
        qml/phone/PhonePlaylists.qml
        qml/phone/PhonePlaylistEditor.qml
        qml/phone/PhoneSongPicker.qml
        qml/phone/PhoneTagEditor.qml
        qml/phone/PhoneLyricsEditor.qml
        qml/phone/PlayingIndicator.qml
        qml/phone/PhoneMore.qml
        qml/phone/PhoneListening.qml
        qml/phone/PhoneSettings.qml
        qml/phone/PhoneSync.qml
        qml/phone/PhoneLibrary.qml
        qml/phone/PhoneArtist.qml
        qml/phone/PhoneAlbumList.qml
        qml/phone/PhoneTrackMenu.qml
        qml/phone/PhoneQueue.qml
        qml/phone/PhoneEqualizer.qml
        qml/phone/PhoneEqualizerPanel.qml
        qml/phone/DominantColor.qml
        qml/phone/ColorCache.js
        qml/phone/CoverGlow.qml
        qml/Theme.qml
        qml/Effects.qml
        qml/components/EffectsControls.qml
        qml/components/AccentButton.qml
        qml/components/Card.qml
        qml/components/CoverArt.qml
        qml/components/FastWheelScroll.qml
        qml/components/ImageCropper.qml
        qml/components/FramedImage.qml
        qml/components/ImportPicker.qml
        qml/components/HeartButton.qml
        qml/components/NewPlaylistDialog.qml
        qml/components/StarRating.qml
        qml/components/TrackContextMenu.qml
        qml/components/IconButton.qml
        qml/components/NowPlayingPanel.qml
        qml/components/LyricsPanel.qml
        qml/components/QueuePanel.qml
        qml/components/LibraryCheckDialog.qml
        qml/components/PlaybackControls.qml
        qml/components/RankedList.qml
        qml/components/RatingCard.qml
        qml/components/ResizeEdge.qml
        qml/components/SeekBar.qml
        qml/components/SlimScrollBar.qml
        qml/components/EdgeFade.qml
        qml/components/GameOverlay.qml
        qml/components/PatchNotes.qml
        qml/components/QueueDragHandler.qml
        qml/components/ConfirmDialog.qml
        qml/components/CollectionDialog.qml
        qml/components/PopupBackground.qml
        qml/components/CompactComboBox.qml
        qml/components/StatTile.qml
        qml/components/TopHighlight.qml
        qml/components/CompactMenu.qml
        qml/components/CompactMenuItem.qml
        qml/components/TitleBar.qml
        qml/components/SliderDot.qml
        qml/components/VolumeControl.qml
        qml/pages/HomePage.qml
        qml/pages/LibraryPage.qml
        qml/pages/PlaylistsPage.qml
        qml/pages/SettingsPage.qml
        qml/pages/SoulseekPage.qml
        qml/pages/StatisticsPage.qml
    RESOURCES
        qml/icons/app.svg
        qml/icons/home.svg
        qml/icons/check.svg
        qml/icons/sort.svg
        qml/icons/back.svg
        qml/icons/drag_handle.svg
        qml/icons/star.svg
        qml/icons/star_half.svg
        qml/icons/star_outline.svg
        qml/icons/queue.svg
        qml/icons/lyrics.svg
        qml/icons/headphones.svg
        qml/icons/earbuds.svg
        qml/icons/close.svg
        qml/icons/add.svg
        qml/icons/chevron_down.svg
        qml/icons/search.svg
        qml/icons/refresh.svg
        qml/icons/restart.svg
        qml/icons/download.svg
        qml/icons/upload.svg
        qml/icons/delete.svg
        qml/icons/edit.svg
        qml/icons/save.svg
        qml/icons/tune.svg
        qml/icons/dashboard.svg
        qml/icons/more.svg
        qml/icons/server.svg
        qml/icons/phone.svg
        qml/icons/clock.svg
        qml/icons/library.svg
        qml/icons/music_note.svg
        qml/icons/heart.svg
        qml/icons/medal.svg
        qml/icons/heart_outline.svg
        qml/icons/next.svg
        qml/icons/playlist.svg
        qml/icons/pause.svg
        qml/icons/play.svg
        qml/icons/previous.svg
        qml/icons/repeat.svg
        qml/icons/repeat_one.svg
        qml/icons/settings.svg
        qml/icons/shuffle.svg
        qml/icons/stop.svg
        qml/icons/soulseek.svg
        qml/icons/statistics.svg
        qml/icons/speaker.svg
        qml/icons/lock.svg
        qml/icons/lock_open.svg
        qml/icons/volume.svg
        qml/icons/volume_off.svg
)

target_link_libraries(MusicPlayer PRIVATE musicplayer_core Qt6::Quick Qt6::Concurrent Qt6::Widgets musicplayer_warnings)
if(WIN32)
    target_link_libraries(MusicPlayer PRIVATE dwmapi)
elseif(NOT ANDROID AND NOT IOS)
    target_link_libraries(MusicPlayer PRIVATE Qt6::DBus)
    install(TARGETS MusicPlayer RUNTIME DESTINATION bin)
endif()

# Built-in translations, "English" = "Translated"; lines (core/StringsTranslator), listed in Settings.
qt_add_resources(MusicPlayer "translations"
    PREFIX "/"
    BASE ${CMAKE_CURRENT_SOURCE_DIR}/resources
    FILES ${CMAKE_CURRENT_SOURCE_DIR}/resources/translations/Srpski.txt)
# windows.h (MediaKeys) otherwise defines min/max macros.
# GRIM_VERSION: compared with the latest GitHub release at startup (UpdateController).
target_compile_definitions(MusicPlayer PRIVATE NOMINMAX WIN32_LEAN_AND_MEAN GRIM_VERSION="${PROJECT_VERSION}")
# Built-in Last.fm API account for release builds: CI passes it from repo secrets as environment variables,
# so it is never in the source. Empty (local builds) = only lastfm.txt.
target_compile_definitions(MusicPlayer PRIVATE GRIM_LASTFM_API_KEY="$ENV{GRIM_LASTFM_API_KEY}"
                                               GRIM_LASTFM_SECRET="$ENV{GRIM_LASTFM_SECRET}")
if(MSVC)
    # C4702 (unreachable code) fires inside Qt headers for qmlcachegen-compiled QML;
    # it is a codegen warning, so /external cannot silence it.
    target_compile_options(MusicPlayer PRIVATE /wd4702)
endif()
# The generated QML type registration includes these headers by bare file name.
target_include_directories(MusicPlayer PRIVATE src/controllers src/providers)
# Background videos: Qt Multimedia on Windows, Android and iOS, FFmpeg (already used for AAC) on Linux.
if(WIN32 OR ANDROID OR IOS)
    find_package(Qt6 REQUIRED COMPONENTS Multimedia)
    target_link_libraries(MusicPlayer PRIVATE Qt6::Multimedia)
else()
    target_link_libraries(MusicPlayer PRIVATE PkgConfig::FFMPEG)
endif()
# Shipped as GRIM.exe; the target, QML module and data folders keep the MusicPlayer name.
set_target_properties(MusicPlayer PROPERTIES OUTPUT_NAME GRIM)

# Copy Qt DLLs, plugins and QML modules next to the exe so it starts by double-click.
# windeployqt skips files that are already up to date.
if(WIN32)
    add_custom_command(TARGET MusicPlayer POST_BUILD
        COMMAND Qt6::windeployqt
            --qmldir ${CMAKE_CURRENT_SOURCE_DIR}/qml
            --no-translations
            $<TARGET_FILE:MusicPlayer>
        COMMENT "Deploying Qt runtime next to GRIM.exe"
        VERBATIM)
endif()

if(ANDROID)
    # Android has no OpenSSL for apps: without these every HTTPS request fails (update check, lyrics, covers).
    FetchContent_Declare(android_openssl
        URL https://github.com/KDAB/android_openssl/archive/b71f1470962019bd89534a2919f5925f93bc5779.tar.gz
        URL_HASH SHA256=6c1dfff0af367bba2f2c2a27f1c2061019537524dc7892ee8efbdc8e1c6224fa
        DOWNLOAD_EXTRACT_TIMESTAMP TRUE)
    FetchContent_MakeAvailable(android_openssl)
    include(${android_openssl_SOURCE_DIR}/android_openssl.cmake)
    add_android_openssl_libraries(MusicPlayer)
    target_link_libraries(MusicPlayer PRIVATE Qt6::CorePrivate) # QAndroidService, for the auto-sync job
    # Read access to the music folder; Qt generates the rest of the manifest.
    qt_add_android_permission(MusicPlayer NAME android.permission.READ_MEDIA_AUDIO)
    # Plain file access to the music folder (Android 11+); the user allows it in Settings > All files access.
    qt_add_android_permission(MusicPlayer NAME android.permission.MANAGE_EXTERNAL_STORAGE)
    qt_add_android_permission(MusicPlayer NAME android.permission.READ_EXTERNAL_STORAGE ATTRIBUTES maxSdkVersion 32)
    # Self-update (UpdateController): opens the downloaded grim.apk in Android's installer.
    qt_add_android_permission(MusicPlayer NAME android.permission.REQUEST_INSTALL_PACKAGES)
    # Playback notification (AndroidMediaSession, android/src/.../GrimMedia.java) and its foreground service.
    qt_add_android_permission(MusicPlayer NAME android.permission.FOREGROUND_SERVICE)
    qt_add_android_permission(MusicPlayer NAME android.permission.FOREGROUND_SERVICE_MEDIA_PLAYBACK)
    qt_add_android_permission(MusicPlayer NAME android.permission.FOREGROUND_SERVICE_DATA_SYNC)
    qt_add_android_permission(MusicPlayer NAME android.permission.WAKE_LOCK)
    qt_add_android_permission(MusicPlayer NAME android.permission.RECEIVE_BOOT_COMPLETED) # auto-sync's job outlives a restart
    qt_add_android_permission(MusicPlayer NAME android.permission.ACCESS_NETWORK_STATE)
    qt_add_android_permission(MusicPlayer NAME android.permission.POST_NOTIFICATIONS)
    # Android installs an update only over a lower version code: 0.4.5 -> 405.
    math(EXPR GRIM_VERSION_CODE "${PROJECT_VERSION_MAJOR} * 10000 + ${PROJECT_VERSION_MINOR} * 100 + ${PROJECT_VERSION_PATCH}")
    set_target_properties(MusicPlayer PROPERTIES
        QT_ANDROID_TARGET_SDK_VERSION 35
        QT_ANDROID_VERSION_NAME ${PROJECT_VERSION}
        QT_ANDROID_VERSION_CODE ${GRIM_VERSION_CODE}
        # Never change: Android treats another id as another app, and updates stop.
        QT_ANDROID_PACKAGE_NAME io.github.beeprat.grim
        # Manifest (launcher name "grim") and the star launcher icon.
        QT_ANDROID_PACKAGE_SOURCE_DIR ${CMAKE_CURRENT_SOURCE_DIR}/android)
    return() # tests run on the desktop: musicplayer_core is the same code
endif()

if(IOS)
    # Unsigned app bundle; signed on Windows with the user's Apple ID (Sideloadly, AltStore, xtool).
    # Info.plist: Files/Finder sharing of Documents (the music folder), background audio, local network (Wi-Fi sync).
    set_target_properties(MusicPlayer PROPERTIES
        MACOSX_BUNDLE TRUE
        MACOSX_BUNDLE_INFO_PLIST ${CMAKE_CURRENT_SOURCE_DIR}/ios/Info.plist.in
        MACOSX_BUNDLE_GUI_IDENTIFIER io.github.beeprat.grim
        MACOSX_BUNDLE_BUNDLE_NAME grim.
        MACOSX_BUNDLE_SHORT_VERSION_STRING ${PROJECT_VERSION}
        MACOSX_BUNDLE_BUNDLE_VERSION ${PROJECT_VERSION}
        XCODE_ATTRIBUTE_PRODUCT_BUNDLE_IDENTIFIER io.github.beeprat.grim
        XCODE_ATTRIBUTE_TARGETED_DEVICE_FAMILY 1
        # App icon: the star from resources/make_icon.ps1; Xcode's actool adds it to Info.plist.
        XCODE_ATTRIBUTE_ASSETCATALOG_COMPILER_APPICON_NAME AppIcon)
    target_sources(MusicPlayer PRIVATE ios/Assets.xcassets)
    set_source_files_properties(ios/Assets.xcassets PROPERTIES MACOSX_PACKAGE_LOCATION Resources)
    # Static Qt pulls in the FFmpeg media plugin, whose FFmpeg libraries Qt's iOS kit does not ship:
    # use Apple's AVFoundation backend instead.
    qt_import_plugins(MusicPlayer EXCLUDE_BY_TYPE multimedia INCLUDE Qt6::QDarwinMediaPlugin)
    return() # tests run on the desktop: musicplayer_core is the same code
endif()

enable_testing()

qt_add_executable(tst_trackpicker tests/tst_trackpicker.cpp)
target_link_libraries(tst_trackpicker PRIVATE musicplayer_core Qt6::Test musicplayer_warnings)
add_test(NAME tst_trackpicker COMMAND tst_trackpicker)

qt_add_executable(tst_spotifymatch tests/tst_spotifymatch.cpp)
target_link_libraries(tst_spotifymatch PRIVATE musicplayer_core Qt6::Test musicplayer_warnings)
add_test(NAME tst_spotifymatch COMMAND tst_spotifymatch)

qt_add_executable(tst_fileorganizer tests/tst_fileorganizer.cpp)
target_link_libraries(tst_fileorganizer PRIVATE musicplayer_core Qt6::Test musicplayer_warnings)
add_test(NAME tst_fileorganizer COMMAND tst_fileorganizer)

qt_add_executable(tst_equalizer tests/tst_equalizer.cpp)
target_link_libraries(tst_equalizer PRIVATE musicplayer_core Qt6::Test musicplayer_warnings)
add_test(NAME tst_equalizer COMMAND tst_equalizer)

qt_add_executable(tst_tageditor tests/tst_tageditor.cpp)
target_link_libraries(tst_tageditor PRIVATE musicplayer_core Qt6::Gui Qt6::Test musicplayer_warnings)
add_test(NAME tst_tageditor COMMAND tst_tageditor)

qt_add_executable(tst_phonesync tests/tst_phonesync.cpp)
target_link_libraries(tst_phonesync PRIVATE musicplayer_core Qt6::Test musicplayer_warnings)
add_test(NAME tst_phonesync COMMAND tst_phonesync)

qt_add_executable(tst_wifisyncprotocol tests/tst_wifisyncprotocol.cpp)
target_link_libraries(tst_wifisyncprotocol PRIVATE musicplayer_core Qt6::Test musicplayer_warnings)
add_test(NAME tst_wifisyncprotocol COMMAND tst_wifisyncprotocol)

qt_add_executable(tst_wifisyncchannel tests/tst_wifisyncchannel.cpp)
target_link_libraries(tst_wifisyncchannel PRIVATE musicplayer_core Qt6::Test musicplayer_warnings)
add_test(NAME tst_wifisyncchannel COMMAND tst_wifisyncchannel)

# A computer and a phone syncing over a local connection (the controller is not in musicplayer_core).
qt_add_executable(tst_wifisync tests/tst_wifisync.cpp
    src/controllers/WifiSyncController.h src/controllers/WifiSyncController.cpp)
target_link_libraries(tst_wifisync PRIVATE musicplayer_core Qt6::Qml Qt6::Concurrent Qt6::Test musicplayer_warnings)
add_test(NAME tst_wifisync COMMAND tst_wifisync)
set_tests_properties(tst_wifisync PROPERTIES
    ENVIRONMENT_MODIFICATION "PATH=path_list_prepend:$<TARGET_FILE_DIR:Qt6::Core>")
qt_add_executable(tst_ytdlp tests/tst_ytdlp.cpp)
target_link_libraries(tst_ytdlp PRIVATE musicplayer_core Qt6::Test musicplayer_warnings)
add_test(NAME tst_ytdlp COMMAND tst_ytdlp)

qt_add_executable(tst_librarycheck tests/tst_librarycheck.cpp)
target_link_libraries(tst_librarycheck PRIVATE musicplayer_core Qt6::Test musicplayer_warnings)
add_test(NAME tst_librarycheck COMMAND tst_librarycheck)

qt_add_executable(tst_searchquery tests/tst_searchquery.cpp)
target_link_libraries(tst_searchquery PRIVATE musicplayer_core Qt6::Test musicplayer_warnings)
add_test(NAME tst_searchquery COMMAND tst_searchquery)

qt_add_executable(tst_lyricssearch tests/tst_lyricssearch.cpp)
target_link_libraries(tst_lyricssearch PRIVATE musicplayer_core Qt6::Test musicplayer_warnings)
add_test(NAME tst_lyricssearch COMMAND tst_lyricssearch)

qt_add_executable(tst_panellayout tests/tst_panellayout.cpp)
target_link_libraries(tst_panellayout PRIVATE musicplayer_core Qt6::Test musicplayer_warnings)
add_test(NAME tst_panellayout COMMAND tst_panellayout)

qt_add_executable(tst_queueorder tests/tst_queueorder.cpp)
target_link_libraries(tst_queueorder PRIVATE musicplayer_core Qt6::Test musicplayer_warnings)
add_test(NAME tst_queueorder COMMAND tst_queueorder)
qt_add_executable(tst_librarywatcher tests/tst_librarywatcher.cpp)
target_link_libraries(tst_librarywatcher PRIVATE musicplayer_core Qt6::Test musicplayer_warnings)
add_test(NAME tst_librarywatcher COMMAND tst_librarywatcher)

qt_add_executable(tst_dropimport tests/tst_dropimport.cpp)
target_link_libraries(tst_dropimport PRIVATE musicplayer_core Qt6::Test musicplayer_warnings)
add_test(NAME tst_dropimport COMMAND tst_dropimport)

# Qt's DLLs (Qt6Test.dll and the rest) for tests run from the build folder.
set_tests_properties(tst_dropimport tst_librarywatcher tst_trackpicker tst_fileorganizer tst_spotifymatch tst_equalizer tst_tageditor tst_phonesync tst_librarycheck tst_searchquery tst_lyricssearch tst_queueorder tst_panellayout tst_wifisyncprotocol tst_wifisyncchannel tst_ytdlp PROPERTIES
    ENVIRONMENT_MODIFICATION "PATH=path_list_prepend:$<TARGET_FILE_DIR:Qt6::Core>")

qt_add_executable(tst_statsdatabase tests/tst_statsdatabase.cpp)
target_link_libraries(tst_statsdatabase PRIVATE musicplayer_core Qt6::Test musicplayer_warnings)
add_test(NAME tst_statsdatabase COMMAND tst_statsdatabase)
# Qt DLLs are not deployed next to test binaries.
set_tests_properties(tst_statsdatabase PROPERTIES
    ENVIRONMENT_MODIFICATION "PATH=path_list_prepend:$<TARGET_FILE_DIR:Qt6::Core>")

qt_add_executable(tst_discord tests/tst_discord.cpp tests/FakeHttpServer.h)
target_link_libraries(tst_discord PRIVATE musicplayer_core Qt6::Test musicplayer_warnings)
add_test(NAME tst_discord COMMAND tst_discord)
set_tests_properties(tst_discord PROPERTIES
    ENVIRONMENT_MODIFICATION "PATH=path_list_prepend:$<TARGET_FILE_DIR:Qt6::Core>")

qt_add_executable(tst_lastfmclient tests/tst_lastfmclient.cpp tests/FakeHttpServer.h)
target_link_libraries(tst_lastfmclient PRIVATE musicplayer_core Qt6::Test musicplayer_warnings)
add_test(NAME tst_lastfmclient COMMAND tst_lastfmclient)
set_tests_properties(tst_lastfmclient PROPERTIES
    ENVIRONMENT_MODIFICATION "PATH=path_list_prepend:$<TARGET_FILE_DIR:Qt6::Core>")

qt_add_executable(tst_audioengine tests/tst_audioengine.cpp)
target_link_libraries(tst_audioengine PRIVATE musicplayer_core Qt6::Test musicplayer_warnings)
add_test(NAME tst_audioengine COMMAND tst_audioengine)
set_tests_properties(tst_audioengine PROPERTIES
    ENVIRONMENT_MODIFICATION "PATH=path_list_prepend:$<TARGET_FILE_DIR:Qt6::Core>")

qt_add_executable(tst_tagreader tests/tst_tagreader.cpp)
# Links TagLib directly to write tags into its fixture files.
target_link_libraries(tst_tagreader PRIVATE musicplayer_core tag Qt6::Test musicplayer_warnings)
add_test(NAME tst_tagreader COMMAND tst_tagreader)
set_tests_properties(tst_tagreader PROPERTIES
    ENVIRONMENT_MODIFICATION "PATH=path_list_prepend:$<TARGET_FILE_DIR:Qt6::Core>")

qt_add_executable(tst_slskdclient tests/tst_slskdclient.cpp tests/FakeHttpServer.h)
target_link_libraries(tst_slskdclient PRIVATE musicplayer_core Qt6::Test musicplayer_warnings)
add_test(NAME tst_slskdclient COMMAND tst_slskdclient)
set_tests_properties(tst_slskdclient PROPERTIES
    ENVIRONMENT_MODIFICATION "PATH=path_list_prepend:$<TARGET_FILE_DIR:Qt6::Core>")

qt_add_executable(tst_covercache tests/tst_covercache.cpp)
# Links TagLib directly to embed a cover into its fixture.
target_link_libraries(tst_covercache PRIVATE musicplayer_core tag Qt6::Test musicplayer_warnings)
add_test(NAME tst_covercache COMMAND tst_covercache)
set_tests_properties(tst_covercache PROPERTIES
    ENVIRONMENT_MODIFICATION "PATH=path_list_prepend:$<TARGET_FILE_DIR:Qt6::Core>")

qt_add_executable(tst_stringstranslator tests/tst_stringstranslator.cpp)
target_link_libraries(tst_stringstranslator PRIVATE musicplayer_core Qt6::Test musicplayer_warnings)
add_test(NAME tst_stringstranslator COMMAND tst_stringstranslator)
set_tests_properties(tst_stringstranslator PROPERTIES
    ENVIRONMENT_MODIFICATION "PATH=path_list_prepend:$<TARGET_FILE_DIR:Qt6::Core>")

qt_add_executable(tst_coverfetcher tests/tst_coverfetcher.cpp)
target_link_libraries(tst_coverfetcher PRIVATE musicplayer_core Qt6::Test musicplayer_warnings)
add_test(NAME tst_coverfetcher COMMAND tst_coverfetcher)
set_tests_properties(tst_coverfetcher PROPERTIES ENVIRONMENT_MODIFICATION "PATH=path_list_prepend:$<TARGET_FILE_DIR:Qt6::Core>")

qt_add_executable(tst_librarydatabase tests/tst_librarydatabase.cpp)
target_link_libraries(tst_librarydatabase PRIVATE musicplayer_core Qt6::Test musicplayer_warnings)
add_test(NAME tst_librarydatabase COMMAND tst_librarydatabase)
set_tests_properties(tst_librarydatabase PROPERTIES
    ENVIRONMENT_MODIFICATION "PATH=path_list_prepend:$<TARGET_FILE_DIR:Qt6::Core>")

qt_add_executable(tst_lyricsfetcher tests/tst_lyricsfetcher.cpp tests/FakeHttpServer.h)
target_link_libraries(tst_lyricsfetcher PRIVATE musicplayer_core Qt6::Test musicplayer_warnings)
add_test(NAME tst_lyricsfetcher COMMAND tst_lyricsfetcher)
set_tests_properties(tst_lyricsfetcher PROPERTIES
    ENVIRONMENT_MODIFICATION "PATH=path_list_prepend:$<TARGET_FILE_DIR:Qt6::Core>")

qt_add_executable(tst_artistimagefetcher tests/tst_artistimagefetcher.cpp tests/FakeHttpServer.h)
target_link_libraries(tst_artistimagefetcher PRIVATE musicplayer_core Qt6::Test musicplayer_warnings)
add_test(NAME tst_artistimagefetcher COMMAND tst_artistimagefetcher)
set_tests_properties(tst_artistimagefetcher PROPERTIES
    ENVIRONMENT_MODIFICATION "PATH=path_list_prepend:$<TARGET_FILE_DIR:Qt6::Core>")

qt_add_executable(tst_artistphotos tests/tst_artistphotos.cpp src/controllers/StatsController.h
    src/controllers/StatsController.cpp src/providers/StatsListModel.h src/providers/StatsListModel.cpp
    src/providers/CoverImageProvider.h src/providers/CoverImageProvider.cpp)
target_link_libraries(tst_artistphotos PRIVATE musicplayer_core Qt6::Quick Qt6::Test musicplayer_warnings)
add_test(NAME tst_artistphotos COMMAND tst_artistphotos)
set_tests_properties(tst_artistphotos PROPERTIES
    ENVIRONMENT_MODIFICATION "PATH=path_list_prepend:$<TARGET_FILE_DIR:Qt6::Core>")

qt_add_executable(tst_collections tests/tst_collections.cpp
    src/providers/CollectionFilterModel.h src/providers/CollectionFilterModel.cpp
    src/providers/AlbumsModel.h src/providers/AlbumsModel.cpp
    src/providers/LibraryModel.h src/providers/LibraryModel.cpp
    src/providers/CoverImageProvider.h src/providers/CoverImageProvider.cpp)
target_include_directories(tst_collections PRIVATE src)
target_link_libraries(tst_collections PRIVATE musicplayer_core Qt6::Quick Qt6::Test musicplayer_warnings)
add_test(NAME tst_collections COMMAND tst_collections)
set_tests_properties(tst_collections PROPERTIES
    ENVIRONMENT_MODIFICATION "PATH=path_list_prepend:$<TARGET_FILE_DIR:Qt6::Core>")

qt_add_executable(tst_effects tests/tst_effects.cpp)
target_link_libraries(tst_effects PRIVATE musicplayer_core Qt6::Test musicplayer_warnings)
add_test(NAME tst_effects COMMAND tst_effects)
set_tests_properties(tst_effects PROPERTIES
    ENVIRONMENT_MODIFICATION "PATH=path_list_prepend:$<TARGET_FILE_DIR:Qt6::Core>")

qt_add_executable(tst_lyrics tests/tst_lyrics.cpp)
# Links TagLib directly to write a LYRICS tag into its fixture.
target_link_libraries(tst_lyrics PRIVATE musicplayer_core tag Qt6::Test musicplayer_warnings)
add_test(NAME tst_lyrics COMMAND tst_lyrics)
set_tests_properties(tst_lyrics PROPERTIES
    ENVIRONMENT_MODIFICATION "PATH=path_list_prepend:$<TARGET_FILE_DIR:Qt6::Core>")

qt_add_executable(tst_replaygain tests/tst_replaygain.cpp)
# Links TagLib directly to write ReplayGain tags into its fixture.
target_link_libraries(tst_replaygain PRIVATE musicplayer_core tag Qt6::Test musicplayer_warnings)
add_test(NAME tst_replaygain COMMAND tst_replaygain)
set_tests_properties(tst_replaygain PROPERTIES
    ENVIRONMENT_MODIFICATION "PATH=path_list_prepend:$<TARGET_FILE_DIR:Qt6::Core>")

qt_add_executable(tst_updatecheck tests/tst_updatecheck.cpp)
target_link_libraries(tst_updatecheck PRIVATE musicplayer_core Qt6::Test musicplayer_warnings)
add_test(NAME tst_updatecheck COMMAND tst_updatecheck)
set_tests_properties(tst_updatecheck PROPERTIES
    ENVIRONMENT_MODIFICATION "PATH=path_list_prepend:$<TARGET_FILE_DIR:Qt6::Core>")

qt_add_executable(tst_downloadtagger tests/tst_downloadtagger.cpp)
target_link_libraries(tst_downloadtagger PRIVATE musicplayer_core Qt6::Test musicplayer_warnings)
add_test(NAME tst_downloadtagger COMMAND tst_downloadtagger)
set_tests_properties(tst_downloadtagger PROPERTIES
    ENVIRONMENT_MODIFICATION "PATH=path_list_prepend:$<TARGET_FILE_DIR:Qt6::Core>")

qt_add_executable(tst_slskdrunner tests/tst_slskdrunner.cpp)
target_link_libraries(tst_slskdrunner PRIVATE musicplayer_core Qt6::Test Qt6::CorePrivate musicplayer_warnings)
add_test(NAME tst_slskdrunner COMMAND tst_slskdrunner)
set_tests_properties(tst_slskdrunner PROPERTIES
    ENVIRONMENT_MODIFICATION "PATH=path_list_prepend:$<TARGET_FILE_DIR:Qt6::Core>")

qt_add_executable(tst_userdatamigration tests/tst_userdatamigration.cpp)
target_link_libraries(tst_userdatamigration PRIVATE musicplayer_core Qt6::Test musicplayer_warnings)
add_test(NAME tst_userdatamigration COMMAND tst_userdatamigration)
set_tests_properties(tst_userdatamigration PROPERTIES
    ENVIRONMENT_MODIFICATION "PATH=path_list_prepend:$<TARGET_FILE_DIR:Qt6::Core>")

qt_add_executable(tst_libraryindex tests/tst_libraryindex.cpp)
target_link_libraries(tst_libraryindex PRIVATE musicplayer_core Qt6::Test musicplayer_warnings)
add_test(NAME tst_libraryindex COMMAND tst_libraryindex)
set_tests_properties(tst_libraryindex PROPERTIES
    ENVIRONMENT_MODIFICATION "PATH=path_list_prepend:$<TARGET_FILE_DIR:Qt6::Core>")

qt_add_executable(tst_libraryfiles tests/tst_libraryfiles.cpp)
target_link_libraries(tst_libraryfiles PRIVATE musicplayer_core Qt6::Test musicplayer_warnings)
add_test(NAME tst_libraryfiles COMMAND tst_libraryfiles)
set_tests_properties(tst_libraryfiles PROPERTIES
    ENVIRONMENT_MODIFICATION "PATH=path_list_prepend:$<TARGET_FILE_DIR:Qt6::Core>")

# Needs ffmpeg on PATH to build its .m4a fixture; skips otherwise.
qt_add_executable(tst_aacsource tests/tst_aacsource.cpp)
target_link_libraries(tst_aacsource PRIVATE musicplayer_core Qt6::Test musicplayer_warnings)
add_test(NAME tst_aacsource COMMAND tst_aacsource)
set_tests_properties(tst_aacsource PROPERTIES
    ENVIRONMENT_MODIFICATION "PATH=path_list_prepend:$<TARGET_FILE_DIR:Qt6::Core>")

# Needs ffmpeg on PATH; skips otherwise.
qt_add_executable(tst_audioconverter tests/tst_audioconverter.cpp)
target_link_libraries(tst_audioconverter PRIVATE musicplayer_core tag Qt6::Test musicplayer_warnings)
add_test(NAME tst_audioconverter COMMAND tst_audioconverter)
set_tests_properties(tst_audioconverter PROPERTIES
    ENVIRONMENT_MODIFICATION "PATH=path_list_prepend:$<TARGET_FILE_DIR:Qt6::Core>")
