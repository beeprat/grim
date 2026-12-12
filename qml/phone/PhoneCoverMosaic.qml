import QtQuick
import QtQuick.Controls.impl // IconImage
import MusicPlayer

// A playlist's tile: its own picture or one cover, a 2x2 mosaic of four albums, else an accent square
// with its icon (heart for Favorites).
Rectangle {
    id: tile

    property var covers: []
    property bool favorites: false

    radius: 8
    color: Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.2)
    clip: true

    CoverArt {
        anchors.fill: parent
        visible: tile.covers.length > 0 && tile.covers.length < 4
        source: visible ? tile.covers[0] : ""
    }
    Grid {
        id: mosaic

        anchors.fill: parent
        columns: 2
        spacing: 2 // four small rounded covers: the tile's own corners stay round
        visible: tile.covers.length >= 4

        Repeater {
            model: mosaic.visible ? tile.covers : []
            CoverArt {
                required property string modelData
                width: (mosaic.width - 2) / 2
                height: width
                source: modelData
            }
        }
    }
    IconImage {
        visible: tile.covers.length === 0
        anchors.centerIn: parent
        source: "../icons/" + (tile.favorites ? "heart_outline" : "playlist") + ".svg"
        sourceSize: Qt.size(tile.width * 0.4, tile.width * 0.4)
        color: Theme.accent
    }
}
