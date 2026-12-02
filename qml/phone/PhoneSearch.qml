import QtQuick
import QtQuick.Controls.Material
import QtQuick.Controls.impl // IconImage
import QtQuick.Layouts
import MusicPlayer

// Search tab, laid out like MiniMoon: matching albums (cover, name, artist, a blue play arrow) above a
// search field at the bottom. Tapping a row opens the album; the arrow plays it.
Item {
    id: page

    signal openAlbum(int row)

    ListView {
        id: results

        anchors.fill: parent
        anchors.bottomMargin: field.height + 180
        clip: true
        model: LibraryController.filter === "" ? null : LibraryController.albums

        header: Label {
            width: results.width
            topPadding: 32
            bottomPadding: 12
            leftPadding: 20
            text: LibraryController.filter === "" ? qsTr("Search your library") : qsTr("Albums")
            color: Theme.muted
            font.pixelSize: 24
            font.bold: true
        }

        delegate: ItemDelegate {
            id: row

            required property int index
            required property string title
            required property string artist
            required property string coverUrl

            width: results.width
            height: 84
            leftPadding: 20
            rightPadding: 20
            onClicked: page.openAlbum(index)

            Rectangle { // line under the text, as in MiniMoon
                x: 20 + 60 + 16
                anchors.bottom: parent.bottom
                width: parent.width - x - 20
                height: 1
                color: Qt.rgba(1, 1, 1, 0.1)
            }

            contentItem: RowLayout {
                spacing: 16
                CoverArt {
                    Layout.preferredWidth: 60
                    Layout.preferredHeight: 60
                    source: row.coverUrl
                }
                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: 0
                    Label {
                        Layout.fillWidth: true
                        text: row.title
                        elide: Text.ElideRight
                        font.pixelSize: 20
                    }
                    Label {
                        Layout.fillWidth: true
                        text: row.artist
                        elide: Text.ElideRight
                        font.pixelSize: 16
                    }
                }
                AbstractButton {
                    implicitWidth: 44
                    implicitHeight: 44
                    Accessible.name: qsTr("Play")
                    onClicked: PlayerController.playTrack(LibraryController.albums.tracksOf(row.index).map(t => t.url), 0)
                    contentItem: IconImage {
                        source: "../icons/play.svg"
                        sourceSize: Qt.size(26, 26)
                        color: Theme.accent
                    }
                }
            }
        }
    }

    PhoneSearchField {
        id: field

        anchors.left: parent.left
        anchors.right: parent.right
        anchors.bottom: parent.bottom
        anchors.margins: 12
        anchors.bottomMargin: 170 // above the floating player and tabs
        focus: true
    }
}
