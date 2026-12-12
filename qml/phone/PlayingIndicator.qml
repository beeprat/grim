import QtQuick
import MusicPlayer

// In place of a song's number while it is the playing one: three still bars, or a pause sign while paused.
// Tapping it pauses / resumes.
Item {
    id: indicator

    implicitWidth: 22
    implicitHeight: 22

    Row {
        anchors.centerIn: parent
        spacing: 2
        visible: PlayerController.playing

        Repeater {
            model: [0.55, 1, 0.75]
            Rectangle {
                required property real modelData

                anchors.bottom: parent.bottom
                width: 3
                height: 14 * modelData
                radius: 1
                color: Theme.accent
            }
        }
    }
    Row { // pause sign: the playing bars' height (14), not the icon, whose padding drew it smaller
        anchors.centerIn: parent
        spacing: 4
        visible: !PlayerController.playing

        Repeater {
            model: 2
            Rectangle {
                width: 4
                height: 14
                radius: 1
                color: Theme.accent
            }
        }
    }
    MouseArea { // takes the press, so the row under it does not restart the song
        anchors.fill: parent
        anchors.margins: -10
        onClicked: PlayerController.togglePlay()
    }
}
