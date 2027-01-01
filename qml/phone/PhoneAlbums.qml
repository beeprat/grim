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
        const urls = shown.urls()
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
        property string collection // the chosen one's name, "" = all albums
    }
    Component.onCompleted: LibraryController.albums.sortOrder = zoom.albumSort

    // The computer's collections, brought over by Sync. They narrow this grid only: the rest of the app keeps all music.
    readonly property string collection: LibraryController.collections.includes(zoom.collection) ? zoom.collection : ""
    function pickCollection(name) {
        LibraryController.genreFilter = ""
        zoom.collection = name
        holdTop = true
        contentY = originY
    }
    CollectionFilterModel {
        id: shown

        albums: LibraryController.albums
        narrowed: grid.collection !== ""
        // `collections` is read for its change signal: a sync may change the albums under the same name
        keys: LibraryController.collections.length > 0 ? LibraryController.collectionAlbums(grid.collection) : []
    }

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
    onModelChanged: currentIndex = -1 // a new model forgets that -1 was asked for and makes the first tile current
    leftMargin: 16
    rightMargin: 16
    cellWidth: (width - 32) / zoom.albumColumns
    cellHeight: cellWidth + 58
    // Genre order: the genres first (tiles in the header), then a tapped genre's albums.
    readonly property bool genreBrowse: zoom.albumSort === AlbumsModel.ByGenre && LibraryController.genreFilter === ""
                                         && collection === ""
    model: genreBrowse ? null : shown
    // Switching to or from the genre tiles starts at the top: the header grows as the tiles lay out, so the
    // top is held until the user scrolls (positionViewAtBeginning alone left the page at its end).
    property bool holdTop: false
    onGenreBrowseChanged: { holdTop = true; contentY = originY }
    onOriginYChanged: if (holdTop) contentY = originY
    onContentHeightChanged: if (holdTop) contentY = originY
    onMovementStarted: holdTop = false
    boundsBehavior: Flickable.StopAtBounds
    footer: Item { height: 24 } // pages end above the floating player and tabs

    header: ColumnLayout {
        width: grid.width - 32
        spacing: 16

        RowLayout {
            Layout.fillWidth: true
            Layout.topMargin: 10

            AbstractButton { // with collections, the title picks one, as the Library title on the desktop
                id: title

                readonly property bool picks: LibraryController.collections.length > 0

                Layout.fillWidth: true
                text: grid.collection || qsTr("Albums")
                onClicked: if (picks) collectionMenu.open()

                contentItem: Item {
                    implicitHeight: name.implicitHeight
                    opacity: title.pressed && title.picks ? 0.6 : 1
                    Label {
                        id: name
                        anchors.verticalCenter: parent.verticalCenter
                        width: Math.min(implicitWidth, parent.width - (title.picks ? 28 : 0))
                        text: title.text
                        elide: Text.ElideRight
                        // 34 as the Listening title; smaller where the arrow needs room, and names run longer
                        font.pixelSize: !title.picks ? 34 : grid.collection === "" ? 30 : 26
                        font.bold: true
                    }
                    IconImage {
                        anchors.left: name.right
                        anchors.leftMargin: 2
                        anchors.verticalCenter: parent.verticalCenter
                        visible: title.picks
                        source: "../icons/chevron_down.svg"
                        sourceSize: Qt.size(26, 26)
                        color: Theme.accent
                    }
                }

                Menu {
                    id: collectionMenu

                    y: title.height + 4
                    width: Math.min(280, grid.width - 32)
                    height: Math.min(implicitHeight, grid.height * 0.6) // many: scrolls

                    Repeater {
                        model: [""].concat(LibraryController.collections)
                        delegate: MenuItem {
                            id: choice

                            required property string modelData

                            text: modelData || qsTr("All music")
                            checkable: true
                            checked: modelData === grid.collection
                            onTriggered: {
                                grid.pickCollection(modelData)
                                checked = Qt.binding(() => choice.modelData === grid.collection) // the tap toggled it
                            }
                        }
                    }
                }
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
                enabled: grid.genreBrowse || grid.count > 0
                onClicked: grid.playAll(false)
            }
            RoundIcon {
                iconName: "shuffle"
                visible: !grid.zoomShown // − / + take their place
                Accessible.name: qsTr("Shuffle")
                enabled: grid.genreBrowse || grid.count > 0
                onClicked: grid.playAll(true)
            }
        }

        RowLayout {
            Layout.bottomMargin: 8
            spacing: 8
            PhoneSearchField {
                opener: true
                Layout.fillWidth: true
            }
            PhoneSortButton {
                order: zoom.albumSort
                onPicked: order => {
                    zoom.albumSort = order
                    LibraryController.albums.sortOrder = order
                    LibraryController.genreFilter = ""
                }
            }
        }

        Label {
            visible: grid.collection !== "" && grid.count === 0
            Layout.fillWidth: true
            Layout.topMargin: 24
            horizontalAlignment: Text.AlignHCenter
            wrapMode: Text.Wrap
            text: qsTr("None of this collection's albums are on this phone.")
            color: Theme.muted
            font.pixelSize: 15
        }

        Button { // the opened genre: tap for all genres again
            visible: zoom.albumSort === AlbumsModel.ByGenre && LibraryController.genreFilter !== ""
            Layout.topMargin: -16
            flat: true
            Material.foreground: Theme.accent
            font.pixelSize: 17
            font.capitalization: Font.MixedCase
            text: "‹  " + ((LibraryController.albums.genres.find(g => g.key === LibraryController.genreFilter) || {}).name
                           || qsTr("Unknown"))
            onClicked: LibraryController.genreFilter = ""
        }

        GridLayout {
            visible: grid.genreBrowse
            Layout.fillWidth: true
            Layout.bottomMargin: 16
            columns: Math.min(3, zoom.albumColumns)
            columnSpacing: 12
            rowSpacing: 14

            Repeater {
                model: grid.genreBrowse ? LibraryController.albums.genres : []
                delegate: ItemDelegate {
                    id: genreTile

                    required property var modelData

                    Layout.fillWidth: true
                    Layout.preferredWidth: 1
                    padding: 0
                    background: null
                    onClicked: LibraryController.genreFilter = modelData.key

                    contentItem: ColumnLayout {
                        spacing: 2
                        Grid { // 2x2 mosaic of the genre's covers (one cover fills it)
                            id: mosaic
                            readonly property int cells: genreTile.modelData.covers.length > 1 ? 2 : 1
                            Layout.fillWidth: true
                            Layout.preferredHeight: width
                            Layout.bottomMargin: 4
                            columns: cells
                            Repeater {
                                model: mosaic.cells * mosaic.cells
                                delegate: Rectangle {
                                    required property int index
                                    width: genreTile.width / mosaic.cells
                                    height: width
                                    color: Theme.subtle
                                    id: cell
                                    Image {
                                        anchors.fill: parent
                                        readonly property var covers: genreTile.modelData.covers
                                        source: covers.length > 0 ? covers[cell.index % covers.length] : ""
                                        // Fixed: a size following the tile's width re-requested every cover while the
                                        // layout settled, and those requests never finished.
                                        sourceSize: Qt.size(256, 256)
                                        fillMode: Image.PreserveAspectCrop
                                        asynchronous: true
                                    }
                                }
                            }
                        }
                        Label {
                            Layout.fillWidth: true
                            text: genreTile.modelData.name || qsTr("Unknown")
                            elide: Text.ElideRight
                            font.pixelSize: 15
                            font.weight: Font.DemiBold
                        }
                        Label {
                            Layout.fillWidth: true
                            text: genreTile.modelData.count === 1 ? qsTr("1 album") : qsTr("%1 albums").arg(genreTile.modelData.count)
                            font.pixelSize: 13
                            color: Theme.muted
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
        onClicked: grid.openAlbum(shown.albumRow(index))
        onPressAndHold: ApplicationWindow.window.albumMenu(shown.albumRow(index))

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
                    visible: grid.playingRow >= 0 && grid.playingRow === shown.albumRow(tile.index)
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
                spacing: 6
                Label {
                    Layout.fillWidth: true // pushes the rating to the cover's right edge
                    text: tile.artist
                    elide: Text.ElideRight
                    font.pixelSize: zoom.albumColumns > 3 ? 12 : 14
                    color: Theme.muted
                }
                Label { // the album's rating
                    visible: tile.rating > 0
                    text: "★ " + tile.rating.toFixed(1)
                    font.pixelSize: zoom.albumColumns > 3 ? 12 : 14
                    color: Theme.muted
                }
            }
            Item { Layout.fillHeight: true }
        }
    }
}
