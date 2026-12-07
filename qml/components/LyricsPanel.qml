import QtQuick
import QtQuick.Layouts
import QtQuick.Controls.Material
import MusicPlayer

// Lyrics of the playing track. Synced lyrics follow playback (current line about a third down);
// unsynced ones are shown as plain text. Click a synced line to jump there.
// The pencil opens the editor: LRC text to type or paste, "Stamp line" (Ctrl+Enter) puts the playback
// time on the cursor's line and moves to the next one; Save writes the track's sidecar .lrc.
Card {
    id: card

    property bool editing: false

    function startEditing() {
        editor.text = PlayerController.lyricsText()
        editor.cursorPosition = 0
        saveError.visible = false
        editing = true
        editor.forceActiveFocus()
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
        const tag = "[" + pad(Math.floor(centis / 6000)) + ":" + pad(Math.floor(centis / 100) % 60) + "."
                    + pad(centis % 100) + "] "
        const line = tag + text.slice(start, end).replace(/^(\s*\[\d+:\d+(?:[.:]\d+)?\])+\s*/, "")
        editor.remove(start, end)
        editor.insert(start, line)
        editor.cursorPosition = Math.min(editor.length, start + line.length + 1)
    }

    // Moves every time tag by `ms` (never before 0:00), for lyrics that run early or late.
    function shift(ms) {
        const at = editor.cursorPosition
        editor.text = editor.text.replace(/\[(\d+):(\d+(?:\.\d+)?)\]/g, (tag, m, s) => {
            const centis = Math.max(0, Math.round((Number(m) * 60 + Number(s)) * 100 + ms / 10))
            return "[" + pad(Math.floor(centis / 6000)) + ":" + pad(Math.floor(centis / 100) % 60) + "."
                   + pad(centis % 100) + "]"
        })
        editor.cursorPosition = Math.min(at, editor.length)
    }

    Connections {
        target: PlayerController
        function onTrackChanged() { card.editing = false }
    }

    // The pencil sits over the lyrics' top right: shown only while the mouse is over the panel.
    HoverHandler {
        id: cardHover
    }

    IconButton {
        anchors.top: parent.top
        anchors.right: parent.right
        anchors.margins: 4
        z: 2
        // Fades in while the mouse is over the panel; hidden (not clickable) once faded out.
        readonly property bool shown: PlayerController.hasTrack && !card.editing && (cardHover.hovered || hovered)
        visible: opacity > 0
        iconName: "edit"
        iconSize: 16
        tip: qsTr("Edit lyrics")
        opacity: !shown ? 0 : hovered ? 1 : 0.5
        Behavior on opacity { NumberAnimation { duration: 150 } }
        onClicked: card.startEditing()
    }

    ColumnLayout {
        anchors.fill: parent
        anchors.margins: 12
        visible: card.editing
        spacing: 6

        ScrollView {
            Layout.fillWidth: true
            Layout.fillHeight: true

            TextArea {
                id: editor

                wrapMode: TextEdit.Wrap
                font.pixelSize: 13
                placeholderText: qsTr("Type or paste lyrics, one line per row")
                Keys.onPressed: event => {
                    if ((event.key === Qt.Key_Return || event.key === Qt.Key_Enter)
                            && (event.modifiers & Qt.ControlModifier)) {
                        card.stamp()
                        event.accepted = true
                    } else if (event.key === Qt.Key_Escape) {
                        card.editing = false
                        event.accepted = true
                    }
                }
            }
        }
        Label {
            id: saveError

            visible: false
            Layout.fillWidth: true
            text: qsTr("Could not save the lyrics file.")
            color: Theme.danger
            wrapMode: Text.Wrap
            font.pixelSize: 12
        }
        RowLayout {
            Layout.fillWidth: true
            spacing: 6

            Button {
                flat: true
                text: qsTr("Stamp line")
                onClicked: { card.stamp(); editor.forceActiveFocus() }
            }
            Button {
                flat: true
                text: "−0.5 s"
                Accessible.name: qsTr("Lyrics earlier")
                onClicked: card.shift(-500)
            }
            Button {
                flat: true
                text: "+0.5 s"
                Accessible.name: qsTr("Lyrics later")
                onClicked: card.shift(500)
            }
        }
        // Second row: the panel is too narrow for all five buttons on one.
        RowLayout {
            Layout.fillWidth: true
            spacing: 6

            Item { Layout.fillWidth: true }
            Button {
                flat: true
                text: qsTr("Cancel")
                onClicked: card.editing = false
            }
            AccentButton {
                text: qsTr("Save")
                onClicked: {
                    if (PlayerController.saveLyrics(editor.text))
                        card.editing = false
                    else
                        saveError.visible = true
                }
            }
        }
    }

    ListView {
        id: lyrics

        visible: !card.editing
        anchors.fill: parent
        anchors.margins: 16
        clip: true
        spacing: 6
        model: PlayerController.lyrics
        currentIndex: PlayerController.lyricsSynced ? PlayerController.lyricIndex : -1
        highlightRangeMode: PlayerController.lyricsSynced ? ListView.ApplyRange : ListView.NoHighlightRange
        preferredHighlightBegin: height / 3
        preferredHighlightEnd: height / 3 + 40
        highlightMoveDuration: 400
        boundsBehavior: Flickable.StopAtBounds
        ScrollBar.vertical: SlimScrollBar {}

        delegate: Label {
            id: line

            required property int index
            required property var modelData
            readonly property bool current: index === lyrics.currentIndex

            width: ListView.view.width - 8
            // An empty synced line is an instrumental gap.
            text: modelData.text !== "" ? modelData.text : (modelData.time >= 0 ? "♪" : " ")
            wrapMode: Text.Wrap
            font.pixelSize: 14
            font.weight: current ? Font.DemiBold : Font.Normal
            color: current ? Theme.accent : Material.foreground
            opacity: !PlayerController.lyricsSynced ? 0.75
                     : current ? 1
                     : index < lyrics.currentIndex ? 0.3 : 0.5

            Behavior on opacity {
                NumberAnimation { duration: 200 }
            }

            MouseArea {
                anchors.fill: parent
                enabled: line.modelData.time >= 0
                cursorShape: enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
                onClicked: PlayerController.seek(line.modelData.time)
            }
        }

        Label {
            anchors.centerIn: parent
            visible: lyrics.count === 0
            text: !PlayerController.hasTrack ? qsTr("Lyrics")
                  : PlayerController.lyricsLoading ? qsTr("Searching lyrics online…")
                  : qsTr("No lyrics found")
            opacity: 0.35
            font.pixelSize: 12
        }
    }

    EdgeFade {
        flickable: lyrics
        // The card is short; a quarter of it keeps the fade from eating the lyrics.
        bottomHeight: Math.min(100, lyrics.height / 4)
    }
}
