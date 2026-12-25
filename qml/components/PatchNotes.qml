import QtQuick
import QtQuick.Controls.Material
import QtQuick.Layouts
import MusicPlayer

// What is new in this version, shown once after an update: the release's notes from GitHub.
Popup {
    id: popup

    property real titleHeight: 0 // the title bar: left undimmed, since its buttons still work

    // The notes' markdown as {date, sections: [{title, items}]}: "## date", "### section", "- item".
    readonly property var parsed: {
        const out = { date: "", sections: [] }
        for (const line of UpdateController.notes.split("\n")) {
            const text = line.trim()
            const heading = text.match(/^(#+)\s*(.*?):?$/)
            if (heading && heading[1].length < 3) {
                out.date = heading[2]
            } else if (heading) {
                out.sections.push({ title: heading[2], items: [] })
            } else if (text !== "") {
                if (out.sections.length === 0)
                    out.sections.push({ title: "", items: [] })
                out.sections[out.sections.length - 1].items.push(text.replace(/^[-*]\s+/, ""))
            }
        }
        return out
    }

    parent: Overlay.overlay
    anchors.centerIn: parent
    width: Math.min(540, parent.width - 32)
    height: Math.min(implicitHeight, parent.height - 2 * titleHeight - 32)
    padding: 0
    // Not modal on the desktop: the overlay would swallow the title bar and the resize edges, which are ours.
    modal: Qt.platform.os === "android" || Qt.platform.os === "ios"
    dim: true
    focus: true // for Escape
    closePolicy: Popup.CloseOnEscape
    scale: Theme.uiScale
    transformOrigin: Popup.TopLeft
    enter: Transition {
        NumberAnimation { property: "opacity"; from: 0; to: 1; duration: 160 }
    }
    exit: Transition {
        NumberAnimation { property: "opacity"; from: 1; to: 0; duration: 100 }
    }
    background: PopupBackground { radius: 18 }
    Overlay.modal: dimmer
    Overlay.modeless: dimmer
    onClosed: UpdateController.notesShown()

    Component {
        id: dimmer

        Item {
            Rectangle {
                anchors.fill: parent
                anchors.topMargin: popup.titleHeight
                color: Qt.rgba(0, 0, 0, 0.6)
            }
        }
    }

    Connections {
        target: UpdateController
        function onNotesChanged() {
            if (UpdateController.notes !== "")
                popup.open()
        }
    }
    Component.onCompleted: if (UpdateController.notes !== "") popup.open()

    contentItem: ColumnLayout {
        spacing: 0

        // Header: the version over a wash of the accent color.
        Rectangle {
            Layout.fillWidth: true
            implicitHeight: header.implicitHeight + 48
            topLeftRadius: 18
            topRightRadius: 18
            gradient: Gradient {
                GradientStop { position: 0.0; color: Qt.alpha(Theme.accent, 0.34) }
                GradientStop { position: 1.0; color: Qt.alpha(Theme.accent, 0.04) }
            }

            ColumnLayout {
                id: header

                anchors.left: parent.left
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                anchors.leftMargin: 28
                anchors.rightMargin: 56
                spacing: 4

                Label {
                    text: qsTr("What's new")
                    font.pixelSize: 30
                    font.weight: Font.Bold
                }

                Label {
                    Layout.fillWidth: true
                    text: "grim. " + Qt.application.version
                          + (popup.parsed.date !== "" ? "  ·  " + popup.parsed.date : "")
                    wrapMode: Text.Wrap
                    opacity: 0.65
                }
            }

            RoundButton {
                anchors.top: parent.top
                anchors.right: parent.right
                anchors.margins: 8
                flat: true
                Accessible.name: qsTr("Close")
                icon.source: "../icons/close.svg"
                onClicked: popup.close()
            }
        }

        Flickable {
            id: view

            Layout.fillWidth: true
            Layout.fillHeight: true
            Layout.preferredHeight: body.implicitHeight
            Layout.leftMargin: 28
            Layout.rightMargin: 18
            Layout.topMargin: 8
            clip: true
            contentWidth: width
            contentHeight: body.implicitHeight
            boundsBehavior: Flickable.StopAtBounds
            ScrollBar.vertical: SlimScrollBar {}

            ColumnLayout {
                id: body

                width: view.width - 12
                spacing: 18

                Repeater {
                    model: popup.parsed.sections

                    ColumnLayout {
                        id: section

                        required property var modelData

                        Layout.fillWidth: true
                        spacing: 8

                        Label {
                            visible: text !== ""
                            text: section.modelData.title
                            color: Theme.accent
                            font.pixelSize: 12
                            font.weight: Font.Bold
                            font.letterSpacing: 1
                            leftPadding: 10
                            rightPadding: 10
                            topPadding: 4
                            bottomPadding: 4
                            background: Rectangle {
                                radius: height / 2
                                color: Qt.alpha(Theme.accent, 0.14)
                            }
                        }

                        Repeater {
                            model: section.modelData.items

                            RowLayout {
                                id: item

                                required property string modelData

                                Layout.fillWidth: true
                                spacing: 12

                                Rectangle {
                                    Layout.alignment: Qt.AlignTop
                                    Layout.topMargin: 7
                                    Layout.leftMargin: 4
                                    implicitWidth: 6
                                    implicitHeight: 6
                                    radius: 3
                                    color: Theme.accent
                                }

                                Label {
                                    Layout.fillWidth: true
                                    text: item.modelData
                                    textFormat: Text.MarkdownText
                                    wrapMode: Text.Wrap
                                    lineHeight: 1.15
                                }
                            }
                        }
                    }
                }
            }
        }

        AccentButton {
            Layout.fillWidth: true
            Layout.margins: 20
            text: qsTr("OK")
            onClicked: popup.close()
        }
    }
}
