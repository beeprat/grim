import QtQuick

// A picture covering its box, framed as the artist banner was adjusted: `framing` is [x, y, zoom], where x and y
// (0..1) choose which part of the overflow shows.
Item {
    id: box

    property alias source: image.source
    property alias sourceSize: image.sourceSize
    property var framing: [0.5, 0.5, 1]
    readonly property alias status: image.status
    readonly property real spareX: image.width - width
    readonly property real spareY: image.height - height

    clip: true

    Image {
        id: image

        readonly property real cover: implicitWidth > 0
            ? Math.max(box.width / implicitWidth, box.height / implicitHeight) * box.framing[2] : 0

        width: cover > 0 ? implicitWidth * cover : box.width
        height: cover > 0 ? implicitHeight * cover : box.height
        x: (box.width - width) * box.framing[0]
        y: (box.height - height) * box.framing[1]
        smooth: true
        mipmap: true
        asynchronous: true
    }
}
