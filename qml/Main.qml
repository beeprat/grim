import QtCore
import QtQuick
import QtQuick.Layouts
import QtQuick.Effects
import QtQuick.Dialogs
// Importing the Material module directly selects the style at compile time.
import QtQuick.Controls.Material
import MusicPlayer

ApplicationWindow {
    id: root

    // Index of the page in the StackLayout: 0 Library, 1 Playlists, 2 Statistics, 3 Soulseek, 4 Settings, 5 Home.
    property int page: 5
    // slskd answered (logged in or not, or asking for an API key); the Soulseek page needs it.
    readonly property bool slskdDetected: SlskdController.status !== SlskdController.Offline
                                          && SlskdController.status !== SlskdController.Checking
    // slskd went away while its page was open: back to the library.
    onSlskdDetectedChanged: if (!slskdDetected && page === 3) page = 0

    // ---- Arranged panels (Settings → Appearance). The panels are a tree of rows and columns
    // (core/PanelLayout), so they always fill the area and never overlap. An empty tree is the classic
    // layout below, pixel for pixel. Dragging a panel moves it beside another one (or trades places, or
    // takes a whole side); dragging a gap resizes. The sidebar can sit on any of the four edges.
    property bool editLayout: false
    readonly property var panelNames: ({
        pages: qsTr("Pages"), seek: qsTr("Seek bar"), nowPlaying: qsTr("Now playing"), lyrics: qsTr("Lyrics"),
        rating: qsTr("Rating"), volume: qsTr("Volume"), controls: qsTr("Playback controls")
    })

    // The lyrics panel, shown or hidden with the lyrics button on the now-playing panel. Remembered.
    property alias lyricsVisible: nowPlayingSettings.lyricsVisible

    Settings {
        id: nowPlayingSettings

        category: "nowPlaying"
        property bool lyricsVisible: true
    }

    // Lyrics nobody can see don't follow playback: panel hidden, or window in the tray / minimized.
    Binding {
        target: PlayerController
        property: "lyricsShown"
        value: root.lyricsVisible && root.visibility !== Window.Hidden && root.visibility !== Window.Minimized
    }

    // Statistics milestones: medal sets, each tier won once its value reaches it. Newly won medals show in
    // the toast; the count already announced per set is remembered so a restart doesn't repeat them.
    readonly property var medalSets: [
        { key: "listenTime", name: qsTr("Listening time"), tiers: [24, 50, 100, 150, 250] },
        { key: "librarySize", name: qsTr("Library size"), tiers: [100, 250, 500, 1000, 2000] }
    ]

    function medalValue(set) {
        return set.key === "listenTime" ? StatsController.allTimeListenedMs / 3600000 : LibraryController.tracks.total
    }

    function medalsWon(set) {
        const value = medalValue(set)
        return set.tiers.filter(t => value >= t).length
    }

    function medalLabel(set, i) {
        return set.key === "listenTime" ? qsTr("%1h").arg(set.tiers[i])
                                       : Number(set.tiers[i]).toLocaleString(Qt.locale(), "f", 0)
    }

    function medalGoal(set, i) {
        return set.key === "listenTime"
               ? qsTr("Listen to %1 hours of music").arg(set.tiers[i])
               : qsTr("Have %1 songs in your library").arg(Number(set.tiers[i]).toLocaleString(Qt.locale(), "f", 0))
    }

    Settings {
        id: medalSettings

        category: "milestones"
        property int listenTime: -1 // medals announced; -1 = not yet counted (key renamed when tiers changed)
        property int librarySize: -1
    }

    // shortcut: listening time only updates when StatsController refreshes (Home, Statistics), so a listening
    // medal can toast late; call refresh on track change if that matters.
    function checkMedals() {
        for (const set of medalSets) {
            if (medalValue(set) <= 0)
                continue // not loaded yet: counting now would announce every medal on the first load
            const won = medalsWon(set)
            const announced = medalSettings[set.key]
            if (announced >= 0 && won > announced)
                toast.show(qsTr("Medal unlocked: %1").arg(medalGoal(set, won - 1)))
            if (won > announced)
                medalSettings[set.key] = won // never lowered, so losing songs and re-adding them stays quiet
        }
    }

    Connections { // presets made, renamed or deleted on the phone, from Wi-Fi sync
        target: WifiSyncController
        function onEqualizerPresetsReceived(json) { Effects.setPresets(json) }
    }
    Connections {
        target: StatsController
        function onTotalsChanged() { root.checkMedals() }
    }
    Connections {
        target: LibraryController.tracks
        function onCountChanged() { root.checkMedals() }
    }

    Settings {
        id: layoutSettings

        category: "layout"
        property string tree: ""
        property string hiddenPanels: ""
        property string sidebar: "left" // left, right, top, bottom
        property string rail: "" // the sidebar buttons' keys in the user's order, "" = as written
    }

    // Panels hidden while arranging; they keep their place in the tree and take no room.
    readonly property var hiddenPanels: layoutSettings.hiddenPanels === "" ? [] : layoutSettings.hiddenPanels.split(",")
    // Lyrics switched off give their room away too, except while arranging.
    readonly property var unplacedPanels: lyricsVisible || editLayout || hiddenPanels.includes("lyrics")
                                          ? hiddenPanels : hiddenPanels.concat("lyrics")
    readonly property rect panelArea: Qt.rect(0, 0, panelGrid.width, panelGrid.height)
    readonly property var placement: classicLayout ? ({}) : PanelArranger.place(layoutSettings.tree, panelArea, unplacedPanels)
    // What arranging started from: left unchanged, the classic layout comes back.
    property string startTree: ""

    function hidePanel(id) {
        layoutSettings.hiddenPanels = hiddenPanels.concat(id).join(",")
    }

    function showPanel(id) {
        layoutSettings.hiddenPanels = hiddenPanels.filter(other => other !== id).join(",")
    }

    // The classic layout as a tree, at the current size.
    function classicTree() {
        const leaf = (id, key, value) => key ? { id: id, [key]: value } : { id: id }
        return JSON.stringify({ dir: "row", items: [
            { dir: "column", items: [leaf("pages"), leaf("seek", "size", 64)] },
            { dir: "column", size: classicSideWidth, items: [
                leaf("nowPlaying", "weight", Math.max(1, nowPlayingCard.implicitHeight)),
                leaf("lyrics", "weight", Math.max(1, classicRect("lyrics")[3])),
                leaf("rating", "size", 52), leaf("volume", "size", 52), leaf("controls", "size", 64)] }
        ] })
    }

    // Where dragging panel `id` to point (x, y) of the grid puts it: the new tree, or "" for no change.
    function dropTree(id, x, y) {
        const W = panelGrid.width
        const H = panelGrid.height
        const edge = 10 // or past the grid's edge
        let target = ""
        let zone = ""
        const toEdges = { left: x, right: W - x, top: y, bottom: H - y }
        const nearest = Object.keys(toEdges).reduce((a, b) => toEdges[a] <= toEdges[b] ? a : b)
        if (toEdges[nearest] < edge) {
            zone = nearest
        } else {
            for (const other in placement.panels) {
                const r = placement.panels[other]
                if (x < r.x || x > r.x + r.width || y < r.y || y > r.y + r.height)
                    continue
                const sides = { left: (x - r.x) / r.width, right: (r.x + r.width - x) / r.width,
                                top: (y - r.y) / r.height, bottom: (r.y + r.height - y) / r.height }
                const side = Object.keys(sides).reduce((a, b) => sides[a] <= sides[b] ? a : b)
                target = other
                zone = sides[side] > 0.3 ? "center" : side
                break
            }
        }
        if (zone === "" || target === id)
            return ""
        const tree = PanelArranger.move(layoutSettings.tree, id, target, zone, panelArea, unplacedPanels)
        return tree === layoutSettings.tree ? "" : tree
    }

    // The edge of the window area nearest to point (x, y) of zoomArea's content: where the sidebar goes.
    function sidebarSide(x, y) {
        const d = { left: x / shell.width, right: 1 - x / shell.width, top: y / shell.height, bottom: 1 - y / shell.height }
        return Object.keys(d).reduce((a, b) => d[a] <= d[b] ? a : b)
    }

    // ---- Classic layout: the default until a panel is moved, pixel for pixel as before the grid:
    // pages + seek bar on the left; a side column (240-300 px) with now playing on top, lyrics under
    // it, then rating (52 px), volume (52 px) and controls (64 px, level with the seek bar).
    // The arranged layout is one for all pages but Statistics and Settings, which keep the classic one.
    readonly property bool arrangeable: page !== 2 && page !== 4
    readonly property bool classicLayout: layoutSettings.tree === "" || !arrangeable
    onPageChanged: {
        if (page === 2 || page === 4) // `arrangeable` may not have followed `page` yet
            editLayout = false
        if (page !== 0) {
            LibraryController.filter = "" // a search is for the library only; Home counts follow it otherwise
        }
        // A genre opened from Statistics is a detour: leaving the library drops it.
        if (page !== 0 && libraryPage.statsGenre !== "") {
            if (LibraryController.genreFilter === libraryPage.statsGenre)
                LibraryController.genreFilter = ""
            libraryPage.statsGenre = ""
        }
    }
    Connections {
        target: Theme
        function onArrangePanelsChanged() { if (!Theme.arrangePanels) root.editLayout = false }
    }
    readonly property real classicSideWidth: Math.round(Math.max(240, Math.min(300, root.width / Theme.uiScale * 0.27)))
    // Cover size of the classic now-playing card: 45 % of the side column's free height with lyrics,
    // 70 % without. Also the now-playing text scale in every layout.
    readonly property real classicCoverSide: Math.max(0, Math.min(classicSideWidth - 32,
                                                                  (panelGrid.height - 64 - 52 - 52 - 3 * panelGrid.gap)
                                                                  * (lyricsVisible ? 0.45 : 0.7)))

    // [x, y, width, height] in pixels inside the panel grid.
    function classicRect(id) {
        const W = panelGrid.width
        const H = panelGrid.height
        const g = panelGrid.gap
        const sw = classicSideWidth
        const sx = W - sw
        const controlsY = H - 64
        const volumeY = controlsY - g - 52
        const ratingY = volumeY - g - 52
        const npHeight = nowPlayingCard.implicitHeight
        const npY = lyricsVisible ? 0 : ratingY - g - npHeight
        switch (id) {
        case "pages": return [0, 0, sx - g, controlsY - g]
        case "seek": return [0, controlsY, sx - g, 64]
        case "controls": return [sx, controlsY, sw, 64]
        case "volume": return [sx, volumeY, sw, 52]
        case "rating": return [sx, ratingY, sw, 52]
        case "nowPlaying": return [sx, npY, sw, npHeight]
        case "lyrics": return [sx, npHeight + g, sw, Math.max(0, ratingY - g - npHeight - g)]
        }
        return [0, 0, 0, 0]
    }

    onEditLayoutChanged: {
        if (editLayout) {
            if (layoutSettings.tree === "") {
                startTree = classicTree()
                layoutSettings.tree = startTree
            }
        } else if (startTree !== "") {
            if (layoutSettings.tree === startTree && hiddenPanels.length === 0)
                layoutSettings.tree = ""
            startTree = ""
        }
    }

    function resetLayout() {
        const arranging = editLayout
        editLayout = false
        layoutSettings.tree = ""
        layoutSettings.hiddenPanels = ""
        layoutSettings.sidebar = "left"
        layoutSettings.rail = ""
        editLayout = arranging
    }

    // A stored layout that does not read back (edited by hand, or from another version) is dropped.
    Component.onCompleted: {
        if (layoutSettings.tree !== "" && !PanelArranger.place(layoutSettings.tree, Qt.rect(0, 0, 800, 600), []).panels)
            layoutSettings.tree = ""
    }

    // Sidebar entry: icon only; the name is the tooltip and the accessible name.
    // A page of the StackLayout, built off the UI thread a few seconds after startup (so its first
    // opening is instant and startup is not slowed), or right away if opened before that.
    component LazyPage: Loader {
        id: lazy

        required property int pageIndex

        active: false
        asynchronous: true
        Connections {
            target: root
            function onPageChanged() {
                if (root.page === lazy.pageIndex)
                    lazy.active = true
            }
        }
        Timer {
            running: !lazy.active
            interval: 2000 + lazy.pageIndex * 500
            onTriggered: lazy.active = true
        }
    }

    // One panel. While arranging an overlay covers it: drag it to move the panel; an outline shows where
    // it would end up.
    component PanelSlot: Item {
        id: slot

        required property string panelId
        default property alias content: holder.data
        // Rectangle the panel would get if dropped now, or null.
        property var preview: null

        readonly property var placed: {
            if (root.classicLayout) {
                const c = root.classicRect(panelId)
                return Qt.rect(c[0], c[1], c[2], c[3])
            }
            return (root.placement.panels && root.placement.panels[panelId]) || Qt.rect(0, 0, 0, 0)
        }

        visible: (root.classicLayout || !root.hiddenPanels.includes(panelId)) && placed.width > 0 && placed.height > 0
        x: placed.x
        y: placed.y
        width: placed.width
        height: placed.height

        Item {
            id: holder

            anchors.fill: parent
            clip: true
        }

        Rectangle {
            visible: slot.preview !== null
            parent: panelGrid
            z: 20
            x: slot.preview ? slot.preview.x : 0
            y: slot.preview ? slot.preview.y : 0
            width: slot.preview ? slot.preview.width : 0
            height: slot.preview ? slot.preview.height : 0
            radius: Theme.radius
            color: Qt.alpha(Theme.accent, 0.25)
            border.width: 3
            border.color: Theme.accent
        }

        Rectangle {
            anchors.fill: parent
            visible: root.editLayout
            radius: Theme.radius
            color: Qt.rgba(0, 0, 0, slot.preview !== null ? 0.7 : 0.45)
            border.width: 2
            border.color: Qt.rgba(1, 1, 1, 0.35)
            clip: true

            Label {
                anchors.centerIn: parent
                width: Math.min(implicitWidth, (rotation ? parent.height : parent.width) - 8)
                elide: Text.ElideRight
                text: "⠿  " + root.panelNames[slot.panelId]
                font.pixelSize: 15
                font.weight: Font.DemiBold
                rotation: parent.width < 90 && parent.height > parent.width ? -90 : 0
            }

            // Takes every click while arranging.
            MouseArea {
                property string tree: ""

                property point from
                property bool dragging: false

                function update(mouse) {
                    // A click with a shaky hand moves nothing.
                    dragging = dragging || Math.abs(mouse.x - from.x) + Math.abs(mouse.y - from.y) > 10
                    if (!dragging)
                        return
                    const p = mapToItem(panelGrid, mouse.x, mouse.y)
                    tree = root.dropTree(slot.panelId, p.x, p.y)
                    slot.preview = tree === "" ? null
                                   : PanelArranger.place(tree, root.panelArea, root.unplacedPanels).panels[slot.panelId]
                }

                anchors.fill: parent
                cursorShape: pressed ? Qt.ClosedHandCursor : Qt.OpenHandCursor
                preventStealing: true
                onPressed: (mouse) => {
                    tree = ""
                    from = Qt.point(mouse.x, mouse.y)
                    dragging = false
                }
                onPositionChanged: (mouse) => update(mouse)
                onReleased: {
                    slot.preview = null
                    if (tree !== "")
                        layoutSettings.tree = tree
                    tree = ""
                }
                onCanceled: {
                    slot.preview = null
                    tree = ""
                }
            }

            // Hide: shown again from the sidebar while arranging.
            IconButton {
                anchors.right: parent.right
                anchors.top: parent.top
                width: Math.min(32, parent.width)
                height: Math.min(32, parent.height)
                padding: 0
                iconName: "close"
                iconSize: 16
                tip: qsTr("Hide panel")
                onClicked: root.hidePanel(slot.panelId)
            }
        }
    }

    // Menus of the sidebar's buttons open away from the edge it is on.
    function popupBeside(menu, button) {
        const side = layoutSettings.sidebar
        // implicit sizes: the menu has none of its own until it has been open once
        menu.popup(side === "left" ? button.width + 4 : side === "right" ? -menu.implicitWidth - 4 : 0,
                   side === "top" ? button.height + 4 : side === "bottom" ? -menu.implicitHeight - 4 : 0)
    }

    // Sidebar entry: icon only; the name is the accessible name.
    component NavButton: ItemDelegate {
        id: navItem

        property int page: -1 // -1: not a page button (e.g. the layout toggle)
        property string key // its place in the saved order
        property bool available: true // false: greyed out and goes nowhere, but can still be held and moved
        property bool dragging: false // held down: follows the mouse to a new place

        readonly property bool horizontal: shell.sidebarHorizontal

        Layout.fillWidth: !horizontal
        Layout.fillHeight: horizontal
        Layout.row: horizontal ? 0 : rail.slots[key]
        Layout.column: horizontal ? rail.slots[key] : 0
        // Up to 56 px along the sidebar, less when all of them (11 while arranging) would not fit.
        readonly property real cell: Math.max(24, Math.min(56, ((horizontal ? sidebar.width : sidebar.height) - 16) / 11 - 4))

        Layout.preferredHeight: horizontal ? 56 : cell
        Layout.preferredWidth: horizontal ? cell : -1
        display: AbstractButton.IconOnly
        icon.width: 24
        icon.height: 24
        icon.color: highlighted ? Theme.on : Theme.off
        highlighted: page >= 0 && root.page === page
        onClicked: if (page >= 0 && available) root.page = page
        onPressAndHold: dragging = true // no click follows
        scale: dragging ? 1.15 : 1

        PointHandler {
            onActiveChanged: if (!active) navItem.dragging = false
            onPointChanged: {
                if (navItem.dragging && active)
                    rail.drag(navItem, navItem.mapToItem(rail, point.position.x, point.position.y))
            }
        }

        background: Rectangle {
            radius: Math.min(Theme.radius, 12)
            color: navItem.highlighted ? Theme.selected
                 : navItem.hovered || navItem.dragging ? Theme.hover
                 : "transparent"

            Behavior on color {
                ColorAnimation { duration: 120 }
            }
        }
    }

    width: 1200
    height: 760
    minimumWidth: Qt.platform.os === "android" ? 0 : 800
    minimumHeight: Qt.platform.os === "android" ? 0 : 500
    visible: true
    title: Qt.application.displayName
    // Own title bar (TitleBar.qml); the native frame and its resize border are gone.
    flags: Qt.platform.os === "android" ? Qt.Window : Qt.Window | Qt.FramelessWindowHint

    Material.theme: Material.Dark
    Material.accent: Theme.accent
    Material.background: Theme.card // popups, menus, combo box lists
    color: Theme.window

    // Settings → Appearance → Background image: blurred (Theme.backgroundBlur) and darkened behind the
    // see-through panels.
    background: Rectangle {
        color: Theme.window

        // A video (webm, mp4) plays muted on a loop; anything else is a still picture. Both come
        // already blurred and darkened from C++ (core/WallpaperBlur), so resizing only stretches them.
        readonly property bool video: /\.(webm|mp4)$/i.test(Theme.backgroundImage.toString())

        Image {
            anchors.fill: parent
            visible: !parent.video && Theme.backgroundImage !== ""
            source: visible ? "image://wallpaper/" + Math.round(Theme.backgroundBlur * 1000) + "/"
                              + encodeURIComponent(Theme.backgroundImage) : ""
            fillMode: Theme.backgroundFill
            asynchronous: true
            retainWhileLoading: true // no flash while the Blur slider moves
            cache: false
        }

        WallpaperVideo {
            anchors.fill: parent
            visible: parent.video
            source: parent.video ? Theme.backgroundImage : ""
            fillMode: Theme.backgroundFill
            blur: Theme.backgroundBlur
            // No decoding while nobody can see it.
            active: root.visible && root.visibility !== Window.Minimized
        }
    }

    // Opens the shared right-click menu for these tracks (one track, or an album's tracks).
    // Pages reach it through ApplicationWindow.window.openTrackMenu().
    // For pages: a notice at the top, optionally with a button (e.g. Undo).
    readonly property real titleHeight: titleBar.height // left lit by ConfirmDialog
    // A song row dragged to the queue button (QueueDragHandler).
    property point songDragAt
    function dragSong(title, at) {
        songDragAt = at
        songGhost.text = title
        songGhost.visible = true
        nowPlayingCard.queueHovered = nowPlayingCard.overQueueButton(at)
    }
    function dropSong(url) {
        songGhost.visible = false
        nowPlayingCard.queueHovered = false
        if (!nowPlayingCard.overQueueButton(songDragAt))
            return
        PlayerController.enqueue([url], false) // as the track menu's "Play next"
        showToast(qsTr("Plays next: %1").arg(songGhost.text))
    }
    Label { // what is being dragged, by the pointer
        id: songGhost

        visible: false // not in Overlay: that is hidden while no popup is open
        z: 1000
        x: root.songDragAt.x - width - 8 // left of the pointer: the queue button is near the right edge
        y: root.songDragAt.y + 8
        width: Math.min(implicitWidth, 260)
        elide: Text.ElideRight
        padding: 8
        leftPadding: 12
        rightPadding: 12
        background: PopupBackground {}
    }

    function showToast(text, actionText, action) {
        toast.show(text, actionText, action)
    }

    function openTrackMenu(fileUrls, isAlbum) {
        trackMenu.urls = fileUrls
        trackMenu.isAlbum = isAlbum === true
        trackMenu.albumOpen = root.page === 0 && libraryPage.openAlbum >= 0
        trackMenu.popup()
    }

    readonly property bool queueOpen: queuePanel.visible
    function toggleQueue() {
        if (queuePanel.visible) {
            queuePanel.close()
            return
        }
        // Left of the now-playing card, so its buttons (and the queue button) stay clear.
        const cardX = nowPlayingCard.mapToItem(null, 0, 0).x
        const shownWidth = queuePanel.width * Theme.uiScale // the panel scales with the zoom, from its top left
        const left = cardX - shownWidth - 12
        const right = cardX + nowPlayingCard.width * Theme.uiScale + 12
        queuePanel.x = Math.max(12, Math.min(root.width - shownWidth - 12, left >= 12 ? left : right))
        // No room on either side (the card spans the window): above or below it, not over it.
        const beside = left >= 12 || right + shownWidth <= root.width - 12
        const top = nowPlayingCard.mapToItem(null, 0, 0).y
        const bottom = top + nowPlayingCard.height * Theme.uiScale
        queuePanel.y = beside ? 64 : top < root.height / 2 ? bottom + 12
                       : Qt.binding(() => Math.max(48, top - 12 - queuePanel.height * Theme.uiScale))
        queuePanel.open()
    }
    function checkLibrary() {
        libraryCheckDialog.open()
    }

    function showAlbumOf(fileUrl, highlightTrack) {
        root.page = 0
        libraryPage.openAlbumOf(fileUrl, highlightTrack === true)
    }

    function showGenre(key) {
        root.page = 0
        LibraryController.collection = "" // the pie counts all music
        libraryPage.showGenre(key)
        libraryPage.statsGenre = key // only Statistics opens genres this way
    }

    function showArtist(name) {
        root.page = 0
        libraryPage.showArtist(name)
    }

    // Keyboard: Space toggles play/pause (text fields keep their spaces: a focused field takes
    // the key before the shortcut). Media keys work here too when another program owns them
    // globally (see MediaKeys.cpp).
    Shortcut {
        sequence: "Space"
        onActivated: PlayerController.togglePlay()
    }
    Shortcut {
        sequences: ["Media Play", "Media Pause", "Toggle Media Play/Pause"]
        onActivated: PlayerController.togglePlay()
    }
    // Arrows: Left/Right seek 5 s, Up/Down change the volume (a focused text field or slider keeps them).
    Shortcut {
        sequence: "Left"
        enabled: PlayerController.hasTrack
        onActivated: PlayerController.seek(Math.max(0, PlayerController.positionMs - 5000))
    }
    Shortcut {
        sequence: "Right"
        enabled: PlayerController.hasTrack
        onActivated: PlayerController.seek(Math.min(PlayerController.durationMs, PlayerController.positionMs + 5000))
    }
    Shortcut {
        sequence: "Up"
        onActivated: PlayerController.volume += 0.05
    }
    Shortcut {
        sequence: "Down"
        onActivated: PlayerController.volume -= 0.05
    }
    Shortcut {
        sequences: [StandardKey.Find]
        onActivated: {
            root.page = 0
            libraryPage.focusSearch()
        }
    }
    Shortcut {
        sequence: "Media Next"
        onActivated: PlayerController.next()
    }
    Shortcut {
        sequence: "Media Previous"
        onActivated: PlayerController.previous()
    }

    QueuePanel {
        id: queuePanel

        y: 64
        width: 380
        maxHeight: Math.min(640, (root.height - 160) / Theme.uiScale)
    }

    LibraryCheckDialog {
        id: libraryCheckDialog

        onEditRequested: (fileUrls) => tagDialog.ask(fileUrls)
        onDeleteRequested: (fileUrls) => deleteAlbumDialog.ask(fileUrls, false)
    }

    // Ctrl+Shift+F8 (MediaKeys): the song over a borderless game, top right of that game's screen.
    property point overlayMonitor
    signal overlayOpened() // main.cpp brings the window back
    signal minimizeRequested() // the title bar button; main.cpp does it
    function toggleOverlay(monitorX, monitorY) {
        if (gameOverlay.active) {
            closeOverlay()
        } else {
            overlayMonitor = Qt.point(monitorX, monitorY)
            gameOverlay.active = true
        }
    }
    function closeOverlay() {
        if (gameOverlay.item)
            gameOverlay.item.visible = false // hidden first: unloading a shown window could count as closing the app
        gameOverlay.active = false
    }
    // Minimizing brings out the tab; coming back (card, tray, taskbar) slides it in again. A tab switched on by
    // hotkey while the window is up stays.
    property bool wasAway: false
    onVisibilityChanged: {
        const away = root.visibility === Window.Minimized || root.visibility === Window.Hidden
        if (!away && wasAway && gameOverlay.item)
            gameOverlay.item.retract()
        wasAway = away
        if (root.visibility === Window.Minimized && SettingsController.gameOverlay && !gameOverlay.active) {
            overlayMonitor = Qt.point(root.screen.virtualX, root.screen.virtualY)
            gameOverlay.active = true
        }
    }
    onClosing: closeOverlay() // or it would keep the app open
    Connections {
        target: SettingsController
        function onGameOverlayChanged() {
            if (!SettingsController.gameOverlay)
                root.closeOverlay()
        }
    }

    Loader {
        id: gameOverlay

        active: false
        sourceComponent: GameOverlay {
            fallbackMonitor: root.overlayMonitor
            onOpened: root.overlayOpened()
            onDismissed: root.closeOverlay()
        }
    }

    PatchNotes {
        titleHeight: titleBar.height
    }

    CollectionDialog {
        id: collectionDialog

        titleHeight: titleBar.height
    }
    // For the library page's header: "" makes a new one.
    function editCollection(name, fileUrls) {
        collectionDialog.edit(name, fileUrls)
    }

    TrackContextMenu {
        onNewCollectionRequested: (fileUrls) => root.editCollection("", fileUrls)
        id: trackMenu

        onViewAlbumRequested: (fileUrl) => root.showAlbumOf(fileUrl)
        onNewPlaylistRequested: (fileUrls) => newPlaylistWindow.openWith(fileUrls)
        onDeleteAlbumRequested: (fileUrls) => deleteAlbumDialog.ask(fileUrls, true)
        onRemovedFromCollection: (name, fileUrls) =>
            root.showToast(qsTr("Removed from \"%1\"").arg(name), qsTr("Undo"),
                           () => LibraryController.changeCollection(name, fileUrls, true))
        onDeleteSongsRequested: (fileUrls) => deleteAlbumDialog.ask(fileUrls, false)
        onGainRequested: (fileUrls) => gainDialog.ask(fileUrls)
        onEditInfoRequested: (fileUrls) => tagDialog.ask(fileUrls)
    }

    // Edits the files' tags (LibraryController.tagsOf / writeTags). With several files, fields
    // that differ show "Several values" and only fields that are typed into get written.
    Dialog {
        id: tagDialog

        // Popups live in the window overlay, outside the Ctrl+wheel zoom: scale like the rest.
        scale: Theme.uiScale
        transformOrigin: Popup.TopLeft
        // Material's open/close animations animate `scale`, which would undo the zoom.
        enter: Transition { NumberAnimation { property: "opacity"; from: 0; to: 1; duration: 120 } }
        exit: Transition { NumberAnimation { property: "opacity"; from: 1; to: 0; duration: 100 } }

        property var urls: []
        // Every song the dialog was opened for (an album). The arrows step from all of them (view -1)
        // through each song on its own; what is typed in each view is kept and all written on Save.
        property var allUrls: []
        property var songTitles: []
        property int view: -1
        property var pending: ({}) // view -> {fields, coverAction, newCover}
        property var original: ({})
        property int coverAction: 0 // 0 keep, 1 replace, 2 remove
        property url newCover
        property string failure
        readonly property bool several: urls.length > 1
        readonly property var keys: ["title", "artist", "albumArtist", "album", "genre", "year", "track", "disc", "composer", "label"]
        readonly property var labels: [qsTr("Title"), qsTr("Artist"), qsTr("Album artist"), qsTr("Album"),
                                       qsTr("Genre"), qsTr("Year"), qsTr("Track number"), qsTr("Disc number"),
                                       qsTr("Composer"),
                                       qsTr("Label")]

        function ask(fileUrls) {
            allUrls = fileUrls
            const titles = []
            if (fileUrls.length > 1) {
                for (const url of fileUrls) {
                    const tags = LibraryController.tagsOf([url])
                    titles.push(tags.title || decodeURIComponent(url.toString().split("/").pop()))
                }
            }
            songTitles = titles
            pending = {}
            failure = ""
            view = -1
            load()
            open()
        }

        // Fields typed into in the current view, and its cover change.
        function stash() {
            const fields = {}
            for (let i = 0; i < tagFields.count; ++i) {
                const field = tagFields.itemAt(i)
                if (field.edited)
                    fields[field.key] = field.text
            }
            const all = Object.assign({}, pending)
            all[view] = {fields: fields, coverAction: coverAction, newCover: newCover}
            pending = all
        }

        // Shows the current view: its songs' tags, with what was typed there before.
        function load() {
            urls = view < 0 ? allUrls : [allUrls[view]]
            original = LibraryController.tagsOf(urls)
            const kept = pending[view]
            coverAction = kept ? kept.coverAction : 0
            newCover = kept ? kept.newCover : ""
            for (let i = 0; i < tagFields.count; ++i) {
                const field = tagFields.itemAt(i)
                field.reset()
                if (kept && field.key in kept.fields) {
                    field.text = kept.fields[field.key]
                    field.edited = true
                }
            }
        }

        function step(by) {
            stash()
            view = Math.max(-1, Math.min(allUrls.length - 1, view + by))
            load()
        }

        anchors.centerIn: Overlay.overlay
        width: Math.min(560, parent.width - 40)
        modal: true
        Overlay.modal: Rectangle {
            color: Qt.rgba(0, 0, 0, 0.6)
        }
        title: several ? qsTr("Edit info (%1 tracks)").arg(urls.length) : qsTr("Edit info")
        standardButtons: Dialog.Save | Dialog.Cancel
        onAccepted: {
            stash()
            // All songs first, then each song's own changes over them.
            const views = Object.keys(pending).map(Number).sort((x, y) => x - y)
            failure = ""
            let wrote = false
            LibraryController.startTagUndo()
            for (const v of views) {
                const change = pending[v]
                if (Object.keys(change.fields).length === 0 && change.coverAction === 0)
                    continue
                const error = LibraryController.writeTags(v < 0 ? allUrls : [allUrls[v]], change.fields,
                                                          change.coverAction, change.newCover)
                if (error !== "")
                    failure = error
                wrote = true
            }
            pending = {}
            if (wrote && failure === "")
                root.showToast(qsTr("Info saved"), qsTr("Undo"), () => {
                    const undoError = LibraryController.undoTagEdit()
                    if (undoError !== "")
                        root.showToast(undoError)
                })
            if (failure !== "") {
                load()
                open() // stay open with the message
            }
        }

        FileDialog {
            id: coverPicker

            title: qsTr("Choose a cover picture")
            nameFilters: [qsTr("Images (*.jpg *.jpeg *.png *.webp *.bmp)")]
            currentFolder: StandardPaths.writableLocation(StandardPaths.PicturesLocation)
            onAccepted: {
                tagDialog.newCover = selectedFile
                tagDialog.coverAction = 1
            }
        }

        ColumnLayout {
            width: parent.width
            spacing: 10

            // Album: arrows step from all songs to each song on its own and back.
            RowLayout {
                Layout.fillWidth: true
                visible: tagDialog.allUrls.length > 1
                spacing: 4

                component StepButton: AbstractButton {
                    implicitWidth: 28
                    implicitHeight: 28
                    opacity: enabled ? 1 : 0.3
                    background: Item {}
                    contentItem: Label {
                        text: parent.text
                        font.pixelSize: 20
                        horizontalAlignment: Text.AlignHCenter
                        verticalAlignment: Text.AlignVCenter
                    }
                }

                StepButton {
                    text: "‹"
                    enabled: tagDialog.view > -1
                    onClicked: tagDialog.step(-1)
                }
                Label {
                    Layout.fillWidth: true
                    horizontalAlignment: Text.AlignHCenter
                    elide: Text.ElideRight
                    font.pixelSize: 13
                    text: tagDialog.view < 0 ? qsTr("All %1 songs").arg(tagDialog.allUrls.length)
                          : qsTr("%1 / %2  ·  %3").arg(tagDialog.view + 1).arg(tagDialog.allUrls.length)
                                                     .arg(tagDialog.songTitles[tagDialog.view] ?? "")
                }
                StepButton {
                    text: "›"
                    enabled: tagDialog.view < tagDialog.allUrls.length - 1
                    onClicked: tagDialog.step(1)
                }
            }

            RowLayout {
                Layout.fillWidth: true
                spacing: 16

                // Cover: current, newly picked, or none.
                ColumnLayout {
                    Layout.alignment: Qt.AlignTop
                    Layout.fillWidth: false
                    spacing: 4

                    Rectangle {
                        Layout.preferredWidth: 120
                        Layout.preferredHeight: 120
                        radius: 6
                        color: Theme.subtle
                        clip: true

                        Image {
                            id: tagCover

                            anchors.fill: parent
                            fillMode: Image.PreserveAspectCrop
                            asynchronous: true
                            cache: false
                            source: tagDialog.coverAction === 1 ? tagDialog.newCover
                                  : tagDialog.coverAction === 0 && tagDialog.original.hasCover === true
                                    ? tagDialog.original.coverUrl : ""
                        }
                        Label {
                            anchors.centerIn: parent
                            visible: tagCover.status !== Image.Ready
                            text: qsTr("No cover")
                            opacity: 0.5
                            font.pixelSize: 12
                        }
                    }

                    RowLayout {
                        Layout.alignment: Qt.AlignHCenter
                        spacing: 0

                        Button {
                            flat: true
                            leftPadding: 6
                            rightPadding: 6
                            font.pixelSize: 12
                            text: qsTr("Change…")
                            onClicked: coverPicker.open()
                        }
                        Button {
                            flat: true
                            leftPadding: 6
                            rightPadding: 6
                            font.pixelSize: 12
                            text: qsTr("Remove")
                            enabled: tagDialog.coverAction === 1 || (tagDialog.coverAction === 0 && tagDialog.original.hasCover === true)
                            onClicked: tagDialog.coverAction = 2
                        }
                    }
                }

                // One row per field: small label, slim outlined box.
                ColumnLayout {
                    Layout.fillWidth: true
                    Layout.alignment: Qt.AlignTop
                    spacing: 6

                    Repeater {
                        id: tagFields

                        model: tagDialog.keys.length

                        delegate: RowLayout {
                            id: row

                            required property int index
                            readonly property string key: tagDialog.keys[index]
                            readonly property bool mixed: (tagDialog.original.mixed || []).includes(key)
                            property alias text: field.text
                            property bool edited: false

                            function reset() {
                                field.text = tagDialog.original[key] || ""
                                edited = false
                            }

                            Layout.fillWidth: true
                            spacing: 10
                            // A title or track number is one song's own.
                            enabled: !(tagDialog.several && (key === "title" || key === "track"))

                            Label {
                                Layout.preferredWidth: 84
                                text: tagDialog.labels[row.index]
                                opacity: 0.6
                                font.pixelSize: 12
                                elide: Text.ElideRight
                            }

                            TextField {
                                id: field

                                Layout.fillWidth: true
                                Layout.preferredHeight: 32
                                Material.containerStyle: Material.Outlined
                                topPadding: 0
                                bottomPadding: 0
                                leftPadding: 10
                                font.pixelSize: 13
                                selectByMouse: true
                                placeholderText: row.mixed ? qsTr("Several values") : ""
                                inputMethodHints: row.key === "year" || row.key === "track" || row.key === "disc" ? Qt.ImhDigitsOnly : Qt.ImhNone
                                validator: RegularExpressionValidator {
                                    regularExpression: row.key === "year" || row.key === "track" || row.key === "disc" ? /\d{0,4}/ : /.*/
                                }
                                onTextEdited: row.edited = true
                            }
                        }
                    }

                    Label {
                        Layout.fillWidth: true
                        visible: tagDialog.failure !== ""
                        text: tagDialog.failure
                        color: Theme.danger
                        font.pixelSize: 12
                        wrapMode: Text.Wrap
                    }
                }
            }
        }
    }

    // A song's own volume in dB (LibraryController.setReplayGainDb); the file's ReplayGain tag is shown as a hint.
    Dialog {
        id: gainDialog

        // Popups live in the window overlay, outside the Ctrl+wheel zoom: scale like the rest.
        scale: Theme.uiScale
        transformOrigin: Popup.TopLeft
        // Material's open/close animations animate `scale`, which would undo the zoom.
        enter: Transition { NumberAnimation { property: "opacity"; from: 0; to: 1; duration: 120 } }
        exit: Transition { NumberAnimation { property: "opacity"; from: 1; to: 0; duration: 100 } }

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

        anchors.centerIn: Overlay.overlay
        width: 420
        modal: true
        Overlay.modal: Rectangle {
            color: Qt.rgba(0, 0, 0, 0.6)
        }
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
                spacing: 12

                Slider {
                    id: gainSlider

                    Layout.fillWidth: true
                    from: -20
                    to: 20
                    stepSize: 0.5
                }

                Label {
                    Layout.preferredWidth: 64
                    horizontalAlignment: Text.AlignRight
                    text: gainDialog.dbText(gainSlider.value)
                }
            }

            Label {
                Layout.fillWidth: true
                wrapMode: Text.Wrap
                opacity: 0.6
                font.pixelSize: 12
                text: (isNaN(gainDialog.tagDb) ? "" : qsTr("The file's ReplayGain tag suggests %1.").arg(gainDialog.dbText(gainDialog.tagDb)) + " ")
                      + qsTr("Reset removes the adjustment.")
            }
        }
    }

    // Deleting an album from the disk always asks first.
    ConfirmDialog {
        id: deleteAlbumDialog

        property var urls: []
        property string failure
        property bool album: true // false: single songs

        function ask(fileUrls, wholeAlbum) {
            urls = fileUrls
            album = wholeAlbum
            failure = ""
            open()
        }

        heading: album ? qsTr("Delete album") : (urls.length > 1 ? qsTr("Delete songs") : qsTr("Delete song"))
        message: deleteAlbumDialog.failure !== ""
              ? deleteAlbumDialog.failure
              : !deleteAlbumDialog.album
              ? (deleteAlbumDialog.urls.length === 1
                 ? qsTr("Delete this song from your computer?")
                 : qsTr("Delete these %1 songs from your computer?").arg(deleteAlbumDialog.urls.length))
                + " " + qsTr("The files go to the Recycle Bin; the rest of the album stays.")
              : (deleteAlbumDialog.urls.length === 1
                 ? qsTr("Delete this album's track from your computer?")
                 : qsTr("Delete this album's %1 tracks from your computer?").arg(deleteAlbumDialog.urls.length))
                + " " + qsTr("The files and their folder (cover art included) go to the Recycle Bin.")
        acceptText: failure === "" ? qsTr("Delete") : ""
        rejectText: failure === "" ? qsTr("Cancel") : qsTr("Close")
        danger: true
        onAccepted: {
            const error = LibraryController.deleteAlbum(urls)
            if (libraryCheckDialog.opened)
                libraryCheckDialog.check() // drop what was just deleted from its lists
            if (error !== "") {
                failure = error
                open() // show what went wrong
            }
        }
    }

    // Top-of-window notice when a download lands in the library (a song) or a Spotify batch ends (an album or
    // playlist). A new one replaces the one shown.
    Popup {
        id: toast

        // Popups live in the window overlay, outside the Ctrl+wheel zoom: scale like the rest.
        scale: Theme.uiScale
        transformOrigin: Popup.Center

        property var action: null // a function: shows a button that runs it

        function show(text, actionText, actionFunction) {
            toastLabel.text = text
            toastButton.text = actionText ?? ""
            action = actionFunction ?? null
            toastTimer.interval = action ? 10000 : 4000 // time to reach the button
            open()
            toastTimer.restart()
        }

        x: Math.round((root.width - width) / 2)
        y: titleBar.height + 8
        width: Math.min(toastRow.implicitWidth + leftPadding + rightPadding, root.width - 40)
        padding: 12
        leftPadding: 18
        rightPadding: 18
        closePolicy: Popup.NoAutoClose
        background: Rectangle {
            radius: Theme.radius
            color: Theme.card
            border.color: Theme.subtle
        }
        enter: Transition { NumberAnimation { property: "opacity"; from: 0; to: 1; duration: 150 } }
        exit: Transition { NumberAnimation { property: "opacity"; from: 1; to: 0; duration: 300 } }

        RowLayout {
            id: toastRow

            width: parent.width
            spacing: 12

            Label {
                id: toastLabel

                Layout.fillWidth: true
                elide: Text.ElideRight
            }
            Button {
                id: toastButton

                visible: toast.action !== null
                flat: true
                Material.foreground: Theme.accent
                topInset: 0
                bottomInset: 0
                implicitHeight: 28
                onClicked: {
                    const run = toast.action
                    toast.close()
                    run()
                }
            }
        }
        Connections {
            target: LibraryController
            function onDeleted(count) {
                toast.show(count > 1 ? qsTr("%1 songs moved to the Recycle Bin").arg(count)
                                     : qsTr("Song moved to the Recycle Bin"),
                           qsTr("Undo"), () => {
                               if (!LibraryController.undoDelete())
                                   toast.show(qsTr("Could not bring the songs back. Restore them from the Recycle Bin."))
                           })
            }
        }
        Timer {
            id: toastTimer

            interval: 4000
            onTriggered: toast.close()
        }
        Connections {
            target: SlskdController
            function onSongAdded(artist, title) {
                toast.show(artist !== "" ? qsTr("Added to your library: %1 – %2").arg(artist).arg(title)
                                         : qsTr("Added to your library: %1").arg(title))
            }
        }
        Connections {
            target: SpotifyController
            property bool wasDownloading: false
            function onDownloadingChanged() {
                if (wasDownloading && !SpotifyController.downloading)
                    toast.show(qsTr("\"%1\" is complete: %2 of %3 songs added")
                               .arg(SpotifyController.lastImport.name ?? "")
                               .arg(SpotifyController.downloadedCount)
                               .arg(SpotifyController.downloads.rowCount()))
                wasDownloading = SpotifyController.downloading
            }
        }
    }

    // Answer to "Find cover online" (LibraryController.findCover).
    ConfirmDialog {
        id: coverResultDialog

        property int added: 0

        Connections {
            target: LibraryController
            function onCoverSearchFinished(added) {
                coverResultDialog.added = added
                coverResultDialog.open()
            }
        }

        width: 360
        heading: qsTr("Find cover online")
        message: added > 0 ? qsTr("Cover added to %1 songs.").arg(added)
                           : qsTr("No cover added: none was found for this album's artist and name, or every song already has one.")
        rejectText: ""
    }

    // A download should be converted but ffmpeg is missing (SlskdController.ffmpegNeeded).
    ConfirmDialog {
        id: ffmpegDialog

        Connections {
            target: SlskdController
            function onFfmpegNeeded() { ffmpegDialog.open() }
        }

        closePolicy: Popup.NoAutoClose
        heading: qsTr("ffmpeg needed")
        message: (SlskdController.errorText !== "" ? SlskdController.errorText + "

" : "")
              + (SlskdController.canDownloadFfmpeg
                 ? qsTr("Converting downloads needs ffmpeg. Download it now (about 110 MB)? grim. keeps its own copy; nothing else on your computer changes.")
                 : qsTr("Converting downloads needs ffmpeg. Install it from your system's packages (for example: sudo apt install ffmpeg), then press Try again."))
              + " " + qsTr("Keep original adds the downloads as they are.")
        acceptText: SlskdController.canDownloadFfmpeg ? qsTr("Download ffmpeg") : qsTr("Try again")
        rejectText: qsTr("Keep original")
        onAccepted: SlskdController.installFfmpeg()
        onRejected: SlskdController.keepOriginals()
    }

    // A YouTube link was pasted but yt-dlp (or ffmpeg) is missing (SlskdController.ytDlpNeeded).
    ConfirmDialog {
        id: ytDlpDialog

        Connections {
            target: SlskdController
            function onYtDlpNeeded() { ytDlpDialog.open() }
        }

        closePolicy: Popup.NoAutoClose
        heading: qsTr("yt-dlp needed")
        message: SlskdController.canDownloadYtDlp
              ? qsTr("Downloading from YouTube needs yt-dlp and deno, plus ffmpeg if it is missing. Download what is missing now (about 20 MB for yt-dlp, 45 MB for deno, 110 MB for ffmpeg)? grim. keeps its own copies; nothing else on your computer changes.")
              : qsTr("Downloading from YouTube needs yt-dlp and ffmpeg. Install them from your system's packages, then press Try again.")
        acceptText: SlskdController.canDownloadYtDlp ? qsTr("Download") : qsTr("Try again")
        onAccepted: SlskdController.installYtDlp()
        onRejected: SlskdController.cancelYoutube()
    }

    NewPlaylistDialog {
        id: newPlaylistWindow

        titleHeight: titleBar.height

        onCreated: root.page = 1
    }

    // Music dragged in from outside: play it (left) or copy it into the music folder (right).
    DropArea {
        id: dropArea

        property bool importing: false // which half the drag is over, for the highlight

        anchors.fill: parent
        anchors.topMargin: titleBar.height // stays lit and usable
        z: 900
        onEntered: (drag) => drag.accepted = drag.hasUrls
        onPositionChanged: (drag) => importing = drag.x > width / 2
        onDropped: (drop) => {
            const files = LibraryController.audioFiles(drop.urls)
            if (files.length === 0) {
                root.showToast(qsTr("No music in what you dropped."))
                return
            }
            if (drop.x > width / 2)
                LibraryController.importFiles(files)
            else
                PlayerController.playQueue(files, 0)
            drop.accept(Qt.CopyAction) // never Move (Shift-drag): Explorer would delete the originals
        }

        component Zone: Rectangle {
            property bool current
            property alias text: zoneLabel.text

            Layout.fillWidth: true
            Layout.fillHeight: true
            Layout.preferredWidth: 1
            radius: Theme.radius
            color: current ? Qt.alpha(Theme.accent, 0.25) : Theme.card
            border.width: 2
            border.color: current ? Theme.accent : Theme.subtle

            Label {
                id: zoneLabel

                anchors.centerIn: parent
                font.pixelSize: 22
                font.weight: Font.DemiBold
            }
        }

        Rectangle {
            anchors.fill: parent
            visible: dropArea.containsDrag
            color: Qt.rgba(0, 0, 0, 0.6)

            RowLayout {
                anchors.fill: parent
                anchors.margins: 40
                spacing: 24

                Zone {
                    current: !dropArea.importing
                    text: qsTr("Play")
                }
                Zone {
                    current: dropArea.importing
                    text: qsTr("Add to library")
                }
            }
        }

        Connections {
            target: LibraryController
            function onImported(added, skipped, failed) {
                root.showToast(failed > 0 ? qsTr("Added %1, could not add %2").arg(added).arg(failed)
                               : skipped > 0 ? qsTr("Added %1, %2 already there").arg(added).arg(skipped)
                               : qsTr("Added %1 to the library").arg(added))
            }
        }
    }

    TitleBar {
        id: titleBar

        anchors.left: parent.left
        anchors.right: parent.right
        window: root
    }

    // Lays the UI out at its area / uiScale, then scales it back up to fill it.
    // The title bar stays outside so window buttons keep their size.
    Item {
        id: zoomArea

        anchors.fill: parent
        anchors.topMargin: titleBar.height

        Item {
            width: zoomArea.width / Theme.uiScale
            height: zoomArea.height / Theme.uiScale
            scale: Theme.uiScale
            transformOrigin: Item.TopLeft

            ColumnLayout {
                anchors.fill: parent
                anchors.margins: 12
                anchors.topMargin: 0
                spacing: 12

                GridLayout {
                    id: shell

                    readonly property bool sidebarHorizontal: layoutSettings.sidebar === "top"
                                                              || layoutSettings.sidebar === "bottom"

                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    rowSpacing: 12
                    columnSpacing: 12

                    Card {
                        id: sidebar

                        Layout.row: layoutSettings.sidebar === "bottom" ? 1 : 0
                        Layout.column: layoutSettings.sidebar === "right" ? 1 : 0
                        Layout.preferredWidth: shell.sidebarHorizontal ? -1 : 72
                        Layout.preferredHeight: shell.sidebarHorizontal ? 72 : -1
                        Layout.fillWidth: shell.sidebarHorizontal
                        Layout.fillHeight: !shell.sidebarHorizontal

                        GridLayout {
                            id: rail

                            // The buttons and the gap between the two groups, as written below.
                            readonly property var keys: ["home", "library", "playlists", "statistics", "soulseek", "gap",
                                                         "arrange", "hidden", "reset", "move", "device", "settings"]

                            function order() {
                                const saved = layoutSettings.rail.split(",").filter(key => keys.includes(key))
                                keys.forEach((key, i) => {
                                    if (!saved.includes(key))
                                        saved.splice(i, 0, key)
                                })
                                return saved
                            }

                            // key -> place along the rail; each child sits in that row (column when lying down).
                            readonly property var slots: {
                                const places = {}
                                order().forEach((key, i) => places[key] = i)
                                return places
                            }

                            // `item` takes the place of whatever the mouse has passed the middle of.
                            function drag(item, at) {
                                const along = shell.sidebarHorizontal ? at.x : at.y
                                for (const other of children) {
                                    if (other === item || !other.visible || !other.key)
                                        continue
                                    const start = shell.sidebarHorizontal ? other.x : other.y
                                    const length = shell.sidebarHorizontal ? other.width : other.height
                                    if (along < start || along > start + length)
                                        continue
                                    const list = order()
                                    const from = list.indexOf(item.key)
                                    const to = list.indexOf(other.key)
                                    if (to > from ? along < start + length / 2 : along > start + length / 2)
                                        return
                                    list.splice(from, 1)
                                    list.splice(to, 0, item.key)
                                    layoutSettings.rail = list.join(",")
                                    ensurePolished() // so the next move measures the new places
                                    return
                                }
                            }

                            anchors.fill: parent
                            anchors.margins: 8
                            rowSpacing: 4
                            columnSpacing: 4

                            NavButton { key: "home"; page: 5; text: qsTr("Home"); icon.source: "icons/home.svg" }

                            // While an album or artist is open it is the way back (same as Escape): album to
                            // the grid it came from, artist to the whole library.
                            NavButton {
                                readonly property bool back: root.page === 0 && (libraryPage.openAlbum >= 0 || libraryPage.artistMode)

                                key: "library"
                                page: 0
                                text: back ? qsTr("Back") : qsTr("Library")
                                icon.source: back ? "icons/back.svg" : "icons/library.svg"
                                onClicked: {
                                    if (back)
                                        libraryPage.goBack()
                                    else
                                        LibraryController.genreFilter = "" // back to all genres
                                }
                            }
                            NavButton { key: "playlists"; page: 1; text: qsTr("Playlists"); icon.source: "icons/playlist.svg" }
                            NavButton { key: "statistics"; page: 2; text: qsTr("Statistics"); icon.source: "icons/statistics.svg" }
                            // Greyed out until slskd answers (it may still be starting, or not installed).
                            NavButton {
                                key: "soulseek"
                                page: 3
                                text: qsTr("Soulseek")
                                icon.source: "icons/soulseek.svg"
                                available: root.slskdDetected
                                opacity: available ? 1 : 0.3
                            }

                            Item {
                                readonly property string key: "gap"

                                Layout.row: shell.sidebarHorizontal ? 0 : rail.slots.gap
                                Layout.column: shell.sidebarHorizontal ? rail.slots.gap : 0
                                Layout.fillWidth: shell.sidebarHorizontal
                                Layout.fillHeight: !shell.sidebarHorizontal
                            }

                            // Layout editing (test): drag the panels around while this is on.
                            NavButton {
                                key: "arrange"
                                // Settings → Appearance.
                                visible: Theme.arrangePanels && root.arrangeable
                                text: root.editLayout ? qsTr("Done arranging panels") : qsTr("Arrange panels")
                                icon.source: "icons/dashboard.svg"
                                highlighted: root.editLayout
                                onClicked: root.editLayout = !root.editLayout
                            }

                            // Hidden panels, to show again.
                            NavButton {
                                key: "hidden"
                                visible: root.editLayout && root.hiddenPanels.length > 0
                                text: qsTr("Show hidden panel")
                                icon.source: "icons/add.svg"
                                highlighted: hiddenMenu.visible
                                onClicked: root.popupBeside(hiddenMenu, this)

                                CompactMenu {
                                    id: hiddenMenu

                                    Instantiator {
                                        model: root.hiddenPanels

                                        delegate: CompactMenuItem {
                                            required property string modelData

                                            text: root.panelNames[modelData]
                                            onTriggered: root.showPanel(modelData)
                                        }

                                        onObjectAdded: (index, item) => hiddenMenu.insertItem(index, item)
                                        onObjectRemoved: (index, item) => hiddenMenu.removeItem(item)
                                    }
                                }
                            }

                            NavButton {
                                key: "reset"
                                visible: root.editLayout
                                text: qsTr("Reset panel layout")
                                icon.source: "icons/refresh.svg"
                                onClicked: root.resetLayout()
                            }

                            // Drag to the edge the sidebar should be on.
                            NavButton {
                                key: "move"
                                visible: root.editLayout
                                text: qsTr("Move sidebar")
                                icon.source: "icons/drag_handle.svg"

                                MouseArea {
                                    function sideAt(mouse) {
                                        const p = mapToItem(shell, mouse.x, mouse.y)
                                        return root.sidebarSide(p.x, p.y)
                                    }

                                    anchors.fill: parent
                                    cursorShape: pressed ? Qt.ClosedHandCursor : Qt.OpenHandCursor
                                    preventStealing: true
                                    onPositionChanged: (mouse) => sidebarPreview.side = sideAt(mouse)
                                    onReleased: {
                                        if (sidebarPreview.side !== "")
                                            layoutSettings.sidebar = sidebarPreview.side
                                        sidebarPreview.side = ""
                                    }
                                    onCanceled: sidebarPreview.side = ""
                                }
                            }

                            // Output device; the list is read when the menu opens (devices come and go).
                            NavButton {
                                key: "device"
                                id: deviceButton

                                property var devices: []

                                text: PlayerController.outputDevice !== "" ? PlayerController.outputDevice
                                                                           : qsTr("Output device: system default")
                                icon.source: "icons/speaker.svg"
                                highlighted: deviceMenu.visible
                                onClicked: {
                                    devices = PlayerController.outputDevices()
                                    root.popupBeside(deviceMenu, deviceButton)
                                }

                                CompactMenu {
                                    id: deviceMenu

                                    // As wide as the longest device name (within the window).
                                    implicitWidth: {
                                        let widest = 180
                                        for (let i = 0; i < count; ++i)
                                            widest = Math.max(widest, itemAt(i)?.implicitWidth ?? 0)
                                        return Math.min(widest + leftPadding + rightPadding, root.width - 120)
                                    }

                                    CompactMenuItem {
                                        text: qsTr("System default")
                                        checkable: true
                                        checked: PlayerController.outputDevice === ""
                                        onTriggered: PlayerController.outputDevice = ""
                                    }

                                    Instantiator {
                                        model: deviceButton.devices

                                        delegate: CompactMenuItem {
                                            required property string modelData

                                            text: modelData
                                            checkable: true
                                            checked: PlayerController.outputDevice === modelData
                                            onTriggered: PlayerController.outputDevice = modelData
                                        }

                                        onObjectAdded: (index, item) => deviceMenu.insertItem(index + 1, item)
                                        onObjectRemoved: (index, item) => deviceMenu.removeItem(item)
                                    }
                                }
                            }

                            NavButton { key: "settings"; page: 4; text: qsTr("Settings"); icon.source: "icons/settings.svg" }
                        }
                    }

                    // The panels (see placement).
                    Item {
                        id: panelGrid

                        readonly property real gap: 12

                        Layout.row: layoutSettings.sidebar === "top" ? 1 : 0
                        Layout.column: layoutSettings.sidebar === "left" ? 1 : 0
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        Layout.minimumWidth: 0
                        Layout.minimumHeight: 0

                        PanelSlot {
                            id: pagesSlot

                            panelId: "pages"

                            StackLayout {
                                // An arranged panel smaller than the pages are made for shows them
                                // shrunk, not cut off.
                                readonly property real fit: root.classicLayout
                                                            ? 1 : Math.min(1, parent.width / (root.page === 3 ? 780 : 560),
                                                                        parent.height / 380)

                                width: parent.width / fit
                                height: parent.height / fit
                                scale: fit
                                transformOrigin: Item.TopLeft
                                currentIndex: root.page

                                LibraryPage { id: libraryPage }

                                // The other pages are built the first time they are opened, not at
                                // startup, then kept (so they keep their scroll position and state).
                                LazyPage {
                                    pageIndex: 1
                                    sourceComponent: PlaylistsPage {
                                        onNewPlaylistRequested: newPlaylistWindow.openWith([])
                                        onAddSongsRequested: newPlaylistWindow.openToAdd()
                                    }
                                }

                                LazyPage {
                                    pageIndex: 2
                                    sourceComponent: StatisticsPage {}
                                }

                                LazyPage {
                                    pageIndex: 3
                                    sourceComponent: SoulseekPage {}
                                }

                                LazyPage {
                                    pageIndex: 4
                                    sourceComponent: SettingsPage {}
                                }

                                // The start page, so built right away.
                                HomePage {}
                            }
                        }

                        PanelSlot {
                            id: seekSlot

                            panelId: "seek"

                            SeekBar {
                                anchors.fill: parent
                            }
                        }

                        PanelSlot {
                            id: nowPlayingSlot

                            panelId: "nowPlaying"

                            NowPlayingPanel {
                                id: nowPlayingCard

                                anchors.fill: parent
                                // Classic layout: the cover as the side column sized it (45 % of its
                                // height with lyrics, 70 % without), and the panel fits around it.
                                fixedCoverSide: root.classicLayout ? root.classicCoverSide : -1
                                classicScale: root.classicLayout ? root.classicCoverSide : -1
                                onAlbumClicked: {
                                    root.showAlbumOf(PlayerController.url)
                                }
                                onArtistClicked: root.showArtist(PlayerController.artist)
                            }
                        }

                        // Hidden with the lyrics button (still shown while arranging, so it can be moved).
                        PanelSlot {
                            id: lyricsSlot

                            panelId: "lyrics"
                            visible: (root.lyricsVisible || root.editLayout) && (root.classicLayout || !root.hiddenPanels.includes("lyrics"))

                            LyricsPanel {
                                anchors.fill: parent
                            }
                        }

                        PanelSlot {
                            id: ratingSlot

                            panelId: "rating"

                            RatingCard {
                                anchors.fill: parent
                            }
                        }

                        PanelSlot {
                            id: volumeSlot

                            panelId: "volume"

                            VolumeControl {
                                anchors.fill: parent
                            }
                        }

                        PanelSlot {
                            id: controlsSlot

                            panelId: "controls"

                            PlaybackControls {
                                anchors.fill: parent
                            }
                        }

                        // The gaps between panels: drag one to resize what is on its two sides.
                        Repeater {
                            // By count, so a drag survives the placement changing under it.
                            model: root.editLayout && root.placement.dividers ? root.placement.dividers.length : 0

                            delegate: Item {
                                id: divider

                                required property int index
                                readonly property var info: root.placement.dividers[index] || null

                                x: info ? info.rect.x : 0
                                y: info ? info.rect.y : 0
                                width: info ? info.rect.width : 0
                                height: info ? info.rect.height : 0
                                z: 15

                                Rectangle {
                                    anchors.centerIn: parent
                                    width: divider.info && divider.info.vertical ? 4 : Math.min(40, parent.width)
                                    height: divider.info && divider.info.vertical ? Math.min(40, parent.height) : 4
                                    radius: 2
                                    color: dividerArea.containsMouse || dividerArea.pressed ? Theme.accent
                                                                                            : Qt.rgba(1, 1, 1, 0.5)
                                }

                                MouseArea {
                                    id: dividerArea

                                    property string tree
                                    property var grabbed
                                    property point start

                                    anchors.fill: parent
                                    hoverEnabled: true
                                    preventStealing: true
                                    cursorShape: divider.info && divider.info.vertical ? Qt.SizeHorCursor
                                                                                       : Qt.SizeVerCursor
                                    onPressed: (mouse) => {
                                        tree = layoutSettings.tree
                                        grabbed = divider.info
                                        start = mapToItem(panelGrid, mouse.x, mouse.y)
                                    }
                                    onPositionChanged: (mouse) => {
                                        if (!pressed)
                                            return
                                        const p = mapToItem(panelGrid, mouse.x, mouse.y)
                                        layoutSettings.tree = PanelArranger.resize(
                                            tree, grabbed.path, grabbed.before, grabbed.after,
                                            grabbed.vertical ? p.x - start.x : p.y - start.y,
                                            root.panelArea, root.unplacedPanels)
                                    }
                                }
                            }
                        }
                    }
                }
            }

            // Where the sidebar would go, while it is dragged.
            Rectangle {
                id: sidebarPreview

                property string side: ""
                readonly property bool flat: side === "top" || side === "bottom"

                visible: side !== ""
                x: side === "right" ? parent.width - width - 12 : 12
                y: side === "bottom" ? parent.height - height - 12 : 0
                width: flat ? parent.width - 24 : 72
                height: flat ? 72 : parent.height - 12
                radius: Theme.radius
                color: Qt.alpha(Theme.accent, 0.25)
                border.width: 3
                border.color: Theme.accent
            }
        }

    }

    // On top of everything so Ctrl+wheel is seen before lists scroll; plain wheel
    // events are not accepted here and pass through to the items below.
    Item {
        anchors.fill: parent
        z: 1000

        WheelHandler {
            acceptedModifiers: Qt.ControlModifier
            target: null
            // 120 units = one wheel notch = 10 %; touchpads send smaller steps.
            onWheel: (event) => {
                const next = Theme.uiScale + event.angleDelta.y / 1200
                Theme.uiScale = Math.round(Math.min(2.0, Math.max(0.6, next)) * 100) / 100
            }
        }
    }

    // Thin outline so the frameless window separates from what is behind it.
    Rectangle {
        anchors.fill: parent
        z: 998
        visible: root.visibility !== Window.Maximized
        color: "transparent"
        border.color: Theme.subtle
    }

    // Resize border for the frameless window; off when maximized.
    Item {
        anchors.fill: parent
        z: 999
        visible: root.visibility !== Window.Maximized

        readonly property int grip: 6

        ResizeEdge { edges: Qt.LeftEdge; x: 0; y: parent.grip; width: parent.grip; height: parent.height - 2 * parent.grip }
        ResizeEdge { edges: Qt.RightEdge; x: parent.width - parent.grip; y: parent.grip; width: parent.grip; height: parent.height - 2 * parent.grip }
        ResizeEdge { edges: Qt.TopEdge; x: parent.grip; y: 0; width: parent.width - 2 * parent.grip; height: parent.grip }
        ResizeEdge { edges: Qt.BottomEdge; x: parent.grip; y: parent.height - parent.grip; width: parent.width - 2 * parent.grip; height: parent.grip }
        ResizeEdge { edges: Qt.LeftEdge | Qt.TopEdge; x: 0; y: 0; width: parent.grip; height: parent.grip }
        ResizeEdge { edges: Qt.RightEdge | Qt.TopEdge; x: parent.width - parent.grip; y: 0; width: parent.grip; height: parent.grip }
        ResizeEdge { edges: Qt.LeftEdge | Qt.BottomEdge; x: 0; y: parent.height - parent.grip; width: parent.grip; height: parent.grip }
        ResizeEdge { edges: Qt.RightEdge | Qt.BottomEdge; x: parent.width - parent.grip; y: parent.height - parent.grip; width: parent.grip; height: parent.grip }
    }
}
