import QtQuick
import QtQuick.Controls.Material
import QtQuick.Layouts
import MusicPlayer

// Makes or edits a collection: its name, and a tick for every album in it.
Popup {
    id: popup

    property real titleHeight: 0 // the title bar: left undimmed, since its buttons still work
    property string oldName // "" = a new one
    property var albums: []
    property var picked: ({}) // album key -> true; keeps albums not listed now (a folder switched off)
    property bool confirmDelete: false
    property bool taken: false

    function edit(name, fileUrls) {
        oldName = name
        nameField.text = name
        search.text = ""
        confirmDelete = false
        taken = false
        albums = LibraryController.albumChoices()
        const chosen = {}
        for (const key of LibraryController.collectionAlbums(name))
            chosen[key] = true
        // Opened from a song's menu: that album is ticked.
        for (const url of fileUrls) {
            const key = LibraryController.albumKeyFor(url)
            if (key !== "")
                chosen[key] = true
        }
        picked = chosen
        open()
        nameField.forceActiveFocus()
    }

    function save() {
        if (nameField.text.trim() === "")
            return
        taken = !LibraryController.saveCollection(oldName, nameField.text, Object.keys(picked))
        if (!taken)
            close()
    }

    parent: Overlay.overlay
    anchors.centerIn: parent
    width: Math.min(520, parent.width - 32)
    height: Math.min(640, (parent.height - 2 * titleHeight - 32) / Theme.uiScale)
    padding: 20
    modal: false // as PatchNotes: the title bar and resize edges are ours
    dim: true
    focus: true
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
    Overlay.modeless: Item {
        Rectangle {
            anchors.fill: parent
            anchors.topMargin: popup.titleHeight
            color: Qt.rgba(0, 0, 0, 0.6)

            MouseArea {
                anchors.fill: parent
                hoverEnabled: true
                onWheel: (wheel) => wheel.accepted = true
            }
        }
    }

    contentItem: ColumnLayout {
        spacing: 10

        Label {
            text: popup.oldName === "" ? qsTr("New collection") : qsTr("Edit collection")
            font.pixelSize: 20
            font.weight: Font.DemiBold
        }

        TextField {
            id: nameField

            Layout.fillWidth: true
            placeholderText: qsTr("Collection name")
            selectByMouse: true
            onTextEdited: popup.taken = false
            onAccepted: popup.save()
        }

        Label {
            visible: popup.taken
            text: qsTr("A collection with this name already exists.")
            color: Theme.accent
            font.pixelSize: 12
        }

        TextField {
            id: search

            Layout.fillWidth: true
            placeholderText: qsTr("Search albums")
            selectByMouse: true
        }

        ListView {
            Layout.fillWidth: true
            Layout.fillHeight: true
            clip: true
            ScrollBar.vertical: ScrollBar {}
            model: popup.albums.filter(a => (a.title + " " + a.artist).toLowerCase().includes(search.text.toLowerCase()))

            delegate: CheckDelegate {
                required property var modelData

                width: ListView.view.width
                text: modelData.artist !== "" ? modelData.artist + " — " + modelData.title : modelData.title
                checked: popup.picked[modelData.key] === true
                onToggled: {
                    const chosen = Object.assign({}, popup.picked)
                    if (checked)
                        chosen[modelData.key] = true
                    else
                        delete chosen[modelData.key]
                    popup.picked = chosen
                }
            }
        }

        RowLayout {
            Button {
                visible: popup.oldName !== ""
                flat: true
                // Deletes the list only, never music: a second click is enough.
                text: popup.confirmDelete ? qsTr("Click again to delete") : qsTr("Delete collection")
                Material.foreground: Material.color(Material.Red, Material.Shade300)
                onClicked: {
                    if (!popup.confirmDelete) {
                        popup.confirmDelete = true
                        return
                    }
                    const name = popup.oldName
                    const albums = LibraryController.collectionAlbums(name)
                    const window = ApplicationWindow.window
                    LibraryController.deleteCollection(name)
                    popup.close()
                    window.showToast(qsTr("Deleted %1").arg(name), qsTr("Undo"),
                                     () => LibraryController.saveCollection("", name, albums))
                }
            }
            Item { Layout.fillWidth: true }
            Button {
                flat: true
                text: qsTr("Cancel")
                onClicked: popup.close()
            }
            AccentButton {
                text: qsTr("Save")
                enabled: nameField.text.trim() !== ""
                onClicked: popup.save()
            }
        }
    }
}
