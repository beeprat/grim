import QtQuick
import QtQuick.Controls.Material
import QtQuick.Layouts
import MusicPlayer

// Phone equalizer: an on/off switch and the 16 bands (31 Hz … 16 kHz, ±12 dB) as horizontal sliders,
// stored in the same Effects settings as the desktop popup.
Flickable {
    id: page

    readonly property var bands: ["31", "47", "72", "109", "165", "250", "380", "576", "873", "1.3k", "2k", "3k",
                                  "4.6k", "7k", "10.6k", "16k"] // as on desktop (EffectsControls)

    signal back()

    function setBand(index, gain) {
        const gains = Array.from(Effects.equalizerGains)
        gains[index] = Math.round(gain * 2) / 2 // half-dB steps
        Effects.equalizerGains = gains
    }

    clip: true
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
        Button {
            Layout.leftMargin: 12
            text: qsTr("Reset")
            flat: true
            Material.foreground: Theme.accent
            enabled: Effects.equalizerGains.some(g => g !== 0)
            onClicked: Effects.equalizerGains = [0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0]
        }

        Repeater {
            model: 16
            delegate: RowLayout {
                id: band

                required property int index

                Layout.fillWidth: true
                Layout.leftMargin: 20
                Layout.rightMargin: 20
                enabled: Effects.showInNowPlaying
                opacity: enabled ? 1 : 0.45
                spacing: 8

                Label {
                    Layout.preferredWidth: 44
                    text: page.bands[band.index]
                    color: Theme.muted
                    font.pixelSize: 14
                }
                Slider {
                    Layout.fillWidth: true
                    from: -12
                    to: 12
                    value: Effects.equalizerGains[band.index]
                    onMoved: page.setBand(band.index, value)
                }
                Label {
                    Layout.preferredWidth: 54
                    horizontalAlignment: Text.AlignRight
                    text: (Effects.equalizerGains[band.index] > 0 ? "+" : "") + Effects.equalizerGains[band.index] + " dB"
                    font.pixelSize: 14
                }
            }
        }

        Item { Layout.preferredHeight: 170 } // room under the floating player and tabs
    }
}
