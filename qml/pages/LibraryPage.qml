import QtCore
import QtQuick
import QtQuick.Dialogs
import QtQuick.Layouts
import QtQuick.Controls.Material
import QtQuick.Controls.impl // IconImage: a tinted SVG icon
import QtQuick.Effects
import MusicPlayer

Item {
    id: page

    // Album shown on the album page; -1 = none (browsing).
    property int openAlbum: -1

    // Leaving the album page: Escape, or the mouse's back button anywhere on this page.
    // Grid scroll position when an album was opened, to come back to the same spot.
    property real gridScroll: 0
    // Ctrl+F: the search field, text selected so typing replaces it.
    function focusSearch() {
        openAlbum = -1
        searchField.forceActiveFocus()
        searchField.selectAll()
    }

    function goBack() {
        if (openAlbum >= 0) {
            openAlbum = -1
            const y = gridScroll
            Qt.callLater(() => albumGrid.contentY = y)
        } else {
            LibraryController.artistFilter = ""
            if (tracksBeforeArtist)
                viewSettings.albums = false
            tracksBeforeArtist = false
        }
    }
    Shortcut {
        sequence: "Escape"
        enabled: page.visible && (page.openAlbum >= 0 || page.artistMode)
        // While reordering, Esc only drops the unsaved order; going back leaves the album (cancelling too).
        onActivated: page.reordering ? page.cancelReorder() : page.goBack()
    }
    TapHandler {
        acceptedButtons: Qt.BackButton
        enabled: page.openAlbum >= 0 || page.artistMode
        onTapped: page.goBack()
    }
    property string openAlbumTitle
    property string openAlbumArtist
    property string openAlbumCover
    property int openAlbumYear: 0
    property var openAlbumTracks: []
    // Album page reorder: the button turns dragging on; Done writes the new track numbers to the files.
    property bool reordering: false
    property var reorderTracks: []  // working order while reordering
    property int dragFrom: -1
    property int dropAt: -1         // the gap the dragged row lands in (0 = before the first)
    onOpenAlbumChanged: cancelReorder()
    // Leaving the album, Esc or opening another one drops the new order unless Save was clicked.
    function cancelReorder() {
        reordering = false
        dragFrom = -1
        dropAt = -1
    }
    function moveTrack(from, to) {
        if (from < 0 || to < 0 || to === from || to === from + 1)
            return
        const list = reorderTracks.slice()
        const moved = list.splice(from, 1)[0]
        list.splice(to > from ? to - 1 : to, 0, moved)
        reorderTracks = list
    }
    function finishReorder() {
        const urls = reorderTracks.map(track => track.url)
        const changed = urls.some((url, i) => url !== openAlbumTracks[i].url)
        cancelReorder()
        if (!changed)
            return
        const error = LibraryController.renumberTracks(urls)
        openAlbumOf(urls[0], false) // the album's row and track list follow the new numbers
        const window = ApplicationWindow.window
        if (error !== "") {
            window.showToast(qsTr("Could not save the order: %1").arg(error))
            return
        }
        window.showToast(qsTr("Track order saved"), qsTr("Undo"), () => {
            const undoError = LibraryController.undoTagEdit()
            if (undoError !== "")
                window.showToast(undoError)
            page.openAlbumOf(urls[0], false)
        })
    }
    // Drag position in albumFlick's view: near its top or bottom edge the page scrolls (dragScroll).
    property real dragViewY: -1
    function updateDrop() {
        const y = albumFlick.contentItem.mapToItem(albumTracks.contentItem, 0, dragViewY + albumFlick.contentY).y
        dropAt = Math.max(0, Math.min(albumTracks.count, Math.round(y / (48 + albumTracks.spacing))))
    }
    readonly property string openAlbumGenre: (openAlbumTracks.find(track => track.genre !== "") || {genre: ""}).genre
    // The artist's other albums, under the tracks.
    property var openAlbumMoreBy: []
    // Average stars of the album's rated tracks, as the grid shows in rating sort (0 = none rated).
    // Reads metaRevision so it updates when a track on the page is rated.
    readonly property real openAlbumRating: {
        if (LibraryController.metaRevision < 0)
            return 0
        let sum = 0
        let rated = 0
        for (const track of openAlbumTracks) {
            const stars = LibraryController.rating(track.url)
            if (stars > 0) {
                sum += stars
                ++rated
            }
        }
        return rated > 0 ? sum / rated : 0
    }
    property url openAlbumFirstUrl // finds the album again after a re-sort
    property int flashTrack: -1 // album page row lit up for a moment after a jump

    Timer {
        id: flashTimer

        interval: 1600
        onTriggered: page.flashTrack = -1
    }

    // The album page has only just become visible and is not laid out yet; scrolling right
    // away does nothing, so scroll to the flashing row a moment later.
    Timer {
        id: scrollToFlashTimer

        interval: 50
        onTriggered: {
            const row = page.flashTrack >= 0 ? albumTracks.itemAtIndex(page.flashTrack) : null
            if (row) {
                const y = row.mapToItem(albumColumn, 0, 0).y - albumFlick.height / 2
                albumFlick.contentY = Math.max(0, Math.min(albumFlick.contentHeight - albumFlick.height, y))
            }
        }
    }

    function sameFile(a, b) {
        const normalize = (u) => decodeURIComponent(u.toString()).toLowerCase()
        return a.toString() !== "" && normalize(a) === normalize(b)
    }

    // Shuffle everything currently shown: the visible albums' tracks, or the track list.
    function shufflePlay() {
        const urls = viewSettings.albums ? LibraryController.albums.allUrls() : LibraryController.tracks.urls()
        if (urls.length === 0)
            return
        PlayerController.shuffle = true
        PlayerController.playQueue(urls, Math.floor(Math.random() * urls.length))
    }

    function formatTime(ms) {
        const totalSeconds = Math.floor(ms / 1000)
        const seconds = totalSeconds % 60
        return Math.floor(totalSeconds / 60) + ":" + (seconds < 10 ? "0" : "") + seconds
    }

    function showAlbum(row) {
        cancelReorder()
        const info = LibraryController.albums.albumInfo(row)
        if (info.title === undefined)
            return
        if (openAlbum < 0)
            gridScroll = albumGrid.contentY
        openAlbum = row
        openAlbumTitle = info.title
        openAlbumArtist = info.artist
        openAlbumCover = info.coverUrl
        openAlbumYear = info.year
        openAlbumTracks = LibraryController.albums.tracksOf(row)
        openAlbumFirstUrl = openAlbumTracks.length > 0 ? openAlbumTracks[0].url : ""
        openAlbumMoreBy = LibraryController.albums.albumsBy(info.artist, info.title)
        LibraryController.markSeen(LibraryController.albums.urlsOf(row))
    }

    // Albums sorted by genre start as a list of genres; picking one shows its albums.
    readonly property bool genreList: viewSettings.albums && viewSettings.albumSort === AlbumsModel.ByGenre
                                      && LibraryController.genreFilter === ""
    function genreName(name) {
        return name !== "" ? name : qsTr("Unknown genre")
    }

    // Album/track subtitle: the artist, plus what the view is sorted by.
    function albumSubtitle(artist, year, genre, rating, sort) {
        const parts = [artist || qsTr("Unknown artist")]
        switch (sort === undefined ? viewSettings.albumSort : sort) {
        case AlbumsModel.ByYear: if (year > 0) parts.push(year); break
        case AlbumsModel.ByGenre: if (genre !== "") parts.push(genre); break
        case AlbumsModel.ByRating: if (rating > 0) parts.push("★ " + rating.toFixed(1)); break
        }
        return parts.join("  ·  ")
    }

    // Opens the album containing this file (from the now-playing card). The search is
    // cleared if it hides that album.
    function openAlbumOf(fileUrl, highlightTrack) {
        let row = LibraryController.albums.rowForTrack(fileUrl)
        if (row < 0 && (LibraryController.filter !== "" || LibraryController.artistFilter !== ""
                        || LibraryController.genreFilter !== "")) {
            LibraryController.filter = ""
            LibraryController.artistFilter = ""
            LibraryController.genreFilter = ""
            row = LibraryController.albums.rowForTrack(fileUrl)
        }
        if (row < 0 && LibraryController.collection !== "") { // not in this collection: back to all music
            LibraryController.collection = ""
            row = LibraryController.albums.rowForTrack(fileUrl)
        }
        if (row < 0)
            return
        showAlbum(row)
        if (highlightTrack) {
            // URLs reach QML sometimes percent-encoded ("%20") and sometimes not: compare decoded,
            // and case-insensitively like Windows paths.
            const normalize = (u) => decodeURIComponent(u.toString()).toLowerCase()
            const target = normalize(fileUrl)
            const index = openAlbumTracks.findIndex(track => normalize(track.url) === target)
            if (index >= 0) {
                flashTrack = index
                flashTimer.restart()
                scrollToFlashTimer.restart()
            }
        }
    }

    // Albums grid with only this artist's albums (Statistics → Top artists).
    // The artist page is an albums grid; Back returns to the track list it was opened from.
    property bool tracksBeforeArtist: false
    function showArtist(name) {
        openAlbum = -1
        if (LibraryController.artistFilter === "")
            tracksBeforeArtist = !viewSettings.albums
        viewSettings.albums = true
        // Genre view: the artist's genres, not one genre's albums of theirs.
        LibraryController.genreFilter = ""
        LibraryController.filter = ""
        LibraryController.artistFilter = name
        if (LibraryController.albums.count === 0) // none of theirs in this collection
            LibraryController.collection = ""
    }

    // Albums of one genre (a lower-case genre key, as AlbumsModel.genres gives).
    // Genre opened from Statistics: clearing that genre goes back there.
    property string statsGenre: ""

    function showGenre(key) {
        openAlbum = -1
        viewSettings.albums = true
        LibraryController.filter = ""
        LibraryController.artistFilter = ""
        LibraryController.genreFilter = key
    }

    // Artist page: the albums grid of one artist under a photo header with listening stats.
    readonly property bool artistMode: viewSettings.albums && LibraryController.artistFilter !== ""
    property url artistPhoto
    property var photoFraming: [0.5, 0.5, 1] // x, y, zoom (StatsController::artistFraming)
    property bool adjustingPhoto: false
    property var artistStats: ({playCount: 0, listenedMs: 0})

    function loadArtist() {
        const name = LibraryController.artistFilter
        artistPhoto = name !== "" ? StatsController.artistImage(name) : ""
        cancelAdjust()
        refreshArtistStats()
    }
    function cancelAdjust() {
        adjustingPhoto = false
        photoFraming = StatsController.artistFraming(LibraryController.artistFilter)
    }
    function refreshArtistStats() {
        if (LibraryController.artistFilter !== "")
            artistStats = StatsController.artistStats(LibraryController.artistFilter)
    }
    function formatListened(ms) {
        const minutes = Math.floor(ms / 60000)
        const hours = Math.floor(minutes / 60)
        return hours > 0 ? qsTr("%1 h %2 min").arg(hours).arg(minutes % 60) : qsTr("%1 min").arg(minutes)
    }

    Connections {
        target: LibraryController
        function onArtistFilterChanged() { page.loadArtist() }
    }
    Connections {
        target: StatsController
        function onTotalsChanged() { page.refreshArtistStats() }
        function onArtistImageReady(artist, image) {
            if (artist !== LibraryController.artistFilter)
                return
            page.artistPhoto = image
            page.cancelAdjust() // the framing belongs to the picture
        }
        function onArtistFramingChanged(artist) { // a sync or an import
            if (artist.toLowerCase() === LibraryController.artistFilter.toLowerCase() && !page.adjustingPhoto)
                page.cancelAdjust()
        }
        function onArtistImageNotFound(artist) {
            if (page.visible && artist === LibraryController.artistFilter)
                ApplicationWindow.window.showToast(qsTr("No picture of %1 found there.").arg(artist))
        }
    }

    function playAlbum(trackIndex) {
        PlayerController.playQueue(LibraryController.albums.urlsOf(openAlbum), trackIndex)
    }

    // Remembered between runs.
    Settings {
        id: viewSettings

        category: "library"
        property bool albums: true
        property int albumSort: AlbumsModel.ByArtist
        property int trackSort: AlbumsModel.ByArtist
        onAlbumSortChanged: {
            LibraryController.albums.sortOrder = albumSort
            if (albumSort !== AlbumsModel.ByGenre)
                LibraryController.genreFilter = "" // the genre list only exists in genre sort
        }
        onTrackSortChanged: LibraryController.tracks.sortOrder = trackSort
        Component.onCompleted: {
            LibraryController.albums.sortOrder = albumSort
            LibraryController.tracks.sortOrder = trackSort
        }
    }

    // Albums are rebuilt on rescans, imports and re-sorts: keep the open album page by finding its
    // album again; close it only if the album is gone.
    Connections {
        target: LibraryController.albums
        function onModelReset() {
            if (page.openAlbum < 0)
                return
            const row = LibraryController.albums.rowForTrack(page.openAlbumFirstUrl)
            if (row >= 0)
                page.showAlbum(row)
            else
                page.openAlbum = -1
        }
    }

    component Segment: Button {
        required property bool selected

        flat: true
        highlighted: selected
        Material.foreground: selected ? Theme.on : Theme.off
        font.pixelSize: 13
        topInset: 0
        bottomInset: 0
        implicitHeight: 32
    }

    // One row of the list views.
    component LyricsBadge: Rectangle {
        implicitWidth: lyricsLabel.implicitWidth + 12
        implicitHeight: lyricsLabel.implicitHeight + 3
        radius: height / 2
        color: Theme.window
        border.color: Theme.accent

        Label {
            id: lyricsLabel

            anchors.centerIn: parent
            text: qsTr("Lyrics")
            font.pixelSize: 10
            font.weight: Font.DemiBold
            color: Theme.accent
        }
    }

    component LibraryRow: ItemDelegate {
        id: row

        property string cover
        property string primary
        property string secondary
        property string tertiary
        // Track rows: the artist at the start of `secondary`, shown as a link to the artist page.
        property string secondaryLink
        property string trailing
        // Set for track rows: shows stars and the heart.
        property url trackUrl
        // Album page: the track number, in its own column left of the title.
        property string number
        // Briefly lit up when the row is the target of a jump (Statistics → Top tracks).
        property bool flashing: false
        // Track rows: "Updated" badge after the title (tags changed, not played since).
        property bool updated: false
        property bool byLyrics: false // the search matched its lyrics
        property string preview // the matched lyrics line, as StyledText
        readonly property bool playingNow: page.sameFile(trackUrl, PlayerController.url)

        signal contextMenu()
        // The album name (tertiary) was clicked.
        signal tertiaryClicked()
        signal secondaryClicked()

        height: preview !== "" ? 72 : cover !== "" ? 56 : 48
        // Equal side gaps between the highlight's edges and the first/last element.
        leftPadding: 14
        rightPadding: 14
        // No vertical padding or insets: the content is centered in exactly the area the
        // hover highlight covers (Material's defaults pushed it off-center).
        topPadding: 0
        bottomPadding: 0
        topInset: 0
        bottomInset: 0

        TapHandler {
            acceptedButtons: Qt.RightButton
            onTapped: row.contextMenu()
        }
        QueueDragHandler {
            url: row.trackUrl
            title: row.primary
            enabled: url.toString() !== "" && !page.reordering
        }
        background: Rectangle {
            radius: Math.min(Theme.radius, 10)
            color: row.flashing ? Theme.selected : row.hovered ? Theme.hover : "transparent"

            Behavior on color {
                ColorAnimation { duration: 250 }
            }
        }
        contentItem: RowLayout {
            spacing: 12

            CoverArt {
                Layout.preferredWidth: 40
                Layout.preferredHeight: 40
                visible: row.cover !== ""
                source: row.cover
            }

            // Track number; on the playing track, its play/pause state instead (pause while playing).
            Item {
                Layout.preferredWidth: 22
                Layout.preferredHeight: 22
                visible: row.number !== ""

                Label {
                    anchors.verticalCenter: parent.verticalCenter
                    anchors.horizontalCenter: parent.horizontalCenter
                    visible: !row.playingNow
                    text: row.number
                    opacity: 0.5
                }

                IconImage {
                    anchors.verticalCenter: parent.verticalCenter
                    anchors.horizontalCenter: parent.horizontalCenter
                    anchors.horizontalCenterOffset: -1 // the triangle sits right of its box's middle
                    visible: row.playingNow
                    source: PlayerController.playing ? "../icons/pause.svg" : "../icons/play.svg"
                    sourceSize: Qt.size(18, 18)
                    color: Material.color(Material.Green, Material.Shade400) // same green as the title
                }
            }

            ColumnLayout {
                Layout.fillWidth: true
                Layout.preferredWidth: 3
                spacing: 0

                RowLayout {
                    Layout.fillWidth: true
                    spacing: 6

                    Label {
                        Layout.fillWidth: true
                        Layout.maximumWidth: implicitWidth
                        text: row.primary
                        elide: Text.ElideRight
                        // The track that is playing now shows in green.
                        color: row.playingNow ? Material.color(Material.Green, Material.Shade400) : Material.foreground
                        font.weight: row.playingNow ? Font.DemiBold : Font.Normal
                    }

                    Rectangle {
                        visible: row.updated
                        implicitWidth: updatedLabel.implicitWidth + 10
                        implicitHeight: updatedLabel.implicitHeight + 2
                        radius: height / 2
                        color: Theme.accent

                        Label {
                            id: updatedLabel

                            anchors.centerIn: parent
                            text: qsTr("Updated")
                            font.pixelSize: 10
                            font.weight: Font.DemiBold
                            color: Theme.onAccent
                        }
                    }

                    LyricsBadge { visible: row.byLyrics }

                    Item { Layout.fillWidth: true }
                }

                Label {
                    id: secondaryLabel

                    Layout.fillWidth: true
                    visible: text !== "" // genre rows have one line, centered like the rest
                    text: row.secondary
                    elide: Text.ElideRight
                    // The link part lights up on its own; the rest stays dim.
                    opacity: artistMouse.containsMouse ? 0.9 : 0.6
                    font.pixelSize: 12

                    TextMetrics {
                        id: artistMetrics

                        font: secondaryLabel.font
                        text: row.secondaryLink
                    }

                    // Underline under the artist only.
                    Rectangle {
                        visible: artistMouse.containsMouse
                        y: parent.baselineOffset + 2
                        width: artistMouse.width
                        height: 1
                        color: parent.color
                    }

                    MouseArea {
                        id: artistMouse

                        width: Math.min(artistMetrics.advanceWidth, parent.width)
                        height: parent.height
                        enabled: row.secondaryLink !== ""
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: row.secondaryClicked()
                    }
                }

                Label {
                    Layout.fillWidth: true
                    Layout.topMargin: 2
                    visible: row.preview !== ""
                    text: row.preview
                    textFormat: Text.StyledText
                    elide: Text.ElideRight
                    opacity: 0.85
                    font.pixelSize: 12
                    font.italic: true
                }
            }

            // A link, like the album on the now-playing card.
            Label {
                Layout.fillWidth: true
                Layout.preferredWidth: 2
                text: row.tertiary
                elide: Text.ElideRight
                font.underline: albumMouse.containsMouse
                opacity: albumMouse.containsMouse ? 1 : 0.6

                MouseArea {
                    id: albumMouse

                    // Only over the text, not the empty rest of the column.
                    width: Math.min(parent.contentWidth, parent.width)
                    height: parent.height
                    enabled: row.tertiary !== ""
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: row.tertiaryClicked()
                }
            }

            StarRating {
                visible: row.trackUrl.toString() !== ""
                url: row.trackUrl
            }

            HeartButton {
                visible: row.trackUrl.toString() !== ""
                url: row.trackUrl
            }

            Label {
                Layout.preferredWidth: 44
                horizontalAlignment: Text.AlignRight
                text: row.trailing
                opacity: 0.6
                font.pixelSize: 12
            }
        }
    }

    // One cell of the grid views.
    component LibraryTile: ItemDelegate {
        id: tile

        property string cover
        property string primary
        property string secondary
        // The artist at the start of `secondary`: clicking it opens the artist's page.
        property string artistName
        property bool isNew: false // shows a "New" badge on the cover
        property bool isUpdated: false // "Updated" badge (tags changed) when not new

        signal contextMenu()

        padding: 8

        TapHandler {
            acceptedButtons: Qt.RightButton
            onTapped: tile.contextMenu()
        }
        background: Rectangle {
            radius: Theme.radius
            color: Theme.hover
            opacity: tile.hovered ? 1 : 0
            Behavior on opacity { NumberAnimation { duration: 120 } }
        }
        contentItem: ColumnLayout {
            spacing: 0

            CoverArt {
                Layout.fillWidth: true
                Layout.preferredHeight: width
                Layout.bottomMargin: 8
                source: tile.cover

                Rectangle {
                    anchors.top: parent.top
                    anchors.right: parent.right
                    anchors.margins: 6
                    visible: tile.isNew || tile.isUpdated
                    width: newLabel.implicitWidth + 12
                    height: newLabel.implicitHeight + 4
                    radius: height / 2
                    color: Theme.accent

                    Label {
                        id: newLabel

                        anchors.centerIn: parent
                        text: tile.isNew ? qsTr("New") : qsTr("Updated")
                        font.pixelSize: 11
                        font.weight: Font.DemiBold
                        color: Theme.onAccent
                    }
                }
            }

            Label {
                Layout.fillWidth: true
                text: tile.primary
                elide: Text.ElideRight
            }

            Label {
                id: tileSecondary

                Layout.fillWidth: true
                text: tile.secondary
                elide: Text.ElideRight
                opacity: tileArtistMouse.containsMouse ? 1 : 0.6
                font.pixelSize: 12

                ArtistLink {
                    id: tileArtistMouse

                    label: tileSecondary
                    artist: tile.artistName
                }
            }

        }
    }

    // Over the artist name at the start of a label: underlines it on hover and opens the artist's
    // page on click (only over the name, not the rest of the line).
    component ArtistLink: MouseArea {
        id: link

        required property Label label
        property string artist

        TextMetrics {
            id: artistWidth

            font: link.label.font
            text: link.artist
        }

        width: Math.min(artistWidth.advanceWidth, label.width)
        height: label.height
        enabled: artist !== ""
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        onClicked: page.showArtist(artist)
    }

    Card {
        anchors.fill: parent
        // The album page brings its own two cards (info, tracks); this one steps back.
        color: page.openAlbum >= 0 ? "transparent" : Theme.panel

        // Browsing: albums as a grid, or tracks as a list.
        ColumnLayout {
            anchors.fill: parent
            anchors.margins: 16
            spacing: 12
            visible: page.openAlbum < 0

            // Title, filter chips and the controls in one row; in a narrow panel the controls move
            // to a second row under the title instead of running past the card's edge.
            GridLayout {
                readonly property bool narrow: page.width < 820

                visible: !page.artistMode
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                columns: narrow ? 1 : 5
                columnSpacing: 8
                rowSpacing: 8

                // Title with the album/track count under it, left edges lined up.
                ColumnLayout {
                    // Same spot in the album grid and the track list, so switching views doesn't move it.
                    Layout.leftMargin: 8
                    spacing: 0

                    RowLayout {
                        spacing: 2

                        // The title picks the library: all music, or one of the user's collections.
                        Label {
                            id: libraryTitle

                            Layout.maximumWidth: 240
                            text: LibraryController.collection || qsTr("Library")
                            rightPadding: 24 // the chevron
                            elide: Text.ElideRight
                            font.pixelSize: 24
                            font.weight: Font.DemiBold
                            opacity: titleMouse.containsMouse ? 0.7 : 1

                            Image {
                                anchors.right: parent.right
                                anchors.verticalCenter: parent.verticalCenter
                                anchors.verticalCenterOffset: 1 // the letters sit low in their line box
                                source: "../icons/chevron_down.svg"
                                sourceSize: Qt.size(22, 22)
                            }

                            MouseArea {
                                id: titleMouse

                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: collectionMenu.popup(libraryTitle, 0, libraryTitle.height + 4)
                            }

                            CompactMenu {
                                id: collectionMenu

                                // Where each library was scrolled to, for this run.
                                property var positions: ({})

                                function pick(name) {
                                    // A filtered view's position says nothing about the library's.
                                    if (searchField.text === "" && LibraryController.genreFilter === ""
                                            && LibraryController.artistFilter === "")
                                        positions[LibraryController.collection] =
                                                { grid: albumGrid.contentY - albumGrid.originY,
                                                  list: trackList.contentY - trackList.originY }
                                    LibraryController.genreFilter = ""
                                    LibraryController.collection = name
                                    const at = positions[name]
                                    if (at === undefined || searchField.text !== "")
                                        return
                                    Qt.callLater(() => {
                                        for (const [view, y] of [[albumGrid, at.grid], [trackList, at.list]]) {
                                            view.forceLayout()
                                            view.contentY = view.originY
                                                    + Math.max(0, Math.min(y, view.contentHeight - view.height))
                                        }
                                    })
                                }

                                CompactMenuItem {
                                    text: qsTr("All music")
                                    checkable: true
                                    checked: LibraryController.collection === ""
                                    onTriggered: collectionMenu.pick("")
                                }

                                Instantiator {
                                    model: LibraryController.collections

                                    delegate: CompactMenuItem {
                                        required property string modelData

                                        text: modelData
                                        checkable: true
                                        checked: LibraryController.collection === modelData
                                        onTriggered: collectionMenu.pick(modelData)
                                    }

                                    onObjectAdded: (index, item) => collectionMenu.insertItem(index + 1, item)
                                    onObjectRemoved: (index, item) => collectionMenu.removeItem(item)
                                }
                            }
                        }

                        IconButton {
                            Layout.preferredWidth: 30
                            Layout.preferredHeight: 36
                            Layout.topMargin: 2
                            padding: 0
                            topInset: 0
                            bottomInset: 0
                            leftInset: 0
                            rightInset: 0
                            background: Item {}
                            iconName: "add"
                            iconSize: 22
                            tip: qsTr("New collection")
                            onClicked: ApplicationWindow.window.editCollection("", [])
                        }

                        IconButton {
                            Layout.preferredWidth: 30
                            Layout.preferredHeight: 36
                            Layout.topMargin: 2
                            visible: LibraryController.collection !== ""
                            padding: 0
                            topInset: 0
                            bottomInset: 0
                            leftInset: 0
                            rightInset: 0
                            background: Item {}
                            iconName: "edit"
                            iconSize: 18
                            tip: qsTr("Edit collection")
                            onClicked: ApplicationWindow.window.editCollection(LibraryController.collection, [])
                        }

                        // The folder is read at startup and when it changes; this picks up files
                        // added by hand since. Soulseek downloads are added as they finish.
                        IconButton {
                            id: refreshButton

                            Layout.preferredWidth: 30
                            Layout.preferredHeight: 36
                            Layout.alignment: Qt.AlignVCenter
                            // Nudged down to sit on the title's text rather than its line box.
                            Layout.topMargin: 2
                            padding: 0
                            topInset: 0
                            bottomInset: 0
                            leftInset: 0
                            rightInset: 0
                            background: Item {} // just the icon: no hover highlight or ripple
                            iconName: "refresh"
                            iconSize: 22
                            tip: qsTr("Refresh library")
                            enabled: !LibraryController.scanning
                            onClicked: LibraryController.rescan()
                        }
                    }

                    Label {
                        opacity: 0.5
                        font.pixelSize: 12
                        text: {
                            if (LibraryController.scanning)
                                return qsTr("Scanning…")
                            if (page.genreList) {
                                const g = LibraryController.albums.genres.length
                                return g === 1 ? qsTr("1 genre") : qsTr("%1 genres").arg(g)
                            }
                            const n = viewSettings.albums ? LibraryController.albums.count : LibraryController.tracks.count
                            return viewSettings.albums ? (n === 1 ? qsTr("1 album") : qsTr("%1 albums").arg(n))
                                                       : (n === 1 ? qsTr("1 track") : qsTr("%1 tracks").arg(n))
                        }
                    }
                }

                // The genre picked in the genre list; ✕ goes back to the list.
                Button {
                    visible: LibraryController.genreFilter !== ""
                    flat: true
                    text: page.genreName(LibraryController.albums.genres.find(g => g.key === LibraryController.genreFilter)?.name ?? "")
                          + "   ✕"
                    Material.foreground: Theme.accent
                    onClicked: {
                        const back = LibraryController.genreFilter === page.statsGenre
                        LibraryController.genreFilter = ""
                        page.statsGenre = ""
                        if (back)
                            ApplicationWindow.window.page = 2
                    }
                }

                Item { Layout.fillWidth: true; Layout.maximumWidth: 1e6; visible: !parent.narrow }

                RowLayout {
                    Layout.fillWidth: parent.narrow
                    Layout.minimumWidth: 0
                    spacing: 8

                    CompactComboBox {
                        Layout.fillWidth: true // shrinks with the search box in narrow panels
                        Layout.minimumWidth: 90
                        Layout.maximumWidth: 160
                        Layout.preferredWidth: 160
                        Layout.preferredHeight: 40
                        textRole: "label"
                        valueRole: "value"
                        model: [
                            { label: qsTr("Artist"), value: AlbumsModel.ByArtist },
                            { label: qsTr("Title A–Z"), value: AlbumsModel.ByTitle },
                            { label: qsTr("Year"), value: AlbumsModel.ByYear },
                            { label: qsTr("Rating"), value: AlbumsModel.ByRating },
                            { label: qsTr("Genre"), value: AlbumsModel.ByGenre },
                            { label: qsTr("Recently added"), value: AlbumsModel.ByAdded }
                        ]
                        // Albums and tracks each keep their own order.
                        currentIndex: Math.max(0, indexOfValue(viewSettings.albums ? viewSettings.albumSort : viewSettings.trackSort))
                        onActivated: {
                            if (viewSettings.albums)
                                viewSettings.albumSort = currentValue
                            else
                                viewSettings.trackSort = currentValue
                        }
                    }

                    TextField {
                        id: searchField

                        Layout.fillWidth: true // shrinks first when the window is narrow
                        Layout.minimumWidth: 60
                        Layout.maximumWidth: 300
                        Layout.preferredWidth: 300 // the whole placeholder fits
                        Layout.preferredHeight: 40
                        rightPadding: (clearSearch.visible ? clearSearch.width + 4 : 12)
                                      + (lyricsState.visible ? lyricsState.width + 6 : 0)
                        placeholderText: qsTr("Search title, artist, album")
                        text: LibraryController.filter
                        onTextEdited: LibraryController.filter = text
                        Keys.onEscapePressed: LibraryController.filter = ""
                        selectByMouse: true

                        // That the search also looks through lyrics, and what it found there.
                        Row {
                            id: lyricsState

                            // Lyrics read before are searched at once: held a moment so it can be seen.
                            readonly property bool searching: lyricsHold.running || LibraryController.lyricsScanning

                            anchors.right: parent.right
                            anchors.rightMargin: 36
                            anchors.verticalCenter: parent.verticalCenter
                            visible: LibraryController.isLyricsQuery(searchField.text)
                            spacing: 4

                            Timer {
                                id: lyricsHold

                                interval: 800
                            }
                            Connections {
                                target: searchField
                                function onTextEdited() { lyricsHold.restart() }
                            }

                            BusyIndicator {
                                anchors.verticalCenter: parent.verticalCenter
                                running: lyricsState.searching
                                visible: running
                                width: 22
                                height: 22
                                padding: 0
                            }

                            Label {
                                anchors.verticalCenter: parent.verticalCenter
                                text: lyricsState.searching ? qsTr("Searching lyrics…")
                                      : LibraryController.lyricMatchCount > 0
                                        ? qsTr("%1 by lyrics").arg(LibraryController.lyricMatchCount)
                                        : qsTr("No lyrics match")
                                color: Theme.accent
                                font.pixelSize: 11
                            }
                        }

                        IconButton {
                            id: clearSearch

                            anchors.right: parent.right
                            anchors.verticalCenter: parent.verticalCenter
                            width: 32
                            height: 32
                            padding: 0
                            topInset: 0
                            bottomInset: 0
                            leftInset: 0
                            rightInset: 0
                            background: Item {} // just the icon: no hover highlight
                            iconName: "close"
                            iconSize: 16
                            visible: searchField.text !== ""
                            onClicked: LibraryController.filter = ""
                        }
                    }

                    IconButton {
                        iconName: "shuffle"
                        tip: qsTr("Shuffle play")
                        onClicked: page.shufflePlay()
                    }

                    Segment {
                        text: qsTr("Albums")
                        selected: viewSettings.albums
                        onClicked: {
                            LibraryController.clearUpdated()
                            viewSettings.albums = true
                        }
                    }

                    Segment {
                        text: qsTr("Tracks")
                        selected: !viewSettings.albums
                        onClicked: {
                            LibraryController.clearUpdated()
                            viewSettings.albums = false
                        }
                    }
                }
            }

            // Albums, grid
            GridView {
                id: albumGrid

                // Tiles keep one size (kTile, padding included) however wide the panel is; the spare
                // width becomes even gaps between them instead of bigger covers.
                readonly property real kTile: 200
                readonly property int columns: Math.max(1, Math.floor(width / kTile))
                readonly property real tileSize: Math.min(kTile, Math.floor(width / columns))
                // Space either side of a tile within its cell.
                readonly property real sideGap: Math.max(0, (cellWidth - tileSize) / 2)

                Layout.fillWidth: true
                Layout.fillHeight: true
                visible: viewSettings.albums && !page.genreList
                clip: true
                cellWidth: Math.floor(width / columns)
                // Tile height is its content; the rest of the cell is the gap between rows.
                cellHeight: tileSize + 52
                // Keep a few rows built off screen so covers are ready before they scroll in.
                cacheBuffer: cellHeight * 3
                // Recycle tiles that scroll out instead of building new ones (fast scrolling stuttered).
                reuseItems: true
                // Always bound, never by `visible` or view mode: re-attaching resets the scroll position and
                // rebuilt every delegate on each Albums/Tracks switch.
                model: LibraryController.albums
                ScrollBar.vertical: SlimScrollBar {}
                FastWheelScroll { flickable: albumGrid }

                // Songs matched by their lyrics, on the artist page only that artist's.
                readonly property var lyricSongs: LibraryController.lyricSongs.filter(
                    s => LibraryController.artistFilter === ""
                         || s.artist.toLowerCase() === LibraryController.artistFilter.toLowerCase())
                readonly property int shownLyricSongs: 50
                onLyricSongsChanged: if (lyricSongs.length > 0) Qt.callLater(positionViewAtBeginning)

                // The artist header alone when there are no songs to list: a header whose height grows in
                // place opens scrolled past its top.
                header: lyricSongs.length > 0 ? lyricHeader : page.artistMode ? artistHeader : null
                property Component lyricHeader: Column {
                    width: albumGrid.width

                    Loader {
                        active: page.artistMode
                        visible: active
                        sourceComponent: artistHeader
                    }

                    Repeater {
                        model: albumGrid.lyricSongs.slice(0, albumGrid.shownLyricSongs)

                        LibraryRow {
                            required property var modelData
                            required property int index

                            width: albumGrid.width - 12
                            cover: modelData.coverUrl
                            primary: modelData.title
                            secondary: modelData.artist
                            trailing: modelData.durationMs > 0 ? page.formatTime(modelData.durationMs) : ""
                            trackUrl: modelData.url
                            byLyrics: true
                            preview: LibraryController.lyricPreview(modelData.url)
                            onClicked: {
                                LibraryController.markSeen([modelData.url])
                                PlayerController.playTrack(albumGrid.lyricSongs.map(s => s.url), index)
                            }
                            onContextMenu: ApplicationWindow.window.openTrackMenu([modelData.url])
                        }
                    }

                    Label {
                        visible: albumGrid.lyricSongs.length > albumGrid.shownLyricSongs
                        leftPadding: 14
                        text: qsTr("%1 more under Tracks").arg(albumGrid.lyricSongs.length - albumGrid.shownLyricSongs)
                        opacity: 0.5
                    }

                    Item { // between the songs and the albums
                        width: 1
                        height: albumGrid.lyricSongs.length > 0 ? 16 : 0
                    }
                }
                Component {
                    id: artistHeader

                    Item {
                        width: albumGrid.width
                        height: artistHero.height + 16

                        // Artist header: photo (or the first album's cover) with the album count
                        // above the name, plays and time listened under it.
                        Rectangle {
                            id: artistHero

                            width: albumGrid.width
                            // Grows with the window, like a banner: wide and short. Scrolls away with the albums.
                            height: Math.max(240, Math.min(width * 0.3, 440))
                            color: "transparent"
                            clip: true

                            FramedImage {
                                id: heroImage

                                anchors.fill: parent
                                framing: page.photoFraming
                                source: page.artistPhoto.toString() !== "" ? page.artistPhoto
                                        : (page.artistMode && LibraryController.albums.count > 0
                                           ? LibraryController.albums.albumInfo(0).coverUrl ?? "" : "")
                                sourceSize.width: 2160
                                opacity: status === Image.Ready ? 1 : 0
                                Behavior on opacity { NumberAnimation { duration: 200 } }
                                // Fades out toward the bottom into the page itself.
                                layer.enabled: true
                                layer.effect: MultiEffect {
                                    maskEnabled: true
                                    maskSource: heroFade
                                    maskThresholdMin: 0.5
                                    maskSpreadAtMin: 1
                                }
                            }
                            Rectangle {
                                id: heroFade

                                anchors.fill: parent
                                visible: false
                                layer.enabled: true
                                gradient: Gradient {
                                    GradientStop { position: 0.0; color: "white" }
                                    GradientStop { position: 0.45; color: "white" }
                                    GradientStop { position: 1.0; color: "transparent" }
                                }
                            }

                            // Darkens the bottom so the white text reads on any photo.
                            Rectangle {
                                anchors.fill: parent
                                gradient: Gradient {
                                    GradientStop { position: 0.0; color: "#00000000" }
                                    GradientStop { position: 0.6; color: "#40000000" }
                                    GradientStop { position: 1.0; color: "#00000000" }
                                }
                            }


                            ColumnLayout {
                                visible: !page.adjustingPhoto
                                anchors.left: parent.left
                                anchors.right: parent.right
                                anchors.bottom: parent.bottom
                                anchors.margins: 32
                                spacing: 0

                                Label {
                                    text: {
                                        const albums = LibraryController.albums.count
                                        return albums === 1 ? qsTr("1 album") : qsTr("%1 albums").arg(albums)
                                    }
                                    color: "white"
                                    opacity: 0.85
                                    font.pixelSize: 15
                                }
                                Label {
                                    Layout.fillWidth: true
                                    text: LibraryController.artistFilter
                                    color: "white"
                                    font.pixelSize: Math.max(44, Math.min(artistHero.width * 0.08, 88))
                                    font.weight: Font.Black
                                    // Big glyphs sit a little right of their box and have empty space above:
                                    // pull it in line with the stats and close to them.
                                    Layout.leftMargin: -Math.round(font.pixelSize * 0.06)
                                    Layout.topMargin: -Math.round(font.pixelSize * 0.22)
                                    // Descender space below the glyphs: pull the plays line up to the name.
                                    Layout.bottomMargin: -Math.round(font.pixelSize * 0.08)
                                    elide: Text.ElideRight
                                    fontSizeMode: Text.HorizontalFit
                                    minimumPixelSize: 28
                                }
                                Label {
                                    text: {
                                        const plays = page.artistStats.playCount
                                        return (plays === 1 ? qsTr("1 play") : qsTr("%1 plays").arg(plays))
                                               + "  ·  " + qsTr("%1 listened").arg(page.formatListened(page.artistStats.listenedMs))
                                    }
                                    color: "white"
                                    opacity: 0.85
                                    font.pixelSize: 15
                                }
                            }

                            HoverHandler { id: heroHover }

                            RoundButton {
                                id: photoButton

                                visible: !page.adjustingPhoto
                                // Opacity, not visible: the keyboard can still reach it.
                                opacity: heroHover.hovered || hovered || visualFocus || photoMenu.visible ? 1 : 0
                                Behavior on opacity { NumberAnimation { duration: 150 } }
                                anchors.right: parent.right
                                anchors.top: parent.top
                                anchors.margins: 16
                                Accessible.name: qsTr("Change picture")
                                icon.source: "../icons/edit.svg"
                                icon.width: 18
                                icon.height: 18
                                icon.color: "white"
                                Material.background: Qt.rgba(0, 0, 0, 0.5)
                                Material.elevation: 0
                                onClicked: photoMenu.popup(width - photoMenu.width, height)

                                CompactMenu {
                                    id: photoMenu

                                    transformOrigin: Popup.TopRight
                                    CompactMenuItem {
                                        text: "YouTube Music"
                                        onTriggered: StatsController.changeArtistImage(LibraryController.artistFilter, "youtube")
                                    }
                                    CompactMenuItem {
                                        text: "Deezer"
                                        onTriggered: StatsController.changeArtistImage(LibraryController.artistFilter, "deezer")
                                    }
                                    CompactMenuItem {
                                        text: qsTr("Choose a picture…")
                                        onTriggered: photoFile.open()
                                    }
                                    CompactMenuItem {
                                        text: qsTr("Adjust picture")
                                        onTriggered: page.adjustingPhoto = true
                                    }
                                }

                                FileDialog {
                                    id: photoFile

                                    nameFilters: [qsTr("Images (*.jpg *.jpeg *.png *.webp *.bmp)")]
                                    onAccepted: StatsController.changeArtistImageFile(LibraryController.artistFilter, selectedFile)
                                }
                            }

                            // Framing the photo: drag it; the wheel or the slider zooms.
                            MouseArea {
                                id: framer

                                property point last

                                function set(x, y, zoom) {
                                    page.photoFraming = [Math.max(0, Math.min(x, 1)), Math.max(0, Math.min(y, 1)),
                                                         Math.max(1, Math.min(zoom, 4))]
                                }

                                anchors.fill: parent
                                visible: page.adjustingPhoto
                                preventStealing: true // the grid would scroll instead
                                cursorShape: pressed ? Qt.ClosedHandCursor : Qt.OpenHandCursor
                                onPressed: (mouse) => last = Qt.point(mouse.x, mouse.y)
                                onPositionChanged: (mouse) => {
                                    const f = page.photoFraming
                                    set(heroImage.spareX > 0 ? f[0] - (mouse.x - last.x) / heroImage.spareX : f[0],
                                        heroImage.spareY > 0 ? f[1] - (mouse.y - last.y) / heroImage.spareY : f[1], f[2])
                                    last = Qt.point(mouse.x, mouse.y)
                                }
                                onWheel: (wheel) => set(page.photoFraming[0], page.photoFraming[1],
                                                        page.photoFraming[2] * (wheel.angleDelta.y > 0 ? 1.1 : 1 / 1.1))
                            }

                            Rectangle {
                                visible: page.adjustingPhoto
                                anchors.horizontalCenter: parent.horizontalCenter
                                anchors.bottom: parent.bottom
                                anchors.bottomMargin: 16
                                width: adjustRow.implicitWidth + 24
                                height: adjustRow.implicitHeight + 8
                                radius: height / 2
                                color: Theme.card

                                RowLayout {
                                    id: adjustRow

                                    anchors.centerIn: parent

                                    Slider {
                                        Layout.preferredWidth: 160
                                        Accessible.name: qsTr("Zoom")
                                        from: 1
                                        to: 4
                                        value: page.photoFraming[2]
                                        onMoved: framer.set(page.photoFraming[0], page.photoFraming[1], value)
                                    }
                                    Button {
                                        flat: true
                                        text: qsTr("Reset")
                                        onClicked: page.photoFraming = [0.5, 0.5, 1]
                                    }
                                    Button {
                                        flat: true
                                        text: qsTr("Cancel")
                                        onClicked: page.cancelAdjust()
                                    }
                                    AccentButton {
                                        text: qsTr("Save")
                                        onClicked: {
                                            const f = page.photoFraming
                                            StatsController.setArtistFraming(LibraryController.artistFilter, f[0], f[1], f[2])
                                            page.adjustingPhoto = false
                                        }
                                    }
                                }
                            }

                            RoundButton {
                                visible: !page.adjustingPhoto
                                anchors.right: parent.right
                                anchors.bottom: parent.bottom
                                anchors.margins: 32
                                width: 56
                                height: 56
                                display: AbstractButton.IconOnly
                                icon.source: "../icons/shuffle.svg"
                                icon.width: 26
                                icon.height: 26
                                icon.color: Theme.onAccent
                                Material.background: Theme.accent
                                Material.elevation: 0
                                onClicked: {
                                    const urls = LibraryController.albums.allUrls()
                                    if (urls.length === 0)
                                        return
                                    PlayerController.shuffle = true
                                    PlayerController.playQueue(urls, Math.floor(Math.random() * urls.length))
                                }
                            }
                        }
                    }
                }

                delegate: LibraryTile {
                    required property int index
                    required property string title
                    required property string artist
                    required property string coverUrl
                    required property int year
                    required property string genre
                    required property real rating

                    width: GridView.view.cellWidth
                    height: implicitHeight
                    leftInset: albumGrid.sideGap
                    rightInset: albumGrid.sideGap
                    leftPadding: 8 + albumGrid.sideGap
                    rightPadding: 8 + albumGrid.sideGap
                    cover: coverUrl
                    primary: title
                    secondary: page.albumSubtitle(artist, year, genre, rating)
                    artistName: artist
                    // Counts in the binding so it re-evaluates when the sets change.
                    readonly property int badge: LibraryController.unseenCount + LibraryController.updatedCount > 0
                                                 ? LibraryController.albumBadge(index) : 0
                    isNew: badge === 1
                    isUpdated: badge === 2
                    onClicked: page.showAlbum(index)
                    onContextMenu: ApplicationWindow.window.openTrackMenu(LibraryController.albums.urlsOf(index), true)
                }
            }

            // Genres, grid of folders (albums sorted by genre): each tile shows up to 4 of the genre's covers;
            // clicking one shows its albums.
            GridView {
                id: genreList

                Layout.fillWidth: true
                Layout.fillHeight: true
                visible: page.genreList
                clip: true
                cellWidth: albumGrid.cellWidth
                cellHeight: albumGrid.cellHeight
                model: page.genreList ? LibraryController.albums.genres : null
                ScrollBar.vertical: SlimScrollBar {}
                FastWheelScroll { flickable: genreList }

                delegate: ItemDelegate {
                    id: genreTile

                    required property var modelData

                    width: GridView.view.cellWidth
                    height: implicitHeight
                    leftInset: albumGrid.sideGap
                    rightInset: albumGrid.sideGap
                    padding: 8
                    leftPadding: 8 + albumGrid.sideGap
                    rightPadding: 8 + albumGrid.sideGap
                    onClicked: LibraryController.genreFilter = modelData.key
                    background: Rectangle {
                        radius: Theme.radius
                        color: Theme.hover
                        opacity: genreTile.hovered ? 1 : 0
                        Behavior on opacity { NumberAnimation { duration: 120 } }
                    }
                    contentItem: ColumnLayout {
                        spacing: 0

                        // One cover fills the tile; more make a 2×2 mosaic like a folder.
                        Grid {
                            id: mosaic

                            readonly property int cells: genreTile.modelData.covers.length > 1 ? 2 : 1
                            Layout.fillWidth: true
                            Layout.preferredHeight: width
                            Layout.bottomMargin: 8
                            columns: cells
                            spacing: 2

                            Repeater {
                                model: mosaic.cells * mosaic.cells
                                CoverArt {
                                    required property int index
                                    width: (mosaic.width - mosaic.spacing * (mosaic.cells - 1)) / mosaic.cells
                                    height: width
                                    source: genreTile.modelData.covers[index] ?? ""
                                }
                            }
                        }
                        Label {
                            Layout.fillWidth: true
                            text: page.genreName(genreTile.modelData.name)
                            elide: Text.ElideRight
                        }
                        Label {
                            Layout.fillWidth: true
                            text: genreTile.modelData.count === 1 ? qsTr("1 album")
                                                                 : qsTr("%1 albums").arg(genreTile.modelData.count)
                            opacity: 0.6
                            font.pixelSize: 12
                        }
                    }
                }
            }

            // Tracks, list: clicking plays the whole library from that track.
            ListView {
                Layout.fillWidth: true
                Layout.fillHeight: true
                id: trackList

                visible: !viewSettings.albums
                clip: true
                reuseItems: true
                spacing: 2
                cacheBuffer: 56 * 10
                model: LibraryController.tracks // kept while hidden, like the grid
                ScrollBar.vertical: SlimScrollBar {}
                FastWheelScroll { flickable: trackList }

                delegate: LibraryRow {
                    required property int index
                    required property string title
                    required property string artist
                    required property string album
                    required property real durationMs
                    required property string coverUrl
                    required property url url
                    required property int year
                    required property string genre

                    width: ListView.view.width - 12
                    cover: coverUrl
                    primary: title
                    // Rating is already shown as stars on the row.
                    secondary: page.albumSubtitle(artist, year, genre, 0, viewSettings.trackSort)
                    // Not on the artist page itself.
                    secondaryLink: LibraryController.artistFilter !== "" ? "" : artist
                    onSecondaryClicked: page.showArtist(artist)
                    tertiary: album
                    onTertiaryClicked: page.openAlbumOf(url, true)
                    trailing: durationMs > 0 ? page.formatTime(durationMs) : ""
                    trackUrl: url
                    updated: LibraryController.updatedCount > 0 && LibraryController.anyUpdated([url])
                    byLyrics: LibraryController.lyricMatchCount > 0 && LibraryController.lyricsMatch([url])
                    preview: byLyrics ? LibraryController.lyricPreview(url) : ""
                    onClicked: {
                        LibraryController.markSeen([url])
                        PlayerController.playTrack(LibraryController.tracks.urls(), index)
                    }
                    onContextMenu: ApplicationWindow.window.openTrackMenu([url])
                }
            }

            Label {
                Layout.alignment: Qt.AlignHCenter
                Layout.bottomMargin: 24
                visible: (viewSettings.albums ? LibraryController.albums.count + albumGrid.lyricSongs.length
                                              : LibraryController.tracks.count) === 0 && !LibraryController.scanning
                text: lyricsState.visible && lyricsState.searching ? qsTr("Searching lyrics…")
                      : LibraryController.filter !== ""
                      ? qsTr("Nothing matches \"%1\"").arg(LibraryController.filter)
                      : LibraryController.collection !== ""
                      ? qsTr("No albums in this collection yet.")
                      : qsTr("No music in %1 yet. Downloads from Soulseek land here after conversion.")
                        .arg(SettingsController.libraryFolder)
                opacity: 0.5
            }
        }

        // Album page: a card with cover, title and play button, a card with every track, then More by;
        // the whole page scrolls as one.
        Flickable {
            id: albumFlick

            // While dragging a song near the top or bottom edge, scroll; faster the closer to the edge.
            Timer {
                interval: 16
                repeat: true
                running: page.dragFrom >= 0
                onTriggered: {
                    const edge = 60
                    let step = 0
                    if (page.dragViewY < edge)
                        step = -(edge - page.dragViewY) / 4
                    else if (page.dragViewY > albumFlick.height - edge)
                        step = (page.dragViewY - albumFlick.height + edge) / 4
                    if (step === 0)
                        return
                    albumFlick.contentY = Math.max(0, Math.min(albumFlick.contentHeight - albumFlick.height,
                                                               albumFlick.contentY + step))
                    page.updateDrop()
                }
            }

            anchors.fill: parent
            visible: page.openAlbum >= 0
            contentHeight: albumColumn.implicitHeight
            clip: true
            boundsBehavior: Flickable.StopAtBounds
            ScrollBar.vertical: SlimScrollBar {}
            FastWheelScroll { flickable: albumFlick }
            Connections {
                target: page
                function onOpenAlbumChanged() { albumFlick.contentY = 0 }
            }

        ColumnLayout {
            id: albumColumn

            width: albumFlick.width
            spacing: 12

            Card {
                Layout.fillWidth: true
                implicitHeight: albumHeader.implicitHeight + 32

                RowLayout {
                    id: albumHeader

                    anchors.fill: parent
                    anchors.margins: 16
                    spacing: 16

                    CoverArt {
                        Layout.preferredWidth: 160
                        Layout.preferredHeight: 160
                        source: page.openAlbumCover

                        MouseArea {
                            anchors.fill: parent
                            cursorShape: Qt.PointingHandCursor
                            onClicked: coverViewer.open()
                        }
                    }

                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: 4

                        Label {
                            Layout.fillWidth: true
                            text: page.openAlbumTitle
                            font.pixelSize: 26
                            font.weight: Font.DemiBold
                            elide: Text.ElideRight
                        }

                        // Like the now-playing card: the name opens all of this artist's albums.
                        Label {
                            Layout.fillWidth: true
                            text: page.openAlbumArtist || qsTr("Unknown artist")
                            opacity: albumArtistMouse.containsMouse ? 1 : 0.7
                            font.pixelSize: 15
                            font.underline: albumArtistMouse.containsMouse
                            elide: Text.ElideRight

                            MouseArea {
                                id: albumArtistMouse

                                // Only over the name, not the empty rest of the line.
                                width: Math.min(parent.contentWidth, parent.width)
                                height: parent.height
                                enabled: page.openAlbumArtist !== ""
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: page.showArtist(page.openAlbumArtist)
                            }

                        }

                        // Tracks · year · genre (opens the genre's albums) · rating.
                        Row {
                            Label {
                                text: (page.openAlbumTracks.length === 1 ? qsTr("1 track")
                                                                         : qsTr("%1 tracks").arg(page.openAlbumTracks.length))
                                      + (page.openAlbumYear > 0 ? "  ·  " + page.openAlbumYear : "")
                                      + (page.openAlbumGenre !== "" ? "  ·  " : "")
                                opacity: 0.5
                            }
                            Label {
                                visible: page.openAlbumGenre !== ""
                                text: page.openAlbumGenre
                                font.underline: genreMouse.containsMouse
                                opacity: genreMouse.containsMouse ? 0.9 : 0.5

                                MouseArea {
                                    id: genreMouse

                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: page.showGenre(page.openAlbumGenre.toLowerCase())
                                }
                            }
                            Label {
                                visible: page.openAlbumRating > 0
                                text: "  ·  ★ " + page.openAlbumRating.toFixed(1)
                                opacity: 0.5
                            }
                        }

                        RowLayout {
                            Layout.topMargin: 8
                            spacing: 8

                            RoundButton {
                                Layout.preferredWidth: 48
                                Layout.preferredHeight: 48
                                display: AbstractButton.IconOnly
                                icon.source: "../icons/play.svg"
                                icon.width: 26
                                icon.height: 26
                                icon.color: Theme.onAccent
                                Material.background: Theme.accent
                                Material.elevation: 0
                                onClicked: {
                                    PlayerController.shuffle = false
                                    page.playAlbum(0)
                                }
                            }

                            IconButton {
                                iconName: "shuffle"
                                onClicked: {
                                    const urls = LibraryController.albums.urlsOf(page.openAlbum)
                                    PlayerController.shuffle = true
                                    PlayerController.playQueue(urls, Math.floor(Math.random() * urls.length))
                                }
                            }
                        }
                    }

                    // Bottom right: turns dragging on; the checkmark saves the order as track numbers.
                    IconButton {
                        Layout.alignment: Qt.AlignBottom | Qt.AlignRight
                        Layout.bottomMargin: -8 // nearer the card's corner
                        visible: page.reordering || page.openAlbumTracks.length > 1
                        iconName: page.reordering ? "check" : "drag_handle"
                        active: page.reordering // accent-tinted while reordering
                        tip: page.reordering ? qsTr("Save") : qsTr("Change track order")
                        onClicked: {
                            if (page.reordering) {
                                page.finishReorder()
                                return
                            }
                            page.reorderTracks = page.openAlbumTracks.slice()
                            page.reordering = true
                        }
                    }
                }
            }

            Card {
                Layout.fillWidth: true
                implicitHeight: albumTracks.contentHeight + 32

                ListView {
                    id: albumTracks

                    anchors.fill: parent
                    anchors.margins: 16
                    interactive: false // every row shown; albumFlick scrolls
                    spacing: 2
                    model: page.reordering ? page.reorderTracks : page.openAlbumTracks

                    // A copy of the dragged row under the mouse: solid, so the rows below don't show through.
                    Rectangle {
                        readonly property var track: page.dragFrom >= 0 && page.dragFrom < page.reorderTracks.length
                                                     ? page.reorderTracks[page.dragFrom] : null

                        z: 4
                        visible: track !== null
                        width: albumTracks.width - 12
                        height: 48
                        // Snaps to the slot the song would land in, not the raw mouse position.
                        readonly property int slot: page.dropAt < 0 ? page.dragFrom
                                                    : page.dropAt > page.dragFrom ? page.dropAt - 1 : page.dropAt
                        y: slot * (48 + albumTracks.spacing)
                        Behavior on y { NumberAnimation { duration: 90; easing.type: Easing.OutCubic } }
                        radius: 8
                        color: Theme.card // opaque: nothing behind may show through
                        border.color: Theme.accent

                        LibraryRow {
                            anchors.fill: parent
                            enabled: false
                            number: parent.track ? page.dragFrom + 1 : ""
                            primary: parent.track ? parent.track.title : ""
                            secondary: parent.track ? (parent.track.composer || parent.track.artist) : ""
                            trailing: parent.track && parent.track.durationMs > 0 ? page.formatTime(parent.track.durationMs) : ""
                        }
                    }

                    delegate: LibraryRow {
                        id: albumRow

                        required property int index
                        required property var modelData

                        opacity: index === page.dragFrom ? 0.4 : 1
                        width: ListView.view.width - 12

                        // While reordering the whole row is a drag handle; clicks don't play.
                        MouseArea {
                            id: reorderMouse

                            anchors.fill: parent
                            z: 10
                            visible: page.reordering
                            hoverEnabled: true
                            cursorShape: Qt.SizeVerCursor
                            preventStealing: true

                            // The row under the mouse, ready to drag.
                            Rectangle {
                                anchors.fill: parent
                                visible: reorderMouse.containsMouse && page.dragFrom < 0
                                radius: 8
                                color: "transparent"
                                border.color: Theme.accent
                            }
                            onPressed: (mouse) => {
                                page.dragViewY = mapToItem(albumFlick, mouse.x, mouse.y).y
                                page.dragFrom = albumRow.index
                            }
                            onPositionChanged: (mouse) => {
                                page.dragViewY = mapToItem(albumFlick, mouse.x, mouse.y).y
                                page.updateDrop()
                            }
                            onReleased: {
                                // Reset first: the move rebuilds the rows, destroying this handler's row.
                                const from = page.dragFrom
                                const to = page.dropAt
                                page.dragFrom = -1
                                page.dropAt = -1
                                page.moveTrack(from, to)
                            }
                            onCanceled: {
                                page.dragFrom = -1
                                page.dropAt = -1
                            }
                        }
                        number: index + 1
                        primary: modelData.title
                        secondary: modelData.composer || modelData.artist // composer; artist when the tag has none
                        flashing: index === page.flashTrack
                        trailing: modelData.durationMs > 0 ? page.formatTime(modelData.durationMs) : ""
                        trackUrl: modelData.url
                        onClicked: PlayerController.playTrack(LibraryController.albums.urlsOf(page.openAlbum), index)
                        onContextMenu: ApplicationWindow.window.openTrackMenu([modelData.url])
                    }
                }
            }

            // More by this artist: a row of their other albums; clicking one opens it.
            Card {
                Layout.fillWidth: true
                implicitHeight: moreByColumn.implicitHeight + 32
                visible: page.openAlbumMoreBy.length > 0

                ColumnLayout {
                    id: moreByColumn

                    anchors.fill: parent
                    anchors.margins: 16
                    spacing: 8

                    Label {
                        text: qsTr("More by %1").arg(page.openAlbumArtist)
                        font.pixelSize: 15
                        font.weight: Font.DemiBold
                        elide: Text.ElideRight
                        Layout.fillWidth: true
                    }
                    ListView {
                        id: moreByList

                        Layout.fillWidth: true
                        Layout.preferredHeight: contentItem.childrenRect.height // the tiles' own height
                        orientation: ListView.Horizontal
                        spacing: 4
                        clip: true
                        model: page.openAlbumMoreBy

                        // A mouse wheel scrolls the row sideways while it overflows, eased.
                        NumberAnimation {
                            id: moreByScroll
                            target: moreByList
                            property: "contentX"
                            duration: 200
                            easing.type: Easing.OutCubic
                        }
                        WheelHandler {
                            enabled: moreByList.contentWidth > moreByList.width
                            onWheel: (event) => {
                                const delta = event.angleDelta.y !== 0 ? event.angleDelta.y : event.angleDelta.x
                                const from = moreByScroll.running ? moreByScroll.to : moreByList.contentX
                                moreByScroll.stop()
                                moreByScroll.to = Math.max(0, Math.min(moreByList.contentWidth - moreByList.width, from - delta))
                                moreByScroll.start()
                            }
                        }

                        delegate: LibraryTile {
                            required property var modelData

                            width: 150 + 16
                            cover: modelData.coverUrl
                            primary: modelData.title
                            secondary: modelData.year > 0 ? String(modelData.year) : ""
                            onClicked: page.openAlbumOf(modelData.url, false)
                            onContextMenu: {}
                        }
                    }
                    EdgeFade {
                        flickable: moreByList
                        horizontal: true
                        topHeight: 40
                        bottomHeight: 40
                        Layout.preferredWidth: 0 // only a mask
                        Layout.preferredHeight: 0
                    }
                }
            }
        }
        }

        // Lists and the grid fade out at the bottom instead of a hard cut, and slightly at the top once scrolled.
        EdgeFade {
            flickable: page.openAlbum >= 0 ? albumFlick : page.genreList ? genreList : viewSettings.albums ? albumGrid : trackList
            bottomHeight: 140
        }
    }

    // Album page cover at full size; click or Esc closes it.
    Popup {
        id: coverViewer

        parent: Overlay.overlay
        anchors.centerIn: parent
        width: parent.width
        height: parent.height
        modal: true
        padding: 0
        // Only dims the page behind the cover.
        background: Item {}
        Overlay.modal: Rectangle { color: Qt.rgba(0, 0, 0, 0.6) }
        enter: null
        exit: null

        Image {
            anchors.fill: parent
            anchors.margins: 32
            source: coverViewer.opened ? page.openAlbumCover : ""
            fillMode: Image.PreserveAspectFit
            asynchronous: true
            smooth: true
            mipmap: true
        }

        MouseArea {
            anchors.fill: parent
            onClicked: coverViewer.close()
        }
    }
}
