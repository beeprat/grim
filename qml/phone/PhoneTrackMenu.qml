import QtQuick
import QtQuick.Controls.Material
import QtQuick.Controls.impl // IconImage
import QtQuick.Layouts
import MusicPlayer

// Long-press sheet for songs and albums: play next, add to the queue or a playlist, favorite (one song) and rate
// (one song or a selection), go to the artist or album. Opened through PhoneMain's openTrackMenu().
Popup {
    id: sheet

    property var urls: []
    property string heading
    property string artist
    property bool choosingPlaylist: false
    property bool compact: false // from now playing: only rating, favorite and add to playlist
    property real rise: 1 // animating y itself would drop its binding and leave the sheet off screen
    property bool selection: false // songs picked in a list: they can be rated together, an album cannot
    property bool selectable: false // the song is in a list that can start a selection with it
    readonly property bool single: urls.length === 1
    readonly property url first: urls.length > 0 ? urls[0] : ""

    signal openArtist(string name)
    signal openAlbum(int row, url highlight)
    signal editInfo(var urls)
    signal adjustVolume(var urls)
    signal deleteSongs(var urls)
    signal select(var song)

    function commonRating() { // 0 if they differ
        const stars = LibraryController.rating(first)
        return urls.every(u => LibraryController.rating(u) === stars) ? stars : 0
    }

    function show(trackUrls, title, artistName, compactMenu) {
        urls = trackUrls
        heading = title
        artist = artistName
        compact = compactMenu === true
        choosingPlaylist = false
        open()
    }

    modal: true
    dim: true
    focus: true // Back closes the sheet, not the page under it
    x: 0
    y: parent.height - height * rise
    width: parent.width
    padding: 0
    topPadding: 12
    bottomPadding: 28
    Overlay.modal: Rectangle { color: Qt.rgba(0, 0, 0, 0.6); Behavior on opacity { NumberAnimation { duration: 200 } } }
    enter: Transition { NumberAnimation { property: "rise"; from: 0; to: 1; duration: 200; easing.type: Easing.OutCubic } }
    exit: Transition { NumberAnimation { property: "rise"; to: 0; duration: 160 } }
    background: Rectangle {
        color: Theme.card
        radius: 22
        Rectangle { // square off the bottom corners
            anchors.bottom: parent.bottom
            width: parent.width
            height: 22
            color: parent.color
        }
    }

    component Row: ItemDelegate {
        property string iconName

        Layout.fillWidth: true
        Layout.preferredHeight: 54
        leftPadding: 24
        icon.source: iconName !== "" ? "../icons/" + iconName + ".svg" : ""
        icon.width: 22
        icon.height: 22
        icon.color: Theme.accent
        font.pixelSize: 17
    }

    contentItem: ColumnLayout {
        spacing: 0

        Rectangle { // grab bar
            Layout.alignment: Qt.AlignHCenter
            Layout.bottomMargin: 10
            width: 40
            height: 4
            radius: 2
            color: Qt.rgba(1, 1, 1, 0.25)
        }
        Label {
            Layout.fillWidth: true
            Layout.leftMargin: 24
            Layout.rightMargin: 24
            text: sheet.heading
            font.pixelSize: 19
            font.bold: true
            elide: Text.ElideRight
        }
        Label {
            Layout.fillWidth: true
            Layout.leftMargin: 24
            Layout.rightMargin: 24
            Layout.bottomMargin: 8
            text: sheet.artist
            visible: text !== ""
            color: Theme.muted
            font.pixelSize: 15
            elide: Text.ElideRight
        }

        Item { // rating: tap, or swipe across the stars
            id: rating
            readonly property real stars: LibraryController.metaRevision >= 0 ? sheet.commonRating() : 0
            readonly property real shown: touch.swiping ? touch.value : stars
            readonly property int starWidth: 44

            Layout.leftMargin: 18
            Layout.bottomMargin: 4
            implicitWidth: 5 * starWidth
            implicitHeight: 44
            visible: (sheet.single || sheet.selection) && !sheet.choosingPlaylist

            Repeater {
                model: 5
                delegate: AbstractButton { // pressed by screen readers only: `touch` lies above
                    required property int index
                    readonly property real fill: Math.max(0, Math.min(1, rating.shown - index)) // 0, 0.5 or 1

                    x: index * rating.starWidth
                    width: rating.starWidth
                    height: rating.height
                    Accessible.name: qsTr("%1 stars").arg(index + 1)
                    onClicked: LibraryController.setRatings(sheet.urls, rating.stars === index + 1 ? 0 : index + 1)
                    contentItem: Item {
                        IconImage {
                            id: emptyStar
                            anchors.centerIn: parent
                            visible: fill < 1
                            source: "../icons/star_outline.svg"
                            sourceSize: Qt.size(28, 28)
                            color: Qt.alpha(Material.foreground, 0.3)
                        }
                        Item {
                            anchors.left: emptyStar.left
                            anchors.top: emptyStar.top
                            width: 28 * fill
                            height: 28
                            clip: true
                            IconImage {
                                source: "../icons/star.svg"
                                sourceSize: Qt.size(28, 28)
                                color: Theme.accent
                            }
                        }
                    }
                }
            }
            Label { // the finger hides the stars
                anchors.left: parent.right
                anchors.leftMargin: 12
                anchors.verticalCenter: parent.verticalCenter
                visible: touch.swiping
                text: touch.value.toFixed(1)
                font.pixelSize: 20
                font.weight: Font.DemiBold
                color: Theme.accent
            }
            MouseArea {
                id: touch
                // Half a star per half width, as StarRating on the desktop; left of the first star = 0.
                readonly property real value: Math.max(0, Math.min(5, Math.ceil(mouseX / (rating.starWidth / 2)) / 2))
                property real startX: 0
                property bool swiping: false

                anchors.fill: parent
                preventStealing: true
                onPressed: startX = mouseX
                onPositionChanged: if (Math.abs(mouseX - startX) > 8) swiping = true
                onCanceled: swiping = false
                onReleased: { // saved once, at the end; a tap on the current rating clears it
                    LibraryController.setRatings(sheet.urls, !swiping && value === rating.stars ? 0 : value)
                    swiping = false
                }
            }
        }

        ColumnLayout { // actions
            Layout.fillWidth: true
            visible: !sheet.choosingPlaylist
            spacing: 0

            Row {
                visible: sheet.selectable
                iconName: "check"
                text: qsTr("Select")
                onClicked: { sheet.close(); sheet.select(sheet.urls[0]) } // not `first`: a url property respells it, and lists compare text
            }
            Row {
                visible: !sheet.compact
                iconName: "next"
                text: qsTr("Play next")
                onClicked: { PlayerController.enqueue(sheet.urls, false); sheet.close() }
            }
            Row {
                visible: !sheet.compact
                iconName: "queue"
                text: qsTr("Add to queue")
                onClicked: { PlayerController.enqueue(sheet.urls, true); sheet.close() }
            }
            Row {
                iconName: "playlist"
                text: qsTr("Add to playlist")
                onClicked: sheet.choosingPlaylist = true
            }
            Row {
                readonly property bool favorite: LibraryController.metaRevision >= 0 && LibraryController.isFavorite(sheet.first)

                visible: sheet.single
                iconName: favorite ? "heart" : "heart_outline"
                text: favorite ? qsTr("Remove from favorites") : qsTr("Add to favorites")
                onClicked: LibraryController.toggleFavorite(sheet.first)
            }
            Row {
                visible: sheet.artist !== "" && !sheet.compact
                iconName: "statistics"
                text: qsTr("Go to artist")
                onClicked: { sheet.close(); sheet.openArtist(sheet.artist) }
            }
            Row {
                visible: sheet.single && !sheet.compact
                iconName: "library"
                text: qsTr("Go to album")
                onClicked: {
                    sheet.close()
                    sheet.openAlbum(LibraryController.albums.rowForTrack(sheet.first), sheet.first)
                }
            }
            Row {
                visible: !sheet.compact
                iconName: "edit"
                text: qsTr("Edit info")
                onClicked: { const urls = sheet.urls; sheet.close(); sheet.editInfo(urls) }
            }
            Row {
                visible: !sheet.compact
                iconName: "volume"
                text: qsTr("Volume adjustment")
                onClicked: { const urls = sheet.urls; sheet.close(); sheet.adjustVolume(urls) }
            }
            Row {
                visible: !sheet.compact
                iconName: "delete"
                text: qsTr("Delete")
                onClicked: { const urls = sheet.urls; sheet.close(); sheet.deleteSongs(urls) }
            }
        }

        ColumnLayout { // playlist chooser
            Layout.fillWidth: true
            visible: sheet.choosingPlaylist
            spacing: 0

            Row {
                iconName: "add"
                text: qsTr("New playlist")
                onClicked: {
                    sheet.close()
                    ApplicationWindow.window.newPlaylist(sheet.urls, sheet.selection ? "" : sheet.heading, false)
                }
            }
            Repeater {
                model: sheet.choosingPlaylist ? PlaylistController.playlists.filter(p => p.id !== 0) : []
                delegate: Row {
                    required property var modelData

                    iconName: "playlist"
                    text: modelData.name
                    onClicked: {
                        PlaylistController.addTracks(modelData.id, sheet.urls)
                        sheet.close()
                    }
                }
            }
        }
    }
}
