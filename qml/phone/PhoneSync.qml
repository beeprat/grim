import QtQuick
import QtQuick.Controls.Material
import QtQuick.Controls.impl
import QtQuick.Layouts
import MusicPlayer

// More → Sync, as in MiniMoon: Prepare compares this phone with grim. on the computer at Host,
// Sync makes the phone's music folder a copy of the computer's.
Item {
    id: page

    signal back()

    readonly property bool hasPlan: WifiSyncController.prepared
                                    && WifiSyncController.toAdd + WifiSyncController.toUpdate + WifiSyncController.toDelete > 0
    // Leaving the page keeps a sync running (the tab bar ring shows it); only Find stops.
    Component.onDestruction: WifiSyncController.stopFinding()

    component Device: ColumnLayout {
        property string icon
        property string title
        property string subtitle

        spacing: 4
        Rectangle {
            Layout.alignment: Qt.AlignHCenter
            Layout.bottomMargin: 10
            width: 92
            height: 92
            radius: 46
            color: Theme.card
            border.color: Qt.rgba(1, 1, 1, 0.1)
            IconImage {
                anchors.centerIn: parent
                source: "../icons/" + parent.parent.icon + ".svg"
                sourceSize: Qt.size(44, 44)
                color: "white"
            }
        }
        Label {
            Layout.alignment: Qt.AlignHCenter
            text: parent.title
            font.pixelSize: 17
            font.bold: true
        }
        Label {
            Layout.alignment: Qt.AlignHCenter
            text: parent.subtitle
            color: Theme.muted
            font.pixelSize: 14
        }
    }

    component Count: ColumnLayout {
        property int value
        property string label
        property color tint

        spacing: 2
        Label {
            Layout.fillWidth: true
            horizontalAlignment: Text.AlignHCenter
            text: parent.value
            color: parent.tint
            font.pixelSize: 40
            font.bold: true
        }
        Label {
            Layout.fillWidth: true
            horizontalAlignment: Text.AlignHCenter
            text: parent.label
            color: Theme.muted
            font.pixelSize: 15
        }
    }

    ColumnLayout {
        anchors.fill: parent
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
                text: qsTr("Sync")
                font.pixelSize: 20
                font.bold: true
            }
        }

        // Computer → this phone.
        Item {
            Layout.fillWidth: true
            Layout.topMargin: 30
            Layout.preferredHeight: computer.implicitHeight

            Device {
                id: computer

                x: parent.width * 0.25 - width / 2
                icon: "server"
                title: WifiSyncController.computerName !== "" ? WifiSyncController.computerName : qsTr("Computer")
                subtitle: WifiSyncController.computerFiles >= 0 ? qsTr("%1 files").arg(WifiSyncController.computerFiles) : "grim."
            }
            Device {
                id: phone

                x: parent.width * 0.75 - width / 2
                icon: "phone"
                title: qsTr("This phone")
                subtitle: qsTr("%1 files").arg(WifiSyncController.phoneFiles >= 0 ? WifiSyncController.phoneFiles : LibraryController.tracks.count)
            }
            Repeater { // dashes between the two circles, the arrow in the middle
                model: 2
                Item {
                    required property int index
                    readonly property real gap: parent.width * 0.25 - 46 - 18 - 12

                    x: index === 0 ? parent.width * 0.25 + 52 : parent.width / 2 + 24
                    y: 45
                    width: gap
                    height: 2
                    clip: true
                    Row {
                        spacing: 6
                        Repeater {
                            model: 20
                            Rectangle { width: 8; height: 2; color: Theme.accent; opacity: 0.7 }
                        }
                    }
                }
            }
            Rectangle {
                x: parent.width / 2 - 18
                y: 28
                width: 36
                height: 36
                radius: 18
                color: Theme.accent
                IconImage {
                    anchors.centerIn: parent
                    source: "../icons/back.svg"
                    rotation: 180
                    sourceSize: Qt.size(20, 20)
                    color: "white"
                }
            }
        }

        RowLayout {
            Layout.fillWidth: true
            Layout.topMargin: 36
            Layout.leftMargin: 20
            Layout.rightMargin: 20

            Count { Layout.fillWidth: true; Layout.preferredWidth: 1; value: WifiSyncController.toAdd; label: qsTr("To Add"); tint: "#66bb6a" }
            Count { Layout.fillWidth: true; Layout.preferredWidth: 1; value: WifiSyncController.toUpdate; label: qsTr("To Update"); tint: Theme.accent }
            Count { Layout.fillWidth: true; Layout.preferredWidth: 1; value: WifiSyncController.toDelete; label: qsTr("To Delete"); tint: "#ef5350" }
        }

        // Prepare first; once it found changes the same button syncs them.
        Button {
            Layout.fillWidth: true
            Layout.topMargin: 30
            Layout.leftMargin: 20
            Layout.rightMargin: 20
            Layout.preferredHeight: 68
            enabled: WifiSyncController.busy || WifiSyncController.host !== ""
            text: WifiSyncController.busy ? qsTr("Stop") : page.hasPlan ? qsTr("Sync") : qsTr("Prepare")
            font.pixelSize: 18
            font.bold: true
            Material.background: Theme.accent
            Material.foreground: Theme.onAccent
            Material.roundedScale: Material.FullScale
            onClicked: WifiSyncController.busy ? WifiSyncController.cancel()
                     : page.hasPlan ? WifiSyncController.sync() : WifiSyncController.prepare()
        }
        ProgressBar {
            Layout.fillWidth: true
            Layout.leftMargin: 30
            Layout.rightMargin: 30
            Layout.topMargin: 10
            visible: WifiSyncController.busy && WifiSyncController.progress > 0
            value: WifiSyncController.progress
        }
        Label {
            Layout.fillWidth: true
            Layout.leftMargin: 20
            Layout.rightMargin: 20
            Layout.topMargin: 10
            horizontalAlignment: Text.AlignHCenter
            wrapMode: Text.Wrap
            elide: Text.ElideMiddle
            maximumLineCount: 2
            visible: text !== ""
            text: WifiSyncController.status
            color: Theme.muted
            font.pixelSize: 14
        }

        Label {
            Layout.leftMargin: 20
            Layout.topMargin: 30
            text: qsTr("Server")
            font.pixelSize: 20
            font.bold: true
        }
        RowLayout {
            Layout.fillWidth: true
            Layout.leftMargin: 20
            Layout.rightMargin: 20
            Layout.topMargin: 6
            Label {
                text: qsTr("Host")
                font.pixelSize: 17
            }
            TextField {
                Layout.fillWidth: true
                horizontalAlignment: Text.AlignRight
                placeholderText: "192.168.0.10"
                text: WifiSyncController.host
                inputMethodHints: Qt.ImhNoAutoUppercase | Qt.ImhPreferNumbers
                enabled: !WifiSyncController.busy
                onEditingFinished: WifiSyncController.host = text
                font.pixelSize: 17
            }
            Button {
                text: WifiSyncController.searching ? qsTr("Searching…") : qsTr("Find")
                enabled: !WifiSyncController.searching && !WifiSyncController.busy
                flat: true
                onClicked: WifiSyncController.findComputers()
            }
        }
        // Computers that answered Find; tapping one makes it the host.
        Flow {
            Layout.fillWidth: true
            Layout.leftMargin: 20
            Layout.rightMargin: 20
            spacing: 8
            visible: WifiSyncController.computers.length > 0
            Repeater {
                model: WifiSyncController.computers
                Button {
                    required property var modelData
                    text: modelData.name + "  " + modelData.address
                    highlighted: modelData.address === WifiSyncController.host
                    enabled: !WifiSyncController.busy
                    onClicked: WifiSyncController.host = modelData.address
                }
            }
        }
        Label {
            Layout.fillWidth: true
            Layout.leftMargin: 20
            Layout.rightMargin: 20
            wrapMode: Text.Wrap
            color: Theme.muted
            font.pixelSize: 14
            text: qsTr("Turn on Settings → Sync to phone → Let phones sync in grim. on the computer, then press Find (or type the address it shows). Songs not on the computer are deleted from this phone.")
        }

        Item { Layout.fillHeight: true }
    }
}
