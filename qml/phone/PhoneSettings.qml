import QtQuick
import QtQuick.Controls.Material
import QtQuick.Layouts
import MusicPlayer

// Phone settings: library folder and rescan, accent color, playback switches, cache.
Flickable {
    id: page

    signal back()

    clip: true
    contentWidth: width
    contentHeight: column.implicitHeight
    flickableDirection: Flickable.VerticalFlick
    boundsBehavior: Flickable.StopAtBounds
    Component.onCompleted: SettingsController.refreshCacheSize()

    component Section: Label {
        Layout.leftMargin: 20
        Layout.topMargin: 26
        Layout.bottomMargin: 6
        font.pixelSize: 13
        font.letterSpacing: 2
        font.capitalization: Font.AllUppercase
        color: Theme.accent
    }

    component SwitchRow: SwitchDelegate {
        Layout.fillWidth: true
        leftPadding: 20
        rightPadding: 14
        font.pixelSize: 17
    }

    ColumnLayout {
        id: column

        width: page.width
        spacing: 0

        Item {
            Layout.fillWidth: true
            Layout.preferredHeight: 64

            RoundButton {
                x: 8
                anchors.verticalCenter: parent.verticalCenter
                Accessible.name: qsTr("Back")
                icon.source: "../icons/back.svg"
                flat: true
                onClicked: page.back()
            }
            Label {
                anchors.centerIn: parent
                text: qsTr("Settings")
                font.pixelSize: 20
                font.bold: true
            }
        }

        Section { text: qsTr("Library") }
        RowLayout {
            Layout.fillWidth: true
            Layout.leftMargin: 20
            Layout.rightMargin: 14
            spacing: 10

            Label {
                Layout.fillWidth: true
                Layout.preferredWidth: 1
                text: SettingsController.libraryFolder
                color: Theme.muted
                font.pixelSize: 15
                elide: Text.ElideMiddle
            }
            Button {
                text: qsTr("Rescan")
                flat: true
                onClicked: LibraryController.rescan()
            }
        }

        Section { text: qsTr("Accent color") }
        Flow {
            Layout.fillWidth: true
            Layout.leftMargin: 20
            Layout.rightMargin: 20
            spacing: 12

            Repeater {
                model: Theme.accents
                delegate: AbstractButton {
                    id: swatch

                    required property var modelData
                    required property int index

                    width: 40
                    height: 40
                    Accessible.name: modelData.name
                    onClicked: Theme.accentIndex = index
                    background: Rectangle {
                        radius: width / 2
                        color: swatch.modelData.color
                        border.width: Theme.accentIndex === swatch.index ? 3 : 0
                        border.color: "white"
                    }
                }
            }
        }

        Section { text: qsTr("Playback") }
        SwitchRow {
            text: qsTr("Mono")
            checked: PlayerController.mono
            onToggled: PlayerController.mono = checked
        }
        SwitchRow {
            text: qsTr("Find lyrics online")
            checked: SettingsController.onlineLyrics
            onToggled: SettingsController.onlineLyrics = checked
        }
        RowLayout {
            Layout.fillWidth: true
            Layout.leftMargin: 20
            Layout.rightMargin: 20

            Label {
                text: qsTr("Crossfade")
                font.pixelSize: 17
            }
            Slider {
                id: crossfade

                Layout.fillWidth: true
                from: 0
                to: 12
                stepSize: 1
                snapMode: Slider.SnapAlways
                value: SettingsController.crossfadeSeconds
                onMoved: SettingsController.crossfadeSeconds = value
            }
            Label {
                Layout.preferredWidth: 36
                text: crossfade.value === 0 ? qsTr("Off") : crossfade.value + " s"
                color: Theme.muted
                horizontalAlignment: Text.AlignRight
            }
        }

        Section { text: qsTr("Storage") }
        RowLayout {
            Layout.fillWidth: true
            Layout.leftMargin: 20
            Layout.rightMargin: 14

            Label {
                Layout.fillWidth: true
                text: qsTr("Cache: %1 MB").arg((SettingsController.cacheBytes / (1024 * 1024)).toFixed(1))
                font.pixelSize: 17
            }
            Button {
                text: qsTr("Clear")
                flat: true
                enabled: SettingsController.cacheBytes > 0
                onClicked: SettingsController.clearCache()
            }
        }

        Label {
            Layout.alignment: Qt.AlignHCenter
            Layout.topMargin: 30
            text: "grim. " + Qt.application.version
            color: Theme.muted
            font.pixelSize: 13
        }

        Item { Layout.preferredHeight: 170 } // room under the floating player and tabs
    }
}
