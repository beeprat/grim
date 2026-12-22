import QtQuick
import QtQuick.Controls.Material
import QtQuick.Layouts
import MusicPlayer

// Framing a playlist picture: drag to place it, zoom to crop. The square shown is what is saved.
Dialog {
    id: dialog

    property var playlistId: 0
    property url source
    property real zoom: 1
    readonly property int side: Overlay.overlay ? Math.min(320, Overlay.overlay.width / Theme.uiScale - 80) : 320

    signal pickAnother()
    signal failed()

    function openFor(id, url) {
        playlistId = id
        source = url
        zoom = 1
        open()
        Qt.callLater(centre) // the same picture again: no status change
    }

    // Zooms around the middle of the square.
    function setZoom(value) {
        const cx = (view.contentX + side / 2) / view.contentWidth
        const cy = (view.contentY + side / 2) / view.contentHeight
        zoom = Math.max(1, Math.min(value, 5))
        view.contentX = Math.max(0, Math.min(cx * view.contentWidth - side / 2, view.contentWidth - side))
        view.contentY = Math.max(0, Math.min(cy * view.contentHeight - side / 2, view.contentHeight - side))
    }

    function centre() {
        view.contentX = (view.contentWidth - side) / 2
        view.contentY = (view.contentHeight - side) / 2
    }

    anchors.centerIn: Overlay.overlay
    scale: Theme.uiScale
    transformOrigin: Popup.TopLeft
    enter: Transition { NumberAnimation { property: "opacity"; from: 0; to: 1; duration: 120 } }
    exit: Transition { NumberAnimation { property: "opacity"; from: 1; to: 0; duration: 100 } }
    modal: true
    Overlay.modal: Rectangle { color: Qt.rgba(0, 0, 0, 0.6) }
    title: qsTr("Adjust picture")

    ColumnLayout {
        spacing: 10

        Flickable {
            id: view

            Layout.preferredWidth: dialog.side
            Layout.preferredHeight: dialog.side
            Layout.alignment: Qt.AlignHCenter
            clip: true
            boundsBehavior: Flickable.StopAtBounds
            contentWidth: picture.width
            contentHeight: picture.height

            Image {
                id: picture

                // The short side fills the square at zoom 1.
                readonly property real fit: implicitWidth > 0 ? dialog.side / Math.min(implicitWidth, implicitHeight) : 0

                source: dialog.source
                autoTransform: true // as PlaylistController reads it
                width: fit > 0 ? implicitWidth * fit * dialog.zoom : dialog.side
                height: fit > 0 ? implicitHeight * fit * dialog.zoom : dialog.side
                onStatusChanged: {
                    if (status === Image.Ready) {
                        Qt.callLater(dialog.centre)
                    } else if (status === Image.Error) {
                        dialog.failed()
                        dialog.close()
                    }
                }

                MouseArea { // only the wheel: dragging stays with the Flickable
                    anchors.fill: parent
                    acceptedButtons: Qt.NoButton
                    onWheel: wheel => dialog.setZoom(dialog.zoom * (wheel.angleDelta.y > 0 ? 1.1 : 1 / 1.1))
                }
            }
        }

        Slider {
            Layout.fillWidth: true
            Accessible.name: qsTr("Zoom")
            from: 1
            to: 5
            value: dialog.zoom
            onMoved: dialog.setZoom(value)
        }

        RowLayout {
            Layout.fillWidth: true

            Button {
                flat: true
                text: qsTr("Choose another")
                onClicked: {
                    dialog.close()
                    dialog.pickAnother()
                }
            }

            Item { Layout.fillWidth: true }

            Button {
                flat: true
                text: qsTr("Cancel")
                onClicked: dialog.close()
            }

            AccentButton {
                text: qsTr("Save")
                enabled: picture.status === Image.Ready
                onClicked: {
                    const crop = Qt.rect(view.contentX / view.contentWidth, view.contentY / view.contentHeight,
                                         dialog.side / view.contentWidth, dialog.side / view.contentHeight)
                    if (!PlaylistController.setImage(dialog.playlistId, dialog.source, crop))
                        dialog.failed()
                    dialog.close()
                }
            }
        }
    }
}
