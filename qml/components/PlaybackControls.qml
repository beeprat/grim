import QtQuick
import QtQuick.Controls.Material
import MusicPlayer

// Shuffle, previous, play/pause, next, repeat (off → all → one): in a row, a column, or two rows,
// whichever shows them largest in the card's shape.
Card {
    id: card

    implicitHeight: 64

    // [column, row] of each button's cell (50 px: 48 px buttons, 2 px apart), per arrangement.
    readonly property var arrangements: [
        { width: 248, height: 48, at: [[0, 0], [1, 0], [2, 0], [3, 0], [4, 0]] },
        { width: 48, height: 248, at: [[0, 0], [0, 1], [0, 2], [0, 3], [0, 4]] },
        { width: 148, height: 98, at: [[0, 1], [0, 0], [1, 0], [2, 0], [2, 1]] }
    ]
    function fit(a) { return Math.min(1, width / a.width, height / a.height) }
    readonly property var arrangement: arrangements.reduce((best, a) => fit(a) > fit(best) ? a : best)

    function cellX(i) { return arrangement.at[i][0] * 50 + 24 }
    function cellY(i) { return arrangement.at[i][1] * 50 + 24 }

    Item {
        anchors.centerIn: parent
        width: card.arrangement.width
        height: card.arrangement.height
        scale: card.fit(card.arrangement)

        IconButton {
            x: card.cellX(0) - width / 2
            y: card.cellY(0) - height / 2
            iconName: "shuffle"
            tip: qsTr("Shuffle")
            toggle: true
            active: PlayerController.shuffle
            onClicked: PlayerController.shuffle = !PlayerController.shuffle
        }

        IconButton {
            x: card.cellX(1) - width / 2
            y: card.cellY(1) - height / 2
            iconName: "previous"
            tip: qsTr("Previous")
            iconSize: 24
            enabled: PlayerController.hasTrack
            onClicked: PlayerController.previous()
        }

        RoundButton {
            x: card.cellX(2) - width / 2
            y: card.cellY(2) - height / 2
            width: 48
            height: 48
            enabled: PlayerController.hasTrack
            display: AbstractButton.IconOnly
            icon.source: PlayerController.playing ? "../icons/pause.svg" : "../icons/play.svg"
            icon.width: 26
            icon.height: 26
            icon.color: Theme.onAccent
            Material.background: Theme.accent
            Material.elevation: 0
            onClicked: PlayerController.togglePlay()
        }

        IconButton {
            x: card.cellX(3) - width / 2
            y: card.cellY(3) - height / 2
            iconName: "next"
            tip: qsTr("Next")
            iconSize: 24
            enabled: PlayerController.hasTrack
            onClicked: PlayerController.next()
        }

        IconButton {
            x: card.cellX(4) - width / 2
            y: card.cellY(4) - height / 2
            iconName: PlayerController.repeat === PlayerController.RepeatOne ? "repeat_one" : "repeat"
            tip: PlayerController.repeat === PlayerController.RepeatOff ? qsTr("Repeat: off")
                 : PlayerController.repeat === PlayerController.RepeatAll ? qsTr("Repeat: all") : qsTr("Repeat: one")
            toggle: true
            active: PlayerController.repeat !== PlayerController.RepeatOff
            onClicked: PlayerController.repeat = (PlayerController.repeat + 1) % 3
        }
    }
}
