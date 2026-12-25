import QtQuick
import QtQuick.Controls.Material
import QtQuick.Controls.impl // IconImage
import QtQuick.Layouts
import MusicPlayer

// Search page: the field stays on top. Empty, it lists what was opened from here lately; typing finds artists,
// songs and albums (LibraryController.search). Tapping a result opens it, the arrow plays it.
ListView {
    id: page

    property string recents: "[]" // JSON [{kind, title, artist, url}], newest first; kept by PhoneMain
    signal recentsEdited(string json)
    signal openAlbum(int row, url highlight)
    signal openArtist(string name)
    signal openSongs(string heading, var tracks)
    signal back()

    property string query
    // again after a scan, and as lyrics are read
    readonly property var found: LibraryController.tracks.count >= 0 && LibraryController.lyricsRevision >= 0
                                 ? LibraryController.search(query) : ({})
    readonly property var recent: {
        try {
            return JSON.parse(recents)
        } catch (e) {
            return []
        }
    }
    readonly property int shownSongs: 5

    function same(a, b) { return a.kind === b.kind && (a.kind === "artist" ? a.title === b.title : a.url === b.url) }
    function remember(entry) {
        const kept = { kind: entry.kind, title: entry.title, artist: entry.artist || "", url: entry.url.toString() }
        recentsEdited(JSON.stringify([kept].concat(recent.filter(r => !same(r, kept))).slice(0, 20)))
    }
    function forget(entry) { recentsEdited(JSON.stringify(recent.filter(r => !same(r, entry)))) }

    // The album holding this song, or -1; a genre picked on the Albums tab must not hide it.
    function albumRow(url) {
        const row = LibraryController.albums.rowForTrack(url)
        if (row >= 0)
            return row
        LibraryController.genreFilter = ""
        LibraryController.artistFilter = ""
        return LibraryController.albums.rowForTrack(url)
    }
    function open(entry, play) {
        const row = albumRow(entry.url)
        if (row < 0) { // deleted since
            forget(entry)
            ApplicationWindow.window.showToast(qsTr("No longer in the library"))
            return
        }
        remember(entry)
        if (!play)
            return entry.kind === "artist" ? openArtist(entry.title) : openAlbum(row, entry.kind === "song" ? entry.url : "")
        const urls = LibraryController.albums.urlsOf(row)
        ApplicationWindow.window.setPlayingFrom("album", LibraryController.albums.albumInfo(row).title)
        PlayerController.playTrack(urls, entry.kind === "song"
                                   ? Math.max(0, urls.findIndex(u => u.toString() === entry.url.toString())) : 0)
    }

    // The list's own model only counts the rows. A new array as the model resets the list, which takes the focus from
    // the field for a moment: the keyboard lost its connection and nothing after the first letter arrived.
    model: ListModel { id: slots }
    onRowsChanged: {
        while (slots.count > rows.length)
            slots.remove(slots.count - 1)
        while (slots.count < rows.length)
            slots.append({ used: true })
    }
    onQueryChanged: Qt.callLater(positionViewAtBeginning)
    readonly property var rows: {
        const rows = []
        const section = (heading, action, entries, kind) => {
            if (entries.length > 0)
                rows.push({ heading: heading, action: action })
            for (const e of entries)
                rows.push(Object.assign({ kind: kind }, e))
        }
        if (query.trim() === "") {
            section(qsTr("Recent"), "clear", recent)
            return rows
        }
        section(qsTr("Artists"), "", found.artists.slice(0, 5), "artist")
        section(qsTr("Songs"), found.songs.length > shownSongs ? "songs" : "", found.songs.slice(0, shownSongs), "song")
        section(qsTr("Albums"), "", found.albums, "album")
        return rows
    }
    currentIndex: -1
    boundsBehavior: Flickable.StopAtBounds
    onMovementStarted: Qt.inputMethod.hide()
    footer: Item { height: 24 }

    DragHandler { // swipe right: back
        enabled: page.StackView.index > 0 && !ApplicationWindow.window?.covered
        target: null
        yAxis.enabled: false
        onActiveChanged: if (!active && centroid.scenePosition.x - centroid.scenePressPosition.x > 100) page.back()
    }

    Label { // nothing to list
        parent: page
        anchors.horizontalCenter: parent.horizontalCenter
        y: 180
        width: parent.width - 64
        visible: page.count === 0
        horizontalAlignment: Text.AlignHCenter
        wrapMode: Text.Wrap
        text: page.query.trim() === "" ? qsTr("Search your library") : qsTr("Nothing matches \"%1\"").arg(page.query)
        color: Theme.muted
        font.pixelSize: 18
    }

    headerPositioning: ListView.OverlayHeader
    header: Rectangle {
        z: 2
        width: page.width
        height: lyricsState.visible ? 104 : 82
        color: Theme.window

        Timer {
            id: lyricsHold

            interval: 800
        }
        Connections {
            target: page
            function onQueryChanged() { lyricsHold.restart() }
        }

        Label {
            id: lyricsState

            anchors.bottom: parent.bottom
            anchors.bottomMargin: 4
            x: 20
            // Lyrics read before are searched at once: held a moment so it can be seen.
            readonly property bool searching: lyricsHold.running || LibraryController.lyricsScanning
            readonly property int matches: (page.found.songs || []).filter(s => s.preview).length

            visible: LibraryController.isLyricsQuery(page.query)
            text: searching ? qsTr("Searching lyrics…")
                            : matches > 0 ? qsTr("%1 by lyrics").arg(matches) : qsTr("No lyrics match")
            color: Theme.accent
            font.pixelSize: 13
        }

        RowLayout {
            anchors.fill: parent
            anchors.bottomMargin: lyricsState.visible ? 22 : 0
            anchors.leftMargin: back.visible ? 8 : 16
            anchors.rightMargin: 16
            spacing: 4

            RoundButton {
                id: back

                visible: page.StackView.index > 0 // the Search tab has nothing to go back to
                flat: true
                Accessible.name: qsTr("Back")
                icon.source: "../icons/back.svg"
                icon.width: 24
                icon.height: 24
                icon.color: Theme.accent
                onClicked: page.back()
            }
            PhoneSearchField {
                id: field

                Layout.fillWidth: true
                onTextChanged: page.query = text
                Connections { // straight to typing, but not when coming back from a result
                    target: page.StackView
                    function onActivated() { if (field.text === "") field.forceActiveFocus() }
                }
            }
        }
    }

    delegate: ItemDelegate {
        id: row

        required property int index
        readonly property var entry: page.rows[index] || ({})
        readonly property bool isHeading: entry.heading !== undefined
        readonly property bool isRecent: !isHeading && page.query.trim() === ""

        width: page.width
        height: isHeading ? 58 : entry.preview ? 86 : 68
        leftPadding: 20
        rightPadding: isHeading ? 12 : 8
        background: Rectangle { color: Qt.rgba(1, 1, 1, row.pressed && !row.isHeading ? 0.08 : 0) }
        onClicked: if (!isHeading) page.open(entry, false)
        onPressAndHold: {
            if (entry.kind === "song")
                ApplicationWindow.window.openTrackMenu([entry.url], entry.title, entry.artist)
            else if (entry.kind === "album")
                ApplicationWindow.window.albumMenu(page.albumRow(entry.url))
        }

        contentItem: RowLayout {
            spacing: 14

            Label {
                visible: row.isHeading
                Layout.fillWidth: true
                Layout.topMargin: 14
                text: row.entry.heading || ""
                font.pixelSize: 21
                font.bold: true
            }
            Button {
                visible: row.isHeading && row.entry.action !== ""
                Layout.topMargin: 14
                Layout.preferredHeight: 36 // no taller than a heading alone, or it moves the text down
                flat: true
                font.capitalization: Font.MixedCase
                font.pixelSize: 15
                Material.foreground: Theme.accent
                text: row.entry.action === "clear" ? qsTr("Clear") : qsTr("Show all %1").arg((page.found.songs || []).length)
                onClicked: row.entry.action === "clear" ? page.recentsEdited("[]")
                                                            : page.openSongs(page.query.trim(), page.found.songs)
            }

            CoverArt {
                visible: !row.isHeading
                Layout.preferredWidth: 50
                Layout.preferredHeight: 50
                radius: row.entry.kind === "artist" ? 25 : 8
                // a recent one keeps no picture address: it changes when the cover does
                source: !row.entry.url ? "" : row.entry.coverUrl || LibraryController.tracksFor([row.entry.url])[0].coverUrl
            }
            ColumnLayout {
                visible: !row.isHeading
                Layout.fillWidth: true
                spacing: 0
                Label {
                    Layout.fillWidth: true
                    text: row.entry.title || ""
                    elide: Text.ElideRight
                    font.pixelSize: 17
                }
                Label {
                    readonly property string kind: row.entry.kind === "artist" ? qsTr("Artist")
                                                   : row.entry.kind === "album" ? qsTr("Album") : qsTr("Song")

                    Layout.fillWidth: true
                    text: row.entry.artist ? kind + " · " + row.entry.artist : kind
                    elide: Text.ElideRight
                    color: Theme.muted
                    font.pixelSize: 14
                }
                Label { // the matched lyrics line
                    Layout.fillWidth: true
                    visible: !!row.entry.preview
                    text: row.entry.preview || ""
                    textFormat: Text.StyledText
                    elide: Text.ElideRight
                    font.pixelSize: 14
                    font.italic: true
                }
            }
            RoundButton {
                visible: !row.isHeading && (row.isRecent || row.entry.kind !== "artist")
                flat: true
                focusPolicy: Qt.NoFocus
                Accessible.name: row.isRecent ? qsTr("Remove") : qsTr("Play")
                icon.source: row.isRecent ? "../icons/close.svg" : "../icons/play.svg"
                icon.width: row.isRecent ? 18 : 24
                icon.height: row.isRecent ? 18 : 24
                icon.color: row.isRecent ? Theme.muted : Theme.accent
                onClicked: row.isRecent ? page.forget(row.entry) : page.open(row.entry, true)
            }
        }
    }
}
