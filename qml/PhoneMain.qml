import QtCore
import QtQuick
import QtQuick.Controls.Material
import QtQuick.Controls.impl // IconImage
import QtQuick.Effects
import QtQuick.Layouts
import MusicPlayer
import "phone" as Phone // by path, so live reload (QmlDevReload) fetches these too

// Phone UI (Android), laid out like MiniMoon: pages under a floating mini player and floating tab bar,
// full-screen now playing.
ApplicationWindow {
    id: window

    property string tab: "home" // key of the page shown at the stack's root
    property int slideDirection: 1
    // Places the bottom bar can open; the first four slots are chosen in More → Customization.
    readonly property var destinations: ({
        home: { icon: "home", label: qsTr("Home") },
        albums: { icon: "library", label: qsTr("Albums") },
        listening: { icon: "statistics", label: qsTr("Listening") },
        tracks: { icon: "music_note", label: qsTr("Tracks") },
        favorites: { icon: "heart_outline", label: qsTr("Favorites") },
        playlists: { icon: "playlist", label: qsTr("Playlists") },
        search: { icon: "search", label: qsTr("Search") },
        sync: { icon: "download", label: qsTr("Sync") },
        settings: { icon: "settings", label: qsTr("Settings") },
        more: { icon: "more", label: qsTr("More") }
    })
    // Four slots; a setting saved with three (older builds) gets a fourth that is not in it yet.
    readonly property var slotKeys: {
        const keys = tabStore.tabs.split(",").filter(k => destinations[k] && k !== "more")
        for (const k of ["home", "albums", "listening", "playlists", "search", "tracks"])
            if (keys.length < 4 && !keys.includes(k))
                keys.push(k)
        return keys.slice(0, 4)
    }
    readonly property var tabKeys: slotKeys.concat(["more"])
    // Where the playing songs came from, for now playing's "Playing from": kind "album", "playlist", "artist",
    // "library", or "" (then the song's album shows).
    property var playingFrom: ({ kind: tabStore.playingFromKind, name: tabStore.playingFromName })

    // Now playing's "Playing from" tapped: that playlist, artist or album (the song's when it is unknown).
    function openPlayingFrom() {
        const from = playingFrom
        if (from.kind === "playlist") {
            const playlist = PlaylistController.playlists.find(p => p.name === from.name)
            if (!playlist)
                return
            PlaylistController.currentId = playlist.id
            if (!(stack.currentItem && stack.currentItem.editable && stack.currentItem.heading === from.name))
                stack.push(playlistPage)
        } else if (from.kind === "artist") {
            openArtist(from.name)
        } else if (from.kind === "library") {
            showTab("albums")
        } else if (PlayerController.hasTrack) {
            openAlbum(LibraryController.albums.rowForTrack(PlayerController.url))
        }
        nowPlaying.close()
    }

    function setPlayingFrom(kind, name) {
        tabStore.playingFromKind = kind // kept for the next start, with the queue
        tabStore.playingFromName = name || ""
        playingFrom = { kind: kind, name: name || "" }
    }

    // Albums tab <-> Tracks tab (the button on either page): the bottom bar slot follows and is remembered.
    function switchView(to) {
        const from = to === "tracks" ? "albums" : "tracks"
        const keys = slotKeys
        const slot = keys.indexOf(from)
        if (slot >= 0 && !keys.includes(to))
            setTabSlot(slot, to)
        showTab(to, true)
    }

    // Keeps the keyboard up while typing: a text field that loses focus with the keyboard still shown and no
    // touch just before (a list rebuilt under it, a delegate taking focus) gets it back. A tap elsewhere or
    // Back (which hides the keyboard first) still closes it.
    property Item typingField: null
    property double lastPressMs: 0
    onActiveFocusItemChanged: {
        const item = activeFocusItem
        if (item && item.cursorPosition !== undefined && item.inputMethodHints !== undefined) {
            typingField = item
            return
        }
        const field = typingField
        typingField = null
        if (field && field.visible && Qt.inputMethod.visible && Date.now() - lastPressMs > 400)
            field.forceActiveFocus() // at once: a later call comes after the keyboard has hidden
    }
    // For a popup that closes: touches on popups do not reach the handler below, so a plain focus = false
    // looked like a lost focus and the field got it (and the keyboard) back.
    function dropKeyboard() {
        typingField = null
        const item = activeFocusItem
        if (item && item.cursorPosition !== undefined) {
            item.focus = false
            typingField = null
        }
        Qt.inputMethod.hide()
    }
    Item { // sees every touch without taking it (passive), above everything in the window
        parent: window.contentItem
        anchors.fill: parent
        z: 1000000
        // Not a PointHandler: up here it stops the pages' DragHandlers (swipe to go back) wherever nothing else takes
        // the touch, such as on an album's cover.
        TapHandler { onPressedChanged: if (pressed) window.lastPressMs = Date.now() }
    }

    Settings {
        id: tabStore

        category: "phone"
        property string tabs: "home,albums,listening,playlists"
        property string homeOrder: "added,played,released,playlists"
        property string playingFromKind
        property string playingFromName
        property string recentSearches: "[]"
    }

    function formatMs(ms) {
        const s = Math.floor(ms / 1000)
        return Math.floor(s / 60) + ":" + String(s % 60).padStart(2, "0")
    }

    function showTab(key, fade) { // fade: Albums <-> Tracks, two views of one place, cross-fade instead of sliding
        if (tab === key && stack.depth === 1) { // already there: a second tap scrolls it to the top, no rebuild
            if (stack.currentItem.contentY !== undefined) {
                stack.currentItem.cancelFlick()
                toTop.target = stack.currentItem
                toTop.to = stack.currentItem.originY
                toTop.restart()
            }
            return
        }
        // Slide toward where the tab sits in the bottom bar: a tab to the right comes in from the right.
        const from = tabKeys.indexOf(tab), to = tabKeys.indexOf(key)
        slideDirection = fade ? 0 : from >= 0 && to >= 0 && to < from ? -1 : 1
        tab = key
        if (key !== "albums" && key !== "tracks")
            LibraryController.filter = "" // a search stays only between Albums and Tracks (the Home counts showed it)
        const page = tabPage(key)
        if (key === "favorites")
            page.tracks = LibraryController.favoriteTracks(100000)
        else if (key === "tracks")
            page.showLibrary()
        // The open page (even a sub-page like Sync) slides out. A kept tab page left under a sub-page keeps
        // the opacity 0 of its push exit when removed that way, so it is made visible again here.
        page.opacity = 1
        if (page.contentY !== undefined) // a section always opens at its top
            page.contentY = page.originY
        stack.replace(null, page)
    }
    NumberAnimation { id: toTop; property: "contentY"; duration: 350; easing.type: Easing.OutCubic }

    // Tab pages are built once and kept: StackView hands back items it did not create instead of
    // destroying them, so switching tabs no longer rebuilds a page (that was the delay).
    property var tabPages: ({})
    function tabPage(key) {
        if (!tabPages[key]) {
            const made = {
                albums: () => albumsView.createObject(pageStore),
                listening: () => listeningView.createObject(pageStore),
                search: () => searchView.createObject(pageStore),
                more: () => moreView.createObject(pageStore),
                settings: () => settingsPage.createObject(pageStore),
                playlists: () => playlistsView.createObject(pageStore),
                sync: () => syncPage.createObject(pageStore),
                favorites: () => songsPage.createObject(pageStore, { source: "playlist" }),
                tracks: () => songsPage.createObject(pageStore, { source: "library",
                                                                  albumsButton: true })
            }
            const page = (made[key] || (() => homeView.createObject(pageStore)))()
            // StackView gives a removed page back its size from before it was shown: at 0x0 the grids and
            // rows dropped every tile and reloaded all covers on the next visit.
            page.width = Qt.binding(() => stack.width) // Home is made before the stack has a size
            page.height = Qt.binding(() => stack.height)
            tabPages[key] = page
        }
        return tabPages[key]
    }
    Item { id: pageStore; visible: false } // owns the kept tab pages while they are off screen

    // Scrolling a page down folds the tab bar into the mini player (current section on its left); tapping that
    // section unfolds it again.
    property bool compact: false
    property real fold: compact ? 1 : 0 // drives the whole fold animation
    Behavior on fold { NumberAnimation { duration: 280; easing.type: Easing.InOutCubic } }
    Connections {
        target: stack.currentItem
        ignoreUnknownSignals: true // pages that are not Flickables do not fold the bar
        property real lastY: 0
        function onContentYChanged() {
            // iOS bounces past the end: heading back from it is not a scroll up (it unfolded the bar and the
            // page's end went under it)
            if (stack.currentItem.verticalOvershoot > 0)
                return
            const y = stack.currentItem.contentY
            const fromTop = y - stack.currentItem.originY
            // Folds after a short scroll down; unfolds while heading back up within 300 px of the top, and at
            // the end (the page keeps room for the unfolded bar there, which was an empty gap under the fold).
            if (fromTop < 40 || (fromTop < 300 && lastY - y > 8) || stack.currentItem.atYEnd)
                window.compact = false
            else if (stack.currentItem.moving && y - lastY > 8)
                window.compact = true
            if (Math.abs(y - lastY) > 8 || !stack.currentItem.moving)
                lastY = y
        }
        function onMovementStarted() { lastY = stack.currentItem.contentY }
    }

    function setTabSlot(slot, key) {
        const keys = slotKeys.slice()
        keys[slot] = key
        tabStore.tabs = keys.join(",")
    }

    visible: true
    title: "grim."
    color: "black"
    Material.theme: Material.Dark
    Material.accent: Theme.accent

    StackView {
        id: stack

        // Pages end above the floating player and tabs, so nothing hides under them.
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: parent.top
        // Always the folded height (86 = the tab bar's height + spacing): resizing a page mid-fling stops the
        // fling. While unfolded, the page's bottomMargin (below) keeps its end above the tab bar.
        anchors.bottom: parent.bottom
        // Not clipped: a page draws on down to the fade below, which follows the bar as it folds.
        initialItem: window.tabPage("home")
        // Switching tabs: the new page fades in while rising a little.
        // Switching tabs: the pages swipe sideways (window.slideDirection: 1 = the new one comes from the right;
        // 0 = they cross-fade in place).
        replaceEnter: Transition {
            NumberAnimation {
                property: "x"; from: window.slideDirection * stack.width; to: 0
                duration: 260; easing.type: Easing.OutCubic
            }
            NumberAnimation {
                property: "opacity"; from: window.slideDirection === 0 ? 0 : 1; to: 1
                duration: 220; easing.type: Easing.OutCubic
            }
        }
        replaceExit: Transition {
            NumberAnimation {
                property: "x"; from: 0; to: -window.slideDirection * stack.width
                duration: 260; easing.type: Easing.OutCubic
            }
            NumberAnimation {
                property: "opacity"; from: 1; to: window.slideDirection === 0 ? 0 : 1
                duration: 220; easing.type: Easing.OutCubic
            }
        }
    }

    Binding { // set only at rest: mid-fold, controls.height lags the fold, the stack shook by a few px and that
              // stopped the fling
        target: stack.anchors
        property: "bottomMargin"
        when: window.fold === 0 // only unfolded: folded the sum came out 10 px off, and that change stopped flings too
        // Rounded: a sub-pixel change when the unfold finished still stopped a fling heading up.
        value: Math.round(controls.anchors.bottomMargin + controls.height - 80)
        restoreMode: Binding.RestoreNone
    }
    Binding { // Flickable pages end above the tab bar while it is unfolded
        target: stack.currentItem
        property: "bottomMargin"
        when: stack.currentItem && stack.currentItem.bottomMargin !== undefined
        // Constant (66 = the unfolded bar's top above the stack, 14 = a gap): the end shows whole above it,
        // and a fold at the bottom does not change the page's length (that made it scroll on).
        value: 80
    }

    Rectangle { // pages fade out just above the floating player instead of ending abruptly
        anchors.left: stack.left
        anchors.right: stack.right
        anchors.bottom: controls.top
        anchors.bottomMargin: 6
        height: 36
        gradient: Gradient {
            GradientStop { position: 0.0; color: "transparent" }
            GradientStop { position: 1.0; color: "black" }
        }
    }
    Rectangle { // below the fade, the unclipped page is hidden behind the player and tabs
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: controls.top
        anchors.topMargin: -6
        anchors.bottom: parent.bottom
        color: "black"
    }

    // Floating mini player and tab bar.
    ColumnLayout {
        id: controls

        anchors.left: parent.left
        anchors.right: parent.right
        anchors.bottom: parent.bottom
        anchors.margins: 16
        anchors.bottomMargin: 12
        spacing: 10

        // A newer release on GitHub (checked at startup): tap to download it and open Android's installer.
        Rectangle {
            Layout.alignment: Qt.AlignHCenter
            Layout.preferredWidth: updateLabel.implicitWidth + 36
            Layout.preferredHeight: 40
            visible: UpdateController.latestVersion !== ""
            radius: 20
            color: Theme.accent
            Label {
                id: updateLabel

                anchors.centerIn: parent
                color: Theme.onAccent
                font.pixelSize: 15
                font.bold: true
                text: {
                    switch (UpdateController.state) {
                    case UpdateController.Downloading:
                        return qsTr("Downloading grim. %1… %2%").arg(UpdateController.latestVersion)
                                                              .arg(Math.round(UpdateController.progress * 100))
                    case UpdateController.Installing: return qsTr("Installing…")
                    case UpdateController.Failed: return qsTr("Update failed: tap to open the download page")
                    }
                    return qsTr("grim. %1 is available: tap to update").arg(UpdateController.latestVersion)
                }
            }
            TapHandler { onTapped: UpdateController.install() }
        }

        Rectangle {
            Layout.fillWidth: true
            Layout.preferredHeight: 76
            radius: 24
            color: Qt.rgba(0.09, 0.09, 0.1, 0.97)
            border.color: Qt.rgba(1, 1, 1, 0.1)

            MouseArea {
                anchors.fill: parent
                enabled: PlayerController.hasTrack
                onClicked: nowPlaying.open()
            }
            DragHandler { // swipe up pulls now playing up with the finger; sideways: next (left) / previous (right)
                id: miniSwipe

                readonly property real dx: centroid.scenePosition.x - centroid.scenePressPosition.x
                readonly property real dy: centroid.scenePosition.y - centroid.scenePressPosition.y
                property bool pulling: false
                property real pulled: 0 // kept: the centroid resets when the finger lifts

                target: null
                enabled: PlayerController.hasTrack && !window.covered // a popup does not stop handlers under it
                onDyChanged: {
                    if (active && (pulling || (dy < -10 && -dy > Math.abs(dx)))) {
                        pulling = true
                        pulled = -dy
                        nowPlaying.follow(pulled)
                    }
                }
                onActiveChanged: {
                    if (active)
                        return
                    if (pulling) {
                        pulling = false
                        nowPlaying.release(pulled)
                    } else if (dx < -60) {
                        PlayerController.next()
                    } else if (dx > 60) {
                        PlayerController.previous()
                    }
                }
            }

            Rectangle { // the bar's whole length, faint, so the start of a song still reads as a bar
                anchors.left: parent.left
                anchors.bottom: parent.bottom
                anchors.leftMargin: 22 + 52 * window.fold
                anchors.bottomMargin: 4
                visible: PlayerController.hasTrack
                width: parent.width - 44 - 70 * window.fold
                height: 2
                radius: 1
                color: Qt.rgba(1, 1, 1, 0.12)
            }
            Rectangle { // how far into the song
                anchors.left: parent.left
                anchors.bottom: parent.bottom
                anchors.leftMargin: 22 + 52 * window.fold // folded: from the cover's left edge to under the Next button
                anchors.bottomMargin: 4
                visible: PlayerController.hasTrack
                width: (parent.width - 44 - 70 * window.fold) * Math.min(1, PlayerController.positionMs / Math.max(1, PlayerController.durationMs))
                height: 2
                radius: 1
                color: Theme.accent
            }

            RowLayout {
                anchors.fill: parent
                anchors.leftMargin: -2 // the always-present fold slot's spacing brings the cover to 10
                anchors.rightMargin: 12
                spacing: 12

                // Folded: the current section, then a line. Tapping it unfolds the tab bar.
                Item { // slides open with the fold; always in the row (toggling visible made the row jump)
                    clip: true
                    Layout.preferredWidth: 64 * window.fold
                    Layout.minimumWidth: 0
                    Layout.preferredHeight: 56
                    opacity: window.fold
                    TabButton {
                        x: 10
                        enabled: window.fold > 0
                        width: 44
                        height: 56
                        iconName: window.destinations[window.tab] ? window.destinations[window.tab].icon : ""
                        label: ""
                        current: true
                        onClicked: window.compact = false
                    }
                    Rectangle {
                        x: 63
                        anchors.verticalCenter: parent.verticalCenter
                        width: 1
                        height: 44
                        color: Qt.rgba(1, 1, 1, 0.15)
                    }
                }

                Item { Layout.fillWidth: true; visible: !PlayerController.hasTrack } // nothing loaded: only Play, centered
                Item { // rounded cover
                    visible: PlayerController.hasTrack
                    Layout.preferredWidth: 56
                    Layout.preferredHeight: 56
                    Layout.fillHeight: false

                    CoverArt {
                        id: miniCover

                        anchors.fill: parent
                        source: PlayerController.coverUrl
                        visible: false
                        layer.enabled: true
                    }
                    Rectangle {
                        id: miniMask

                        anchors.fill: parent
                        radius: 10
                        visible: false
                        layer.enabled: true
                    }
                    MultiEffect {
                        anchors.fill: parent
                        source: miniCover
                        maskEnabled: true
                        maskSource: miniMask
                    }
                }
                ColumnLayout {
                    visible: PlayerController.hasTrack
                    Layout.fillWidth: true
                    Layout.preferredWidth: 1
                    spacing: 1

                    Label {
                        Layout.fillWidth: true
                        text: PlayerController.title
                        elide: Text.ElideRight
                        font.pixelSize: 16
                        font.bold: true
                    }
                    Label {
                        Layout.fillWidth: true
                        text: PlayerController.artist
                        elide: Text.ElideRight
                        color: Theme.muted
                        font.pixelSize: 14
                    }
                }
                IconButton {
                    id: miniPlay
                    // a song change stops then starts playback: hold "playing" briefly so the icon does not flicker
                    property bool shownPlaying: PlayerController.playing
                    Connections {
                        target: PlayerController
                        function onPlayingChanged() {
                            if (PlayerController.playing) { holdPause.stop(); miniPlay.shownPlaying = true }
                            else holdPause.restart()
                        }
                    }
                    Timer { id: holdPause; interval: 300; onTriggered: miniPlay.shownPlaying = PlayerController.playing }
                    iconName: shownPlaying ? "pause" : "play"
                    tip: shownPlaying ? qsTr("Pause") : qsTr("Play")
                    iconSize: 30
                    onClicked: {
                        if (PlayerController.hasTrack) {
                            PlayerController.togglePlay()
                            holdPause.stop() // a tap shows at once
                            shownPlaying = PlayerController.playing
                            return
                        }
                        const urls = LibraryController.albums.allUrls() // nothing loaded: the whole library
                        if (urls.length > 0) {
                            window.setPlayingFrom("library")
                            PlayerController.playTrack(urls, 0)
                        }
                    }
                }
                Item { Layout.fillWidth: true; visible: !PlayerController.hasTrack }
                IconButton {
                    visible: PlayerController.hasTrack
                    iconName: "next"
                    tip: qsTr("Next")
                    iconSize: 28
                    onClicked: PlayerController.next()
                }
            }
        }

        Rectangle { // tab bar: a pill (folded into the mini player while compact)
            Layout.fillWidth: true
            Layout.preferredHeight: 76 * (1 - window.fold)
            Layout.topMargin: -10 * window.fold // the column's spacing goes too
            opacity: height / 76 // stays visible: a hidden item gets no height from the layout and never comes back
            clip: true
            radius: Math.min(24, height / 2) // the mini player's corners
            color: Qt.rgba(0.09, 0.09, 0.1, 0.97)
            border.color: Qt.rgba(1, 1, 1, 0.1)

            Rectangle { // the current tab's highlight: one pill sliding to the tab picked
                id: tabHighlight

                readonly property Item at: tabRepeater.count >= 0 ? tabRepeater.itemAt(window.tabKeys.indexOf(window.tab)) : null
                property bool ready: false // no slide in from 0 at start

                visible: at !== null
                x: at ? 8 + at.x : 0
                y: 8
                width: at ? at.width : 0
                height: parent.height - 16
                radius: Math.max(0, parent.radius - 8) // concentric with the bar's corners
                color: Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.18)
                // `parent` is not the Rectangle inside a Behavior: by id, or it never animates
                Behavior on x { enabled: tabHighlight.ready; SpringAnimation { spring: 4; damping: 0.38; epsilon: 0.25 } }
                Behavior on width { enabled: tabHighlight.ready; SpringAnimation { spring: 4; damping: 0.38; epsilon: 0.25 } }
                Timer { interval: 500; running: true; onTriggered: tabHighlight.ready = true }
            }

            RowLayout {
                anchors.fill: parent
                anchors.margins: 8
                spacing: 2

                Repeater {
                    id: tabRepeater
                    // A count, not the keys: a slot changing key (Albums <-> Tracks) keeps its button, which fades
                    // to the new icon and name instead of being rebuilt.
                    model: window.tabKeys.length
                    delegate: TabButton {
                        required property int index
                        readonly property string key: window.tabKeys[index] || ""

                        Layout.fillWidth: true
                        Layout.preferredWidth: 1
                        iconName: key ? window.destinations[key].icon : ""
                        label: key ? window.destinations[key].label : ""
                        current: window.tab === key
                        onClicked: window.showTab(key)
                    }
                }
                AbstractButton { // while syncing: a ring filling up, the songs still to come inside
                    id: syncRing

                    readonly property int songsLeft: WifiSyncController.toAdd + WifiSyncController.toUpdate

                    Layout.fillHeight: true
                    Layout.preferredWidth: 64
                    visible: WifiSyncController.syncing
                    Accessible.name: qsTr("Sync")
                    onClicked: window.tab === "sync" ? window.showTab("sync") : window.openSection("sync")

                    contentItem: Item {
                        Canvas {
                            id: ring

                            readonly property real value: WifiSyncController.progress

                            anchors.centerIn: parent
                            width: 46
                            height: 46
                            onValueChanged: requestPaint()
                            onPaint: {
                                const ctx = getContext("2d")
                                ctx.reset()
                                ctx.lineWidth = 4
                                ctx.lineCap = "round"
                                ctx.strokeStyle = Qt.rgba(1, 1, 1, 0.15)
                                ctx.beginPath()
                                ctx.arc(width / 2, height / 2, width / 2 - 3, 0, 2 * Math.PI)
                                ctx.stroke()
                                ctx.strokeStyle = Theme.accent
                                ctx.beginPath()
                                ctx.arc(width / 2, height / 2, width / 2 - 3, -Math.PI / 2,
                                        -Math.PI / 2 + 2 * Math.PI * Math.max(0.01, value))
                                ctx.stroke()
                            }
                        }
                        Label {
                            anchors.centerIn: parent
                            text: syncRing.songsLeft
                            font.pixelSize: syncRing.songsLeft > 999 ? 11 : 13
                            font.weight: Font.DemiBold
                        }
                    }
                }
            }
        }
    }

    component TabButton: AbstractButton {
        id: tabButton

        property string iconName
        property string label
        property bool current

        Layout.fillHeight: true
        Accessible.name: label

        // What is drawn: follows iconName/label through a fade out and in.
        // Not bound: a binding would take the new value at once, before the fade.
        property string shownIcon
        property string shownLabel
        Component.onCompleted: { shownIcon = iconName; shownLabel = label }
        onIconNameChanged: if (shownIcon !== "") swap.restart() // not while being built
        onLabelChanged: if (shownLabel !== "") swap.restart()
        SequentialAnimation {
            id: swap
            NumberAnimation { target: tabButton.contentItem; property: "opacity"; to: 0; duration: 110 }
            ScriptAction { script: { tabButton.shownIcon = tabButton.iconName; tabButton.shownLabel = tabButton.label } }
            NumberAnimation { target: tabButton.contentItem; property: "opacity"; to: 1; duration: 150 }
        }

        background: null // the tab bar's sliding pill marks the current tab
        contentItem: ColumnLayout {
            spacing: 3

            Item { Layout.fillHeight: true }
            IconImage {
                Layout.alignment: Qt.AlignHCenter
                source: tabButton.shownIcon ? "icons/" + tabButton.shownIcon + ".svg" : ""
                sourceSize: Qt.size(26, 26)
                color: tabButton.current ? Theme.accent : "white"
            }
            Label {
                Layout.alignment: Qt.AlignHCenter
                visible: tabButton.shownLabel !== ""
                text: tabButton.shownLabel
                font.pixelSize: 13
                font.weight: Font.DemiBold
                color: tabButton.current ? Theme.accent : "white"
            }
            Item { Layout.fillHeight: true }
        }
    }

    Component {
        id: homeView

        Phone.PhoneHome {
            order: tabStore.homeOrder
            onOpenList: (heading, entries) => stack.push(albumListPage, { heading: heading, entries: entries })
            onOpenAlbum: row => window.openAlbum(row)
            onOpenArtist: name => window.openArtist(name)
            onOpenTab: key => key === "listening" ? window.showTab(key) : window.switchView(key) // Albums/Tracks: the bar slot follows
            onOpenPlaylists: stack.push(playlistsView)
            onOpenPlaylist: id => {
                PlaylistController.currentId = id
                stack.push(playlistPage)
            }
        }
    }

    function openSection(name) {
        LibraryController.filter = "" // a search stays only between Albums and Tracks
        if (name === "settings")
            stack.push(settingsPage)
        else if (name === "library")
            stack.push(libraryPage)
        else if (name === "sync")
            stack.push(syncPage)
        else if (name === "customization")
            stack.push(tabsPage)
        else if (name === "playlists")
            stack.push(playlistsView)
        else if (name === "search")
            stack.push(searchView)
        else if (name === "favorites")
            stack.push(songsPage, { source: "playlist",
                                    tracks: LibraryController.favoriteTracks(100000) })
        else
            stack.push(songsPage, { source: "library",
                                    tracks: LibraryController.tracksFor(LibraryController.albums.allUrls()) })
    }

    // highlight: a song on the album to point out (from Listening's top songs).
    function openAlbum(row, highlight) {
        if (row < 0)
            return
        if (stack.currentItem && stack.currentItem.albumRow === row) { // already on it: only point the song out
            if (highlight)
                stack.currentItem.pointOut(highlight)
            return
        }
        const info = LibraryController.albums.albumInfo(row)
        stack.push(albumPage, { albumRow: row, heading: info.title, subheading: info.artist, cover: info.coverUrl,
                                year: info.year || 0, rating: info.rating || 0, highlightUrl: highlight || "" })
    }

    function openArtist(name) {
        if (name !== "")
            stack.push(artistPage, { artist: name })
    }

    readonly property bool covered: songPicker.visible || trackMenu.visible

    // Android Back (AndroidMediaSession): close what is on top, else go back a page. false = at the root.
    function handleBack() {
        if (patchNotes.opened) {
            patchNotes.close()
            return true
        }
        if (songPicker.opened) {
            songPicker.close()
            return true
        }
        if (trackMenu.opened) {
            trackMenu.close()
            return true
        }
        if (nowPlaying.opened) {
            nowPlaying.close()
            return true
        }
        if (stack.currentItem && stack.currentItem.selecting) {
            stack.currentItem.cancelSelect()
            return true
        }
        if (stack.depth > 1) {
            stack.pop()
            return true
        }
        if (tab !== "home") {
            showTab("home")
            return true
        }
        return false
    }

    // Long press on a song or album, anywhere on the phone UI.
    function openTrackMenu(urls, title, artist, compact) {
        if (urls.length === 0)
            return
        const page = stack.currentItem
        trackMenu.selection = false
        trackMenu.selectable = !compact && urls.length === 1 && !!page && page.canSelect !== undefined && page.canSelect(urls[0])
        trackMenu.show(urls, title || "", artist || "", compact)
    }
    function openSelectionMenu(urls) { // songs picked in a PhoneTrackList
        trackMenu.selection = true
        trackMenu.selectable = false
        trackMenu.show(urls, qsTr("%1 selected").arg(urls.length), "", false)
    }
    // The picker for a new playlist, with these songs ticked; showAfter opens the playlist once made.
    function newPlaylist(urls, name, showAfter) {
        songPicker.openNew(urls, name, showAfter)
    }
    function albumMenu(row) {
        const info = LibraryController.albums.albumInfo(row)
        openTrackMenu(LibraryController.albums.urlsOf(row), info.title, info.artist)
    }

    function openQueue() {
        stack.push(queuePage)
    }
    function openEqualizer() {
        stack.push(equalizerPage)
    }

    // iPhone: songs an auto-sync left for the user to check, until told with the app on screen (Android posts a
    // notification). shortcut: lost if iOS ends the app before that; Prepare still shows them.
    property int toDelete: 0
    function tellDeletes() {
        if (toDelete === 0 || Qt.application.state !== Qt.ApplicationActive)
            return false
        showToast(qsTr("%n songs to delete", "", toDelete), qsTr("Sync"), () => openSection("sync"))
        toDelete = 0
        return true
    }
    Connections {
        target: Qt.application
        function onStateChanged() { window.tellDeletes() }
    }
    Connections {
        target: LastFmController
        function onPlaysRefused(message) { window.showToast(message) }
    }
    Connections {
        target: WifiSyncController
        function onDeletesWaiting(count) { if (Qt.platform.os === "ios") window.toDelete = count }
        function onSyncFinished(status) {
            if (!window.tellDeletes())
                window.showToast(status)
        }
        function onEqualizerPresetsReceived(json) { Effects.setPresets(json) }
    }

    // A notice at the top, optionally with a button (e.g. Undo), which keeps it up longer.
    function showToast(text, actionText, action) {
        toast.text = text
        toastAction.text = actionText ?? ""
        toastAction.run = action ?? null
        toastHide.interval = action ? 6000 : text.length > 60 ? 4500 : 2200 // a long error needs reading time
        toast.opacity = 1
        toastHide.restart()
    }
    Label {
        id: toast

        z: 100
        anchors.horizontalCenter: parent.horizontalCenter
        y: parent.height * 0.12
        width: Math.min(implicitWidth, parent.width - 32) // a long message wraps instead of running off screen
        wrapMode: Text.Wrap
        opacity: 0
        padding: 12
        leftPadding: 20
        rightPadding: toastAction.visible ? toastAction.width + 12 : 20
        font.pixelSize: 15
        background: Rectangle { color: Theme.card; radius: Math.min(height / 2, 24) }
        Behavior on opacity { NumberAnimation { duration: 200 } }
        Timer { id: toastHide; interval: 2200; onTriggered: toast.opacity = 0 }
        Button {
            id: toastAction

            property var run: null

            anchors.right: parent.right
            anchors.rightMargin: 6
            anchors.verticalCenter: parent.verticalCenter
            visible: text !== "" && toast.opacity > 0
            flat: true
            Material.foreground: Theme.accent
            onClicked: {
                toast.opacity = 0
                run()
            }
        }
    }

    Component {
        id: albumsView

        Phone.PhoneAlbums {
            onOpenAlbum: row => window.openAlbum(row)
            onShowTracks: window.switchView("tracks")
        }
    }

    Component {
        id: listeningView

        Phone.PhoneListening {
            onOpenArtist: name => window.openArtist(name)
            onOpenAlbum: (row, highlight) => window.openAlbum(row, highlight)
        }
    }

    Component {
        id: moreView

        Phone.PhoneMore {
            onOpenSection: name => window.openSection(name)
        }
    }

    Component {
        id: settingsPage

        Phone.PhoneSettings { onBack: stack.pop() }
    }

    Component {
        id: artistPage

        Phone.PhoneArtist {
            onBack: stack.pop()
            onOpenAlbum: row => window.openAlbum(row)
        }
    }

    Component {
        id: libraryPage

        Phone.PhoneLibrary { onBack: stack.pop() }
    }

    Component {
        id: syncPage

        Phone.PhoneSync { onBack: stack.pop() }
    }

    Component {
        id: tabsPage

        Flickable { // More → Customization: accent color and what the first three tabs open
            contentWidth: width
            boundsBehavior: Flickable.StopAtBounds
            contentHeight: tabsColumn.implicitHeight

            ColumnLayout {
                id: tabsColumn

                width: parent.width
                spacing: 6

                IconButton {
                    Layout.topMargin: 8
                    Layout.leftMargin: 8
                    iconName: "back"
                    tip: qsTr("Back")
                    iconSize: 26
                    onClicked: stack.pop()
                }
                Label {
                    Layout.leftMargin: 20
                    Layout.bottomMargin: 10
                    text: qsTr("Customization")
                    font.pixelSize: 22
                    font.bold: true
                }
                Label {
                    Layout.leftMargin: 20
                    Layout.topMargin: 10
                    text: qsTr("Accent color")
                    font.pixelSize: 13
                    font.letterSpacing: 2
                    font.capitalization: Font.AllUppercase
                    color: Theme.accent
                }
                Flow {
                    Layout.fillWidth: true
                    Layout.leftMargin: 20
                    Layout.rightMargin: 20
                    Layout.bottomMargin: 16
                    spacing: 12

                    Repeater {
                        model: Theme.accents
                        delegate: AbstractButton {
                            id: swatch

                            required property var modelData
                            required property int index

                            width: 40
                            height: 40
                            Accessible.name: modelData.name
                            onClicked: Theme.accentIndex = index
                            background: Rectangle {
                                radius: width / 2
                                color: swatch.modelData.color
                                border.width: Theme.accentIndex === swatch.index ? 3 : 0
                                border.color: "white"
                            }
                        }
                    }
                }
                Label {
                    Layout.leftMargin: 20
                    Layout.topMargin: 10
                    text: qsTr("Bottom bar")
                    font.pixelSize: 13
                    font.letterSpacing: 2
                    font.capitalization: Font.AllUppercase
                    color: Theme.accent
                }
                Repeater {
                    model: 4
                    delegate: RowLayout {
                        id: slotRow

                        required property int index
                        readonly property var choices: Object.keys(window.destinations).filter(k => k !== "more")

                        Layout.fillWidth: true
                        Layout.leftMargin: 20
                        Layout.rightMargin: 20

                        Label {
                            Layout.fillWidth: true
                            text: qsTr("Button %1").arg(slotRow.index + 1)
                            font.pixelSize: 17
                        }
                        ComboBox {
                            Layout.preferredWidth: 190
                            model: slotRow.choices.map(k => window.destinations[k].label)
                            currentIndex: slotRow.choices.indexOf(window.tabKeys[slotRow.index])
                            onActivated: i => window.setTabSlot(slotRow.index, slotRow.choices[i])
                        }
                    }
                }
                Label {
                    Layout.leftMargin: 20
                    Layout.topMargin: 20
                    text: qsTr("Home page order")
                    font.pixelSize: 13
                    font.letterSpacing: 2
                    font.capitalization: Font.AllUppercase
                    color: Theme.accent
                }
                Item { // rows dragged by their handle; the order is saved when one is let go
                    id: orderList

                    readonly property int rowHeight: 56
                    readonly property var names: ({ added: qsTr("Recently added"), played: qsTr("Recently played"),
                                                    released: qsTr("Recently released"), playlists: qsTr("Playlists") })
                    property var order: tabStore.homeOrder.split(",")

                    Layout.fillWidth: true
                    Layout.preferredHeight: order.length * rowHeight

                    Repeater {
                        model: ["added", "played", "released", "playlists"] // fixed: reordering must not rebuild a dragged row
                        delegate: Rectangle {
                            id: orderRow

                            required property string modelData
                            readonly property int slot: orderList.order.indexOf(modelData)

                            width: orderList.width
                            height: orderList.rowHeight
                            y: slot * orderList.rowHeight // the drag takes over y; restored on release
                            z: drag.active ? 1 : 0
                            color: drag.active ? Qt.rgba(1, 1, 1, 0.08) : "transparent"
                            radius: 10
                            Behavior on y { enabled: !drag.active; NumberAnimation { duration: 150 } }

                            Label {
                                anchors.left: parent.left
                                anchors.leftMargin: 20
                                anchors.verticalCenter: parent.verticalCenter
                                text: orderList.names[orderRow.modelData] || orderRow.modelData
                                font.pixelSize: 17
                            }
                            Item { // only the handle drags, so the page still scrolls over the rows
                                anchors.right: parent.right
                                width: 64
                                height: parent.height

                                IconImage {
                                    anchors.centerIn: parent
                                    source: "icons/drag_handle.svg"
                                    sourceSize: Qt.size(26, 26)
                                    color: drag.active ? Theme.accent : Theme.muted
                                }
                            DragHandler {
                                id: drag

                                target: orderRow
                                xAxis.enabled: false
                                yAxis.minimum: 0
                                yAxis.maximum: orderList.height - orderList.rowHeight
                                onActiveChanged: {
                                    if (active)
                                        return
                                    orderRow.y = Qt.binding(() => orderRow.slot * orderList.rowHeight)
                                    tabStore.homeOrder = orderList.order.join(",")
                                }
                            }
                            }
                            onYChanged: {
                                if (!drag.active)
                                    return
                                const target = Math.round(y / orderList.rowHeight)
                                if (target !== slot && target >= 0 && target < orderList.order.length) {
                                    const keys = orderList.order.slice()
                                    keys.splice(slot, 1)
                                    keys.splice(target, 0, modelData)
                                    orderList.order = keys
                                }
                            }
                        }
                    }
                }
                Item { Layout.preferredHeight: 24 }
            }
        }
    }

    Component {
        id: albumListPage

        Phone.PhoneAlbumList {
            onBack: stack.pop()
            onOpenAlbum: row => window.openAlbum(row)
        }
    }

    Component {
        id: songsPage

        Phone.PhoneTrackList {
            heading: source === "library" ? qsTr("Tracks") : qsTr("Favorites") // bound, so it follows the language
            onBack: stack.pop()
            onShowAlbums: window.switchView("albums")
        }
    }

    Component {
        id: albumPage

        Phone.PhoneTrackList {
            property int albumRow: -1

            tracks: LibraryController.albums.tracksOf(albumRow)
            moreBy: LibraryController.albums.albumsBy(subheading, heading)
            source: "album"
            artistLink: true
            onBack: stack.pop()
            onOpenArtist: name => window.openArtist(name)
            onOpenAlbum: row => window.openAlbum(row)
        }
    }

    Component {
        id: playlistsView

        Phone.PhonePlaylists {
            onBack: stack.pop()
            onOpenPlaylist: id => {
                PlaylistController.currentId = id
                stack.push(playlistPage)
            }
        }
    }

    Component {
        id: playlistPage

        Phone.PhoneTrackList {
            heading: PlaylistController.currentName
            subheading: qsTr("%1 songs").arg(tracks.length)
            cover: PlaylistController.currentCover
            source: "playlist"
            editable: true
            onAddSongs: songPicker.openToAdd()
            onEditPicture: playlistEditor.editPicture(PlaylistController.playlists.find(p => p.id === PlaylistController.currentId))
            onEditName: playlistEditor.editName(PlaylistController.playlists.find(p => p.id === PlaylistController.currentId))
            tracks: PlaylistController.currentTracks
            onBack: stack.pop()
        }
    }

    Component {
        id: searchView

        Phone.PhoneSearch {
            recents: tabStore.recentSearches
            onRecentsEdited: json => tabStore.recentSearches = json
            onOpenAlbum: (row, highlight) => window.openAlbum(row, highlight)
            onOpenArtist: name => window.openArtist(name)
            onOpenSongs: (heading, tracks) => stack.push(songsPage, { source: "library", heading: heading, tracks: tracks })
            onBack: stack.pop()
        }
    }

    Component {
        id: equalizerPage

        Phone.PhoneEqualizer { onBack: stack.pop() }
    }

    Component {
        id: queuePage

        Phone.PhoneQueue { onBack: stack.pop() }
    }

    Phone.PhonePlaylistEditor { id: playlistEditor }

    Phone.PhoneSongPicker {
        id: songPicker

        onDropKeyboard: window.dropKeyboard()
        parent: Overlay.overlay
        width: window.width
        height: window.height
        onCreated: id => {
            PlaylistController.currentId = id
            stack.push(playlistPage)
        }
    }

    PatchNotes {
        id: patchNotes
    }

    Phone.PhoneTrackMenu {
        id: trackMenu

        parent: Overlay.overlay
        onOpenArtist: name => { nowPlaying.close(); window.openArtist(name) }
        onOpenAlbum: (row, highlight) => { nowPlaying.close(); window.openAlbum(row, highlight) }
        onEditInfo: urls => tagEditor.edit(urls)
        onAdjustVolume: urls => volumeDialog.ask(urls)
        onDeleteSongs: urls => window.askDelete(urls)
        onSelect: song => stack.currentItem.toggle(song)
    }
    Phone.PhoneTagEditor { id: tagEditor }

    function askDelete(urls) {
        deleteDialog.urls = urls
        deleteDialog.open()
    }

    Dialog { // deleting is for good on Android (no recycle bin): ask first
        id: deleteDialog

        property var urls: []

        parent: Overlay.overlay
        anchors.centerIn: parent
        width: Math.min(parent.width - 48, 380)
        modal: true
        Overlay.modal: Rectangle { color: Qt.rgba(0, 0, 0, 0.6); Behavior on opacity { NumberAnimation { duration: 200 } } } // dims (Material's dark theme lightens)
        title: qsTr("Delete %n songs?", "", urls.length)
        standardButtons: Dialog.Cancel | Dialog.Ok
        onAccepted: {
            if (stack.currentItem && stack.currentItem.selecting)
                stack.currentItem.cancelSelect()
            const error = LibraryController.deleteAlbum(urls)
            // songs grim did not make: Android asks the user itself; the library follows LibraryController.deleted
            if (error !== "" && !LibraryController.requestSystemAccess(urls, true))
                window.showToast(error)
        }

        Label {
            width: parent.width
            text: deleteDialog.urls.map(u => decodeURIComponent(u.toString()).replace(/^file:\/\//, "")).join("\n")
            wrapMode: Text.WrapAnywhere
            maximumLineCount: 6
            elide: Text.ElideRight
            color: Theme.muted
        }
    }

    Dialog { // a song's own volume in dB (LibraryController.setReplayGainDb), as on the desktop
        id: volumeDialog

        property var urls: []
        property real tagDb: NaN

        function ask(fileUrls) {
            urls = fileUrls
            tagDb = LibraryController.tagGainDb(fileUrls[0])
            const own = LibraryController.replayGainDb(fileUrls[0])
            gainSlider.value = !isNaN(own) ? own : 0
            open()
        }
        function dbText(db) {
            return qsTr("%1 dB").arg((db > 0 ? "+" : "") + db.toFixed(1))
        }

        parent: Overlay.overlay
        anchors.centerIn: parent
        width: Math.min(parent.width - 32, 420)
        modal: true
        Overlay.modal: Rectangle { color: Qt.rgba(0, 0, 0, 0.6); Behavior on opacity { NumberAnimation { duration: 200 } } } // dims (Material's dark theme lightens)
        title: urls.length > 1 ? qsTr("Volume adjustment (%1 tracks)").arg(urls.length) : qsTr("Volume adjustment")
        standardButtons: Dialog.Save | Dialog.Reset | Dialog.Cancel
        onAccepted: LibraryController.setReplayGainDb(urls, gainSlider.value)
        onReset: {
            LibraryController.setReplayGainDb(urls, NaN)
            close()
        }

        ColumnLayout {
            width: parent.width
            spacing: 4

            RowLayout {
                Layout.fillWidth: true
                Slider {
                    id: gainSlider
                    Layout.fillWidth: true
                    from: -20
                    to: 20
                    stepSize: 0.5
                }
                Label { text: volumeDialog.dbText(gainSlider.value) }
            }
            Label {
                Layout.fillWidth: true
                wrapMode: Text.Wrap
                color: Theme.muted
                text: (isNaN(volumeDialog.tagDb) ? "" : qsTr("The file's ReplayGain tag suggests %1.").arg(volumeDialog.dbText(volumeDialog.tagDb)) + " ")
                      + qsTr("Reset removes the adjustment.")
            }
        }
    }

    Phone.PhoneNowPlaying {
        id: nowPlaying

        width: window.width
        height: window.height
        playingFrom: window.playingFrom
        onOpenAlbum: (row, highlight) => window.openAlbum(row, highlight)
        onOpenArtist: name => window.openArtist(name)
        onOpenQueue: window.openQueue()
        onOpenPlayingFrom: window.openPlayingFrom()
    }
}
