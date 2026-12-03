import QtQuick
import QtQuick.Controls.Material
import QtQuick.Layouts
import MusicPlayer

// The phone's equalizer controls: a preset list (the computer's presets arrive with Wi-Fi sync) and the
// 16 bands side by side as vertical sliders (31 Hz … 16 kHz, ±12 dB), in the same Effects settings as
// the desktop popup. Used by the Settings page and the now-playing sheet.
ColumnLayout {
    id: panel

    readonly property var bands: ["31", "47", "72", "109", "165", "250", "380", "576", "873", "1.3k", "2k", "3k",
                                  "4.6k", "7k", "10.6k", "16k"] // as on desktop (EffectsControls)
    readonly property var current: Effects.equalizerPresets.find(p => p.name === Effects.currentPreset)
    // The picked preset's bands were moved since.
    readonly property bool edited: current !== undefined
                                   && current.gains.some((g, i) => g !== Effects.equalizerGains[i])

    function setBand(index, gain) {
        const gains = Array.from(Effects.equalizerGains)
        gains[index] = Math.round(gain * 2) / 2 // half-dB steps
        Effects.equalizerGains = gains
    }

    spacing: 8

    RowLayout {
        Layout.fillWidth: true
        spacing: 8

        ComboBox {
            id: presets

            Layout.fillWidth: true
            model: [qsTr("Custom")].concat(Effects.equalizerPresets.map(p => p.name))
            currentIndex: panel.current === undefined ? 0 : Effects.equalizerPresets.indexOf(panel.current) + 1
            displayText: currentIndex > 0 && panel.edited ? currentText + " *" : currentText
            onActivated: index => {
                if (index === 0) {
                    Effects.currentPreset = ""
                    return
                }
                const preset = Effects.equalizerPresets[index - 1]
                Effects.equalizerGains = Array.from(preset.gains)
                Effects.currentPreset = preset.name
            }
        }
        Button {
            text: qsTr("Reset")
            flat: true
            Material.foreground: Theme.accent
            enabled: Effects.equalizerGains.some(g => g !== 0)
            onClicked: {
                Effects.equalizerGains = [0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0]
                Effects.currentPreset = ""
            }
        }
    }

    RowLayout {
        Layout.fillWidth: true
        Layout.leftMargin: 6
        Layout.rightMargin: 14 // the last slider's handle and label stay clear of the screen edge
        spacing: 0

        Repeater {
            model: 16
            delegate: ColumnLayout {
                id: band

                required property int index
                readonly property real gain: Effects.equalizerGains[index]

                Layout.fillWidth: true
                Layout.preferredWidth: 1
                spacing: 2

                Label {
                    Layout.alignment: Qt.AlignHCenter
                    text: (band.gain > 0 ? "+" : "") + band.gain
                    color: band.gain !== 0 ? Theme.accent : Theme.muted
                    font.pixelSize: 11
                }
                Slider {
                    Layout.alignment: Qt.AlignHCenter
                    Layout.preferredHeight: 220
                    Layout.maximumWidth: 40
                    orientation: Qt.Vertical
                    from: -12
                    to: 12
                    value: band.gain
                    onMoved: panel.setBand(band.index, value)
                }
                Label {
                    Layout.alignment: Qt.AlignHCenter
                    text: panel.bands[band.index]
                    color: Theme.muted
                    font.pixelSize: 10
                }
            }
        }
    }
}
