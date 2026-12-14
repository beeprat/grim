import QtQuick
import QtQuick.Controls.Material
import QtQuick.Controls.impl // IconImage
import QtQuick.Layouts
import MusicPlayer

// Full-screen song list to tick, with search: makes a playlist (name on top) or adds to the open one, whose
// songs are ticked and locked. The phone's NewPlaylistWindow. The done button sits on top, clear of the keyboard.
Popup {
    id: picker

    property bool adding: false // true: into the open playlist, false: a new one
    property bool openAfter: false // show the new playlist once made
    property var addTo: 0
    property var existing: ({}) // the open playlist's songs: url string -> true
    property var selected: ({}) // url string -> url, in the order they were ticked
    readonly property int selectedCount: Object.keys(selected).length

    signal created(var playlistId)

    function openNew(fileUrls, name, showAfter) {
        adding = false
        openAfter = showAfter
        existing = {}
        start(fileUrls, name)
    }
    function openToAdd() {
        adding = true
        addTo = PlaylistController.currentId
        const songs = {}
        for (const url of PlaylistController.currentUrls())
            songs[url.toString()] = true
        existing = songs
        start([], "")
    }
    function start(fileUrls, name) {
        const ticked = {}
        for (const url of fileUrls)
            ticked[url.toString()] = url
        selected = ticked
        nameField.text = name
        searchField.text = ""
        LibraryController.pickerTracks.setFilter("")
        open()
        songs.positionViewAtBeginning()
    }
    function toggle(url) {
        const next = Object.assign({}, selected)
        if (next[url.toString()] !== undefined)
            delete next[url.toString()]
        else
            next[url.toString()] = url
        selected = next
    }
    // Sync matches playlists by name, so a taken one gets a number.
    function freeName(wanted) {
        const names = PlaylistController.playlists.map(p => p.name.toLowerCase())
        let name = wanted
        for (let n = 2; names.includes(name.toLowerCase()); ++n)
            name = wanted + " " + n
        return name
    }
    function done() {
        Qt.inputMethod.commit()
        const urls = Object.values(selected)
        if (adding) {
            PlaylistController.addTracks(addTo, urls)
            close()
            return
        }
        const before = PlaylistController.currentId
        const id = PlaylistController.createPlaylist(freeName(nameField.text.trim() || qsTr("New playlist")), urls)
        if (id <= 0)
            return
        close()
        if (openAfter)
            created(id)
        else
            PlaylistController.currentId = before // a playlist page open underneath stays on its own
    }

    modal: true
    readonly property int exitMs: 220
    // Dims (Material's dark theme lightens) and lights up with the slide: Qt sets the overlay's own opacity (1 at
    // open, 0 the moment closing starts), so the binding sits on an inner rectangle, and the 0 waits out the slide.
    Overlay.modal: Item {
        id: dim
        Behavior on opacity {
            enabled: dim.opacity > 0.5 // only the close: at open the inner binding does the fade
            SequentialAnimation { PauseAnimation { duration: picker.exitMs } NumberAnimation { duration: 0 } }
        }
        Rectangle {
            anchors.fill: parent
            color: Qt.rgba(0, 0, 0, 0.6)
            opacity: picker.height > 0 ? Math.max(0, 1 - picker.y / picker.height) : 0
        }
    }
    focus: true
    padding: 0
    closePolicy: Popup.CloseOnEscape
    background: Rectangle { color: Theme.window }
    enter: Transition { NumberAnimation { property: "y"; from: picker.height; to: 0; duration: 320; easing.type: Easing.OutCubic } }
    exit: Transition { NumberAnimation { property: "y"; to: picker.height; duration: picker.exitMs; easing.type: Easing.InCubic } }
    // The keyboard and the covers wait for the slide: opening with it they made it stutter.
    onOpened: if (!adding) nameField.forceActiveFocus()
    signal dropKeyboard()
    onAboutToHide: dropKeyboard()
    onClosed: {
        LibraryController.pickerTracks.setFilter("")
        hideKeyboard.restart()
    }
    Timer { // as in PhonePlaylistEditor: closing hands focus back to a text field, which kept the keyboard up
        id: hideKeyboard
        interval: 150
        onTriggered: picker.dropKeyboard()
    }

    contentItem: ColumnLayout {
        spacing: 10

        RowLayout {
            Layout.fillWidth: true
            Layout.topMargin: 10
            Layout.leftMargin: 8
            Layout.rightMargin: 12

            IconButton {
                iconName: "close"
                tip: qsTr("Cancel")
                iconSize: 24
                onClicked: picker.close()
            }
            Label {
                Layout.fillWidth: true
                text: picker.adding ? qsTr("Add songs") : qsTr("New playlist")
                font.pixelSize: 22
                font.bold: true
                elide: Text.ElideRight
            }
            Button {
                flat: true
                Material.foreground: Theme.accent
                font.pixelSize: 17
                font.capitalization: Font.MixedCase
                enabled: !picker.adding || picker.selectedCount > 0
                text: (picker.adding ? qsTr("Add") : qsTr("Create"))
                      + (picker.selectedCount > 0 ? " (" + picker.selectedCount + ")" : "")
                onClicked: picker.done()
            }
        }
        TextField {
            id: nameField

            Layout.fillWidth: true
            Layout.leftMargin: 16
            Layout.rightMargin: 16
            visible: !picker.adding
            placeholderText: qsTr("Playlist name")
            onAccepted: focus = false // on to the songs
        }
        PhoneSearchField {
            id: searchField

            Layout.fillWidth: true
            Layout.leftMargin: 16
            Layout.rightMargin: 16
            library: false
            onTextChanged: LibraryController.pickerTracks.setFilter(text)
        }
        ListView {
            id: songs

            Layout.fillWidth: true
            Layout.fillHeight: true
            clip: true
            currentIndex: -1
            reuseItems: true
            cacheBuffer: 64 * 8
            // Covers wait while the page slides in or the list flies by: loading each one passed made it lag.
            readonly property bool busy: !picker.opened || Math.abs(verticalVelocity) > 3000
            onDragStarted: Qt.inputMethod.hide() // it covers the last rows
            model: LibraryController.pickerTracks

            delegate: ItemDelegate {
                id: row

                required property string title
                required property string artist
                required property url url
                required property string coverUrl
                readonly property bool added: picker.existing[url.toString()] === true
                readonly property bool ticked: added || picker.selected[url.toString()] !== undefined

                property string cover // coverUrl once it may load
                function loadCover() {
                    if (!songs.busy)
                        cover = coverUrl
                }
                Component.onCompleted: loadCover()
                ListView.onPooled: cover = ""
                ListView.onReused: loadCover()
                Connections {
                    target: songs
                    function onBusyChanged() { row.loadCover() }
                }

                width: songs.width
                height: 64
                leftPadding: 20
                rightPadding: 20
                enabled: !added
                opacity: added ? 0.5 : 1
                focusPolicy: Qt.NoFocus // ticking keeps the search's keyboard as it was
                Accessible.checkable: true
                Accessible.checked: ticked
                onClicked: picker.toggle(url)

                contentItem: RowLayout {
                    spacing: 14
                    Rectangle { // not CoverArt: its rounding mask is two off-screen passes per row
                        Layout.preferredWidth: 46
                        Layout.preferredHeight: 46
                        color: Theme.subtle
                        Image {
                            anchors.fill: parent
                            source: row.cover
                            sourceSize: Qt.size(46 * Screen.devicePixelRatio, 46 * Screen.devicePixelRatio)
                            fillMode: Image.PreserveAspectCrop
                            asynchronous: true
                        }
                        Rectangle { // rounds the corners by covering them in the page's color
                            anchors.fill: parent
                            anchors.margins: -4
                            radius: 12
                            color: "transparent"
                            border.width: 4
                            border.color: Theme.window
                        }
                    }
                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: 1
                        Label { Layout.fillWidth: true; text: row.title; elide: Text.ElideRight; font.pixelSize: 16 }
                        Label { Layout.fillWidth: true; text: row.artist; elide: Text.ElideRight; color: Theme.muted; font.pixelSize: 13 }
                    }
                    IconImage {
                        source: "../icons/" + (row.ticked ? "check" : "add") + ".svg"
                        sourceSize: Qt.size(24, 24)
                        color: row.ticked ? Theme.accent : Theme.muted
                    }
                }
            }

            // Rows fade out at both ends. Painted over in the page's color, not EdgeFade: its mask redraws the
            // whole list off screen every frame.
            component Fade: Rectangle {
                id: fade

                property color from
                property color to
                parent: songs
                z: 2
                width: songs.width
                height: 56
                gradient: Gradient {
                    GradientStop { position: 0; color: fade.from }
                    GradientStop { position: 1; color: fade.to }
                }
                Behavior on opacity { NumberAnimation { duration: 150 } }
            }
            Fade {
                from: Theme.window
                to: Qt.alpha(Theme.window, 0)
                opacity: songs.atYBeginning ? 0 : 1
            }
            Fade {
                y: songs.height - height
                from: Qt.alpha(Theme.window, 0)
                to: Theme.window
                opacity: songs.atYEnd ? 0 : 1
            }

            Label {
                anchors.centerIn: parent
                visible: songs.count === 0
                text: qsTr("No tracks match")
                color: Theme.muted
            }
        }
    }
}
