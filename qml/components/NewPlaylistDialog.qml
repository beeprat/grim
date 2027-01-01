import QtQuick
import QtQuick.Layouts
import QtQuick.Controls.Material
import MusicPlayer

// Making a playlist, over the player: a name, and every library track to tick, with search.
// Also adds songs to an existing playlist (openToAdd): no name, and its songs are ticked and locked.
Popup {
    id: window

    property real titleHeight: 0 // the title bar: left undimmed, since its buttons still work
    // Ticked tracks in the order they were ticked: url string -> url.
    property var selected: ({})
    property int selectedCount: 0
    property var addTo: -1 // the playlist to add to; -1 makes a new one
    property var existing: ({}) // its songs: url string -> true

    signal created(var playlistId)

    // Opens the window empty, or with some tracks already ticked (from "Add to playlist → New playlist…").
    function openWith(fileUrls) {
        addTo = -1
        existing = {}
        start(fileUrls)
        nameField.forceActiveFocus()
    }

    // Adds to the playlist that is open on the Playlists page.
    function openToAdd() {
        addTo = PlaylistController.currentId
        const songs = {}
        for (const url of PlaylistController.currentUrls())
            songs[url.toString()] = true
        existing = songs
        start([])
        searchField.forceActiveFocus()
    }

    function start(fileUrls) {
        const preselected = {}
        for (const url of fileUrls || [])
            preselected[url.toString()] = url
        selected = preselected
        selectedCount = Object.keys(preselected).length
        nameField.text = ""
        searchField.text = ""
        LibraryController.pickerTracks.setFilter("")
        open()
    }

    function toggle(url) {
        const key = url.toString()
        const next = Object.assign({}, selected)
        if (next[key] !== undefined)
            delete next[key]
        else
            next[key] = url
        selected = next
        selectedCount = Object.keys(next).length
    }

    parent: Overlay.overlay
    anchors.centerIn: parent
    width: Math.min(720, (parent.width - 32) / Theme.uiScale)
    height: Math.min(760, (parent.height - 2 * titleHeight - 32) / Theme.uiScale)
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
            anchors.topMargin: window.titleHeight
            color: Qt.rgba(0, 0, 0, 0.6)

            MouseArea {
                anchors.fill: parent
                hoverEnabled: true
                onWheel: (wheel) => wheel.accepted = true
            }
        }
    }

    contentItem: ColumnLayout {
        spacing: 12

        Label {
            text: window.addTo >= 0 ? qsTr("Add songs") : qsTr("New playlist")
            font.pixelSize: 22
            font.weight: Font.DemiBold
        }

        TextField {
            id: nameField

            Layout.fillWidth: true
            visible: window.addTo < 0
            placeholderText: qsTr("Playlist name")
            onAccepted: createButton.clicked()
        }

        TextField {
            id: searchField

            Layout.fillWidth: true
            placeholderText: qsTr("Search title, artist, album")
            onTextEdited: LibraryController.pickerTracks.setFilter(text)
        }

        Item {
            Layout.fillWidth: true
            Layout.fillHeight: true

            ListView {
                id: list

                anchors.fill: parent
                clip: true
                model: LibraryController.pickerTracks
                ScrollBar.vertical: SlimScrollBar {}
                FastWheelScroll { flickable: list }

                delegate: ItemDelegate {
                    id: row

                    required property string title
                    required property string artist
                    required property string album
                    required property url url
                    required property string coverUrl
                    required property var durationMs
                    readonly property bool added: window.existing[url.toString()] === true
                    readonly property bool ticked: added || window.selected[url.toString()] !== undefined

                    width: ListView.view.width - 12
                    height: 56
                    enabled: !added
                    onClicked: window.toggle(url)

                    background: Rectangle {
                        radius: Math.min(Theme.radius, 10)
                        color: row.ticked ? Theme.selected : row.hovered ? Theme.hover : "transparent"
                    }

                    contentItem: RowLayout {
                        spacing: 10

                        CoverArt {
                            Layout.preferredWidth: 36
                            Layout.preferredHeight: 36
                            source: row.coverUrl
                        }

                        ColumnLayout {
                            Layout.fillWidth: true
                            spacing: 0

                            Label {
                                Layout.fillWidth: true
                                text: row.title
                                elide: Text.ElideRight
                            }

                            Label {
                                Layout.fillWidth: true
                                text: [row.artist, row.album].filter(part => part !== "").join("  ·  ")
                                elide: Text.ElideRight
                                opacity: 0.6
                                font.pixelSize: 12
                            }
                        }

                        Label {
                            text: Math.floor(row.durationMs / 60000) + ":" + String(Math.floor(row.durationMs / 1000) % 60).padStart(2, "0")
                            opacity: 0.5
                            font.pixelSize: 12
                        }

                        Rectangle { // ticked or not; the whole row is the button
                            Layout.preferredWidth: 22
                            Layout.preferredHeight: 22
                            radius: 11
                            color: row.ticked ? Theme.accent : "transparent"
                            border.width: row.ticked ? 0 : 2
                            border.color: Qt.rgba(1, 1, 1, 0.3)
                            opacity: row.added ? 0.5 : 1

                            Label {
                                anchors.centerIn: parent
                                visible: row.ticked
                                text: "✓"
                                color: Theme.window
                                font.pixelSize: 13
                                font.weight: Font.Bold
                            }
                        }
                    }
                }

                Label {
                    anchors.centerIn: parent
                    visible: list.count === 0
                    text: qsTr("No tracks match")
                    opacity: 0.5
                }
            }
        }

        RowLayout {
            Layout.fillWidth: true
            spacing: 8

            Label {
                Layout.fillWidth: true
                text: window.selectedCount === 1 ? qsTr("1 track selected")
                                                 : qsTr("%1 tracks selected").arg(window.selectedCount)
                opacity: 0.7
            }

            Button {
                text: qsTr("Cancel")
                flat: true
                onClicked: window.close()
            }

            AccentButton {
                id: createButton

                text: window.addTo >= 0 ? qsTr("Add songs") : qsTr("Create playlist")
                enabled: window.addTo >= 0 ? window.selectedCount > 0 : nameField.text.trim() !== ""
                onClicked: {
                    if (!enabled)
                        return
                    if (window.addTo >= 0) {
                        PlaylistController.addTracks(window.addTo, Object.values(window.selected))
                        window.close()
                        return
                    }
                    const id = PlaylistController.createPlaylist(nameField.text, Object.values(window.selected))
                    if (id > 0) {
                        window.created(id)
                        window.close()
                    }
                }
            }
        }
    }
}
