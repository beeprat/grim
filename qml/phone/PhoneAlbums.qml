import QtQuick
import QtQuick.Controls.Material
import QtQuick.Controls.impl // IconImage
import QtQuick.Layouts
import MusicPlayer

// Albums tab, laid out like MiniMoon: big title with a shuffle-play pill, a search field, then a grid of
// four small tiles per row.
GridView {
    id: grid

    signal openAlbum(int row)

    clip: true
    leftMargin: 16
    rightMargin: 16
    cellWidth: (width - 32) / 4
    cellHeight: cellWidth + 58
    model: LibraryController.albums
    boundsBehavior: Flickable.StopAtBounds
    footer: Item { height: 170 } // room under the floating player and tabs

    header: ColumnLayout {
        width: grid.width - 32
        spacing: 16

        RowLayout {
            Layout.fillWidth: true
            Layout.topMargin: 24

            Label {
                Layout.fillWidth: true
                text: qsTr("Albums")
                font.pixelSize: 40
                font.bold: true
            }
            RoundButton {
                Layout.preferredWidth: 64
                Layout.preferredHeight: 56
                radius: 28
                Accessible.name: qsTr("Shuffle")
                icon.source: "../icons/play.svg"
                icon.width: 26
                icon.height: 26
                icon.color: "white"
                Material.background: Theme.card
                Material.elevation: 0
                enabled: grid.count > 0
                onClicked: {
                    PlayerController.shuffle = true
                    const urls = LibraryController.albums.allUrls()
                    PlayerController.playTrack(urls, Math.floor(Math.random() * urls.length))
                }
            }
        }

        PhoneSearchField {
            Layout.fillWidth: true
            Layout.bottomMargin: 16
        }
    }

    delegate: ItemDelegate {
        id: tile

        required property int index
        required property string title
        required property string artist
        required property string coverUrl

        width: grid.cellWidth
        height: grid.cellHeight
        padding: 0
        leftPadding: 4
        rightPadding: 4
        background: null
        onClicked: grid.openAlbum(index)

        contentItem: ColumnLayout {
            spacing: 0
            CoverArt {
                Layout.fillWidth: true
                Layout.preferredHeight: width
                Layout.bottomMargin: 6
                source: tile.coverUrl
            }
            Label {
                Layout.fillWidth: true
                text: tile.title
                elide: Text.ElideRight
                font.pixelSize: 15
                font.weight: Font.DemiBold
            }
            Label {
                Layout.fillWidth: true
                text: tile.artist
                elide: Text.ElideRight
                font.pixelSize: 14
                color: Theme.muted
            }
            Item { Layout.fillHeight: true }
        }
    }
}
