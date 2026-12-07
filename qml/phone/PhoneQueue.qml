import QtQuick
import QtQuick.Controls.Material
import QtQuick.Controls.impl // IconImage
import QtQuick.Layouts
import MusicPlayer

// Play queue: now playing, then the first 200 of Up next. Tap plays a song, the handle drags it to
// another place, the cross removes it, Clear empties Up next.
ListView {
    id: page

    readonly property int shownLimit: 200
    readonly property var entries: LibraryController.tracksFor(PlayerController.upNext.slice(0, shownLimit))
    readonly property int rowHeight: 64

    signal back()

    clip: false // the window fades the page out above the player and tabs
    model: entries
    boundsBehavior: Flickable.StopAtBounds
    footer: Item { height: 24 } // pages end above the floating player and tabs

    header: ColumnLayout {
        width: page.width
        spacing: 0

        IconButton {
            Layout.topMargin: 8
            Layout.leftMargin: 8
            iconName: "back"
            tip: qsTr("Back")
            iconSize: 26
            onClicked: page.back()
        }
        RowLayout {
            Layout.fillWidth: true
            Layout.leftMargin: 20
            Layout.rightMargin: 12
            Label {
                Layout.fillWidth: true
                text: qsTr("Queue")
                font.pixelSize: 30
                font.bold: true
            }
            Button {
                text: qsTr("Clear")
                flat: true
                visible: PlayerController.upNext.length > 0
                Material.foreground: Theme.accent
                onClicked: PlayerController.clearUpNext()
            }
        }

        Label {
            Layout.leftMargin: 20
            Layout.topMargin: 14
            text: qsTr("Now playing")
            visible: PlayerController.hasTrack
            color: Theme.accent
            font.pixelSize: 13
            font.letterSpacing: 2
            font.capitalization: Font.AllUppercase
        }
        RowLayout {
            Layout.fillWidth: true
            Layout.leftMargin: 20
            Layout.rightMargin: 20
            Layout.topMargin: 8
            visible: PlayerController.hasTrack
            spacing: 14
            CoverArt {
                Layout.preferredWidth: 52
                Layout.preferredHeight: 52
                source: PlayerController.coverUrl
            }
            ColumnLayout {
                Layout.fillWidth: true
                spacing: 1
                Label {
                    Layout.fillWidth: true
                    text: PlayerController.title
                    elide: Text.ElideRight
                    font.pixelSize: 17
                    font.bold: true
                }
                Label {
                    Layout.fillWidth: true
                    text: PlayerController.artist
                    elide: Text.ElideRight
                    color: Theme.muted
                    font.pixelSize: 14
                }
            }
        }

        Label {
            Layout.leftMargin: 20
            Layout.topMargin: 22
            Layout.bottomMargin: 6
            text: PlayerController.upNext.length > 0
                  ? qsTr("Up next") + "  ·  " + PlayerController.upNext.length
                  : qsTr("Nothing queued")
            color: Theme.accent
            font.pixelSize: 13
            font.letterSpacing: 2
            font.capitalization: Font.AllUppercase
        }
    }

    delegate: Item {
        id: row

        required property var modelData
        required property int index

        width: page.width
        height: page.rowHeight

        Rectangle { // what moves while dragged; the slot stays behind
            id: body

            width: row.width
            height: row.height
            color: drag.active ? Theme.card : "transparent"
            radius: 10
            z: drag.active ? 1 : 0

            ItemDelegate {
                anchors.fill: parent
                leftPadding: 20
                rightPadding: 64 + 44
                onClicked: PlayerController.playUpNext(row.index)
                onPressAndHold: ApplicationWindow.window.openTrackMenu([row.modelData.url], row.modelData.title,
                                                                       row.modelData.artist)
                contentItem: RowLayout {
                    spacing: 14
                    CoverArt {
                        Layout.preferredWidth: 46
                        Layout.preferredHeight: 46
                        source: row.modelData.coverUrl
                    }
                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: 1
                        Label {
                            Layout.fillWidth: true
                            text: row.modelData.title
                            elide: Text.ElideRight
                            font.pixelSize: 16
                        }
                        Label {
                            Layout.fillWidth: true
                            text: row.modelData.artist
                            elide: Text.ElideRight
                            color: Theme.muted
                            font.pixelSize: 13
                        }
                    }
                }
            }
            AbstractButton {
                anchors.right: handle.left
                anchors.verticalCenter: parent.verticalCenter
                implicitWidth: 44
                implicitHeight: 44
                Accessible.name: qsTr("Remove")
                onClicked: PlayerController.removeUpNext(row.index)
                contentItem: IconImage {
                    source: "../icons/close.svg"
                    sourceSize: Qt.size(20, 20)
                    color: Theme.muted
                }
            }
            Item {
                id: handle

                anchors.right: parent.right
                width: 64
                height: parent.height

                IconImage {
                    anchors.centerIn: parent
                    source: "../icons/drag_handle.svg"
                    sourceSize: Qt.size(26, 26)
                    color: drag.active ? Theme.accent : Theme.muted
                }
                DragHandler {
                    id: drag

                    target: body
                    xAxis.enabled: false
                    onActiveChanged: {
                        if (active)
                            return
                        // Let go: move the song to the slot it was dropped on, then snap back into the list.
                        const to = Math.max(0, Math.min(page.entries.length - 1,
                                                         row.index + Math.round(body.y / page.rowHeight)))
                        body.y = 0
                        if (to !== row.index)
                            PlayerController.moveUpNext(row.index, to)
                    }
                }
            }
        }
    }
}
