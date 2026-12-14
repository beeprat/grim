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
    property int dragFrom: -1 // the row being dragged, -1 = none
    property int dragTo: -1 // the slot it would drop into; the rows between slide aside
    property real dragY: 0 // the finger, from the top of the list
    property real dragGrab: 0 // the finger, from the top of the dragged row

    signal back()

    clip: false // the window fades the page out above the player and tabs
    model: entries
    boundsBehavior: Flickable.StopAtBounds
    interactive: dragFrom < 0 // the list holds still while a song is dragged
    // The dragged row must outlive being scrolled away from its slot.
    cacheBuffer: dragFrom < 0 ? 320 : shownLimit * rowHeight
    // The queue moved on mid-drag: its rows are new, so nothing is held any more.
    onEntriesChanged: {
        dragFrom = -1
        dragTo = -1
    }

    FrameAnimation { // a song held near the top or bottom scrolls the list, faster closer to the edge
        readonly property real zone: 90
        readonly property real shown: page.height - page.bottomMargin // the rest is behind the player and tabs

        running: page.dragFrom >= 0
        onTriggered: {
            const over = page.dragY < zone ? page.dragY - zone : Math.max(0, page.dragY - (shown - zone))
            const speed = Math.max(-1, Math.min(1, over / zone)) * 900 // px per second
            if (speed !== 0)
                page.contentY = Math.max(page.originY,
                                         Math.min(page.originY + Math.max(0, page.contentHeight - shown),
                                                  page.contentY + speed * Math.min(frameTime, 0.05)))
        }
    }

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

            readonly property bool held: page.dragFrom === row.index

            parent: held ? page.contentItem : row // the list hides a slot that is scrolled away
            y: held ? page.contentY + page.dragY - page.dragGrab : 0
            width: row.width
            height: row.height
            // Rows the dragged song passes slide one slot aside, showing where it will land.
            readonly property real shift: page.dragFrom < 0 || held ? 0
                : page.dragFrom < row.index && row.index <= page.dragTo ? -page.rowHeight
                : page.dragTo <= row.index && row.index < page.dragFrom ? page.rowHeight : 0

            color: held ? Theme.card : "transparent"
            radius: 10
            z: held ? 2 : 0
            scale: held ? 1.03 : 1
            Behavior on scale { NumberAnimation { duration: 120 } }
            transform: Translate {
                y: body.shift
                Behavior on y { NumberAnimation { duration: 150; easing.type: Easing.OutCubic } }
            }
            onYChanged: if (page.dragFrom === row.index)
                page.dragTo = Math.max(0, Math.min(page.entries.length - 1,
                                                   row.index + Math.round((y - row.y) / page.rowHeight)))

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
                width: 72
                height: parent.height

                IconImage {
                    anchors.centerIn: parent
                    source: "../icons/drag_handle.svg"
                    sourceSize: Qt.size(26, 26)
                    color: drag.active ? Theme.accent : Theme.muted
                }
                DragHandler {
                    id: drag

                    target: null // body follows dragY
                    xAxis.enabled: false
                    dragThreshold: 0 // picks the song up at once, before the list can start scrolling
                    grabPermissions: PointerHandler.CanTakeOverFromAnything
                    onCentroidChanged: if (active)
                        page.dragY = page.mapFromItem(null, 0, centroid.scenePosition.y).y
                    onActiveChanged: {
                        if (active) {
                            page.dragGrab = row.mapFromItem(null, 0, centroid.scenePressPosition.y).y
                            page.dragY = page.mapFromItem(null, 0, centroid.scenePosition.y).y
                            page.dragTo = row.index
                            page.dragFrom = row.index
                            return
                        }
                        if (page.dragFrom !== row.index)
                            return
                        // Let go: move the song to the slot it was dropped on, then snap back into the list.
                        const from = row.index
                        const to = page.dragTo
                        const list = page // the move makes new rows: this one is gone after it
                        const fromTop = list.contentY - list.originY
                        list.dragFrom = -1
                        list.dragTo = -1
                        if (to < 0 || to === from)
                            return
                        PlayerController.moveUpNext(from, to)
                        list.forceLayout()
                        list.contentY = list.originY + fromTop
                    }
                }
            }
        }
    }
}
