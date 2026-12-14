import QtQuick
import QtQuick.Controls.Material
import QtQuick.Dialogs
import QtQuick.Layouts
import MusicPlayer

// Track menu → Edit info: the phone's take on the desktop tag dialog (LibraryController.tagsOf / writeTags).
// With several songs, differing fields show "Several values" and only typed-in fields are written.
// Songs grim did not make need Android's "Allow grim to modify?" first; the save is tried again after it.
// shortcut: no per-song stepping as on the desktop; add it if phone users ask.
Dialog {
    id: editor

    property var urls: []
    property var original: ({})
    property int cover: 0 // writeTags: 0 keep, 1 the picture at coverUrl, 2 remove
    property url coverUrl
    property var pending: null // [urls, fields, cover, coverUrl] waiting for Android's prompt
    readonly property bool several: urls.length > 1
    readonly property var keys: ["title", "artist", "albumArtist", "album", "genre", "year", "track", "disc", "composer"]
    readonly property var labels: [qsTr("Title"), qsTr("Artist"), qsTr("Album artist"), qsTr("Album"), qsTr("Genre"),
                                   qsTr("Year"), qsTr("Track number"), qsTr("Disc number"), qsTr("Composer")]

    function edit(trackUrls) {
        urls = trackUrls
        original = LibraryController.tagsOf(urls)
        cover = 0
        coverUrl = ""
        for (let i = 0; i < fields.count; ++i)
            fields.itemAt(i).reset()
        open()
    }

    parent: Overlay.overlay
    anchors.centerIn: parent
    width: Math.min(parent.width - 32, 420)
    height: Math.min(implicitHeight, parent.height - 96)
    modal: true
    Overlay.modal: Rectangle { color: Qt.rgba(0, 0, 0, 0.6); Behavior on opacity { NumberAnimation { duration: 200 } } } // dims (Material's dark theme lightens)
    title: several ? qsTr("Edit info (%1 tracks)").arg(urls.length) : qsTr("Edit info")
    standardButtons: Dialog.Save | Dialog.Cancel
    onAccepted: {
        const changed = {}
        for (let i = 0; i < fields.count; ++i) {
            const row = fields.itemAt(i)
            if (row.edited)
                changed[row.key] = row.text
        }
        if (Object.keys(changed).length === 0 && cover === 0)
            return
        save([urls, changed, cover, coverUrl], true)
    }

    function save(job, mayAsk) {
        LibraryController.startTagUndo()
        const failure = LibraryController.writeTags(job[0], job[1], job[2], job[3])
        if (failure !== "") {
            if (mayAsk && LibraryController.requestSystemAccess(job[0], false)) {
                pending = job
                return
            }
            ApplicationWindow.window.showToast(failure) // a toast: reopening the closing dialog does not show
            return
        }
        ApplicationWindow.window.showToast(qsTr("Info saved"), qsTr("Undo"), () => {
            const undoError = LibraryController.undoTagEdit()
            if (undoError !== "")
                ApplicationWindow.window.showToast(undoError)
        })
    }

    Connections { // back from Android's prompt: try once more (denied fails again, with its message)
        target: LibraryController
        function onSystemPromptClosed() {
            if (editor.pending === null)
                return
            const job = editor.pending
            editor.pending = null
            editor.save(job, false)
        }
    }

    FileDialog {
        id: picker

        nameFilters: [qsTr("Pictures (*.jpg *.jpeg *.png *.webp *.bmp)")]
        onAccepted: { editor.coverUrl = selectedFile; editor.cover = 1 }
    }

    Flickable {
        anchors.fill: parent
        implicitHeight: column.implicitHeight + topMargin
        contentHeight: column.implicitHeight
        clip: true
        boundsBehavior: Flickable.StopAtBounds
        topMargin: 8 // room for the first field's floating label

        ColumnLayout {
            id: column

            width: parent.width
            spacing: 6

            RowLayout {
                Layout.fillWidth: true
                Layout.bottomMargin: 8 // clear of the Title field's floating label
                spacing: 12

                Image {
                    Layout.preferredWidth: 64
                    Layout.preferredHeight: 64
                    fillMode: Image.PreserveAspectCrop
                    sourceSize: Qt.size(128, 128)
                    source: editor.cover === 1 ? editor.coverUrl : editor.cover === 0 && editor.original.hasCover ? editor.original.coverUrl : ""
                    Rectangle { anchors.fill: parent; visible: parent.status !== Image.Ready; color: Theme.subtle; radius: 4 }
                }
                Button {
                    flat: true
                    text: qsTr("Change cover")
                    onClicked: picker.open()
                }
                Button {
                    flat: true
                    visible: editor.cover === 1 || editor.cover === 0 && editor.original.hasCover === true
                    text: qsTr("Remove")
                    onClicked: editor.cover = 2
                }
            }

            Repeater {
                id: fields

                model: editor.keys
                delegate: TextField {
                    id: row

                    required property int index
                    required property string modelData
                    readonly property string key: modelData
                    property bool edited: false

                    function reset() {
                        text = editor.original[key] || ""
                        edited = false
                    }

                    Layout.fillWidth: true
                    // A title or track number is one song's own.
                    enabled: !(editor.several && (key === "title" || key === "track"))
                    // Material's outlined field floats this above the text
                    placeholderText: editor.labels[index]
                                     + ((editor.original.mixed || []).includes(key) ? " · " + qsTr("Several values") : "")
                    Material.containerStyle: Material.Outlined
                    inputMethodHints: key === "year" || key === "track" || key === "disc" ? Qt.ImhDigitsOnly : Qt.ImhNone
                    validator: RegularExpressionValidator {
                        regularExpression: row.key === "year" || row.key === "track" || row.key === "disc" ? /\d{0,4}/ : /.*/
                    }
                    onTextEdited: edited = true
                }
            }
        }
    }
}
