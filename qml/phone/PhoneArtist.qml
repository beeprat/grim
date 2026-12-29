import QtQuick
import QtQuick.Controls.Material
import QtQuick.Controls.impl // IconImage
import QtQuick.Effects
import QtQuick.Dialogs
import QtQuick.Layouts
import MusicPlayer

// Artist page: photo header with the name, what was listened to (plays, time), Play and Shuffle over all
// their songs, then their albums (newest first) in a grid.
Flickable {
    id: page

    required property string artist
    property url photo: StatsController.artistImage(artist)
    property var framing: StatsController.artistFraming(artist) // adjusted on the computer
    readonly property var albums: LibraryController.albums.albumsBy(artist, "")
    readonly property var stats: StatsController.artistStats(artist)

    signal back()
    signal openAlbum(int row)

    function urls() {
        let all = []
        for (const album of albums)
            all = all.concat(LibraryController.albums.urlsOf(LibraryController.albums.rowForTrack(album.url)))
        return all
    }
    function play(shuffle) {
        const list = urls()
        if (list.length === 0)
            return
        ApplicationWindow.window.setPlayingFrom("artist", page.artist)
        PlayerController.shuffle = shuffle
        PlayerController.playTrack(list, shuffle ? Math.floor(Math.random() * list.length) : 0)
    }
    function plays(n) {
        return n === 1 ? qsTr("1 play") : qsTr("%1 plays").arg(n.toLocaleString(Qt.locale(), "f", 0))
    }
    function hours(ms) {
        const minutes = Math.floor(ms / 60000)
        return minutes < 60 ? minutes + "m" : Math.floor(minutes / 60) + "h " + (minutes % 60) + "m" // no "0h"
    }

    clip: false // the window fades the page out above the player and tabs
    contentHeight: column.implicitHeight
    boundsBehavior: Flickable.StopAtBounds

    Connections {
        target: StatsController
        function onArtistImageReady(name, file) {
            if (name === page.artist)
                page.photo = file
        }
        function onArtistFramingChanged(name) {
            if (name.toLowerCase() === page.artist.toLowerCase())
                page.framing = StatsController.artistFraming(page.artist)
        }
        function onArtistImageNotFound(name) {
            if (name === page.artist)
                ApplicationWindow.window.showToast(qsTr("No picture of %1 found there.").arg(name))
        }
    }

    DragHandler { // swipe right: back
        enabled: !ApplicationWindow.window?.covered // not through a popup on top
        target: null
        yAxis.enabled: false
        onActiveChanged: if (!active && centroid.scenePosition.x - centroid.scenePressPosition.x > 100) page.back()
    }

    component Pill: RoundButton {
        Layout.fillWidth: true
        Layout.preferredWidth: 1
        Layout.preferredHeight: 52
        radius: 16
        font.pixelSize: 17
        font.bold: true
        font.capitalization: Font.MixedCase
        icon.width: 20
        icon.height: 20
        icon.color: Theme.accent
        Material.foreground: Theme.accent
        Material.background: Qt.rgba(1, 1, 1, 0.09)
        Material.elevation: 0
        enabled: page.albums.length > 0
    }

    ColumnLayout {
        id: column

        width: page.width
        spacing: 0

        Item { // photo, fading into the page, the name over its bottom
            Layout.fillWidth: true
            Layout.preferredHeight: page.width * 0.75

            Rectangle {
                anchors.fill: parent
                color: Theme.card
                FramedImage {
                    anchors.fill: parent
                    source: page.photo
                    framing: page.framing
                    sourceSize.width: width * 2
                }
            }
            Rectangle {
                anchors.fill: parent
                gradient: Gradient {
                    GradientStop { position: 0.4; color: "transparent" }
                    GradientStop { position: 1.0; color: "black" }
                }
            }
            RoundButton {
                x: 10
                y: 10
                Accessible.name: qsTr("Back")
                icon.source: "../icons/back.svg"
                icon.width: 22
                icon.height: 22
                icon.color: "white"
                Material.background: Qt.rgba(0, 0, 0, 0.5)
                Material.elevation: 0
                onClicked: page.back()
            }
            RoundButton {
                id: photoButton

                anchors.right: parent.right
                anchors.rightMargin: 10
                y: 10
                Accessible.name: qsTr("Change picture")
                icon.source: "../icons/edit.svg"
                icon.width: 22
                icon.height: 22
                icon.color: "white"
                Material.background: Qt.rgba(0, 0, 0, 0.5)
                Material.elevation: 0
                onClicked: photoMenu.open()

                Menu {
                    id: photoMenu

                    x: photoButton.width - width
                    y: photoButton.height
                    MenuItem {
                        text: "YouTube Music"
                        onTriggered: StatsController.changeArtistImage(page.artist, "youtube")
                    }
                    MenuItem {
                        text: "Deezer"
                        onTriggered: StatsController.changeArtistImage(page.artist, "deezer")
                    }
                    MenuItem {
                        text: qsTr("Choose a picture…")
                        onTriggered: photoFile.open()
                    }
                }
            }
            Label {
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.bottom: parent.bottom
                anchors.leftMargin: 16
                anchors.rightMargin: 16
                anchors.bottomMargin: 2
                text: page.artist
                font.pixelSize: 32
                font.bold: true
                elide: Text.ElideRight
            }
        }

        Label {
            Layout.leftMargin: 16
            Layout.topMargin: 0
            text: (page.albums.length === 1 ? qsTr("1 album") : qsTr("%1 albums").arg(page.albums.length)) + "  ·  "
                  + page.plays(page.stats.playCount || 0) + "  ·  " + page.hours(page.stats.listenedMs || 0)
            color: Theme.muted
            font.pixelSize: 14
        }

        RowLayout {
            Layout.fillWidth: true
            Layout.margins: 16
            spacing: 12
            Pill { text: qsTr("Play"); icon.source: "../icons/play.svg"; onClicked: page.play(false) }
            Pill { text: qsTr("Shuffle"); icon.source: "../icons/shuffle.svg"; onClicked: page.play(true) }
        }

        Label {
            Layout.leftMargin: 16
            Layout.topMargin: 4
            Layout.bottomMargin: 10
            text: qsTr("Albums")
            font.pixelSize: 20
            font.bold: true
        }

        GridLayout {
            Layout.fillWidth: true
            Layout.leftMargin: 16
            Layout.rightMargin: 16
            columns: 2
            columnSpacing: 12
            rowSpacing: 16

            Repeater {
                model: page.albums
                delegate: ItemDelegate {
                    id: tile

                    required property var modelData

                    Layout.preferredWidth: (page.width - 32 - 12) / 2 // two per row, even when there is one
                    padding: 0
                    background: null
                    onClicked: page.openAlbum(LibraryController.albums.rowForTrack(modelData.url))
                    onPressAndHold: ApplicationWindow.window.albumMenu(LibraryController.albums.rowForTrack(modelData.url))

                    contentItem: ColumnLayout {
                        spacing: 2
                        CoverArt {
                            Layout.fillWidth: true
                            Layout.preferredHeight: width
                            Layout.bottomMargin: 6
                            source: tile.modelData.coverUrl
                        }
                        Label {
                            Layout.fillWidth: true
                            text: tile.modelData.title
                            elide: Text.ElideRight
                            font.pixelSize: 15
                            font.weight: Font.DemiBold
                        }
                        Label {
                            Layout.fillWidth: true
                            text: tile.modelData.year > 0 ? tile.modelData.year : ""
                            color: Theme.muted
                            font.pixelSize: 13
                        }
                    }
                }
            }
        }

        Item { Layout.preferredHeight: 24 } // pages end above the floating player and tabs
    }

    FileDialog {
        id: photoFile

        nameFilters: [qsTr("Images (*.jpg *.jpeg *.png *.webp *.bmp)")]
        onAccepted: StatsController.changeArtistImageFile(page.artist, selectedFile)
    }
}
