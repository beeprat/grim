import QtQuick
import QtQuick.Controls.Material
import QtQuick.Controls.impl // IconImage
import QtQuick.Layouts
import QtCore
import MusicPlayer

// Albums tab: big title with zoom, play and shuffle buttons, a search field, then the grid (2 to 5 tiles
// per row; zoom is remembered).
GridView {
    id: grid

    cacheBuffer: height // tiles a screen above and below load early, so a scroll meets covers ready

    signal openAlbum(int row)
    signal showTracks()

    function playAll(shuffle) {
        const urls = LibraryController.albums.allUrls()
        if (urls.length === 0)
            return
        ApplicationWindow.window.setPlayingFrom("library")
        PlayerController.shuffle = shuffle
        PlayerController.playTrack(urls, shuffle ? Math.floor(Math.random() * urls.length) : 0)
    }

    Settings {
        id: zoom

        category: "phone"
        property int albumColumns: 4
        property int albumSort: AlbumsModel.ByArtist
    }
    Component.onCompleted: LibraryController.albums.sortOrder = zoom.albumSort

    // The album holding the playing song, worked out once for the grid instead of by every tile.
    readonly property int playingRow: PlayerController.hasTrack ? LibraryController.albums.rowForTrack(PlayerController.url) : -1

    component RoundIcon: RoundButton {
        property string iconName

        Layout.preferredWidth: 46
        Layout.preferredHeight: 46
        radius: 23
        icon.source: "../icons/" + iconName + ".svg"
        icon.width: 22
        icon.height: 22
        icon.color: Theme.accent
        Material.background: Qt.rgba(1, 1, 1, 0.09)
        Material.elevation: 0
    }
    component ZoomButton: RoundButton { // "+" / "−" as text: there are no zoom icons
        Layout.preferredWidth: 40
        Layout.preferredHeight: 40
        radius: 20
        font.pixelSize: 22
        flat: true
        Material.foreground: Theme.accent
    }

    property bool zoomShown: false // the magnifier reveals − / +

    clip: false // the window fades the page out above the player and tabs
    // No current item: GridView hands focus to it whenever the model resets (each typed letter filters),
    // which took it from the search field and closed the keyboard.
    currentIndex: -1
    leftMargin: 16
    rightMargin: 16
    cellWidth: (width - 32) / zoom.albumColumns
    cellHeight: cellWidth + 58
    model: LibraryController.albums
    boundsBehavior: Flickable.DragOverBounds
    // Pull down past the top and let go: rescan the music folder.
    onDragEnded: if (verticalOvershoot < -110) {
        LibraryController.rescan()
        ApplicationWindow.window.showToast(qsTr("Looking for new music…"))
    }
    footer: Item { height: 24 } // pages end above the floating player and tabs

    header: ColumnLayout {
        width: grid.width - 32
        spacing: 16

        RowLayout {
            Layout.fillWidth: true
            Layout.topMargin: 10

            Label {
                Layout.fillWidth: true
                text: qsTr("Albums")
                font.pixelSize: 34 // as the Listening title
                font.bold: true
            }
            RoundIcon {
                iconName: "search"
                Accessible.name: qsTr("Zoom")
                onClicked: grid.zoomShown = !grid.zoomShown
            }
            ZoomButton {
                visible: grid.zoomShown
                text: "−"
                Accessible.name: qsTr("Zoom out")
                enabled: zoom.albumColumns < 5
                onClicked: zoom.albumColumns += 1
            }
            ZoomButton {
                visible: grid.zoomShown
                text: "+"
                Accessible.name: qsTr("Zoom in")
                enabled: zoom.albumColumns > 2
                onClicked: zoom.albumColumns -= 1
            }
            RoundIcon {
                iconName: "music_note"
                visible: !grid.zoomShown
                Accessible.name: qsTr("Tracks")
                onClicked: grid.showTracks()
            }
            RoundIcon {
                iconName: "play"
                visible: !grid.zoomShown // − / + take their place
                Accessible.name: qsTr("Play")
                enabled: grid.count > 0
                onClicked: grid.playAll(false)
            }
            RoundIcon {
                iconName: "shuffle"
                visible: !grid.zoomShown // − / + take their place
                Accessible.name: qsTr("Shuffle")
                enabled: grid.count > 0
                onClicked: grid.playAll(true)
            }
        }

        PhoneSearchField {
            Layout.fillWidth: true
        }

        AbstractButton { // sort order: a menu, remembered
            id: sortButton

            readonly property var orders: [
                { order: AlbumsModel.ByArtist, label: qsTr("Artist") },
                { order: AlbumsModel.ByTitle, label: qsTr("Title") },
                { order: AlbumsModel.ByYear, label: qsTr("Year") },
                { order: AlbumsModel.ByAdded, label: qsTr("Recently added") },
                { order: AlbumsModel.ByRating, label: qsTr("Rating") },
                { order: AlbumsModel.ByGenre, label: qsTr("Genre") }
            ]

            Layout.alignment: Qt.AlignRight
            Layout.topMargin: -8
            Layout.bottomMargin: 8
            padding: 6
            onClicked: sortMenu.open()
            contentItem: Label {
                text: qsTr("Sort: %1").arg((sortButton.orders.find(o => o.order === zoom.albumSort) || sortButton.orders[0]).label)
                color: Theme.accent
                font.pixelSize: 15
            }

            Menu {
                id: sortMenu

                y: sortButton.height
                Repeater {
                    model: sortButton.orders
                    delegate: MenuItem {
                        required property var modelData

                        text: modelData.label
                        checkable: true
                        checked: zoom.albumSort === modelData.order
                        onTriggered: {
                            zoom.albumSort = modelData.order
                            LibraryController.albums.sortOrder = modelData.order
                        }
                    }
                }
            }
        }
    }

    delegate: ItemDelegate {
        id: tile

        required property int index
        required property string title
        required property string artist
        required property string coverUrl
        required property real rating // average stars of its rated songs, 0 = none

        width: grid.cellWidth
        height: grid.cellHeight
        padding: 0
        leftPadding: 4
        rightPadding: 4
        background: null
        onClicked: grid.openAlbum(index)
        onPressAndHold: ApplicationWindow.window.albumMenu(index)

        contentItem: ColumnLayout {
            spacing: 0
            Rectangle { // the cover: no layer or mask shader per tile (CoverArt's), which made a zoomed-out
                        // grid crawl and, with hundreds of layers, drop covers
                id: cover

                Layout.fillWidth: true
                Layout.preferredHeight: width
                Layout.bottomMargin: 6
                color: Theme.subtle

                Image {
                    anchors.fill: parent
                    source: tile.coverUrl
                    sourceSize: Qt.size(Math.ceil(width * Screen.devicePixelRatio), Math.ceil(height * Screen.devicePixelRatio))
                    fillMode: Image.PreserveAspectCrop
                    asynchronous: true
                }
                Rectangle { // rounded corners: a 3 px frame in the page's black covers the square ones
                    // (it stays in the 4 px gap; a corner radius above 7 would need a wider frame)
                    readonly property real r: Math.min(7, cover.width / 8)
                    anchors.fill: parent
                    anchors.margins: -3
                    radius: r + 3
                    color: "transparent"
                    border.width: 3
                    border.color: "black"
                }

                Rectangle { // the playing song is on this album
                    anchors.right: parent.right
                    anchors.bottom: parent.bottom
                    anchors.margins: 6
                    width: 26
                    height: 26
                    radius: 13
                    color: Theme.accent
                    visible: grid.playingRow === tile.index
                    IconImage {
                        anchors.centerIn: parent
                        source: "../icons/" + (PlayerController.playing ? "volume" : "pause") + ".svg"
                        sourceSize: Qt.size(15, 15)
                        color: Theme.onAccent
                    }
                }
            }
            Label {
                Layout.fillWidth: true
                text: tile.title
                elide: Text.ElideRight
                font.pixelSize: zoom.albumColumns > 3 ? 13 : 15
                font.weight: Font.DemiBold
            }
            RowLayout {
                Layout.fillWidth: true
                spacing: 0
                Label {
                    Layout.fillWidth: true
                    Layout.maximumWidth: implicitWidth // the rating follows the name; a long name elides
                    text: tile.artist
                    elide: Text.ElideRight
                    font.pixelSize: zoom.albumColumns > 3 ? 12 : 14
                    color: Theme.muted
                }
                Label { // the album's rating: "Artist • ★ 4.5"
                    visible: tile.rating > 0
                    text: " • ★ " + tile.rating.toLocaleString(Qt.locale(), "f", 1).replace(/[.,]0$/, "")
                    font.pixelSize: zoom.albumColumns > 3 ? 12 : 14
                    color: Theme.muted
                }
                Item { Layout.fillWidth: true }
            }
            Item { Layout.fillHeight: true }
        }
    }
}
