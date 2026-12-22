import QtQuick
import QtQuick.Controls.Material
import QtQuick.Layouts
import MusicPlayer

// Now playing, lyrics, pencil: the playing song's lyrics as text (LRC when timed), saved as its .lrc file.
// "Stamp line" puts the playback time on the cursor's line and moves to the next, as on the desktop (LyricsPanel).
Dialog {
    id: sheet

    property url song

    function edit() {
        song = PlayerController.url
        editor.text = PlayerController.lyricsText()
        editor.cursorPosition = 0
        failed.visible = false
        open()
    }
    function pad(n) { return (n < 10 ? "0" : "") + n }
    function stamp() {
        const text = editor.text
        const at = editor.cursorPosition
        const start = text.lastIndexOf("\n", at - 1) + 1
        let end = text.indexOf("\n", at)
        if (end < 0)
            end = text.length
        const centis = Math.floor(PlayerController.positionMs / 10)
        const line = "[" + pad(Math.floor(centis / 6000)) + ":" + pad(Math.floor(centis / 100) % 60) + "." + pad(centis % 100) + "] "
                     + text.slice(start, end).replace(/^(\s*\[\d+:\d+(?:[.:]\d+)?\])+\s*/, "")
        editor.remove(start, end)
        editor.insert(start, line)
        editor.cursorPosition = Math.min(editor.length, start + line.length + 1)
    }

    parent: Overlay.overlay
    x: 12
    y: 40
    width: parent ? parent.width - 24 : 0
    height: parent ? Math.max(260, parent.height - 80 - Qt.inputMethod.keyboardRectangle.height / Screen.devicePixelRatio) : 0
    modal: true
    closePolicy: Popup.CloseOnEscape // a stray tap outside must not lose the text
    Overlay.modal: Rectangle { color: Qt.rgba(0, 0, 0, 0.6); Behavior on opacity { NumberAnimation { duration: 200 } } } // dims (Material's dark theme lightens)
    title: qsTr("Edit lyrics")

    ColumnLayout {
        anchors.fill: parent
        spacing: 6

        ScrollView {
            Layout.fillWidth: true
            Layout.fillHeight: true

            TextArea {
                id: editor

                wrapMode: TextEdit.Wrap
                font.pixelSize: 16
                placeholderText: qsTr("Type or paste lyrics, one line per row")
            }
        }
        Label {
            id: failed

            Layout.fillWidth: true
            visible: false
            wrapMode: Text.Wrap
            text: qsTr("Could not save the lyrics file.")
            color: Theme.danger
        }
        Label {
            Layout.fillWidth: true
            visible: sheet.song.toString() !== PlayerController.url.toString()
            wrapMode: Text.Wrap
            text: qsTr("Another song is playing now. Go back to it to save.")
            color: Theme.danger
        }
        RowLayout {
            Layout.fillWidth: true

            Button {
                flat: true
                enabled: save.enabled
                text: qsTr("Stamp line")
                onClicked: { sheet.stamp(); editor.forceActiveFocus() }
            }
            Item { Layout.fillWidth: true }
            Button {
                flat: true
                text: qsTr("Cancel")
                onClicked: sheet.close()
            }
            Button {
                id: save

                flat: true
                enabled: sheet.song.toString() === PlayerController.url.toString() // saveLyrics writes the playing song's
                text: qsTr("Save")
                onClicked: {
                    if (PlayerController.saveLyrics(editor.text))
                        sheet.close()
                    else
                        failed.visible = true
                }
            }
        }
    }
}
