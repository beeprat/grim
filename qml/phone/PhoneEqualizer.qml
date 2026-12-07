import QtQuick
import QtQuick.Controls.Material
import QtQuick.Layouts
import MusicPlayer

// Phone equalizer page (Settings): the on/off switch and PhoneEqualizerPanel.
Flickable {
    id: page

    signal back()

    clip: false // the window fades the page out above the player and tabs
    contentHeight: column.implicitHeight
    boundsBehavior: Flickable.StopAtBounds

    ColumnLayout {
        id: column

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
                text: qsTr("Equalizer")
                font.pixelSize: 30
                font.bold: true
            }
            Switch {
                // The same switch as desktop's "Show effects button": effects apply only while it is on.
                checked: Effects.showInNowPlaying
                onToggled: Effects.showInNowPlaying = checked
            }
        }
        PhoneEqualizerPanel {
            Layout.fillWidth: true
            Layout.leftMargin: 12
            Layout.rightMargin: 12
            Layout.topMargin: 8
            enabled: Effects.showInNowPlaying
            opacity: enabled ? 1 : 0.45
        }
        Label {
            Layout.fillWidth: true
            Layout.margins: 20
            text: qsTr("While on, the equalizer button shows in now playing. Presets saved in grim. on the computer arrive with Wi-Fi sync.")
            wrapMode: Text.Wrap
            color: Theme.muted
            font.pixelSize: 14
        }

        Item { Layout.preferredHeight: 24 } // pages end above the floating player and tabs
    }
}
