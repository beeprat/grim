import QtCore
import QtQuick
import QtQuick.Layouts
import QtQuick.Controls.Material
import QtQuick.Shapes
import MusicPlayer

Item {
    id: page

    // Main shows the new-playlist window.
    signal newPlaylistRequested()

    // Delegates and the dialog below (in the overlay) can see ApplicationWindow.window as null.
    readonly property var appWindow: ApplicationWindow.window

    function formatTime(ms) {
        const totalSeconds = Math.floor(ms / 1000)
        const seconds = totalSeconds % 60
        return Math.floor(totalSeconds / 60) + ":" + (seconds < 10 ? "0" : "") + seconds
    }

    readonly property bool isFavorites: PlaylistController.currentId === 0

    Settings {
        id: layoutSettings

        category: "playlists"
        property real listWidth: 180 // dragged by the playlists card's right edge
    }

    Dialog {
        id: renameDialog

        // Popups live in the window overlay, outside the Ctrl+wheel zoom: scale like the rest.
        scale: Theme.uiScale
        transformOrigin: Popup.Center
        // Material's open/close animations animate `scale`, which would undo the zoom.
        enter: Transition { NumberAnimation { property: "opacity"; from: 0; to: 1; duration: 120 } }
        exit: Transition { NumberAnimation { property: "opacity"; from: 1; to: 0; duration: 100 } }

        property var playlistId: 0

        anchors.centerIn: Overlay.overlay
        modal: true
        Overlay.modal: Rectangle {
            color: Qt.rgba(0, 0, 0, 0.6)
        }
        title: qsTr("Rename playlist")
        standardButtons: Dialog.Ok | Dialog.Cancel
        onAccepted: PlaylistController.renamePlaylist(playlistId, renameField.text)

        TextField {
            id: renameField

            width: 280
            onAccepted: renameDialog.accept()
        }
    }

    Dialog {
        id: deleteDialog

        // Popups live in the window overlay, outside the Ctrl+wheel zoom: scale like the rest.
        scale: Theme.uiScale
        transformOrigin: Popup.Center
        // Material's open/close animations animate `scale`, which would undo the zoom.
        enter: Transition { NumberAnimation { property: "opacity"; from: 0; to: 1; duration: 120 } }
        exit: Transition { NumberAnimation { property: "opacity"; from: 1; to: 0; duration: 100 } }

        property var playlistId: 0
        property string name

        anchors.centerIn: Overlay.overlay
        modal: true
        Overlay.modal: Rectangle {
            color: Qt.rgba(0, 0, 0, 0.6)
        }
        title: qsTr("Delete playlist")
        standardButtons: Dialog.Yes | Dialog.No
        onAccepted: PlaylistController.deletePlaylist(playlistId)

        Label {
            text: qsTr("Delete \"%1\"? The songs stay in your library.").arg(deleteDialog.name)
        }
    }

    CompactMenu {
        id: playlistMenu

        property var playlistId: 0
        property string name

        CompactMenuItem {
            text: qsTr("Rename…")
            onTriggered: {
                renameDialog.playlistId = playlistMenu.playlistId
                renameField.text = playlistMenu.name
                renameDialog.open()
                renameField.selectAll()
                renameField.forceActiveFocus()
            }
        }

        CompactMenuItem {
            text: qsTr("Delete…")
            onTriggered: {
                deleteDialog.playlistId = playlistMenu.playlistId
                deleteDialog.name = playlistMenu.name
                deleteDialog.open()
            }
        }
    }

    RowLayout {
        anchors.fill: parent
        spacing: 12

        // Playlists
        Card {
            id: playlistsCard

            // Dragged narrower than kMinWidth, the card snaps to a strip of icons (kCompactWidth).
            readonly property real kMinWidth: 140
            readonly property real kCompactWidth: 72
            readonly property bool compact: layoutSettings.listWidth < kMinWidth

            Layout.preferredWidth: compact ? kCompactWidth : Math.min(layoutSettings.listWidth, page.width * 0.5)
            Layout.fillHeight: true
            // A shade darker than the tracks card, so the open playlist's row (in the tracks card's
            // color, joined to it by `tabBridge`) reads as a tab of that card.
            color: Qt.darker(Theme.panel, 1.6)

            // Drag the right edge to resize; it straddles the gap to the tracks card.
            MouseArea {
                property real startX
                property real startWidth

                x: parent.width - width / 2
                width: 12
                height: parent.height
                z: 1
                cursorShape: Qt.SizeHorCursor
                onPressed: (mouse) => {
                    startX = mapToItem(page, mouse.x, 0).x
                    startWidth = playlistsCard.width
                }
                onPositionChanged: (mouse) => {
                    const width = startWidth + mapToItem(page, mouse.x, 0).x - startX
                    // Snap: under about halfway between the two widths, collapse to icons.
                    layoutSettings.listWidth = width < (playlistsCard.kMinWidth + playlistsCard.kCompactWidth) / 2
                            ? playlistsCard.kCompactWidth
                            : Math.max(playlistsCard.kMinWidth, Math.min(width, page.width * 0.5))
                }
            }

            ColumnLayout {
                anchors.fill: parent
                anchors.margins: 12
                spacing: 8

                RowLayout {
                    Layout.fillWidth: true
                    Layout.leftMargin: playlistsCard.compact ? 0 : 4

                    Label {
                        Layout.fillWidth: true
                        visible: !playlistsCard.compact
                        text: qsTr("Playlists")
                        font.pixelSize: 18
                        font.weight: Font.DemiBold
                    }

                    // An icon, not a "+" glyph: the glyph sat below the title's center line.
                    IconButton {
                        Layout.alignment: Qt.AlignHCenter
                        Layout.fillWidth: playlistsCard.compact
                        iconName: "add"
                        tip: qsTr("New playlist")
                        onClicked: page.newPlaylistRequested()
                    }
                }

                ListView {
                    id: playlistList

                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    clip: true
                    spacing: 2
                    model: PlaylistController.playlists
                    currentIndex: PlaylistController.playlists.findIndex(entry => entry.id === PlaylistController.currentId)
                    highlightFollowsCurrentItem: false

                    delegate: ItemDelegate {
                        id: entry

                        required property var modelData
                        readonly property bool current: modelData.id === PlaylistController.currentId

                        width: ListView.view.width
                        height: 44
                        leftPadding: playlistsCard.compact ? 0 : 16
                        rightPadding: playlistsCard.compact ? 0 : 16
                        onClicked: PlaylistController.currentId = modelData.id


                        background: Rectangle {
                            radius: Math.min(Theme.radius, 10)
                            // The open row runs on into `tabBridge`: no rounding on that side.
                            topRightRadius: entry.current ? 0 : radius
                            bottomRightRadius: entry.current ? 0 : radius
                            color: entry.current ? Theme.panel : entry.hovered ? Theme.hover : "transparent"
                        }

                        contentItem: RowLayout {
                            spacing: 10

                            Image {
                                // Compact: the icon alone, centered in the row.
                                Layout.fillWidth: playlistsCard.compact
                                fillMode: Image.Pad
                                source: entry.modelData.id === 0 ? "../icons/heart.svg" : "../icons/playlist.svg"
                                sourceSize: Qt.size(18, 18)
                                opacity: entry.current ? 1 : 0.6
                            }

                            Label {
                                Layout.fillWidth: true
                                visible: !playlistsCard.compact
                                text: entry.modelData.name
                                elide: Text.ElideRight
                                color: entry.current ? Theme.on : Theme.off
                            }

                            Label {
                                visible: !playlistsCard.compact
                                text: entry.modelData.trackCount
                                opacity: 0.5
                                font.pixelSize: 12
                            }
                        }

                        // Favorites is built in: no rename or delete.
                        TapHandler {
                            acceptedButtons: Qt.RightButton
                            enabled: entry.modelData.id !== 0
                            onTapped: {
                                playlistMenu.playlistId = entry.modelData.id
                                playlistMenu.name = entry.modelData.name
                                playlistMenu.popup()
                            }
                        }
                    }
                }

                // Spotify import, under the list. While its songs download it becomes a progress ring
                // with the share added; clicking shows the downloads.
                IconButton {
                    id: spotifyButton

                    readonly property real progress: SpotifyController.progress

                    Layout.alignment: Qt.AlignHCenter
                    Layout.fillWidth: playlistsCard.compact
                    iconName: "download"
                    // A transparent tint draws the SVG untinted, so drop the icon instead.
                    icon.source: SpotifyController.downloading ? "" : Qt.resolvedUrl("../icons/download.svg")
                    tip: qsTr("Import from Spotify")
                    onClicked: spotifyDialog.openFresh()

                    Item {
                        anchors.centerIn: parent
                        width: 34
                        height: 34
                        visible: SpotifyController.downloading

                        Shape {
                            anchors.fill: parent
                            preferredRendererType: Shape.CurveRenderer

                            ShapePath {
                                strokeColor: Theme.hover
                                strokeWidth: 3
                                fillColor: "transparent"
                                PathAngleArc { centerX: 17; centerY: 17; radiusX: 15; radiusY: 15; sweepAngle: 360 }
                            }
                            ShapePath {
                                strokeColor: Theme.accent
                                strokeWidth: 3
                                fillColor: "transparent"
                                capStyle: ShapePath.RoundCap
                                PathAngleArc {
                                    centerX: 17; centerY: 17; radiusX: 15; radiusY: 15
                                    startAngle: -90
                                    sweepAngle: 360 * spotifyButton.progress
                                }
                            }
                        }
                        Label {
                            anchors.centerIn: parent
                            text: Math.round(spotifyButton.progress * 100) + "%"
                            font.pixelSize: 10
                        }
                    }
                }
            }
        }

        // Tracks of the selected playlist
        Card {
            id: tracksCard

            Layout.fillWidth: true
            Layout.fillHeight: true

            ColumnLayout {
                anchors.fill: parent
                anchors.margins: 16
                spacing: 12

                RowLayout {
                    Layout.fillWidth: true
                    spacing: 12

                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: 2

                        Label {
                            Layout.fillWidth: true
                            text: PlaylistController.currentName
                            font.pixelSize: 24
                            font.weight: Font.DemiBold
                            elide: Text.ElideRight
                        }

                        Label {
                            text: trackList.count === 1 ? qsTr("1 track") : qsTr("%1 tracks").arg(trackList.count)
                            opacity: 0.5
                        }
                    }

                    RoundButton {
                        Layout.preferredWidth: 48
                        Layout.preferredHeight: 48
                        enabled: trackList.count > 0
                        display: AbstractButton.IconOnly
                        icon.source: "../icons/play.svg"
                        icon.width: 26
                        icon.height: 26
                        icon.color: Theme.onAccent
                        Material.background: Theme.accent
                        Material.elevation: 0
                        opacity: enabled ? 1 : 0.4
                        onClicked: {
                            PlayerController.shuffle = false
                            PlayerController.playQueue(PlaylistController.currentUrls(), 0)
                        }
                    }

                    IconButton {
                        iconName: "shuffle"
                        tip: qsTr("Shuffle play")
                        enabled: trackList.count > 0
                        onClicked: {
                            const urls = PlaylistController.currentUrls()
                            PlayerController.shuffle = true
                            PlayerController.playQueue(urls, Math.floor(Math.random() * urls.length))
                        }
                    }
                }

                ListView {
                    id: trackList

                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    clip: true
                    spacing: 2
                    model: PlaylistController.currentTracks
                    ScrollBar.vertical: SlimScrollBar {}
                    FastWheelScroll { flickable: trackList }

                    delegate: ItemDelegate {
                        id: row

                        required property int index
                        required property var modelData

                        width: ListView.view.width - 12
                        height: 56
                        // Same as the library rows: no Material insets, so the content is centered in
                        // the hover highlight.
                        leftPadding: 14
                        rightPadding: 14
                        topPadding: 0
                        bottomPadding: 0
                        topInset: 0
                        bottomInset: 0
                        onClicked: PlayerController.playTrack(PlaylistController.currentUrls(), index)

                        TapHandler {
                            acceptedButtons: Qt.RightButton
                            onTapped: page.appWindow.openTrackMenu([row.modelData.url])
                        }

                        background: Rectangle {
                            radius: Math.min(Theme.radius, 10)
                            color: row.hovered ? Theme.hover : "transparent"
                        }

                        contentItem: RowLayout {
                            spacing: 12

                            CoverArt {
                                Layout.preferredWidth: 40
                                Layout.preferredHeight: 40
                                source: row.modelData.coverUrl
                            }

                            ColumnLayout {
                                Layout.fillWidth: true
                                Layout.preferredWidth: 3
                                spacing: 0

                                Label {
                                    Layout.fillWidth: true
                                    text: row.modelData.title
                                    elide: Text.ElideRight
                                }

                                Label {
                                    Layout.fillWidth: true
                                    text: row.modelData.artist || qsTr("Unknown artist")
                                    elide: Text.ElideRight
                                    opacity: artistMouse.containsMouse ? 1 : 0.6
                                    font.pixelSize: 12
                                    font.underline: artistMouse.containsMouse

                                    // Opens the artist's albums in the library.
                                    MouseArea {
                                        id: artistMouse

                                        width: Math.min(parent.contentWidth, parent.width)
                                        height: parent.height
                                        enabled: row.modelData.artist !== ""
                                        hoverEnabled: true
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: page.appWindow.showArtist(row.modelData.artist)
                                    }
                                }
                            }

                            // A link to the album page, with this track flashing.
                            Label {
                                Layout.fillWidth: true
                                Layout.preferredWidth: 2
                                text: row.modelData.album
                                elide: Text.ElideRight
                                font.underline: albumMouse.containsMouse
                                opacity: albumMouse.containsMouse ? 1 : 0.6

                                MouseArea {
                                    id: albumMouse

                                    // Only over the text, not the empty rest of the column.
                                    width: Math.min(parent.contentWidth, parent.width)
                                    height: parent.height
                                    enabled: row.modelData.album !== ""
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: page.appWindow.showAlbumOf(row.modelData.url, true)
                                }
                            }

                            StarRating { url: row.modelData.url }

                            HeartButton { url: row.modelData.url }

                            Label {
                                Layout.preferredWidth: 36
                                horizontalAlignment: Text.AlignRight
                                text: row.modelData.durationMs > 0 ? page.formatTime(row.modelData.durationMs) : ""
                                opacity: 0.6
                                font.pixelSize: 12
                            }

                            ToolButton {
                                text: "✕"
                                opacity: row.hovered ? 0.7 : 0
                                onClicked: PlaylistController.removeTrack(row.index)
                            }
                        }
                    }

                    Label {
                        anchors.centerIn: parent
                        visible: trackList.count === 0
                        width: parent.width * 0.8
                        horizontalAlignment: Text.AlignHCenter
                        wrapMode: Text.Wrap
                        text: page.isFavorites
                              ? qsTr("No favorites yet. Click the heart on a track to add it here.")
                              : qsTr("This playlist is empty. Right-click a track → Add to playlist.")
                        opacity: 0.5
                    }
                }
            }
        }
    }

    // Joins the open playlist's row to the tracks card across the card padding and the gap,
    // like a tab. Hidden while that row is scrolled out of view. The `>= -1e9` reads keep the
    // bindings updating on scroll and layout changes (a comma expression would lose them).
    Rectangle {
        id: tabBridge

        readonly property Item row: playlistList.currentItem
        readonly property real rowY: row && playlistList.contentY >= -1e9 && playlistsCard.width >= 0
                                     ? row.mapToItem(page, 0, 0).y : 0
        readonly property real listTop: playlistsCard.height >= 0 ? playlistList.mapToItem(page, 0, 0).y : 0
        // Starts where the row ends and stops at the tracks card, overlapping neither: the panel color
        // is see-through over a background image, and an overlap would show as a darker strip.
        readonly property real listRight: playlistsCard.width >= 0 && playlistsCard.x >= -1e9
                                          ? playlistList.mapToItem(page, playlistList.width, 0).x : 0

        x: Math.round(listRight)
        width: Math.round(tracksCard.x) - x
        y: rowY
        height: row ? row.height : 0
        color: Theme.panel
        visible: row !== null && rowY >= listTop && rowY + height <= listTop + playlistList.height
    }

    // Paste a Spotify playlist or album link; the songs found in the library become a playlist.
    Dialog {
        id: spotifyDialog

        // Popups live in the window overlay, outside the Ctrl+wheel zoom: scale like the rest.
        scale: Theme.uiScale
        transformOrigin: Popup.Center
        // Material's open/close animations animate `scale`, which would undo the zoom.
        enter: Transition { NumberAnimation { property: "opacity"; from: 0; to: 1; duration: 120 } }
        exit: Transition { NumberAnimation { property: "opacity"; from: 1; to: 0; duration: 100 } }

        function openFresh() {
            // While downloading, reopening shows their progress instead of a fresh form.
            if (!SpotifyController.downloading) {
                SpotifyController.clearResult()
                linkField.text = ""
                selected = []
            }
            open()
        }
        // Focused once shown (not before), so the field's label sits up on its line from the start.
        onOpened: linkField.forceActiveFocus()

        // Missing songs ticked for download (indices into lastImport.missing); none ticked downloads all.
        property var selected: []
        readonly property int missingCount: (SpotifyController.lastImport.missing || []).length
        // Before downloading: pick songs and formats. Once started: each song's progress.
        readonly property bool picking: missingCount > 0 && downloadList.count === 0
        readonly property bool songsShown: !SpotifyController.busy && (picking || downloadList.count > 0)

        // Two cards side by side (songs left; link, formats and download right). Only the right one until
        // a link has missing songs, and only a spinner while a link loads.
        anchors.centerIn: Overlay.overlay
        // Downloading: only the progress list, centered.
        width: downloadList.count > 0 ? Math.min(560, page.width - 40) : songsShown ? Math.min(820, page.width - 40) : 360
        height: Math.min(implicitHeight, page.height - 40)
        padding: 0
        modal: true
        // Enter imports, Escape or a click outside closes. Downloads keep going in the background (the
        // import button shows their progress).
        closePolicy: Popup.CloseOnEscape | Popup.CloseOnPressOutside
        Overlay.modal: Rectangle {
            color: Qt.rgba(0, 0, 0, 0.6)
        }
        background: Item {}

        Connections {
            target: SpotifyController
            function onLastImportChanged() {
                const id = SpotifyController.lastImport.playlistId
                if (id !== undefined && id > 0)
                    PlaylistController.currentId = id
            }
        }

        contentItem: Item {
            implicitHeight: SpotifyController.busy ? 40
                            : Math.max(songsCard.visible ? songsCard.implicitHeight : 0,
                                       sideCard.visible ? sideCard.implicitHeight : 0)

            BusyIndicator {
                anchors.centerIn: parent
                width: 40
                height: 40
                visible: SpotifyController.busy
                running: visible
            }

            // Left: the missing songs to tick, or each song's download progress.
            PopupBackground {
                id: songsCard

                anchors.left: parent.left
                anchors.right: sideCard.visible ? sideCard.left : parent.right
                anchors.rightMargin: sideCard.visible ? 16 : 0
                anchors.top: parent.top
                height: parent.height
                implicitHeight: songsColumn.implicitHeight + 24
                visible: spotifyDialog.songsShown

                ColumnLayout {
                    id: songsColumn

                    anchors.fill: parent
                    anchors.margins: 12
                    spacing: 8

                    RowLayout {
                        Layout.fillWidth: true
                        visible: downloadList.count > 0
                        spacing: 8

                        Label {
                            Layout.fillWidth: true
                            font.weight: Font.DemiBold
                            text: SpotifyController.downloading
                                  ? qsTr("Downloading: %1 of %2 added").arg(SpotifyController.downloadedCount).arg(downloadList.count)
                                  : qsTr("Done: %1 of %2 added").arg(SpotifyController.downloadedCount).arg(downloadList.count)
                        }

                        Button {
                            visible: SpotifyController.downloading
                            flat: true
                            topInset: 0
                            bottomInset: 0
                            topPadding: 0
                            bottomPadding: 0
                            implicitHeight: 28
                            text: qsTr("Cancel")
                            onClicked: SpotifyController.stopDownloads()
                        }
                    }

                    ListView {
                        id: missingList

                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        Layout.preferredHeight: Math.min(contentHeight, 360)
                        visible: spotifyDialog.picking
                        clip: true
                        model: SpotifyController.lastImport.missing || []
                        ScrollBar.vertical: SlimScrollBar {}

                        delegate: CheckBox {
                            required property int index
                            required property var modelData

                            width: ListView.view.width - 10
                            hoverEnabled: false
                            text: modelData.artist + " – " + modelData.title
                            checked: spotifyDialog.selected.includes(index)
                            onToggled: spotifyDialog.selected = checked ? spotifyDialog.selected.concat([index])
                                                                        : spotifyDialog.selected.filter(i => i !== index)
                            contentItem: Label {
                                leftPadding: parent.indicator.width + parent.spacing
                                verticalAlignment: Text.AlignVCenter
                                elide: Text.ElideRight
                                text: parent.text
                                opacity: 0.8
                            }
                        }
                    }

                    EdgeFade {
                        flickable: missingList
                        bottomHeight: 40
                    }

                    ListView {
                        id: downloadList

                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        Layout.preferredHeight: Math.min(contentHeight, 360)
                        visible: count > 0
                        clip: true
                        spacing: 2
                        model: SpotifyController.downloads
                        ScrollBar.vertical: SlimScrollBar {}

                        delegate: RowLayout {
                            id: downloadRow

                            required property int index
                            required property string title
                            required property string artist
                            required property int stage
                            required property string detail
                            required property bool retryable

                            width: ListView.view.width - 10
                            spacing: 8

                            ColumnLayout {
                                Layout.fillWidth: true
                                spacing: 0

                                Label {
                                    Layout.fillWidth: true
                                    elide: Text.ElideRight
                                    text: downloadRow.artist + " – " + downloadRow.title
                                }

                                Label {
                                    Layout.fillWidth: true
                                    elide: Text.ElideMiddle
                                    visible: text !== ""
                                    text: downloadRow.detail
                                    opacity: 0.55
                                    font.pixelSize: 11
                                }
                            }

                            Label {
                                text: [qsTr("Waiting"), qsTr("Searching"), qsTr("Queued"), qsTr("Downloading"), qsTr("Adding"),
                                       qsTr("Done"), qsTr("Not found"), qsTr("Failed")][downloadRow.stage]
                                color: downloadRow.stage === PlaylistDownloadsModel.Done ? Theme.accent
                                     : downloadRow.stage >= PlaylistDownloadsModel.NotFound ? Material.color(Material.Red, Material.Shade300)
                                     : Material.foreground
                                opacity: downloadRow.stage === PlaylistDownloadsModel.Waiting ? 0.5 : 0.9
                                font.pixelSize: 12
                            }

                            Button {
                                visible: downloadRow.retryable
                                flat: true
                                // Row-high, not Material's 48 px touch target, so rows sit tight.
                                topInset: 0
                                bottomInset: 0
                                topPadding: 0
                                bottomPadding: 0
                                implicitHeight: 28
                                // A finished song may be the wrong file: get the next result instead.
                                text: downloadRow.stage === PlaylistDownloadsModel.Done ? qsTr("Wrong song") : qsTr("Retry")
                                onClicked: SpotifyController.retry(downloadRow.index)
                            }
                        }
                    }

                    Label {
                        Layout.fillWidth: true
                        visible: SpotifyController.downloading
                        horizontalAlignment: Text.AlignHCenter
                        wrapMode: Text.Wrap
                        text: qsTr("You can close this window: downloads keep going in the background.")
                        font.pixelSize: 11
                        opacity: 0.45
                    }
                }
            }

            // Right: link, formats, what was found, download.
            PopupBackground {
                id: sideCard

                anchors.right: parent.right
                // Centered on the songs card's height, like the mockup.
                anchors.verticalCenter: parent.verticalCenter
                width: 360
                implicitHeight: sideColumn.implicitHeight + 24
                height: implicitHeight
                visible: !SpotifyController.busy && downloadList.count === 0

                ColumnLayout {
                    id: sideColumn

                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.top: parent.top
                    anchors.margins: 12
                    spacing: 10

                    TextField {
                        id: linkField

                        Layout.fillWidth: true
                        visible: !SpotifyController.downloading
                        selectByMouse: true
                        horizontalAlignment: Text.AlignHCenter
                        onAccepted: {
                            // A YouTube link is one song: yt-dlp downloads it into the library.
                            if (SlskdController.isYoutubeUrl(text)) {
                                SlskdController.downloadYoutube(text)
                                text = ""
                                return
                            }
                            spotifyDialog.selected = []
                            SpotifyController.importLink(text)
                        }

                        // Own hint instead of placeholderText: Material's floats up to the top on focus.
                        Label {
                            anchors.centerIn: parent
                            visible: linkField.text === ""
                            text: qsTr("Spotify playlist or album, or YouTube link")
                            opacity: 0.5
                        }
                    }

                    // Playlist, or only the songs into the library.
                    CheckBox {
                        Layout.alignment: Qt.AlignHCenter
                        visible: !SpotifyController.downloading
                        text: qsTr("Save as playlist")
                        checked: SpotifyController.makePlaylist
                        onToggled: SpotifyController.makePlaylist = checked
                    }

                    Label {
                        Layout.fillWidth: true
                        visible: text !== ""
                        horizontalAlignment: Text.AlignHCenter
                        wrapMode: Text.Wrap
                        opacity: 0.8
                        text: SlskdController.youtubeStatus
                    }

                    // Formats, each with its label above.
                    RowLayout {
                        Layout.fillWidth: true
                        visible: spotifyDialog.picking
                        spacing: 12

                        ColumnLayout {
                            Layout.fillWidth: true
                            spacing: 2

                            Label { Layout.alignment: Qt.AlignHCenter; text: qsTr("Look for"); opacity: 0.7 }

                            CompactComboBox {
                                id: searchFormatBox

                                Layout.fillWidth: true
                                textRole: "name"
                                valueRole: "value"
                                model: [
                                    { name: qsTr("Any"), value: "" },
                                    { name: "FLAC", value: "flac" },
                                    { name: "MP3", value: "mp3" },
                                ]
                                currentIndex: 1
                            }
                        }

                        ColumnLayout {
                            Layout.fillWidth: true
                            spacing: 2

                            Label { Layout.alignment: Qt.AlignHCenter; text: qsTr("Save as"); opacity: 0.7 }

                            CompactComboBox {
                                id: saveFormatBox

                                Layout.fillWidth: true
                                textRole: "name"
                                valueRole: "value"
                                model: [
                                    { name: qsTr("Keep original"), value: "original" },
                                    { name: "M4A (AAC)", value: "m4a" },
                                    { name: "MP3", value: "mp3" },
                                    { name: "FLAC", value: "flac" },
                                ]
                                currentIndex: Math.max(0, model.findIndex(f => f.value === SlskdController.downloadFormat))
                            }
                        }
                    }

                    Label {
                        Layout.fillWidth: true
                        visible: SpotifyController.errorText !== ""
                        wrapMode: Text.Wrap
                        horizontalAlignment: Text.AlignHCenter
                        text: SpotifyController.errorText
                        color: Material.color(Material.Red, Material.Shade300)
                    }

                    Label {
                        Layout.fillWidth: true
                        visible: text !== ""
                        wrapMode: Text.Wrap
                        horizontalAlignment: Text.AlignHCenter
                        text: {
                            const r = SpotifyController.lastImport
                            if (r.name === undefined)
                                return ""
                            if (r.matched === 0)
                                return qsTr("None of the %1 songs of \"%2\" are in your library.").arg(r.total).arg(r.name)
                            if (r.playlistId <= 0)
                                return qsTr("%1 of %2 songs are already in your library.").arg(r.matched).arg(r.total)
                            return qsTr("%1 of %2 songs are in your library: playlist \"%3\" saved.").arg(r.matched).arg(r.total).arg(r.name)
                        }
                    }

                    Button {
                        Layout.alignment: Qt.AlignHCenter
                        visible: spotifyDialog.picking
                        text: spotifyDialog.selected.length > 0 ? qsTr("Download selected") : qsTr("Download all")
                        onClicked: SpotifyController.downloadMissing(searchFormatBox.currentValue, saveFormatBox.currentValue,
                                                                     spotifyDialog.selected)
                    }
                }
            }
        }
    }
}
