import QtQuick
import QtQuick.Controls.Material
import QtQuick.Layouts
import QtCore
import MusicPlayer

// Playlists: as the Albums tab, a big title with zoom and shuffle, a search field (names), then the tiles
// (picture or album mosaic, name, song count; 2 to 4 per row, remembered). Tap opens the playlist; press and
// hold: edit (name, picture) or delete.
GridView {
    id: grid

    property string search
    signal back()
    signal openPlaylist(var id)

    Settings {
        id: zoom

        category: "phone"
        property int playlistColumns: 2
    }

    component RoundIcon: RoundButton { // as on the Albums tab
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
    component ZoomButton: RoundButton {
        Layout.preferredWidth: 40
        Layout.preferredHeight: 40
        radius: 20
        font.pixelSize: 22
        flat: true
        Material.foreground: Theme.accent
    }
    property bool zoomShown: false

    clip: false
    currentIndex: -1 // no current item: it took the focus from the search field
    leftMargin: 16
    rightMargin: 16
    cellWidth: (width - 32) / zoom.playlistColumns
    cellHeight: cellWidth + 52
    model: PlaylistController.playlists.filter(p => search === "" || p.name.toLowerCase().includes(search.toLowerCase()))
    onModelChanged: currentIndex = -1
    boundsBehavior: Flickable.DragOverBounds
    footer: Item { height: 24 }

    DragHandler { // swipe right: back
        target: null
        yAxis.enabled: false
        onActiveChanged: if (!active && centroid.scenePosition.x - centroid.scenePressPosition.x > 100) grid.back()
    }

    header: ColumnLayout {
        width: grid.width - 32
        spacing: 16

        RowLayout {
            Layout.fillWidth: true
            Layout.topMargin: 10

            RoundButton {
                visible: grid.StackView.index > 0 // a bottom-bar tab has nothing to go back to
                Layout.leftMargin: -8
                flat: true
                Accessible.name: qsTr("Back")
                icon.source: "../icons/back.svg"
                icon.width: 24
                icon.height: 24
                icon.color: Theme.accent
                onClicked: grid.back()
            }
            Label {
                Layout.fillWidth: true
                text: qsTr("Playlists")
                font.pixelSize: 34
                font.bold: true
                elide: Text.ElideRight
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
                enabled: zoom.playlistColumns < 4
                onClicked: zoom.playlistColumns += 1
            }
            ZoomButton {
                visible: grid.zoomShown
                text: "+"
                Accessible.name: qsTr("Zoom in")
                enabled: zoom.playlistColumns > 1
                onClicked: zoom.playlistColumns -= 1
            }
            RoundIcon { // new empty playlist, opened so it can be named (tap the name) and filled
                iconName: "add"
                visible: !grid.zoomShown
                Accessible.name: qsTr("New playlist")
                onClicked: {
                    const names = PlaylistController.playlists.map(p => p.name.toLowerCase())
                    let name = qsTr("New playlist")
                    for (let n = 2; names.includes(name.toLowerCase()); ++n)
                        name = qsTr("New playlist") + " " + n
                    const id = PlaylistController.createPlaylist(name, [])
                    if (id > 0)
                        grid.openPlaylist(id)
                }
            }
            RoundIcon {
                iconName: "shuffle"
                visible: !grid.zoomShown
                Accessible.name: qsTr("Shuffle")
                onClicked: {
                    const urls = PlaylistController.allUrls()
                    if (urls.length === 0)
                        return
                    ApplicationWindow.window.setPlayingFrom("library")
                    PlayerController.shuffle = true
                    PlayerController.playTrack(urls, Math.floor(Math.random() * urls.length))
                }
            }
        }
        PhoneSearchField {
            Layout.fillWidth: true
            Layout.bottomMargin: 8
            library: false
            onTextChanged: grid.search = text
        }
    }

    delegate: ItemDelegate {
        id: tile

        required property var modelData

        width: grid.cellWidth
        height: grid.cellHeight
        padding: 6
        background: null
        onClicked: grid.openPlaylist(modelData.id)
        onPressAndHold: {
            menu.playlist = modelData
            menu.popup()
        }

        contentItem: ColumnLayout {
            spacing: 1

            PhoneCoverMosaic {
                Layout.fillWidth: true
                Layout.preferredHeight: width
                Layout.bottomMargin: 6
                covers: tile.modelData.covers || []
                favorites: tile.modelData.id === 0
            }
            Label {
                Layout.fillWidth: true
                text: tile.modelData.name
                elide: Text.ElideRight
                font.pixelSize: 15
                font.weight: Font.DemiBold
            }
            Label {
                Layout.fillWidth: true
                text: qsTr("%1 songs").arg(tile.modelData.trackCount)
                elide: Text.ElideRight
                font.pixelSize: 13
                color: Theme.muted
            }
            Item { Layout.fillHeight: true }
        }
    }

    Menu {
        id: menu

        property var playlist: ({})

        MenuItem {
            text: qsTr("Edit")
            onTriggered: editor.edit(menu.playlist)
        }
        MenuItem {
            text: qsTr("Delete")
            enabled: menu.playlist.id !== 0
            height: enabled ? implicitHeight : 0
            onTriggered: PlaylistController.deletePlaylist(menu.playlist.id)
        }
    }

    PhonePlaylistEditor { id: editor }
}
