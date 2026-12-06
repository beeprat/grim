import QtQuick
import QtQuick.Controls.Material
import QtQuick.Layouts
import MusicPlayer

// A whole Home row (Recently added / played / released) as a two-column album grid.
GridView {
    id: page

    cacheBuffer: height // tiles a screen above and below load early

    required property string heading
    required property var entries // album tiles: url, title, artist, coverUrl

    signal back()
    signal openAlbum(int row)

    clip: false // the window fades the page out above the player and tabs
    leftMargin: 16
    rightMargin: 16
    cellWidth: (width - 32) / 2
    cellHeight: cellWidth + 64
    boundsBehavior: Flickable.StopAtBounds
    model: entries
    footer: Item { height: 24 } // pages end above the floating player and tabs

    header: ColumnLayout {
        width: page.width - 32
        spacing: 0

        IconButton {
            Layout.topMargin: 8
            Layout.leftMargin: -8
            iconName: "back"
            tip: qsTr("Back")
            iconSize: 26
            onClicked: page.back()
        }
        Label {
            Layout.bottomMargin: 14
            text: page.heading
            font.pixelSize: 30
            font.bold: true
        }
    }

    delegate: ItemDelegate {
        id: tile

        required property var modelData
        // The album's own cover (folder picture or another song's), not just the one song's tag.
        readonly property int albumRow: LibraryController.albums.rowForTrack(modelData.url)
        readonly property url albumCover: albumRow >= 0 ? LibraryController.albums.albumInfo(albumRow).coverUrl : ""

        width: page.cellWidth
        height: page.cellHeight
        padding: 6
        background: null
        onClicked: page.openAlbum(albumRow)
        onPressAndHold: ApplicationWindow.window.albumMenu(albumRow)

        contentItem: ColumnLayout {
            spacing: 2
            CoverArt {
                Layout.fillWidth: true
                Layout.preferredHeight: width
                Layout.bottomMargin: 6
                source: tile.albumCover.toString() !== "" ? tile.albumCover : tile.modelData.coverUrl
            }
            Label {
                Layout.fillWidth: true
                text: tile.modelData.title
                elide: Text.ElideRight
                font.pixelSize: 15
                font.weight: Font.DemiBold
            }
            Label {
                Layout.fillWidth: true
                text: tile.modelData.artist
                elide: Text.ElideRight
                color: Theme.muted
                font.pixelSize: 13
            }
            Item { Layout.fillHeight: true }
        }
    }
}
