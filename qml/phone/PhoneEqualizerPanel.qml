import QtQuick
import QtQuick.Controls.Material
import QtQuick.Layouts
import MusicPlayer

// The phone's effects: a preset list (the computer's presets arrive with Wi-Fi sync) and the
// 16 bands side by side as vertical sliders (31 Hz … 16 kHz, ±12 dB), in the same Effects settings as
// the desktop popup, then speed and reverb. Used by the Settings page and the now-playing sheet.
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

    // Speed / reverb, as on desktop (EffectsControls): a switch, an amount slider, its value.
    component EffectRow: RowLayout {
        id: effect

        property alias label: effectSwitch.text
        property alias checked: effectSwitch.checked
        property alias from: effectSlider.from
        property alias to: effectSlider.to
        property alias stepSize: effectSlider.stepSize
        property alias value: effectSlider.value
        // Marked values: a line, or a dot for `dotMark`; a drag within 6 % of one lands on it.
        property list<real> marks
        property real dotMark: NaN
        signal toggled(bool on)
        signal moved(real value)

        Layout.fillWidth: true
        Layout.rightMargin: 10
        spacing: 4

        Switch {
            id: effectSwitch

            Layout.preferredWidth: 130
            font.pixelSize: 15
            onToggled: effect.toggled(checked)
        }
        Slider {
            id: effectSlider

            Layout.fillWidth: true
            enabled: effectSwitch.checked
            onMoved: {
                let v = value
                for (const mark of effect.marks)
                    if (Math.abs(v - mark) <= 0.06)
                        v = mark
                value = v // the handle sits on the mark too, not only the setting
                effect.moved(v)
            }

            Repeater {
                model: effect.marks
                delegate: Rectangle {
                    required property real modelData
                    readonly property bool dot: modelData === effect.dotMark

                    x: effectSlider.leftPadding + (modelData - effectSlider.from) / (effectSlider.to - effectSlider.from)
                       * effectSlider.availableWidth - width / 2
                    y: effectSlider.topPadding + effectSlider.availableHeight / 2 - height / 2
                    z: -1 // under the handle
                    width: dot ? 9 : 2
                    height: dot ? 9 : 14
                    radius: dot ? width / 2 : 1
                    color: Theme.accent
                    opacity: effectSwitch.checked ? 0.6 : 0.25
                }
            }
        }
        Label {
            Layout.preferredWidth: 48
            horizontalAlignment: Text.AlignRight
            text: Math.round(effectSlider.value * 100) + " %"
            opacity: effectSwitch.checked ? 0.8 : 0.4
            font.pixelSize: 14
        }
    }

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
        RoundButton { // edited preset: save over it; else a new one, named in the dialog
            flat: true
            Accessible.name: panel.edited ? qsTr("Save changes to this preset") : qsTr("Save as preset")
            icon.source: "../icons/save.svg"
            icon.color: Theme.accent
            onClicked: panel.edited ? Effects.savePreset(Effects.currentPreset, Effects.equalizerGains)
                                    : nameDialog.ask("")
        }
        RoundButton {
            flat: true
            Accessible.name: qsTr("Rename preset")
            icon.source: "../icons/edit.svg"
            icon.color: Theme.accent
            enabled: panel.current !== undefined // always shown, so it is found; Custom has no name to change
            opacity: enabled ? 1 : 0.35
            onClicked: nameDialog.ask(Effects.currentPreset)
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

    // Names a new preset (`renaming` empty) or renames one. A taken or empty name keeps it open.
    Dialog {
        id: nameDialog

        property string renaming

        function ask(name) {
            renaming = name
            nameField.text = name
            open()
            nameField.forceActiveFocus()
            nameField.selectAll()
        }
        function accept() {
            const name = nameField.text.trim()
            if (renaming !== "" ? Effects.renamePreset(renaming, name)
                                : name !== "" && !Effects.equalizerPresets.some(p => p.name === name)) {
                if (renaming === "")
                    Effects.savePreset(name, Effects.equalizerGains)
                close()
            }
        }

        parent: Overlay.overlay
        anchors.centerIn: parent
        width: Math.min(parent.width - 48, 360)
        modal: true
        onClosed: {
            nameField.focus = false
            hideKeyboard.restart()
        }
        Timer { // right at close Android ignored the hide: the focus hand-back reopened the input session after it
            id: hideKeyboard
            interval: 150
            onTriggered: Qt.inputMethod.hide()
        }
        Overlay.modal: Rectangle { color: Qt.rgba(0, 0, 0, 0.6); Behavior on opacity { NumberAnimation { duration: 200 } } } // dims (Material's dark theme lightens)
        title: renaming !== "" ? qsTr("Rename preset") : qsTr("Save as preset")
        TextField {
            id: nameField

            width: parent.width
            placeholderText: qsTr("Name")
            onAccepted: nameDialog.accept()
        }
        footer: DialogButtonBox {
            Button {
                text: qsTr("Cancel")
                flat: true
                DialogButtonBox.buttonRole: DialogButtonBox.RejectRole
            }
            Button {
                text: qsTr("Save")
                flat: true
                Material.foreground: Theme.accent
                enabled: nameField.text.trim() !== ""
                onClicked: nameDialog.accept()
            }
        }
    }

    Row { // 16 columns of exactly equal width, so the bands sit centered whatever their labels
        id: bandsRow

        Layout.fillWidth: true

        Repeater {
            model: 16
            delegate: Column {
                id: band

                required property int index
                readonly property real gain: Effects.equalizerGains[index]

                width: bandsRow.width / 16
                spacing: 2

                Label {
                    anchors.horizontalCenter: parent.horizontalCenter
                    text: (band.gain > 0 ? "+" : "") + band.gain
                    color: band.gain !== 0 ? Theme.accent : Theme.muted
                    font.pixelSize: 11
                }
                Slider {
                    anchors.horizontalCenter: parent.horizontalCenter
                    width: Math.min(40, band.width)
                    height: 160
                    orientation: Qt.Vertical
                    from: -12
                    to: 12
                    value: band.gain
                    onMoved: panel.setBand(band.index, value)
                }
                Label {
                    anchors.horizontalCenter: parent.horizontalCenter
                    text: panel.bands[band.index]
                    color: Theme.muted
                    font.pixelSize: 10
                }
            }
        }
    }

    EffectRow {
        Layout.topMargin: 8
        label: qsTr("Speed")
        checked: Effects.speed
        from: 0.5
        to: 1.5
        stepSize: 0.01
        value: Effects.speedAmount
        marks: [0.8, 1, 1.2] // the usual slowed / sped-up amounts, and normal speed
        dotMark: 1
        onToggled: on => Effects.speed = on
        onMoved: v => Effects.speedAmount = Math.round(v * 100) / 100
    }
    EffectRow {
        label: qsTr("Reverb")
        checked: Effects.reverb
        from: 0.05
        to: 1
        stepSize: 0.05
        value: Effects.reverbAmount
        onToggled: on => Effects.reverb = on
        onMoved: v => Effects.reverbAmount = Math.round(v * 20) / 20
    }
}
