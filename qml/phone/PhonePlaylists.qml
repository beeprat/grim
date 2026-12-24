import QtQuick
import QtQuick.Controls.Material
import QtQuick.Controls.impl // IconImage
import QtQuick.Layouts
import QtCore
import MusicPlayer

// Playlists: as the Albums tab, a big title with zoom and shuffle, a search field (names), then the tiles
// (picture or album mosaic, name, song count; 2 to 4 per row, remembered). Tap opens the playlist; press and
// hold: select mode, where taps pick more; delete them all, or edit (name, picture) a single one.
GridView {
    id: grid

    property string search
    signal back()
    signal openPlaylist(var id)

    property var selected: ({}) // playlist id -> true
    readonly property var picked: PlaylistController.playlists.filter(p => selected[p.id])
    readonly property bool selecting: picked.length > 0
    function toggle(id) {
        if (id === 0) // Favorites always stays
            return
        const next = Object.assign({}, selected)
        if (next[id])
            delete next[id]
        else
            next[id] = true
        selected = next
    }
    function cancelSelect() { // also Android Back
        confirm.close()
        selected = {}
    }
    StackView.onDeactivated: cancelSelect()

    Settings {
        id: zoom

        category: "phone"
        property int playlistColumns: 2
    }

    component RoundIcon: RoundButton { // as on the Albums tab
        property string iconName

        Layout.preferredWidth: 46
        Layout.preferredHeight: 46
        radius: 23
        icon.source: "../icons/" + iconName + ".svg"
        icon.width: 22
        icon.height: 22
        icon.color: Theme.accent
        Material.background: Qt.rgba(1, 1, 1, 0.09)
        Material.elevation: 0
    }
    component ZoomButton: RoundButton {
        Layout.preferredWidth: 40
        Layout.preferredHeight: 40
        radius: 20
        font.pixelSize: 22
        flat: true
        Material.foreground: Theme.accent
    }
    property bool zoomShown: false

    clip: false
    currentIndex: -1 // no current item: it took the focus from the search field
    leftMargin: 16
    rightMargin: 16
    cellWidth: (width - 32) / zoom.playlistColumns
    cellHeight: cellWidth + 52
    // Only counts the tiles (as in PhoneSearch): a new array as the model takes the focus from the search field, and
    // the keyboard stopped after one letter.
    readonly property var shown: PlaylistController.playlists.filter(p => search === "" || p.name.toLowerCase().includes(search.toLowerCase()))
    model: ListModel { id: slots }
    onShownChanged: {
        while (slots.count > shown.length)
            slots.remove(slots.count - 1)
        while (slots.count < shown.length)
            slots.append({ used: true })
    }
    boundsBehavior: Flickable.StopAtBounds
    footer: Item { height: 24 }

    DragHandler { // swipe right: back
        enabled: !ApplicationWindow.window?.covered // not through a popup on top
        target: null
        yAxis.enabled: false
        onActiveChanged: if (!active && centroid.scenePosition.x - centroid.scenePressPosition.x > 100) grid.back()
    }

    header: ColumnLayout {
        width: grid.width - 32
        spacing: 16

        RowLayout {
            Layout.fillWidth: true
            Layout.topMargin: 10

            RoundButton {
                visible: !grid.selecting && grid.StackView.index > 0 // a bottom-bar tab has nothing to go back to
                Layout.leftMargin: -8
                flat: true
                Accessible.name: qsTr("Back")
                icon.source: "../icons/back.svg"
                icon.width: 24
                icon.height: 24
                icon.color: Theme.accent
                onClicked: grid.back()
            }
            RoundIcon {
                visible: grid.selecting
                iconName: "close"
                Accessible.name: qsTr("Cancel")
                onClicked: grid.cancelSelect()
            }
            Label {
                Layout.fillWidth: true
                Layout.leftMargin: grid.selecting ? 8 : 0
                text: grid.selecting ? qsTr("%1 selected").arg(grid.picked.length) : qsTr("Playlists")
                font.pixelSize: grid.selecting ? 24 : 34
                font.bold: true
                elide: Text.ElideRight
            }
            RoundIcon {
                visible: grid.picked.length === 1
                iconName: "edit"
                Accessible.name: qsTr("Edit")
                onClicked: {
                    const entry = grid.picked[0]
                    grid.cancelSelect()
                    editor.edit(entry)
                }
            }
            RoundIcon {
                visible: grid.selecting
                iconName: "delete"
                Accessible.name: qsTr("Delete")
                onClicked: confirm.open()
            }
            RoundIcon {
                visible: !grid.selecting
                iconName: "search"
                Accessible.name: qsTr("Zoom")
                onClicked: grid.zoomShown = !grid.zoomShown
            }
            ZoomButton {
                visible: grid.zoomShown && !grid.selecting
                text: "−"
                Accessible.name: qsTr("Zoom out")
                enabled: zoom.playlistColumns < 4
                onClicked: zoom.playlistColumns += 1
            }
            ZoomButton {
                visible: grid.zoomShown && !grid.selecting
                text: "+"
                Accessible.name: qsTr("Zoom in")
                enabled: zoom.playlistColumns > 1
                onClicked: zoom.playlistColumns -= 1
            }
            RoundIcon { // name it and tick its songs
                iconName: "add"
                visible: !grid.zoomShown && !grid.selecting
                Accessible.name: qsTr("New playlist")
                onClicked: ApplicationWindow.window.newPlaylist([], "", true)
            }
            RoundIcon {
                iconName: "shuffle"
                visible: !grid.zoomShown && !grid.selecting
                Accessible.name: qsTr("Shuffle")
                onClicked: {
                    const urls = PlaylistController.allUrls()
                    if (urls.length === 0)
                        return
                    ApplicationWindow.window.setPlayingFrom("library")
                    PlayerController.shuffle = true
                    PlayerController.playTrack(urls, Math.floor(Math.random() * urls.length))
                }
            }
        }
        PhoneSearchField {
            Layout.fillWidth: true
            Layout.bottomMargin: 8
            onTextChanged: grid.search = text
        }
    }

    delegate: ItemDelegate {
        id: tile

        required property int index
        readonly property var entry: grid.shown[index] || ({ id: -1, name: "" })

        width: grid.cellWidth
        height: grid.cellHeight
        padding: 6
        background: null
        readonly property bool ticked: grid.selected[entry.id] === true
        onClicked: grid.selecting ? grid.toggle(entry.id) : grid.openPlaylist(entry.id)
        onPressAndHold: {
            held = true
            grid.toggle(entry.id)
        }
        // Sinks in while held, then springs back as the hold takes; a ticked one stays a little smaller. Not
        // Favorites, which cannot be picked.
        property bool held: false
        onPressedChanged: if (!pressed) held = false
        scale: ticked ? 0.94 : pressed && !held && entry.id !== 0 ? 0.88 : 1
        Behavior on scale {
            NumberAnimation {
                duration: tile.pressed && !tile.held ? 600 : 280
                easing.type: tile.pressed && !tile.held ? Easing.OutQuad : Easing.OutBack
                easing.overshoot: 3
            }
        }

        contentItem: ColumnLayout {
            spacing: 1

            PhoneCoverMosaic {
                Layout.fillWidth: true
                Layout.preferredHeight: width
                Layout.bottomMargin: 6
                covers: tile.entry.covers || []
                favorites: tile.entry.id === 0
                opacity: grid.selecting && !tile.ticked ? 0.5 : 1
                Behavior on opacity { NumberAnimation { duration: 180 } }

                Rectangle {
                    visible: scale > 0
                    scale: tile.ticked ? 1 : 0
                    Behavior on scale { NumberAnimation { duration: 220; easing.type: Easing.OutBack } }
                    anchors.right: parent.right
                    anchors.top: parent.top
                    anchors.margins: 8
                    width: 28
                    height: 28
                    radius: 14
                    color: Theme.accent
                    IconImage {
                        anchors.centerIn: parent
                        source: "../icons/check.svg"
                        sourceSize: Qt.size(20, 20)
                        color: "black"
                    }
                }
            }
            Label {
                Layout.fillWidth: true
                text: tile.entry.name
                elide: Text.ElideRight
                font.pixelSize: 15
                font.weight: Font.DemiBold
            }
            Label {
                Layout.fillWidth: true
                text: qsTr("%1 songs").arg(tile.entry.trackCount)
                elide: Text.ElideRight
                font.pixelSize: 13
                color: Theme.muted
            }
            Item { Layout.fillHeight: true }
        }
    }

    Dialog { // sync deletes them on the computer too
        id: confirm

        parent: Overlay.overlay
        anchors.centerIn: parent
        width: Math.min(parent.width - 48, 380)
        modal: true
        Overlay.modal: Rectangle { color: Qt.rgba(0, 0, 0, 0.6); Behavior on opacity { NumberAnimation { duration: 200 } } } // dims (Material's dark theme lightens)
        title: grid.picked.length === 1 ? qsTr("Delete playlist?") : qsTr("Delete %1 playlists?").arg(grid.picked.length)
        standardButtons: Dialog.Cancel | Dialog.Ok
        onAccepted: {
            const picked = grid.picked // the delete refreshes the list
            grid.selected = {}
            PlaylistController.deletePlaylists(picked.map(p => p.id))
            ApplicationWindow.window.showToast(picked.length === 1 ? qsTr("Deleted %1").arg(picked[0].name)
                                                                   : qsTr("Deleted %1 playlists").arg(picked.length),
                                               qsTr("Undo"), () => PlaylistController.undoDelete())
        }

        Label {
            width: parent.width
            text: grid.picked.map(p => p.name).join(", ")
            wrapMode: Text.Wrap
            maximumLineCount: 4
            elide: Text.ElideRight
            color: Theme.muted
        }
    }

    PhonePlaylistEditor { id: editor }
}
