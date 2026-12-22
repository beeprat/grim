import QtCore
import QtQuick
import QtQuick.Controls.Material
import QtQuick.Dialogs
import QtQuick.Layouts
import MusicPlayer

// Songs the statistics know whose file is gone: found again by title and artist, or pointed at by hand.
Dialog {
    id: dialog

    property var songs: []
    property string note
    property string relinking

    function openFresh() {
        note = ""
        songs = StatsController.missingSongs()
        open()
    }

    anchors.centerIn: Overlay.overlay
    scale: Theme.uiScale
    transformOrigin: Popup.TopLeft
    enter: Transition { NumberAnimation { property: "opacity"; from: 0; to: 1; duration: 120 } }
    exit: Transition { NumberAnimation { property: "opacity"; from: 1; to: 0; duration: 100 } }
    modal: true
    Overlay.modal: Rectangle { color: Qt.rgba(0, 0, 0, 0.6) }
    width: 620
    title: qsTr("Missing songs")
    standardButtons: Dialog.Close

    ColumnLayout {
        anchors.fill: parent
        spacing: 8

        Label {
            Layout.fillWidth: true
            wrapMode: Text.Wrap
            opacity: 0.7
            text: (dialog.songs.length ? qsTr("%1 songs in your statistics have no file.").arg(dialog.songs.length)
                                       : qsTr("No missing songs.")) + (dialog.note ? "  " + dialog.note : "")
        }

        Button {
            visible: dialog.songs.length > 0
            text: qsTr("Find automatically")
            onClicked: {
                dialog.note = qsTr("Found %1").arg(StatsController.findMissingSongs())
                dialog.songs = StatsController.missingSongs()
            }
        }

        ListView {
            Layout.fillWidth: true
            Layout.preferredHeight: Math.min(contentHeight, 360)
            clip: true
            model: dialog.songs
            ScrollBar.vertical: SlimScrollBar {}

            delegate: RowLayout {
                id: row

                required property var modelData

                width: ListView.view.width - 10

                Label {
                    Layout.fillWidth: true
                    elide: Text.ElideRight
                    text: row.modelData.artist + " – " + row.modelData.title
                }

                Button {
                    flat: true
                    text: qsTr("Choose file")
                    onClicked: {
                        dialog.relinking = row.modelData.path
                        file.open()
                    }
                }
            }
        }
    }

    FileDialog {
        id: file

        currentFolder: StandardPaths.writableLocation(StandardPaths.MusicLocation)
        nameFilters: [qsTr("Audio (*.mp3 *.m4a *.flac *.wav *.aac)")]
        onAccepted: {
            StatsController.relinkSong(dialog.relinking, selectedFile)
            dialog.songs = StatsController.missingSongs()
        }
    }
}
