import QtQuick
import QtQuick.Controls.Material
import QtQuick.Layouts
import MusicPlayer

// The desktop's question or notice: title, text, then the answers on the right. accept() and reject() as in
// any Dialog; an empty button text leaves that button out.
Dialog {
    id: dialog

    property string heading
    property string message
    property string acceptText: qsTr("OK")
    property string rejectText: qsTr("Cancel")
    property bool danger: false // the accept button deletes something

    // Popups live in the window overlay, outside the Ctrl+wheel zoom: scale like the rest.
    scale: Theme.uiScale
    transformOrigin: Popup.TopLeft
    // Material's open/close animations animate `scale`, which would undo the zoom.
    enter: Transition { NumberAnimation { property: "opacity"; from: 0; to: 1; duration: 120 } }
    exit: Transition { NumberAnimation { property: "opacity"; from: 1; to: 0; duration: 100 } }

    anchors.centerIn: Overlay.overlay
    width: 420
    padding: 24
    modal: false // as PatchNotes: the title bar and resize edges are ours
    dim: true
    focus: true // for Escape
    closePolicy: Popup.CloseOnEscape
    Overlay.modeless: Item {
        Rectangle {
            anchors.fill: parent
            anchors.topMargin: dialog.parent?.ApplicationWindow.window?.titleHeight ?? 0
            color: Qt.rgba(0, 0, 0, 0.6)

            MouseArea { // nothing behind the question is clickable
                anchors.fill: parent
                acceptedButtons: Qt.AllButtons
                hoverEnabled: true
                onWheel: (wheel) => wheel.accepted = true
            }
        }
    }
    background: PopupBackground { radius: 18 }

    component PillButton: AbstractButton {
        id: pill

        property color fill
        property color ink

        implicitWidth: Math.max(96, pillLabel.implicitWidth + 40)
        implicitHeight: 38
        hoverEnabled: true
        background: Rectangle {
            radius: height / 2
            color: pill.pressed ? Qt.darker(pill.fill, 1.2) : pill.hovered ? Qt.lighter(pill.fill, 1.15) : pill.fill
        }
        contentItem: Label {
            id: pillLabel

            text: pill.text
            color: pill.ink
            font.weight: Font.DemiBold
            horizontalAlignment: Text.AlignHCenter
            verticalAlignment: Text.AlignVCenter
        }
    }

    contentItem: ColumnLayout {
        spacing: 10

        Label {
            Layout.fillWidth: true
            text: dialog.heading
            font.pixelSize: 20
            font.weight: Font.DemiBold
            wrapMode: Text.Wrap
        }
        Label {
            Layout.fillWidth: true
            text: dialog.message
            textFormat: Text.PlainText // names come from files and playlists
            wrapMode: Text.Wrap
            opacity: 0.7
            lineHeight: 1.2
        }
        RowLayout {
            Layout.topMargin: 14
            Layout.alignment: Qt.AlignRight
            spacing: 10

            PillButton {
                visible: dialog.rejectText !== ""
                text: dialog.rejectText
                fill: Qt.lighter(Theme.card, 2)
                ink: Material.foreground
                onClicked: dialog.reject()
            }
            PillButton {
                visible: dialog.acceptText !== ""
                text: dialog.acceptText
                fill: dialog.danger ? Theme.danger : Theme.accent
                ink: dialog.danger ? Theme.window : Theme.onAccent
                onClicked: dialog.accept()
            }
        }
    }
}
