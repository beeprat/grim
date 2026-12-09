import QtQuick
import QtQuick.Controls.Material
import QtQuick.Controls.impl // IconImage
import QtQuick.Effects
import QtQuick.Layouts
import MusicPlayer

// Phone start page: greeting and "Home" with a play-all button, a featured album (cover on a record,
// Play pill), quick-action tiles, then Recently added (tiles), Recently played (cards with a play button)
// and Recently released (tiles).
Flickable {
    id: home

    property var recentlyAdded: []
    property var recentlyPlayed: []
    property var recentlyReleased: []
    property int albumCount: 0 // the whole library's, not the Albums tab's genre
    property var featured: null // set in reload(): a binding re-read the row from the search-filtered model
    property var playlists: []
    // Row order, from More → Customization: keys of the rows below, comma-separated.
    property string order: "added,played,released,playlists"
    readonly property var orderKeys: order.split(",")
    readonly property bool empty: LibraryController.tracks.count === 0

    signal openAlbum(int row)
    // An album outside the Albums tab's genre has no row there: drop the genre first.
    function openAlbumOf(url) {
        if (LibraryController.albums.rowForTrack(url) < 0)
            LibraryController.genreFilter = ""
        openAlbum(LibraryController.albums.rowForTrack(url))
    }
    signal openArtist(string name)
    signal openPlaylist(var id)
    signal openPlaylists()
    signal openTab(string key) // the count chips: Albums, Tracks, Listening
    signal openList(string heading, var entries) // a row's header: all of it

    function sectionRow(key) {
        const i = orderKeys.indexOf(key)
        return i >= 0 ? i : orderKeys.length
    }

    // A row is replaced only when its content changed: replacing rebuilds every tile in it,
    // which stuttered each visit to Home.
    // After a rescan the same entries may now have a cover (files that were unreadable before): rebuild all.
    property int loadedTrackCount: -1
    function update(name, value) {
        if (libraryChanged || JSON.stringify(home[name]) !== JSON.stringify(value))
            home[name] = value
    }
    property bool libraryChanged: false

    function reload() {
        if (LibraryController.filter !== "")
            return // the albums model is filtered by a search: the counts and the featured pick would follow it
        if (StatsController.allTimeListenedMs === 0)
            StatsController.refresh() // otherwise filled only once Listening was opened: the chip read 0 hours
        libraryChanged = loadedTrackCount !== LibraryController.tracks.count
        loadedTrackCount = LibraryController.tracks.count
        const albums = LibraryController.albums
        // Every album, whatever the Albums tab filters (a genre there picked the featured one from it).
        const all = albums.recentlyAdded(1000000)
        albumCount = all.length
        update("recentlyAdded", all.slice(0, 20))
        const now = new Date()
        const day = now.getFullYear() * 372 + now.getMonth() * 31 + now.getDate()
        // today's album: picked from the date, so it changes once a day
        featured = all.length > 0 ? all[(Math.imul(day, 2654435761) >>> 0) % all.length] : null
        update("playlists", PlaylistController.playlists.filter(p => p.trackCount > 0))
        update("recentlyPlayed", StatsController.homeAlbums(true, 20))
        // shortcut: sorts every album in JS; add an AlbumsModel::recentlyReleased if libraries get huge.
        update("recentlyReleased", all.filter(a => a.year > 0)
                                         .sort((a, b) => b.year - a.year).slice(0, 20))
    }


    clip: false // the window fades the page out above the player and tabs
    contentWidth: width
    flickableDirection: Flickable.VerticalFlick
    contentHeight: column.implicitHeight
    boundsBehavior: Flickable.DragOverBounds
    StackView.onActivated: Qt.callLater(reload) // kept between tab switches: refresh after each slide in
    // Pull down past the top and let go: rescan the music folder. The page stays down, a spinner turning
    // in the gap, until the scan ends.
    readonly property real refreshPull: 110
    property bool refreshing: false
    property bool refreshArmed: false // the pull reached refreshPull (the overshoot read at release is less)
    onDraggingChanged: if (!dragging && refreshArmed && !refreshing) {
        refreshing = true
        refreshArmed = false
        topMargin = refreshPull // at once: an animated margin lost to the rebound
        returnToBounds()
        LibraryController.rescan()
        refreshDone.start() // a full scan takes a minute: the spin shows only a moment, the scan goes on
    }
    Behavior on topMargin { enabled: !home.refreshing; NumberAnimation { duration: 250; easing.type: Easing.OutCubic } }
    Timer { id: refreshDone; interval: 1300; onTriggered: { home.refreshing = false; home.topMargin = 0 } }
    // The pull stops at refreshPull.
    onContentYChanged: if (dragging) {
        if (contentY <= originY - refreshPull + 1) {
            contentY = originY - refreshPull
            refreshArmed = true
        } else if (contentY > originY - refreshPull / 2) {
            refreshArmed = false // pushed back up: cancelled
        }
    }
    Item { // the spinner: turns with the pull, spins while scanning
        parent: home
        z: 100 // above the header glow
        width: 34; height: 34
        x: (home.width - width) / 2
        readonly property real pull: home.refreshing ? home.refreshPull : Math.max(0, -home.verticalOvershoot)
        y: Math.min(pull, home.refreshPull) / 2 - height / 2
        visible: pull > 4
        opacity: home.refreshing ? 1 : Math.min(1, pull / home.refreshPull)
        BusyIndicator {
            anchors.fill: parent
            padding: 0
            running: true // always: Material fades it in each time running turns on
            visible: home.refreshing
            Material.accent: Theme.accent
        }
        Canvas { // before release: an arc that grows with the pull
            id: arc
            anchors.fill: parent
            visible: !home.refreshing
            property real p: Math.min(1, parent.pull / home.refreshPull)
            rotation: p * 270
            onPChanged: requestPaint()
            onPaint: {
                const c = getContext("2d")
                c.reset()
                c.strokeStyle = Theme.accent
                c.lineWidth = 3.5
                c.lineCap = "round"
                c.beginPath()
                c.arc(width / 2, height / 2, width / 2 - 3, -Math.PI / 2, -Math.PI / 2 + p * Math.PI * 1.7)
                c.stroke()
            }
        }
    }

    Connections {
        target: LibraryController.albums
        function onCountChanged() { home.reload() }
    }
    Connections { // a play is stored when the next song starts: then Recently played can show it
        target: PlayerController
        function onTrackChanged() { playedReload.restart() }
    }
    Timer { id: playedReload; interval: 1500; onTriggered: home.reload() }
    Connections {
        target: PlaylistController
        function onPlaylistsChanged() { home.reload() }
    }

    CoverGlow { // the featured album's color glowing from behind its cover, as on album pages
        id: headerGlow
        width: home.width
        height: 780 // reaches past the stats into the first row
        visible: home.featured !== null
        source: home.featured ? home.featured.coverUrl : ""
        // width/height read so the point follows the layout
        center: featuredCover.width > 0 && home.width > 0
                ? featuredCover.mapToItem(headerGlow, featuredCover.width / 2, featuredCover.height / 2)
                : Qt.point(width / 4, 160)
        Rectangle {
            anchors.fill: parent
            gradient: Gradient {
                GradientStop { position: 0.6; color: "transparent" }
                GradientStop { position: 1.0; color: Theme.window }
            }
        }
    }

    component RowTitle: Label {
        signal tapped()

        Layout.leftMargin: 20
        Layout.topMargin: 22
        Layout.bottomMargin: 10
        font.pixelSize: 22
        font.bold: true
        TapHandler { onTapped: parent.tapped() }
    }

    component TileRow: ListView {
        id: tiles

        property var entries: []
        readonly property real tileWidth: (home.width - 20 - 3 * 12) / 4.15 // four tiles and a peek

        Layout.fillWidth: true
        Layout.preferredHeight: tileWidth + 80
        visible: entries.length > 0
        orientation: ListView.Horizontal
        leftMargin: 14
        rightMargin: 14
        spacing: 12
        clip: true
        model: entries

        delegate: ItemDelegate {
            id: tile

            required property var modelData
            // The album's own cover (folder picture or another song's), not just the one song's tag.
            readonly property int albumRow: LibraryController.albums.rowForTrack(modelData.url)
            readonly property url albumCover: albumRow >= 0 ? LibraryController.albums.albumInfo(albumRow).coverUrl : ""

            width: tiles.tileWidth
            height: tiles.height
            padding: 0
            background: null
            onClicked: home.openAlbumOf(modelData.url)
            onPressAndHold: ApplicationWindow.window.albumMenu(albumRow)

            contentItem: ColumnLayout {
                spacing: 1
                CoverArt {
                    Layout.fillWidth: true
                    Layout.preferredHeight: tiles.tileWidth
                    Layout.bottomMargin: 6
                    source: tile.albumCover.toString() !== "" ? tile.albumCover : tile.modelData.coverUrl
                }
                Label {
                    Layout.fillWidth: true
                    text: tile.modelData.title
                    wrapMode: Text.Wrap
                    maximumLineCount: 2
                    elide: Text.ElideRight
                    font.pixelSize: 13
                    font.weight: Font.DemiBold
                }
                Label {
                    Layout.fillWidth: true
                    text: tile.modelData.artist
                    elide: Text.ElideRight
                    font.pixelSize: 12
                    color: Theme.muted
                }
                Item { Layout.fillHeight: true }
            }
        }
    }

    ColumnLayout {
        id: column

        width: home.width
        spacing: 0

        Label {
            Layout.alignment: Qt.AlignHCenter
            Layout.topMargin: 18
            text: "grim." // app name, not translated
            font.pixelSize: 22
            font.bold: true
        }

        RowLayout {
            Layout.fillWidth: true
            Layout.topMargin: 18
            Layout.leftMargin: 20
            Layout.rightMargin: 20
            visible: home.featured !== null
            spacing: 0

            Item {
                id: disc

                readonly property real side: Math.min(160, home.width * 0.3)

                Layout.preferredWidth: side * 1.45
                Layout.preferredHeight: side

                Rectangle { // the record
                    x: parent.side * 0.45
                    width: parent.side
                    height: width
                    radius: width / 2
                    color: "#111"
                    border.color: "#2a2a2a"
                    border.width: 1
                    Repeater {
                        model: 4
                        Rectangle {
                            required property int index
                            anchors.centerIn: parent
                            width: parent.width * (0.88 - index * 0.12)
                            height: width
                            radius: width / 2
                            color: "transparent"
                            border.color: Qt.rgba(1, 1, 1, 0.06)
                        }
                    }
                    DominantColor { id: labelColor; source: home.featured ? home.featured.coverUrl : "" }
                    Rectangle { // the label, in the cover's color (the glow's) once known
                        anchors.centerIn: parent
                        width: parent.width * 0.34
                        height: width
                        radius: width / 2
                        color: Qt.colorEqual(labelColor.color, "black") ? Theme.accent : labelColor.color
                        Behavior on color { ColorAnimation { duration: 250 } }
                        Rectangle {
                            anchors.centerIn: parent
                            width: 6; height: 6; radius: 3
                            color: "#111"
                        }
                    }
                }
                RectangularShadow { // lifts the cover off the record and the glow
                    anchors.fill: featuredCover
                    offset.y: 6
                    radius: 8
                    blur: 22
                    spread: 2
                    color: Qt.rgba(0, 0, 0, 0.75)
                }
                CoverArt {
                    id: featuredCover
                    width: parent.side
                    height: width
                    source: home.featured ? home.featured.coverUrl : ""
                    TapHandler {
                        onTapped: home.openAlbumOf(home.featured.url)
                    }
                }
            }

            ColumnLayout {
                Layout.fillWidth: true
                Layout.maximumWidth: home.width - 40 - 14 - disc.Layout.preferredWidth
                Layout.leftMargin: 14
                spacing: 4

                Label {
                    Layout.fillWidth: true
                    text: qsTr("FEATURED ALBUM")
                    color: Theme.accent
                    font.pixelSize: 11
                    font.letterSpacing: 3
                    elide: Text.ElideRight
                }
                Label {
                    Layout.fillWidth: true
                    text: home.featured ? home.featured.title : ""
                    font.pixelSize: 26
                    font.bold: true
                    wrapMode: Text.Wrap
                    maximumLineCount: 3
                    elide: Text.ElideRight
                    lineHeight: 0.95
                }
                Label {
                    Layout.fillWidth: true
                    text: home.featured ? home.featured.artist : ""
                    color: Theme.muted
                    font.pixelSize: 16
                    elide: Text.ElideRight
                    TapHandler { onTapped: home.openArtist(home.featured.artist) }
                }
            }
        }

        Rectangle {
            Layout.fillWidth: true
            Layout.topMargin: 22
            Layout.leftMargin: 20
            Layout.rightMargin: 20
            Layout.preferredHeight: 1
            visible: !home.empty
            color: Qt.rgba(1, 1, 1, 0.12)
        }

        RowLayout { // library counts
            visible: !home.empty
            Layout.fillWidth: true
            Layout.topMargin: 18
            Layout.leftMargin: 16
            Layout.rightMargin: 16
            spacing: 10

            Repeater {
                model: [
                    { value: home.albumCount, label: qsTr("Albums"), icon: "library", tab: "albums" },
                    { value: LibraryController.tracks.count, label: qsTr("Tracks"), icon: "music_note", tab: "tracks" },
                    { value: Math.round(StatsController.allTimeListenedMs / 3600000), label: qsTr("hours"), icon: "clock", tab: "listening" }
                ]
                delegate: Rectangle {
                    required property var modelData

                    Layout.fillWidth: true
                    Layout.preferredWidth: 1
                    Layout.preferredHeight: 58
                    radius: 14
                    color: chipTap.pressed ? Qt.rgba(1, 1, 1, 0.1) : Qt.rgba(1, 1, 1, 0.05)
                    border.color: Qt.rgba(1, 1, 1, 0.06)
                    TapHandler { id: chipTap; onTapped: home.openTab(modelData.tab) }

                    RowLayout {
                        anchors.centerIn: parent
                        spacing: 10
                        IconImage {
                            source: "../icons/" + modelData.icon + ".svg"
                            sourceSize: Qt.size(24, 24)
                            color: Theme.accent
                        }
                    ColumnLayout {
                        spacing: 0
                        Label {
                            Layout.alignment: Qt.AlignHCenter
                            text: modelData.value.toLocaleString(Qt.locale(), "f", 0)
                            font.pixelSize: 19
                            font.bold: true
                        }
                        Label {
                            Layout.alignment: Qt.AlignHCenter
                            text: modelData.label
                            color: Theme.muted
                            font.pixelSize: 12
                        }
                    }
                    }
                }
            }
        }

        GridLayout { // the rows, in the order chosen in Customization (Layout.row)
            Layout.fillWidth: true
            columns: 1
            rowSpacing: 0

        ColumnLayout {
            Layout.row: home.sectionRow("added")
            Layout.fillWidth: true
            spacing: 0
            RowTitle {
                text: qsTr("Recently added") + "  ›"
                visible: home.recentlyAdded.length > 0
                onTapped: home.openList(qsTr("Recently added"), LibraryController.albums.recentlyAdded(100000))
            }
            TileRow { entries: home.recentlyAdded }
        }
        ColumnLayout {
            Layout.row: home.sectionRow("played")
            Layout.fillWidth: true
            spacing: 0
            RowTitle {
                text: qsTr("Recently played") + "  ›"
                visible: home.recentlyPlayed.length > 0
                onTapped: home.openList(qsTr("Recently played"), StatsController.homeAlbums(true, 500))
            }
            TileRow { entries: home.recentlyPlayed }
        }
        ColumnLayout {
            Layout.row: home.sectionRow("released")
            Layout.fillWidth: true
            spacing: 0
            RowTitle {
                text: qsTr("Recently released") + "  ›"
                visible: home.recentlyReleased.length > 0
                onTapped: home.openList(qsTr("Recently released"),
                                        LibraryController.albums.recentlyAdded(1000000).filter(a => a.year > 0)
                                            .sort((a, b) => b.year - a.year))
            }
            TileRow { entries: home.recentlyReleased }
        }
        ColumnLayout {
            Layout.row: home.sectionRow("playlists")
            Layout.fillWidth: true
            spacing: 0
        RowTitle { text: qsTr("Playlists") + "  ›"; visible: home.playlists.length > 0; onTapped: home.openPlaylists() }
        ListView { // a 2x2 mosaic of the playlist's albums (one cover if fewer), else an accent tile with its icon
            id: playlistRow

            readonly property real tileWidth: (home.width - 20 - 3 * 12) / 4.15

            Layout.fillWidth: true
            Layout.preferredHeight: tileWidth + 70
            visible: home.playlists.length > 0
            orientation: ListView.Horizontal
            leftMargin: 14
            rightMargin: 14
            spacing: 12
            clip: true
            model: home.playlists

            delegate: ItemDelegate {
                id: playlistTile

                required property var modelData

                width: playlistRow.tileWidth
                height: playlistRow.height
                padding: 0
                background: null
                onClicked: home.openPlaylist(modelData.id)

                contentItem: ColumnLayout {
                    spacing: 1
                    Rectangle {
                        Layout.fillWidth: true
                        Layout.preferredHeight: playlistRow.tileWidth
                        Layout.bottomMargin: 6
                        radius: 8
                        color: Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.2)
                        clip: true
                        readonly property var covers: playlistTile.modelData.covers || []
                        CoverArt {
                            anchors.fill: parent
                            visible: parent.covers.length > 0 && parent.covers.length < 4
                            source: visible ? parent.covers[0] : ""
                        }
                        Grid {
                            id: mosaic
                            anchors.fill: parent
                            columns: 2
                            spacing: 2 // four small rounded covers: the tile's own corners stay round
                            visible: parent.covers.length >= 4
                            Repeater {
                                model: mosaic.visible ? mosaic.parent.covers : []
                                CoverArt {
                                    required property string modelData
                                    width: (mosaic.width - 2) / 2
                                    height: width
                                    source: modelData
                                }
                            }
                        }
                        IconImage {
                            visible: parent.covers.length === 0
                            anchors.centerIn: parent
                            source: "../icons/" + (playlistTile.modelData.id === 0 ? "heart_outline" : "playlist") + ".svg"
                            sourceSize: Qt.size(parent.width * 0.4, parent.width * 0.4)
                            color: Theme.accent
                        }
                    }
                    Label {
                        Layout.fillWidth: true
                        text: playlistTile.modelData.name
                        elide: Text.ElideRight
                        font.pixelSize: 13
                        font.weight: Font.DemiBold
                    }
                    Label {
                        Layout.fillWidth: true
                        text: qsTr("%1 songs").arg(playlistTile.modelData.trackCount)
                        elide: Text.ElideRight
                        font.pixelSize: 12
                        color: Theme.muted
                    }
                    Item { Layout.fillHeight: true }
                }
            }
        }

        }
        }

        Item { Layout.preferredHeight: 24 } // pages end above the floating player and tabs
    }

    ColumnLayout { // no songs yet: where they come from
        // In the middle of the screen (the Flickable's content is only as tall as the header).
        x: 30
        y: (home.height - height) / 2
        width: home.width - 60
        visible: home.empty
        spacing: 8

        IconImage {
            Layout.alignment: Qt.AlignHCenter
            source: "../icons/music_note.svg"
            sourceSize: Qt.size(56, 56)
            color: Theme.muted
        }
        Label {
            Layout.fillWidth: true
            horizontalAlignment: Text.AlignHCenter
            text: qsTr("No music found")
            font.pixelSize: 20
            font.bold: true
        }
        Label {
            Layout.fillWidth: true
            horizontalAlignment: Text.AlignHCenter
            wrapMode: Text.Wrap
            text: qsTr("Sync from grim. on your computer, or choose another music folder in Settings.")
            color: Theme.muted
            font.pixelSize: 15
        }
    }
}
