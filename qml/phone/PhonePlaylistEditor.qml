import QtQuick
import QtQuick.Controls.Material
import QtQuick.Dialogs
import QtQuick.Layouts
import MusicPlayer

// A playlist's name or picture (Favorites: only the picture). Both travel with Wi-Fi sync.
Dialog {
    id: editor

    property var playlist: ({}) // an entry of PlaylistController.playlists
    property bool naming: false // true: the name only, false: the picture only

    function edit(entry) { // from the Playlists grid menu: both
        playlist = entry
        naming = false
        both = true
        nameField.text = entry.name
        open()
    }
    function editPicture(entry) {
        playlist = entry
        naming = false
        both = false
        open()
    }
    function editName(entry) {
        if (entry.id === 0) // Favorites keeps its name
            return
        playlist = entry
        naming = true
        both = false
        nameField.text = entry.name
        open()
        nameField.forceActiveFocus()
    }
    property bool both: false
    function changePicture() { // one of its own is adjusted first ("Choose another" is in there)
        if (live.image)
            cropper.openFor(playlist.id, live.image)
        else
            picker.open()
    }
    // The playlist as it is now (the picture changes while the dialog is open).
    readonly property var live: PlaylistController.playlists.find(p => p.id === playlist.id) || playlist

    parent: Overlay.overlay
    anchors.centerIn: parent
    width: Math.min(parent.width - 48, 380)
    modal: true
    Overlay.modal: Rectangle { color: Qt.rgba(0, 0, 0, 0.6); Behavior on opacity { NumberAnimation { duration: 200 } } } // dims (Material's dark theme lightens)
    title: both ? qsTr("Edit playlist") : naming ? qsTr("Rename") : qsTr("Change picture")
    // As the dialog starts to close, not after: a field still focused then (the rename refreshes the page under it)
    // brought the keyboard back.
    onAboutToHide: {
        Qt.inputMethod.commit()
        nameField.focus = false
        Qt.inputMethod.hide()
    }
    // Closing hands focus back to the field focused before (a page's search field, even one hidden in the stack),
    // which kept the keyboard up: take it from any text field once the hand-back is done.
    onClosed: hideKeyboard.restart()
    Timer { // right at close Android ignored the hide: the focus hand-back reopened the input session after it
        id: hideKeyboard
        interval: 150
        onTriggered: {
            const item = nameField.Window.activeFocusItem // ApplicationWindow.window is null here
            if (item && item.cursorPosition !== undefined)
                item.focus = false
            Qt.inputMethod.hide()
        }
    }
    onAccepted: {
        const name = nameField.text.trim()
        if ((naming || both) && playlist.id !== 0 && name !== "" && name !== playlist.name)
            PlaylistController.renamePlaylist(playlist.id, name)
    }

    ColumnLayout {
        width: parent.width
        spacing: 12

        PhoneCoverMosaic {
            visible: !editor.naming
            Layout.alignment: Qt.AlignHCenter
            Layout.preferredWidth: 160
            Layout.preferredHeight: 160
            covers: editor.live.covers || []
            favorites: editor.playlist.id === 0

            TapHandler { onTapped: editor.changePicture() }
        }
        RowLayout {
            visible: !editor.naming
            Layout.alignment: Qt.AlignHCenter
            Button {
                flat: true
                Material.foreground: Theme.accent
                text: editor.live.image ? qsTr("Change picture") : qsTr("Add picture")
                onClicked: editor.changePicture()
            }
            Button {
                flat: true
                visible: !!editor.live.image
                text: qsTr("Remove picture")
                onClicked: PlaylistController.setImage(editor.playlist.id, "")
            }
        }
        TextField {
            id: nameField

            Layout.fillWidth: true
            visible: (editor.naming || editor.both) && editor.playlist.id !== 0
            placeholderText: qsTr("Name")
            onAccepted: editor.accept()
        }
    }
    standardButtons: Dialog.Cancel | Dialog.Save

    FileDialog {
        id: picker

        nameFilters: [qsTr("Pictures (*.jpg *.jpeg *.png *.webp *.bmp)")]
        onAccepted: cropper.openFor(editor.playlist.id, selectedFile)
    }

    ImageCropper {
        id: cropper

        onPickAnother: picker.open()
        onFailed: ApplicationWindow.window.showToast(qsTr("This picture could not be used."))
    }
}
