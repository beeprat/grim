import QtQuick
import QtQuick.Controls.Material
import QtQuick.Controls.impl // IconImage
import QtQuick.Layouts
import MusicPlayer

// More tab, laid out like MiniMoon: centered title, then a list of sections with accent icons and chevrons.
ListView {
    id: list

    signal openSection(string name)

    clip: false // the window fades the page out above the player and tabs
    boundsBehavior: Flickable.StopAtBounds
    model: [
        { name: "library", icon: "library", label: qsTr("Library") },
        { name: "favorites", icon: "heart_outline", label: qsTr("Favorites") },
        { name: "playlists", icon: "playlist", label: qsTr("Playlists") },
        { name: "sync", icon: "download", label: qsTr("Sync") },
        { name: "customization", icon: "dashboard", label: qsTr("Customization") },
        { name: "settings", icon: "settings", label: qsTr("Settings") },
        { name: "feedback", icon: "edit", label: qsTr("Send feedback") }
    ]

    footer: Item { height: 24 } // pages end above the floating player and tabs

    header: Label {
        width: list.width
        topPadding: 16
        bottomPadding: 24
        horizontalAlignment: Text.AlignHCenter
        text: qsTr("More")
        font.pixelSize: 22
        font.bold: true
    }

    delegate: ItemDelegate {
        id: row

        required property var modelData

        width: list.width
        height: 68
        leftPadding: 20
        rightPadding: 20
        onClicked: {
            if (modelData.name === "feedback")
                feedback.open()
            else
                list.openSection(modelData.name)
        }

        Rectangle { // line above, starting under the label as in MiniMoon
            x: 20 + 32 + 22
            width: parent.width - x - 20
            height: 1
            color: Qt.rgba(1, 1, 1, 0.12)
        }

        contentItem: RowLayout {
            spacing: 22
            IconImage {
                source: "../icons/" + row.modelData.icon + ".svg"
                sourceSize: Qt.size(32, 32)
                color: Theme.accent
            }
            Label {
                Layout.fillWidth: true
                text: row.modelData.label
                font.pixelSize: 21
            }
            Label {
                text: "›"
                font.pixelSize: 28
                color: Theme.muted
            }
        }
    }
    // The address stays in view for phones with no mail app set up.
    Dialog {
        id: feedback

        readonly property string address: "sarkelixirbiz@gmail.com"

        parent: Overlay.overlay
        anchors.centerIn: parent
        width: Math.min(parent.width - 48, 420)
        modal: true
        Overlay.modal: Rectangle { color: Qt.rgba(0, 0, 0, 0.6) }
        title: qsTr("Send feedback")
        onAboutToShow: copyButton.copied = false

        contentItem: ColumnLayout {
            spacing: 12

            Label {
                Layout.fillWidth: true
                wrapMode: Text.Wrap
                opacity: 0.7
                text: qsTr("Found a bug or have an idea? Send an e-mail with the subject \"grim Feedback\".")
            }
            TextEdit {
                id: addressText

                Layout.fillWidth: true
                readOnly: true
                wrapMode: TextEdit.Wrap
                color: Material.foreground
                font.pixelSize: 16
                text: feedback.address
            }
            Button {
                id: copyButton

                property bool copied: false

                Layout.fillWidth: true
                text: copied ? qsTr("Copied") : qsTr("Copy")
                onClicked: {
                    addressText.selectAll()
                    addressText.copy()
                    addressText.deselect()
                    copied = true
                }
            }
            AccentButton {
                Layout.fillWidth: true
                text: qsTr("Open mail app")
                onClicked: Qt.openUrlExternally("mailto:" + feedback.address + "?subject=grim%20Feedback")
            }
        }
    }
}
