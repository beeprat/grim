import QtQuick
import QtQuick.Controls.Material
import QtQuick.Controls.impl // IconImage
import QtQuick.Effects
import QtQuick.Layouts
import QtCore
import MusicPlayer

// Album or playlist: back button, centered rounded cover, name, artist in the accent color, genre and
// year, Play and Shuffle side by side, then the numbered songs with lines between them. "Select" in a song's
// menu starts a selection: taps pick more, the bar at the top opens the menu for all of them.
ListView {
    id: list

    property string heading
    property string subheading
    property string cover
    property var tracks: []
    property int year: 0 // set for albums; with it the genre line shows
    property real rating: 0 // albums: average stars of the rated songs, 0 = none

    readonly property string details: {
        const parts = []
        if (tracks.length > 0 && tracks[0].genre)
            parts.push(tracks[0].genre)
        if (year > 0)
            parts.push(year)
        const text = year > 0 ? parts.join(" · ").toUpperCase() : ""
        if (rating <= 0)
            return text
        const stars = "★ " + rating.toFixed(1)
        return text !== "" ? text + " · " + stars : stars
    }

    property url highlightUrl // a song to point out (opened from Listening): tinted, scrolled to
    property bool artistLink: false // album pages: the artist name opens the artist
    property string source // "album", "playlist" or "library": now playing's "Playing from"
    property bool albumsButton: false // the Tracks tab: a button back to the album grid
    property bool editable: false // playlists: hold the cover to change the picture, tap the name to rename
    property var moreBy: [] // albums: the artist's other albums (AlbumsModel.albumsBy), a row at the end
    signal editPicture()
    signal editName()
    signal addSongs()
    signal openAlbum(int row)
    signal back()
    signal openArtist(string name)
    signal showAlbums()

    property var selected: ({}) // song URL as text -> its URL
    readonly property var picked: Object.values(selected)
    readonly property bool selecting: picked.length > 0
    function canSelect(url) { return tracks.some(t => t.url.toString() === url.toString()) }
    function toggle(url) {
        const next = Object.assign({}, selected)
        if (next[url.toString()])
            delete next[url.toString()]
        else
            next[url.toString()] = url
        selected = next
    }
    function cancelSelect() { selected = {} } // also Android Back
    StackView.onDeactivated: cancelSelect()

    Component.onCompleted: {
        if (albumsButton)
            LibraryController.tracks.sortOrder = trackSort.order
        pointOut(highlightUrl)
    }
    // Tints a song for a second and scrolls to it.
    function pointOut(url) {
        highlightUrl = url
        const at = tracks.findIndex(t => t.url.toString() === highlightUrl.toString()) // `url` may be spelled otherwise
        if (at >= 0)
            Qt.callLater(() => list.positionViewAtIndex(at, ListView.Center))
        unhighlight.restart()
    }
    Timer { id: unhighlight; interval: 1000; onTriggered: list.highlightUrl = "" }

    // Own copy: a kept tab page is off the window while hidden, where ApplicationWindow.window is null.
    function formatMs(ms) {
        const s = Math.floor(ms / 1000)
        return Math.floor(s / 60) + ":" + String(s % 60).padStart(2, "0")
    }

    function urls() {
        return tracks.map(t => t.url)
    }

    function play(index, shuffle) {
        ApplicationWindow.window.setPlayingFrom(source, source === "library" ? "" : heading)
        PlayerController.shuffle = shuffle
        PlayerController.playTrack(urls(), index)
    }

    clip: false // the window fades the page out above the player and tabs
    // Tracks tab: the songs model itself (same rows as `tracks`). A new array as the model makes the first
    // song current, and it takes the focus from the search: each typed letter closed the keyboard.
    model: albumsButton ? LibraryController.tracks : tracks
    currentIndex: -1
    boundsBehavior: Flickable.DragOverBounds
    boundsMovement: Flickable.StopAtBounds // the page stays put; a pull down at the top still goes back
    // Pulled down past the top and let go: close the page (as swiping right does).
    onDragEnded: if (verticalOvershoot < -120 && StackView.index > 0) back()
    footer: ColumnLayout { // albums: "More by <artist>", a sideways row of their other albums
        width: list.width
        spacing: 10

        Label {
            visible: list.moreBy.length > 0
            Layout.topMargin: 28
            Layout.leftMargin: 20
            Layout.rightMargin: 20
            Layout.fillWidth: true
            text: qsTr("More by %1").arg(list.subheading)
            font.pixelSize: 20
            font.bold: true
            elide: Text.ElideRight
        }
        ListView {
            visible: list.moreBy.length > 0
            Layout.fillWidth: true
            Layout.preferredHeight: 150 + 64 // cover, title and year
            orientation: ListView.Horizontal
            leftMargin: 20
            rightMargin: 8 // and the last tile's own 12
            clip: true
            model: list.moreBy
            delegate: ItemDelegate {
                id: other

                required property var modelData
                readonly property int albumRow: LibraryController.albums.rowForTrack(modelData.url)

                width: 150 + 12 // the gap is part of the tile, or a drag starting on it goes back
                height: 150 + 64
                padding: 0
                rightPadding: 12
                background: null
                // The page's swipe-right-to-go-back would take the sideways drag: hold it off from the press on. A
                // PointHandler on the row never hears of it, as the tile takes the touch.
                onPressedChanged: list.moreByTouched = pressed
                onClicked: list.openAlbum(albumRow)
                onPressAndHold: ApplicationWindow.window.albumMenu(albumRow)

                contentItem: ColumnLayout {
                    spacing: 2
                    CoverArt {
                        Layout.preferredWidth: 150
                        Layout.preferredHeight: 150
                        Layout.bottomMargin: 4
                        source: other.modelData.coverUrl
                    }
                    Label {
                        Layout.fillWidth: true
                        text: other.modelData.title
                        elide: Text.ElideRight
                        font.pixelSize: 14
                        font.weight: Font.DemiBold
                    }
                    Label {
                        Layout.fillWidth: true
                        text: other.modelData.year > 0 ? other.modelData.year : ""
                        color: Theme.muted
                        font.pixelSize: 12
                    }
                }
            }
        }
        Item { Layout.preferredHeight: 24 }
    }

    // Tracks tab: the songs model filters (search) and sorts them itself.
    Connections {
        target: LibraryController.tracks
        enabled: list.albumsButton
        function onModelReset() { list.showLibrary() }
    }
    function showLibrary() {
        list.tracks = LibraryController.tracksFor(LibraryController.tracks.urls())
    }
    Settings {
        id: trackSort

        category: "phone"
        property int order: AlbumsModel.ByArtist
    }

    CoverGlow { // album pages: the cover's color glowing from behind the cover, out into black
        parent: list // not the scrolling content
        anchors.fill: parent
        z: -1
        visible: list.cover !== ""
        source: list.cover
        // the cover's middle, scrolling away with it
        center: Qt.point(list.width / 2, 60 + list.width * 0.34 - (list.contentY - list.originY))
    }

    Rectangle { // the selection's bar: over the list, as its header scrolls away
        parent: list
        z: 2
        visible: list.selecting
        width: list.width
        height: 62
        color: Theme.card

        MouseArea { anchors.fill: parent } // no taps through to what it covers
        RowLayout {
            anchors.fill: parent
            anchors.leftMargin: 16
            anchors.rightMargin: 16
            spacing: 14

            RoundIcon {
                iconName: "close"
                Accessible.name: qsTr("Cancel")
                onClicked: list.cancelSelect()
            }
            Label {
                Layout.fillWidth: true
                text: qsTr("%1 selected").arg(list.picked.length)
                font.pixelSize: 22
                font.bold: true
                elide: Text.ElideRight
            }
            RoundIcon {
                iconName: "more"
                Accessible.name: qsTr("More")
                onClicked: ApplicationWindow.window.openSelectionMenu(list.picked)
            }
        }
    }

    property bool moreByTouched: false
    DragHandler { // swipe right: back
        enabled: !list.moreByTouched && !ApplicationWindow.window?.covered // not through a popup on top
        target: null
        yAxis.enabled: false
        onActiveChanged: if (!active && centroid.scenePosition.x - centroid.scenePressPosition.x > 100) list.back()
    }

    component Pill: RoundButton {
        Layout.fillWidth: true
        Layout.preferredWidth: 1
        Layout.preferredHeight: 56
        radius: 16
        font.pixelSize: 18
        font.bold: true
        font.capitalization: Font.MixedCase
        icon.width: 22
        icon.height: 22
        icon.color: Theme.accent
        Material.foreground: Theme.accent
        Material.background: Qt.rgba(1, 1, 1, 0.09)
        Material.elevation: 0
        enabled: list.tracks.length > 0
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

    header: ColumnLayout {
        width: list.width
        spacing: 0

        ColumnLayout { // Tracks tab: the Albums tab's header (title, view, play, shuffle, search), no zoom
            visible: list.albumsButton
            Layout.fillWidth: true
            Layout.leftMargin: 16
            Layout.rightMargin: 16
            Layout.bottomMargin: 16
            spacing: 16

            RowLayout {
                Layout.fillWidth: true
                Layout.topMargin: 10

                Label {
                    Layout.fillWidth: true
                    text: list.heading
                    font.pixelSize: 34
                    font.bold: true
                }
                RoundIcon {
                    iconName: "library"
                    Accessible.name: qsTr("Albums")
                    onClicked: list.showAlbums()
                }
                RoundIcon {
                    iconName: "play"
                    Accessible.name: qsTr("Play")
                    enabled: list.tracks.length > 0
                    onClicked: list.play(0, false)
                }
                RoundIcon {
                    iconName: "shuffle"
                    Accessible.name: qsTr("Shuffle")
                    enabled: list.tracks.length > 0
                    onClicked: list.play(Math.floor(Math.random() * list.tracks.length), true)
                }
            }
            RowLayout {
                spacing: 8
                PhoneSearchField {
                    opener: true
                    Layout.fillWidth: true
                }
                PhoneSortButton {
                    order: trackSort.order
                    onPicked: order => {
                        trackSort.order = order
                        LibraryController.tracks.sortOrder = order
                    }
                }
            }
        }

        RowLayout {
            visible: !list.albumsButton
            Layout.fillWidth: true
            Layout.leftMargin: 8
            Layout.rightMargin: 8
            Layout.topMargin: 6

            RoundButton {
                visible: list.StackView.index > 0 // a tab's own page (Tracks, Favorites) has nothing to go back to
                flat: true
                Accessible.name: qsTr("Back")
                icon.source: "../icons/back.svg"
                icon.width: 24
                icon.height: 24
                icon.color: Theme.accent
                onClicked: list.back()
            }
            Item { Layout.fillWidth: true; Layout.preferredHeight: 48 }
            RoundIcon {
                visible: list.editable
                iconName: "add"
                Accessible.name: qsTr("Add songs")
                onClicked: list.addSongs()
            }
        }

        Item { // cover with rounded corners (clip alone ignores the radius)
            Layout.alignment: Qt.AlignHCenter
            Layout.preferredWidth: list.width * 0.68
            Layout.preferredHeight: list.width * 0.68
            visible: list.cover !== "" || list.editable
            TapHandler {
                enabled: list.editable
                onLongPressed: list.editPicture()
            }
            layer.enabled: true // a soft shadow under the rounded cover, for depth
            layer.effect: MultiEffect {
                shadowEnabled: true
                shadowColor: "black"
                shadowOpacity: 0.55
                shadowBlur: 1
                shadowVerticalOffset: 8
            }

            CoverArt {
                id: albumCover

                anchors.fill: parent
                source: list.cover
                visible: false
                layer.enabled: true
            }
            Rectangle {
                id: albumMask

                anchors.fill: parent
                radius: 12
                visible: false
                layer.enabled: true
            }
            MultiEffect {
                anchors.fill: parent
                source: albumCover
                maskEnabled: true
                maskSource: albumMask
            }
        }

        Label {
            Layout.fillWidth: true
            Layout.topMargin: 18
            Layout.leftMargin: 24
            Layout.rightMargin: 24
            horizontalAlignment: Text.AlignHCenter
            visible: !list.albumsButton // the Tracks tab has its own big title
            text: list.heading
            font.pixelSize: 22
            font.bold: true
            wrapMode: Text.Wrap
            maximumLineCount: 2
            elide: Text.ElideRight
            TapHandler {
                enabled: list.editable
                onTapped: list.editName()
            }
        }
        Label {
            Layout.fillWidth: true
            Layout.leftMargin: 24
            Layout.rightMargin: 24
            horizontalAlignment: Text.AlignHCenter
            text: list.subheading
            color: Theme.accent
            font.pixelSize: 20
            elide: Text.ElideRight
            visible: text !== ""
            TapHandler {
                enabled: list.artistLink
                onTapped: list.openArtist(list.subheading)
            }
        }
        Label {
            Layout.fillWidth: true
            Layout.topMargin: 4
            horizontalAlignment: Text.AlignHCenter
            text: list.details
            color: Theme.muted
            font.pixelSize: 12
            font.bold: true
            font.letterSpacing: 1
            visible: text !== ""
        }

        RowLayout {
            visible: !list.albumsButton
            Layout.fillWidth: true
            Layout.margins: 16
            Layout.topMargin: 18
            spacing: 16

            Pill { // an empty playlist has nothing to play yet
                visible: list.editable && list.tracks.length === 0
                enabled: true
                text: qsTr("Add songs")
                icon.source: "../icons/add.svg"
                onClicked: list.addSongs()
            }
            Pill {
                visible: !list.editable || list.tracks.length > 0
                text: qsTr("Play")
                icon.source: "../icons/play.svg"
                onClicked: list.play(0, false)
            }
            Pill {
                visible: !list.editable || list.tracks.length > 0
                text: qsTr("Shuffle")
                icon.source: "../icons/shuffle.svg"
                onClicked: list.play(Math.floor(Math.random() * list.tracks.length), true)
            }
        }
    }

    delegate: ItemDelegate {
        id: row

        required property var modelData
        required property int index
        // Under the title: on albums the composer (else the artist), with a guest artist (not the album's) first;
        // elsewhere the artist.
        readonly property bool guest: modelData.artist !== "" && modelData.artist !== list.subheading
        readonly property string byline: list.source !== "album" ? modelData.artist
                                         : [guest ? modelData.artist : "",
                                            modelData.composer || (guest ? "" : modelData.artist)]
                                           .filter(t => t !== "").join("  ·  ")
        readonly property bool showArtist: byline !== ""

        width: list.width
        height: showArtist ? 72 : 58
        leftPadding: 20
        rightPadding: 20
        readonly property bool ticked: list.selected[modelData.url.toString()] !== undefined
        onClicked: list.selecting ? list.toggle(modelData.url) : list.play(index, PlayerController.shuffle)
        onPressAndHold: list.selecting ? list.toggle(modelData.url) : ApplicationWindow.window.openTrackMenu([modelData.url], modelData.title, modelData.artist)
        onPressedChanged: {
            if (pressed) {
                pressFade.stop()
                pressGlow.opacity = 1
            } else {
                pressFade.restart()
            }
        }
        background: Rectangle {
            color: row.ticked || row.modelData.url.toString() === list.highlightUrl.toString()
                   ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.18) : "transparent"
            Behavior on color { ColorAnimation { duration: 400 } }

            // Lights up at once on touch and always fades out: bound to `pressed`, a quick tap was over before it showed.
            Rectangle {
                id: pressGlow

                anchors.fill: parent
                color: Qt.rgba(1, 1, 1, 0.12)
                opacity: 0
                NumberAnimation on opacity { id: pressFade; running: false; to: 0; duration: 450; easing.type: Easing.OutQuad }
            }
        }

        Rectangle { // line above each song
            x: 20
            width: parent.width - 40
            height: 1
            color: Qt.rgba(1, 1, 1, 0.1)
        }

        contentItem: RowLayout {
            spacing: 16
            Item {
                readonly property bool current: PlayerController.url.toString() === row.modelData.url.toString()

                Layout.preferredWidth: 22
                Layout.preferredHeight: 22
                Label {
                    anchors.centerIn: parent // centered like the playing indicator that replaces it
                    visible: !parent.current && !row.ticked
                    text: row.index + 1
                    color: Theme.muted
                    font.pixelSize: 16
                }
                PlayingIndicator {
                    anchors.fill: parent
                    visible: parent.current && !row.ticked
                }
                IconImage {
                    anchors.fill: parent
                    visible: row.ticked
                    source: "../icons/check.svg"
                    sourceSize: Qt.size(22, 22)
                    color: Theme.accent
                }
            }
            ColumnLayout {
                Layout.fillWidth: true
                spacing: 0
                Label {
                    Layout.fillWidth: true
                    text: row.modelData.title
                    elide: Text.ElideRight
                    font.pixelSize: 18
                    color: PlayerController.url.toString() === row.modelData.url.toString() ? Theme.accent : "white"
                }
                Label {
                    Layout.fillWidth: true
                    text: row.byline
                    elide: Text.ElideRight
                    color: Theme.muted
                    font.pixelSize: 16
                    visible: row.showArtist
                }
            }
            Label {
                text: list.formatMs(row.modelData.durationMs)
                color: Theme.muted
                font.pixelSize: 17
            }
        }
    }
}
