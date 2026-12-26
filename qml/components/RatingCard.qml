import QtQuick
import QtQuick.Layouts
import QtQuick.Controls.Material
import MusicPlayer

// Star rating of the playing track, under the now-playing card.
Card {
    id: card

    implicitHeight: 52

    // Stood up when the card is taller than wide; shrunk when it is too small for them.
    readonly property bool tall: height > width * 1.2

    StarRating {
        anchors.centerIn: parent
        columns: card.tall ? 1 : 5
        scale: Math.min(1, (card.width - 8) / Math.max(1, implicitWidth), (card.height - 4) / Math.max(1, implicitHeight))
        // The ★ glyph sits low in its line box; nudge it up to look centered.
        anchors.verticalCenterOffset: -Math.round(size * 0.12)
        visible: PlayerController.hasTrack
        url: PlayerController.url
        size: 24
        spacing: 6
    }

    Label {
        anchors.centerIn: parent
        visible: !PlayerController.hasTrack
        text: qsTr("Rating")
        rotation: card.tall ? -90 : 0
        opacity: 0.35
        font.pixelSize: 12
    }
}
