import QtQuick
import QtQuick.Controls.Material
import MusicPlayer

// Up to 5 stars for one track, in halves. Click a star's left or right half; click the current rating again to clear.
Grid {
    id: stars

    required property url url
    property int size: 14

    // Reads metaRevision so the binding re-runs when any rating changes. A ternary, not a comma
    // expression: the compiled binding drops the dependency of an unused comma operand.
    readonly property real rating: LibraryController.metaRevision >= 0 ? LibraryController.rating(url) : 0
    property real hovered: 0 // rating under the mouse, 0 = none
    readonly property real shown: hovered > 0 ? hovered : rating

    columns: 5 // 1 stands them up
    spacing: 1
    visible: url.toString() !== ""

    Repeater {
        model: 5

        delegate: Text {
            required property int index
            readonly property int value: index + 1
            readonly property real fill: Math.max(0, Math.min(1, stars.shown - index)) // 0, 0.5 or 1

            text: "☆"
            font.pixelSize: stars.size
            color: fill > 0 ? "transparent" : Qt.alpha(Material.foreground, 0.3)

            Text { // the empty star under a half one
                visible: parent.fill === 0.5
                text: "☆"
                font: parent.font
                color: Qt.alpha(Material.foreground, 0.3)
            }
            Item {
                width: parent.width * parent.fill
                height: parent.height
                clip: true

                Text {
                    text: "★"
                    font.pixelSize: stars.size
                    color: Theme.accent
                }
            }

            MouseArea {
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                function valueAt(x) {
                    return parent.value - (x < width / 2 ? 0.5 : 0)
                }
                onPositionChanged: mouse => stars.hovered = valueAt(mouse.x)
                onExited: stars.hovered = 0
                onClicked: mouse => {
                    const value = valueAt(mouse.x)
                    LibraryController.setRating(stars.url, stars.rating === value ? 0 : value)
                }
            }
        }
    }
}
