import QtQuick
import QtQuick.Controls.Material
import QtQuick.Controls.impl // IconImage
import QtQuick.Layouts
import MusicPlayer

// Album or playlist, laid out like MiniMoon: the cover fills the top edge to edge with the name over its
// bottom, then a shuffle button and a wide Play pill, then the songs with lines between them.
ListView {
    id: list

    property string heading
    property string subheading
    property string cover
    property var tracks: []

    signal back()

    function urls() {
        return tracks.map(t => t.url)
    }

    function play(index, shuffle) {
        PlayerController.shuffle = shuffle
        PlayerController.playTrack(urls(), index)
    }

    clip: true
    model: tracks
    boundsBehavior: Flickable.StopAtBounds
    footer: Item { height: 170 } // room under the floating player and tabs

    header: ColumnLayout {
        width: list.width
        spacing: 0

        Item {
            Layout.fillWidth: true
            Layout.preferredHeight: list.cover !== "" ? list.width : 150

            CoverArt {
                anchors.fill: parent
                visible: list.cover !== ""
                source: list.cover
            }
            Rectangle { // darkens the bottom so the name reads on any cover
                anchors.fill: parent
                gradient: Gradient {
                    GradientStop { position: 0.5; color: "transparent" }
                    GradientStop { position: 1.0; color: Qt.rgba(0, 0, 0, 0.75) }
                }
            }
            ColumnLayout {
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.bottom: parent.bottom
                anchors.margins: 20
                spacing: 2
                Label {
                    Layout.fillWidth: true
                    text: list.heading
                    font.pixelSize: 32
                    font.bold: true
                    wrapMode: Text.Wrap
                    maximumLineCount: 2
                    elide: Text.ElideRight
                }
                Label {
                    Layout.fillWidth: true
                    text: list.subheading
                    color: Theme.accent
                    font.pixelSize: 22
                    elide: Text.ElideRight
                    visible: text !== ""
                }
            }
            RoundButton {
                x: 14
                y: 14
                width: 56
                height: 56
                Accessible.name: qsTr("Back")
                icon.source: "../icons/back.svg"
                icon.width: 24
                icon.height: 24
                icon.color: "white"
                Material.background: Qt.rgba(0, 0, 0, 0.6)
                Material.elevation: 0
                onClicked: list.back()
            }
        }

        RowLayout {
            Layout.fillWidth: true
            Layout.margins: 20
            spacing: 14

            RoundButton {
                Layout.preferredWidth: 76
                Layout.preferredHeight: 60
                radius: 30
                Accessible.name: qsTr("Shuffle")
                icon.source: "../icons/shuffle.svg"
                icon.width: 26
                icon.height: 26
                icon.color: Theme.accent
                Material.background: Theme.card
                Material.elevation: 0
                enabled: list.tracks.length > 0
                onClicked: list.play(Math.floor(Math.random() * list.tracks.length), true)
            }
            RoundButton {
                Layout.fillWidth: true
                Layout.preferredHeight: 60
                radius: 30
                text: qsTr("Play")
                font.pixelSize: 20
                font.capitalization: Font.MixedCase
                icon.source: "../icons/play.svg"
                icon.width: 22
                icon.height: 22
                icon.color: Theme.window
                Material.foreground: Theme.window
                Material.background: Theme.accent
                Material.elevation: 0
                enabled: list.tracks.length > 0
                onClicked: list.play(0, false)
            }
        }
    }

    delegate: ItemDelegate {
        id: row

        required property var modelData
        required property int index

        width: list.width
        height: 76
        leftPadding: 20
        rightPadding: 20
        onClicked: list.play(index, PlayerController.shuffle)

        Rectangle { // line above each song
            x: 20
            width: parent.width - 40
            height: 1
            color: Qt.rgba(1, 1, 1, 0.1)
        }

        contentItem: RowLayout {
            spacing: 16
            Label {
                Layout.preferredWidth: 22
                text: row.index + 1
                color: Theme.muted
                font.pixelSize: 16
            }
            ColumnLayout {
                Layout.fillWidth: true
                spacing: 0
                Label {
                    Layout.fillWidth: true
                    text: row.modelData.title
                    elide: Text.ElideRight
                    font.pixelSize: 18
                    color: PlayerController.url.toString() === row.modelData.url.toString() ? Theme.accent : "white"
                }
                Label {
                    Layout.fillWidth: true
                    text: row.modelData.artist
                    elide: Text.ElideRight
                    color: Theme.muted
                    font.pixelSize: 16
                    visible: text !== ""
                }
            }
            Label {
                text: ApplicationWindow.window.formatMs(row.modelData.durationMs)
                color: Theme.muted
                font.pixelSize: 17
            }
        }
    }
}
