import QtQuick
import QtQuick.Controls.Material
import QtQuick.Controls.impl // IconImage
import QtQuick.Effects
import QtQuick.Layouts
import MusicPlayer

// Full-screen now playing, laid out like MiniMoon: the cover's most common color behind it; grab handle, big
// rounded cover (or the lyrics), title with a menu button, thin seek bar with elapsed / remaining time,
// transport and a bottom row of extras. Swipe down closes it.
Popup {
    id: popup

    // Closing now playing takes the EQ sheet along.
    onAboutToHide: eqSheet.close()

    property bool showLyrics: false
    // 0 = cover, 1 = lyrics: the cover shrinks and fades out while the lyrics rise and fade in.
    property real lyricsAmount: showLyrics ? 1 : 0
    Behavior on lyricsAmount { NumberAnimation { duration: 320; easing.type: Easing.OutCubic } }
    // Set by PhoneMain: the window's attached property is null inside this popup, so taps go out as signals.
    property var playingFrom: ({ kind: "", name: "" })
    signal openAlbum(int row, url highlight)
    signal openArtist(string name)
    signal openQueue()
    signal openPlayingFrom()

    // Swiping up from the mini player: the page rises with the finger (`pulled` px up so far) and the
    // darkness behind with it; let go, it opens if pulled far enough, else drops back.
    property bool following: false
    function follow(pulled) {
        if (!opened) {
            following = true
            open()
        }
        y = Math.max(0, height - pulled)
    }
    function release(pulled) {
        following = false
        if (pulled > 120)
            settle.start()
        else
            close()
    }

    function formatMs(ms) {
        const s = Math.floor(ms / 1000)
        return Math.floor(s / 60) + ":" + String(s % 60).padStart(2, "0")
    }

    modal: true
    // The darkness behind follows the page: it fades in as the page rises and out as it goes down (or is swiped).
    // The popup writes the dimmer's own opacity (1 on open, 0 the moment closing starts), which broke a binding
    // on it: the binding sits on an inner rectangle, and the Behavior turns the popup's jump into a fade.
    Overlay.modal: Item {
        Behavior on opacity { NumberAnimation { duration: 220; easing.type: Easing.OutCubic } }
        Rectangle {
            anchors.fill: parent
            color: Qt.rgba(0, 0, 0, 0.75)
            opacity: popup.height > 0 ? Math.max(0, 1 - popup.y / popup.height) : 0
        }
    }
    padding: 24
    topPadding: 16
    bottomPadding: 56 // clear of Android's gesture bar
    background: Rectangle { // as on album pages: the cover's color glowing from behind the cover into black
        color: "black"
        CoverGlow {
            anchors.fill: parent
            // the landed cover's color at once, under the neighbour's glow, so that fades into the same color
            source: coverBox.landing !== "" ? coverBox.landing : PlayerController.coverUrl
            strength: 1.35
            center: Qt.point(width / 2, popup.topPadding + 70 + popup.availableWidth / 2) // the cover's middle
        }
        // the neighbours' colors worked out ahead (ColorCache): done at drag start, decoding stuttered the swipe
        DominantColor { source: popup.visible && upNext.entry ? upNext.entry.coverUrl : "" }
        DominantColor { source: popup.visible && coverBox.prevEntry ? coverBox.prevEntry.coverUrl : "" }
        CoverGlow { // the neighbour's glow, blending in as its cover slides over
            id: neighbourGlow
            anchors.fill: parent
            strength: 1.35
            center: Qt.point(width / 2, popup.topPadding + 70 + popup.availableWidth / 2)
            // follows the cover; after a switch `fade` holds it at full and lets it go while the new song's glow
            // (the same color) takes over underneath
            property real fade: 0
            // no color yet: stay out, its black hid the glow underneath
            opacity: colorIn * Math.max(fade, Math.min(1, Math.abs(coverBox.x) / (coverBox.width + coverBox.gap)))
            // fades in once the color is known, not popping in mid-slide
            property real colorIn: hasColor ? 1 : 0
            Behavior on colorIn { NumberAnimation { duration: 250; easing.type: Easing.OutCubic } }
            NumberAnimation on fade { id: glowFade; running: false; to: 0; duration: 350 }
            visible: opacity > 0
            layer.enabled: visible // drawn once, then only faded: redrawing the gradient each frame stuttered
        }
    }
    enter: Transition {
        enabled: !popup.following
        NumberAnimation { property: "y"; from: popup.height; to: 0; duration: 220; easing.type: Easing.OutCubic }
    }
    exit: Transition {
        NumberAnimation { property: "y"; to: popup.height; duration: 180 } // from wherever a swipe left it
    }
    onShowLyricsChanged: PlayerController.lyricsShown = showLyrics && visible

    // Sleep timer: pauses after the chosen minutes, or when the song ends. Keeps running with the page closed.
    Timer {
        id: sleepTimer

        property double endsAt: 0 // ms since epoch, 0 = off
        property bool endOfSong: false
        property string songUrl // the song to stop after
        property int minutesLeft: 0

        function set(minutes) {
            endOfSong = false
            endsAt = minutes > 0 ? Date.now() + minutes * 60000 : 0
            minutesLeft = minutes
        }
        function sleep() {
            set(0)
            if (PlayerController.playing)
                PlayerController.togglePlay()
        }

        interval: 1000
        repeat: true
        running: endsAt > 0
        onTriggered: {
            minutesLeft = Math.ceil((endsAt - Date.now()) / 60000)
            if (Date.now() >= endsAt)
                sleep()
        }
    }
    Connections {
        target: PlayerController
        enabled: sleepTimer.endOfSong
        function onTrackChanged() { // also fires for the same song's tags: only a new song counts
            if (PlayerController.url.toString() !== sleepTimer.songUrl)
                sleepTimer.sleep()
        }
    }
    onVisibleChanged: PlayerController.lyricsShown = showLyrics && visible

    component Glyph: AbstractButton {
        id: glyph

        property string iconName
        property int iconSize: 28
        property color tint: "white"

        implicitWidth: iconSize + 20
        implicitHeight: iconSize + 20
        contentItem: IconImage {
            source: "../icons/" + glyph.iconName + ".svg"
            sourceSize: Qt.size(glyph.iconSize, glyph.iconSize)
            color: glyph.tint
            opacity: glyph.pressed ? 0.6 : 1
        }
    }

    contentItem: ColumnLayout {
        spacing: 0

        Item { // close button, then where the song plays from
            Layout.fillWidth: true
            Layout.preferredHeight: 70

            Glyph {
                x: -10
                anchors.verticalCenter: parent.verticalCenter
                iconName: "back"
                iconSize: 26
                rotation: -90 // points down: the page slides down when closed
                Accessible.name: qsTr("Close")
                onClicked: popup.close()
            }
            ColumnLayout {
                anchors.centerIn: parent
                width: parent.width - 120
                spacing: 2
                TapHandler { onTapped: popup.openPlayingFrom() } // to the playlist / album / artist playing
                Label {
                    readonly property string kind: popup.playingFrom.kind

                    Layout.fillWidth: true
                    horizontalAlignment: Text.AlignHCenter
                    text: kind === "playlist" ? qsTr("PLAYING FROM PLAYLIST")
                        : kind === "artist" ? qsTr("PLAYING FROM ARTIST")
                        : kind === "library" ? qsTr("PLAYING FROM")
                        : qsTr("PLAYING FROM ALBUM")
                    color: Theme.accent
                    font.pixelSize: 11
                    font.letterSpacing: 3
                    visible: kind !== "" || PlayerController.album !== ""
                }
                Label {
                    readonly property var from: popup.playingFrom

                    Layout.fillWidth: true
                    horizontalAlignment: Text.AlignHCenter
                    text: from.kind === "library" ? qsTr("Library") : from.kind !== "" ? from.name : PlayerController.album
                    font.pixelSize: 15
                    elide: Text.ElideRight
                }
            }
            Column { // Bluetooth headphones' battery, while they report one: earbuds or headphones icon, % below
                id: headphoneBattery

                property int level: -1 // from headphoneBattery(): +1000 for earbuds
                property int shownLevel: 0 // last known level: kept while sliding out
                readonly property bool shown: level >= 0

                onLevelChanged: if (level >= 0) shownLevel = level
                anchors.right: parent.right
                anchors.rightMargin: shown ? 0 : -width - 30 // slides in from the right edge when they connect
                anchors.verticalCenter: parent.verticalCenter
                spacing: 2
                opacity: shown ? 1 : 0
                visible: opacity > 0
                Behavior on anchors.rightMargin { NumberAnimation { duration: 450; easing.type: Easing.OutCubic } }
                Behavior on opacity { NumberAnimation { duration: 450 } }
                TapHandler { onTapped: PlayerController.openOutputPicker() } // where the sound plays
                IconImage {
                    anchors.horizontalCenter: parent.horizontalCenter
                    source: headphoneBattery.shownLevel >= 1000 ? "../icons/earbuds.svg" : "../icons/headphones.svg"
                    sourceSize: Qt.size(22, 22)
                    color: Qt.rgba(1, 1, 1, 0.75)
                }
                Label {
                    anchors.horizontalCenter: parent.horizontalCenter
                    text: headphoneBattery.shownLevel % 1000 + "%"
                    color: Qt.rgba(1, 1, 1, 0.75)
                    font.pixelSize: 13
                }
                Timer {
                    interval: 5000 // quick enough that a device connecting slides in soon after
                    running: popup.visible
                    repeat: true
                    triggeredOnStart: true
                    onTriggered: headphoneBattery.level = PlayerController.headphoneBattery()
                }
            }
        }

        // Spare height is shared by four gaps (here, above the controls, above the extras, at the bottom),
        // so tall screens spread out instead of leaving one big hole.
        Item { Layout.fillHeight: true; Layout.maximumHeight: 40 }

        Item { // a square for the cover, or the lyrics in its place (same size, so nothing else moves)
            Layout.fillWidth: true
            Layout.preferredHeight: width
            Layout.topMargin: 6

            Item { // the cover, rounded; swipe it sideways for the next / previous song
                id: coverBox

                x: 0
                anchors.top: parent.top
                width: parent.width
                height: width
                visible: popup.lyricsAmount < 1
                opacity: 1 - popup.lyricsAmount
                scale: 1 - 0.12 * popup.lyricsAmount
                transformOrigin: Item.Top

                DragHandler {
                    id: coverDrag
                    yAxis.enabled: false
                    xAxis.minimum: -coverBox.width
                    xAxis.maximum: coverBox.width
                    onActiveChanged: {
                        if (active)
                            return
                        if (coverBox.x < -90)
                            coverSlide.next()
                        else if (coverBox.x > 90)
                            coverSlide.previous(true)
                        if (!coverSlide.running)
                            coverBack.start()
                    }
                }
                NumberAnimation {
                    id: coverBack
                    target: coverBox
                    property: "x"
                    to: 0
                    duration: 220
                    easing.type: Easing.OutCubic
                }
                // Past the threshold: the cover slides off and the neighbour (the new song's cover) takes its
                // place, so the box jumps back under it.
                SequentialAnimation {
                    id: coverSlide

                    property int dir: 0
                    // The buttons and the swipe: slide only when the song changes to the neighbour shown.
                    function next() {
                        seek.rewindNow()
                        if (running || !upNext.entry)
                            PlayerController.next()
                        else
                            go(-1)
                    }
                    // swiped: always the previous song, never a restart
                    function previous(swiped) {
                        seek.rewindNow()
                        if (swiped && coverBox.prevEntry)
                            PlayerController.seek(0) // under 3 s, so previous() changes the song
                        // past 3 s (or at the start) previous only restarts the song: same cover, no slide
                        if (running || PlayerController.positionMs > 3000 || !coverBox.prevEntry)
                            PlayerController.previous()
                        else
                            go(1)
                    }
                    function go(d) {
                        dir = d
                        out.to = d * (coverBox.width + coverBox.gap)
                        start()
                    }

                    NumberAnimation {
                        id: out
                        target: coverBox
                        property: "x"
                        duration: 160
                        easing.type: Easing.OutQuad
                    }
                    // The song opens in the background (~150 ms on a phone): the landed cover, title and glow
                    // hold the new song until trackChanged.
                    ScriptAction {
                        script: {
                            const entry = coverSlide.dir < 0 ? upNext.entry : coverBox.prevEntry
                            coverBox.landing = entry ? entry.coverUrl : ""
                            coverBox.pending = entry
                            neighbourGlow.fade = 1
                            coverBox.x = 0
                            if (coverSlide.dir < 0)
                                PlayerController.next()
                            else
                                PlayerController.previous()
                        }
                    }
                }
                readonly property real gap: 24
                // set only while moving: after the switch the glow keeps the new song's cover as it fades
                onXChanged: if (x !== 0)
                    neighbourGlow.source = x < 0 ? (upNext.entry ? upNext.entry.coverUrl : "")
                                                 : (prevEntry ? prevEntry.coverUrl : "")

                // repeat and url: previousUrl notifies only on queueChanged
                readonly property var prevEntry: PlayerController.repeat >= 0 && PlayerController.url
                    && PlayerController.previousUrl.toString() !== ""
                    ? LibraryController.tracksFor([PlayerController.previousUrl])[0] : null
                // after a switch the neighbour stays in the middle until the big cover has loaded and faded in
                property string landing: ""
                property var pending: null // the song being switched to, shown by the title until it plays
                Connections {
                    target: PlayerController
                    function onTrackChanged() {
                        if (coverBox.pending === null)
                            return
                        coverBox.pending = null
                        landingTimer.since = 0
                        if (coverBox.landing === "")
                            glowFade.restart() // no cover to land: the timer never runs
                    }
                }
                CoverArt { // the neighbour following the drag: the next or the previous song's cover
                    z: 1
                    x: coverBox.landing !== "" ? 0
                        : coverBox.x < 0 ? coverBox.width + coverBox.gap : -(coverBox.width + coverBox.gap)
                    width: coverBox.width
                    height: coverBox.height
                    radius: 12
                    visible: coverBox.x !== 0 || coverBox.landing !== ""
                    source: coverBox.landing !== "" ? coverBox.landing
                        : coverBox.x < 0 ? (upNext.entry ? upNext.entry.coverUrl : "")
                                         : (coverBox.prevEntry ? coverBox.prevEntry.coverUrl : "")
                }
                Timer { // the big cover is in, or a safety stop
                    interval: 50
                    id: landingTimer
                    repeat: true
                    running: coverBox.landing !== ""
                    property int ticks: 0
                    property int since: 0 // ticks since the song changed: the old cover reads as shown at first
                    onRunningChanged: {
                        ticks = 0
                        since = 0
                        if (!running)
                            glowFade.restart() // the glow underneath has had the new color since landing
                    }
                    // shown is undefined in an APK built before it: then about the load + 150 ms fade-in
                    onTriggered: {
                        ++ticks
                        if (coverBox.pending === null)
                            ++since
                        if (ticks > 40 || since > 1 && (bigCover.shown || since > (bigCover.shown === undefined ? 6 : 20)))
                            coverBox.landing = ""
                    }
                }

                CoverArt {
                    id: bigCover

                    anchors.fill: parent
                    // the landed neighbour's picture at once: the same URL the new song brings, so no reload then
                    source: coverBox.landing !== "" ? coverBox.landing : PlayerController.coverUrl
                    visible: false
                    layer.enabled: true
                    layer.smooth: true
                    layer.textureSize: Qt.size(width * Screen.devicePixelRatio, height * Screen.devicePixelRatio)
                }
                Rectangle {
                    id: bigMask

                    anchors.fill: parent
                    radius: 12
                    visible: false
                    layer.enabled: true
                    layer.smooth: true
                    layer.textureSize: Qt.size(width * Screen.devicePixelRatio, height * Screen.devicePixelRatio)
                }
                MultiEffect {
                    anchors.fill: parent
                    source: bigCover
                    maskEnabled: true
                    maskSource: bigMask
                    // same edge as CoverArt's own mask (the neighbour), or the corners jumped at the handover
                    maskThresholdMin: 0.5
                    maskSpreadAtMin: 1
                }
            }

            Rectangle {
                id: lyricsFade

                anchors.fill: lyricsList
                visible: false
                layer.enabled: true
                gradient: Gradient {
                    // no fade at an end the list is already at (the first line shows in full)
                    GradientStop { position: 0.0; color: lyricsList.atYBeginning ? "black" : "transparent" }
                    GradientStop { position: 0.12; color: "black" }
                    GradientStop { position: 0.88; color: "black" }
                    GradientStop { position: 1.0; color: lyricsList.atYEnd ? "black" : "transparent" }
                }
            }
            ListView {
                id: lyricsList

                anchors.fill: parent
                anchors.topMargin: 20
                visible: popup.lyricsAmount > 0
                opacity: popup.lyricsAmount
                transform: Translate { y: 40 * (1 - popup.lyricsAmount) }
                clip: true
                spacing: 10
                boundsBehavior: Flickable.StopAtBounds
                model: PlayerController.lyrics
                cacheBuffer: 100000 // every line exists, so scrollTo knows where each one is

                // Synced: glide so the sung line sits a third down (ListView's own highlight range jumped
                // first, then animated). Not while the finger scrolls.
                function scrollTo(index, animate) {
                    const line = itemAtIndex(index)
                    if (!PlayerController.lyricsSynced || !line || moving)
                        return
                    const target = Math.max(originY, Math.min(line.y - height * 0.33,
                                                              originY + contentHeight - height))
                    glide.stop()
                    if (animate) {
                        glide.to = target
                        glide.start()
                    } else {
                        contentY = target
                    }
                }
                NumberAnimation { id: glide; target: lyricsList; property: "contentY"; duration: 600; easing.type: Easing.InOutCubic }
                Connections {
                    target: PlayerController
                    function onLyricIndexChanged() { lyricsList.scrollTo(PlayerController.lyricIndex, true) }
                }
                onVisibleChanged: if (visible) Qt.callLater(scrollTo, PlayerController.lyricIndex, false)
                // top and bottom fade out instead of cutting the lines off
                layer.enabled: visible
                layer.effect: MultiEffect {
                    maskEnabled: true
                    maskSource: lyricsFade
                    maskThresholdMin: 0.5
                    maskSpreadAtMin: 1
                }

                delegate: Label {
                    required property var modelData
                    required property int index

                    width: lyricsList.width
                    text: modelData.text
                    wrapMode: Text.Wrap
                    font.pixelSize: 18
                    font.bold: true
                    color: !PlayerController.lyricsSynced || index === PlayerController.lyricIndex
                           ? "white" : Qt.rgba(1, 1, 1, 0.35)
                    Behavior on color { ColorAnimation { duration: 450; easing.type: Easing.InOutQuad } } // with the glide

                    TapHandler { // synced: jump to this line
                        enabled: PlayerController.lyricsSynced && modelData.time >= 0
                        onTapped: PlayerController.seek(modelData.time)
                    }
                }

                Label {
                    anchors.centerIn: parent
                    visible: lyricsList.count === 0
                    text: PlayerController.lyricsLoading ? qsTr("Loading…") : qsTr("No lyrics")
                    color: Theme.muted
                    font.pixelSize: 18
                }
            }
        }

        RowLayout {
            Layout.fillWidth: true
            Layout.topMargin: 40
            spacing: 12

            ColumnLayout {
                id: songText
                // follows the cover; past halfway it shows the song the cover is sliding to, coming in from the
                // other side, so the new title is in place as the slide ends
                readonly property real span: coverBox.width + coverBox.gap
                readonly property var preview: coverBox.pending ? coverBox.pending
                    : Math.abs(coverBox.x) < span / 2 ? null
                    : coverBox.x < 0 ? upNext.entry : coverBox.prevEntry
                readonly property real shift: coverBox.pending ? 0 : (preview ? coverBox.x - Math.sign(coverBox.x) * span : coverBox.x) * 0.4
                transform: Translate { x: songText.shift }
                opacity: 1 - Math.min(1, Math.abs(shift) / 80)
                Layout.fillWidth: true
                spacing: 2
                Label {
                    Layout.fillWidth: true
                    text: songText.preview ? songText.preview.title : PlayerController.title
                    TapHandler { // the song's album
                        onTapped: {
                            const row = LibraryController.albums.rowForTrack(PlayerController.url)
                            if (row < 0)
                                return
                            popup.close()
                            popup.openAlbum(row, PlayerController.url)
                        }
                    }
                    font.pixelSize: 21
                    font.bold: true
                    elide: Text.ElideRight
                }
                Label {
                    Layout.fillWidth: true
                    text: songText.preview ? songText.preview.artist : PlayerController.artist
                    TapHandler {
                        onTapped: {
                            popup.close()
                            popup.openArtist(PlayerController.artist)
                        }
                    }
                    color: Qt.rgba(1, 1, 1, 0.65)
                    font.pixelSize: 17
                    elide: Text.ElideRight
                }
            }
            Glyph { // rating, favorite, add to playlist
                iconName: "more"
                iconSize: 24
                tint: Theme.accent
                Accessible.name: qsTr("More")
                onClicked: ApplicationWindow.window.openTrackMenu([PlayerController.url], PlayerController.title,
                                                                  PlayerController.artist, true)
            }
        }

        Slider {
            id: seek

            Layout.fillWidth: true
            // 18 px of extra touch area above and below, taken back by the margins so the layout stays
            topPadding: 24
            bottomPadding: 24
            Layout.topMargin: 16 - 18
            Layout.bottomMargin: -18
            Layout.leftMargin: -6
            Layout.rightMargin: -6
            from: 0
            to: Math.max(1, PlayerController.durationMs)
            onMoved: PlayerController.seek(value)

            Binding on value { // follows playback except while the finger holds it
                // one Binding: two on the same property restore stale values as they switch (the hitch)
                value: seek.rewinding ? seek.rewind * seek.to : PlayerController.positionMs
                when: !seek.pressed
            }
            // next/previous: the dot slides back to the start from the tap instead of jumping
            property real rewind: 0 // 0..1
            // held at the start until the new song reports its position (the old one lingers a moment)
            property bool rewinding: false
            Connections {
                target: PlayerController
                function onPositionChanged() {
                    if (!rewindAnim.running && PlayerController.positionMs < 1000)
                        seek.rewinding = false
                }
            }
            function rewindNow() {
                const at = value / to
                if (pressed || at < 0.01)
                    return
                rewind = at
                rewinding = true
                rewindAnim.restart()
            }
            NumberAnimation { id: rewindAnim; target: seek; property: "rewind"; to: 0; duration: 150; easing.type: Easing.OutCubic // done before the song loads at 160 ms, which blocks the UI thread
                onFinished: if (PlayerController.positionMs < 1000) seek.rewinding = false }

            background: Rectangle {
                x: seek.leftPadding
                y: seek.topPadding + seek.availableHeight / 2 - height / 2
                width: seek.availableWidth
                height: seek.pressed ? 10 : 6
                radius: height / 2
                color: Qt.rgba(1, 1, 1, 0.25)

                Rectangle {
                    width: seek.visualPosition * parent.width
                    height: parent.height
                    radius: height / 2
                    color: Theme.accent
                }
            }
            handle: Rectangle {
                x: seek.leftPadding + seek.visualPosition * seek.availableWidth - width / 2
                y: seek.topPadding + seek.availableHeight / 2 - height / 2
                width: 16
                height: 16
                radius: 8
                color: Theme.accent
            }
        }
        RowLayout { // times, a little below the bar
            Layout.fillWidth: true
            Layout.topMargin: 6
            Label {
                text: popup.formatMs(seek.value)
                color: Qt.rgba(1, 1, 1, 0.6)
                font.pixelSize: 12
            }
            Item { Layout.fillWidth: true }
            Label {
                text: "-" + popup.formatMs(Math.max(0, PlayerController.durationMs - seek.value))
                color: Qt.rgba(1, 1, 1, 0.6)
                font.pixelSize: 12
            }
        }

        Item { Layout.fillHeight: true }

        RowLayout {
            Layout.fillWidth: true
            Layout.topMargin: 10

            Glyph {
                iconName: "shuffle"
                iconSize: 26
                tint: PlayerController.shuffle ? Theme.accent : Qt.rgba(1, 1, 1, 0.75)
                Accessible.name: qsTr("Shuffle")
                onClicked: PlayerController.shuffle = !PlayerController.shuffle
            }
            Item { Layout.fillWidth: true }
            Glyph {
                iconName: "previous"
                iconSize: 36
                Accessible.name: qsTr("Previous")
                onClicked: coverSlide.previous()
            }
            Item { Layout.fillWidth: true }
            RoundButton {
                id: playButton
                // a song change stops then starts playback: hold "playing" briefly so the icon does not flicker
                property bool shownPlaying: PlayerController.playing
                Connections {
                    target: PlayerController
                    function onPlayingChanged() {
                        if (PlayerController.playing) { holdPause.stop(); playButton.shownPlaying = true }
                        else holdPause.restart()
                    }
                }
                Timer { id: holdPause; interval: 300; onTriggered: playButton.shownPlaying = PlayerController.playing }
                Layout.preferredWidth: 80
                Layout.preferredHeight: 80
                Accessible.name: shownPlaying ? qsTr("Pause") : qsTr("Play")
                icon.source: shownPlaying ? "../icons/pause.svg" : "../icons/play.svg"
                icon.width: 36
                icon.height: 36
                icon.color: Theme.onAccent
                Material.background: Theme.accent
                Material.elevation: 0
                onClicked: {
                    PlayerController.togglePlay()
                    holdPause.stop() // a tap shows at once
                    shownPlaying = PlayerController.playing
                }
            }
            Item { Layout.fillWidth: true }
            Glyph {
                iconName: "next"
                iconSize: 36
                Accessible.name: qsTr("Next")
                onClicked: coverSlide.next()
            }
            Item { Layout.fillWidth: true }
            Glyph {
                iconName: PlayerController.repeat === PlayerController.RepeatOne ? "repeat_one" : "repeat"
                iconSize: 26
                tint: PlayerController.repeat !== PlayerController.RepeatOff ? Theme.accent : Qt.rgba(1, 1, 1, 0.75)
                Accessible.name: qsTr("Repeat")
                onClicked: PlayerController.repeat = (PlayerController.repeat + 1) % 3
            }
        }

        Item { Layout.fillHeight: true }

        RowLayout { // the next song (tap plays it), and the lyrics toggle
            Layout.fillWidth: true
            Layout.topMargin: 14
            spacing: 12

            ItemDelegate {
                id: upNext

                readonly property var entry: PlayerController.upNext.length > 0
                                             ? LibraryController.tracksFor(PlayerController.upNext.slice(0, 1))[0] : null

                Layout.fillWidth: true
                Layout.preferredHeight: 60
                padding: 8
                enabled: true
                onClicked: { // the whole queue
                    popup.close()
                    popup.openQueue()
                }
                background: Rectangle { radius: 14; color: Qt.rgba(1, 1, 1, 0.08) }
                contentItem: RowLayout {
                    spacing: 10
                    CoverArt {
                        Layout.preferredWidth: 44
                        Layout.preferredHeight: 44
                        source: upNext.entry ? upNext.entry.coverUrl : ""
                        visible: upNext.entry !== null
                    }
                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: 1
                        Label {
                            text: qsTr("UP NEXT")
                            color: Theme.accent
                            font.pixelSize: 10
                            font.letterSpacing: 2
                        }
                        Label {
                            Layout.fillWidth: true
                            text: upNext.entry ? upNext.entry.title : qsTr("Nothing queued")
                            color: Qt.rgba(1, 1, 1, 0.8)
                            font.pixelSize: 14
                            elide: Text.ElideRight
                        }
                    }
                }
            }
            Glyph { // equalizer: shown while it is on (Settings → Equalizer)
                visible: Effects.showInNowPlaying
                iconName: "tune"
                iconSize: 22
                // lit while anything changes the sound: an EQ curve, speed or reverb
                tint: Effects.equalizerGains.some(g => g !== 0) || Effects.speed || Effects.reverb ? Theme.accent : Qt.rgba(1, 1, 1, 0.75)
                Accessible.name: qsTr("Equalizer")
                onClicked: eqSheet.open()
            }
            Glyph { // sleep timer: lit while set
                id: sleepButton

                iconName: "clock"
                iconSize: 22
                tint: sleepTimer.endsAt > 0 || sleepTimer.endOfSong ? Theme.accent : Qt.rgba(1, 1, 1, 0.75)
                Accessible.name: qsTr("Sleep timer")
                onClicked: sleepMenu.popup(sleepButton, 0, -sleepMenu.implicitHeight)
                Menu {
                    id: sleepMenu

                    Repeater {
                        model: [15, 30, 45, 60, 90]
                        delegate: MenuItem {
                            required property int modelData
                            text: qsTr("%1 min").arg(modelData)
                            onTriggered: sleepTimer.set(modelData)
                        }
                    }
                    MenuItem {
                        text: qsTr("End of song")
                        onTriggered: {
                            sleepTimer.set(0)
                            sleepTimer.songUrl = PlayerController.url.toString()
                            sleepTimer.endOfSong = true
                        }
                    }
                    MenuItem {
                        text: sleepTimer.endsAt > 0 ? qsTr("Off (%1 min left)").arg(sleepTimer.minutesLeft) : qsTr("Off")
                        enabled: sleepTimer.endsAt > 0 || sleepTimer.endOfSong
                        onTriggered: sleepTimer.set(0)
                    }
                }
            }
            Glyph {
                visible: popup.showLyrics && PlayerController.hasTrack
                iconName: "edit"
                iconSize: 22
                tint: Qt.rgba(1, 1, 1, 0.75)
                Accessible.name: qsTr("Edit lyrics")
                onClicked: lyricsEditor.edit()
            }
            Glyph {
                iconName: "lyrics"
                iconSize: 22
                tint: popup.showLyrics ? Theme.accent : Qt.rgba(1, 1, 1, 0.75)
                Accessible.name: qsTr("Lyrics")
                onClicked: popup.showLyrics = !popup.showLyrics
            }
        }
        Item { Layout.preferredHeight: 20 }
    }

    PhoneLyricsEditor { id: lyricsEditor }

    // The EQ sheet (opened by the tune button in the up-next row).
    Popup {
        id: eqSheet

        parent: Overlay.overlay
        modal: true
        dim: true
        focus: true // Back closes the sheet, not now playing under it
        x: 0
        // 0 = below the screen, 1 = up: the sheet slides on it and the darkness behind follows
        property real rise: 0
        y: parent ? parent.height - height * rise : 0
        width: parent ? parent.width : 0
        padding: 12
        topPadding: 16
        bottomPadding: 28
        Overlay.modal: Item { // as now playing's: the binding inside, the popup's jump smoothed
            Behavior on opacity { NumberAnimation { duration: 260; easing.type: Easing.OutCubic } }
            Rectangle {
                anchors.fill: parent
                color: Qt.rgba(0, 0, 0, 0.6)
                opacity: eqSheet.rise
            }
        }
        enter: Transition {
            NumberAnimation { property: "rise"; from: 0; to: 1; duration: 260; easing.type: Easing.OutCubic }
        }
        exit: Transition {
            NumberAnimation { property: "rise"; to: 0; duration: 200; easing.type: Easing.InCubic }
        }
        background: Rectangle {
            color: Theme.card
            radius: 22
        }
        contentItem: PhoneEqualizerPanel {}
    }

    DragHandler { // swipe down: the page follows the finger, and closes if let go far enough down
        id: swipe

        readonly property real pulled: Math.max(0, centroid.scenePosition.y - centroid.scenePressPosition.y)

        target: null
        enabled: !popup.showLyrics // the lyrics scroll instead
        xAxis.enabled: false
        onPulledChanged: if (active) popup.y = pulled
        onActiveChanged: {
            if (active)
                return
            if (popup.y > 120)
                popup.close()
            else
                settle.start()
        }
    }
    NumberAnimation { id: settle; target: popup; property: "y"; to: 0; duration: 180; easing.type: Easing.OutCubic }
}
