import QtQuick
import QtQuick.Controls.Material
import QtQuick.Controls.impl // IconImage
import QtQuick.Effects
import QtQuick.Layouts
import MusicPlayer

// Listening tab: range switch, top artist (photo), top album and song (covers), then four totals:
// time listened (with a small chart of the days), plays, albums and artists heard; top lists below.
Flickable {
    id: page

    readonly property var daily: StatsController.dailyListening
    readonly property real dailyMax: daily.reduce((m, d) => Math.max(m, d.ms), 1)

    function plays(n) {
        return n === 1 ? qsTr("1 play") : qsTr("%1 plays").arg(n.toLocaleString(Qt.locale(), "f", 0))
    }
    function hours(ms) {
        const minutes = Math.floor(ms / 60000)
        return minutes < 60 ? minutes + "m" : Math.floor(minutes / 60) + "h " + (minutes % 60) + "m" // no "0h"
    }
    function summary(entry) {
        return hours(entry.listenedMs) + "  ·  " + plays(entry.playCount)
    }
    function playArtist(name) {
        // shortcut: filters every track in JS; add a LibraryController artist lookup if libraries get huge.
        const key = name.toLowerCase()
        const urls = LibraryController.tracksFor(LibraryController.albums.allUrls())
                                      .filter(t => t.artist.toLowerCase() === key).map(t => t.url)
        if (urls.length > 0)
            PlayerController.playTrack(urls, 0)
    }

    signal openArtist(string name)
    signal openAlbum(int row, url highlight)

    function openSong(url) {
        openAlbum(LibraryController.albums.rowForTrack(url), url)
    }

    clip: true
    contentHeight: column.implicitHeight
    boundsBehavior: Flickable.StopAtBounds
    Component.onCompleted: StatsController.refresh()

    // A picture card: image filling it, darkened at the bottom under a label, name and totals.
    component Highlight: Rectangle {
        id: card

        property string kind
        property var entry: ({})
        property string image
        property bool playButton: false
        signal play()

        radius: 18
        color: Theme.card
        visible: entry.title !== undefined
        // Rounded corners for the picture too (clip ignores the radius).
        layer.enabled: true
        layer.textureSize: Qt.size(width * Screen.devicePixelRatio, height * Screen.devicePixelRatio)
        layer.effect: MultiEffect {
            maskEnabled: true
            maskSource: cardMask
        }

        Rectangle {
            id: cardMask

            width: card.width
            height: card.height
            radius: card.radius
            visible: false
            layer.enabled: true
        }

        Image {
            anchors.fill: parent
            source: card.image
            sourceSize: Qt.size(width * 1.5, height * 1.5)
            fillMode: Image.PreserveAspectCrop
            asynchronous: true
        }
        Rectangle {
            anchors.fill: parent
            gradient: Gradient {
                GradientStop { position: 0.35; color: "transparent" }
                GradientStop { position: 1.0; color: Qt.rgba(0, 0, 0, 0.85) }
            }
        }
        ColumnLayout {
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.bottom: parent.bottom
            anchors.margins: 12
            anchors.rightMargin: card.playButton ? 70 : 12
            spacing: 0
            Label { text: card.kind; font.pixelSize: 13; color: Qt.rgba(1, 1, 1, 0.85) }
            Label {
                Layout.fillWidth: true
                text: card.entry.title || ""
                font.pixelSize: card.playButton ? 24 : 17
                font.bold: true
                elide: Text.ElideRight
            }
            Label {
                Layout.fillWidth: true
                text: card.entry.title !== undefined ? page.summary(card.entry) : ""
                font.pixelSize: 12
                color: Qt.rgba(1, 1, 1, 0.8)
                elide: Text.ElideRight
            }
        }
        RoundButton {
            anchors.right: parent.right
            anchors.bottom: parent.bottom
            anchors.margins: 10
            width: 52
            height: 52
            visible: card.playButton
            Accessible.name: qsTr("Play")
            icon.source: "../icons/play.svg"
            icon.width: 22
            icon.height: 22
            icon.color: Theme.onAccent
            Material.background: Theme.accent
            Material.elevation: 0
            onClicked: card.play()
        }
        signal open()
        TapHandler { onTapped: card.open() }
    }

    // A total: accent icon, big number, its name.
    component Tile: Rectangle {
        id: tile

        property string icon
        property string value
        property string label

        Layout.fillWidth: true
        Layout.preferredWidth: 1
        Layout.preferredHeight: 84
        radius: 18
        color: Qt.rgba(1, 1, 1, 0.06)
        border.color: Qt.rgba(1, 1, 1, 0.08)
        clip: true

        RowLayout {
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.top: parent.top
            anchors.margins: 14
            spacing: 12
            IconImage {
                source: "../icons/" + tile.icon + ".svg"
                sourceSize: Qt.size(28, 28)
                color: Theme.accent
            }
            ColumnLayout {
                Layout.fillWidth: true
                spacing: 0
                Label { text: tile.value; font.pixelSize: 20; font.bold: true }
                Label { text: tile.label; font.pixelSize: 13; color: Theme.muted }
            }
        }
    }

    // Ten most listened artists, albums or songs: tap opens the artist, the album, or the song's album.
    component TopList: ColumnLayout {
        id: topList

        property string title
        property string kind // "artist", "album" or "song"
        property var model

        Layout.fillWidth: true
        Layout.topMargin: 24
        spacing: 0

        Label {
            Layout.leftMargin: 16
            Layout.bottomMargin: 8
            text: topList.title
            font.pixelSize: 20
            font.bold: true
        }
        Repeater {
            model: topList.model
            delegate: ItemDelegate {
                id: entry

                required property int index
                required property string title
                required property string subtitle
                required property int playCount
                required property var listenedMs
                required property url url

                Layout.fillWidth: true
                Layout.preferredHeight: subtitle !== "" ? 56 : 44 // artists have one line
                visible: index < 10
                leftPadding: 16
                rightPadding: 16
                onClicked: topList.kind === "artist" ? page.openArtist(entry.title)
                         : topList.kind === "album" ? page.openAlbum(LibraryController.albums.rowForTrack(entry.url), "")
                         : page.openSong(entry.url)
                onPressAndHold: topList.kind === "song" ? ApplicationWindow.window.openTrackMenu([entry.url], entry.title, entry.subtitle)
                              : topList.kind === "album" ? ApplicationWindow.window.albumMenu(LibraryController.albums.rowForTrack(entry.url))
                              : undefined

                contentItem: RowLayout {
                    spacing: 14
                    Label { Layout.preferredWidth: 24; text: entry.index + 1; color: Theme.muted; font.pixelSize: 15 }
                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: 0
                        Label { Layout.fillWidth: true; text: entry.title; elide: Text.ElideRight; font.pixelSize: 16 }
                        Label {
                            Layout.fillWidth: true
                            text: entry.subtitle
                            elide: Text.ElideRight
                            color: Theme.muted
                            font.pixelSize: 13
                            visible: text !== ""
                        }
                    }
                    ColumnLayout {
                        spacing: 0
                        Label {
                            Layout.alignment: Qt.AlignRight
                            text: page.hours(entry.listenedMs)
                            font.pixelSize: 14
                        }
                        Label {
                            Layout.alignment: Qt.AlignRight
                            text: page.plays(entry.playCount)
                            color: Theme.muted
                            font.pixelSize: 12
                        }
                    }
                }
            }
        }
    }

    ColumnLayout {
        id: column

        width: page.width
        spacing: 12

        RowLayout {
            Layout.fillWidth: true
            Layout.topMargin: 20
            Layout.leftMargin: 16
            Layout.rightMargin: 16
            Label {
                Layout.fillWidth: true
                text: qsTr("Listening")
                font.pixelSize: 34
                font.bold: true
            }
            IconImage {
                source: "../icons/statistics.svg"
                sourceSize: Qt.size(28, 28)
                color: Theme.accent
            }
        }

        Rectangle { // range switch: one pill, the chosen part filled
            Layout.fillWidth: true
            Layout.leftMargin: 16
            Layout.rightMargin: 16
            Layout.preferredHeight: 44
            radius: height / 2
            color: Qt.rgba(1, 1, 1, 0.06)
            border.color: Qt.rgba(1, 1, 1, 0.1)

            RowLayout {
                anchors.fill: parent
                anchors.margins: 4
                spacing: 0
                Repeater {
                    model: [
                        { days: 7, label: qsTr("7 days") },
                        { days: 30, label: qsTr("30 days") },
                        { days: 90, label: qsTr("90 days") },
                        { days: 0, label: qsTr("All time") }
                    ]
                    delegate: AbstractButton {
                        id: range

                        required property var modelData
                        readonly property bool current: StatsController.rangeDays === modelData.days

                        Layout.fillWidth: true
                        Layout.preferredWidth: 1
                        Layout.fillHeight: true
                        onClicked: StatsController.rangeDays = modelData.days
                        background: Rectangle {
                            radius: height / 2
                            color: range.current ? Theme.accent : "transparent"
                            Behavior on color { ColorAnimation { duration: 150 } }
                        }
                        contentItem: Label {
                            text: range.modelData.label
                            horizontalAlignment: Text.AlignHCenter
                            verticalAlignment: Text.AlignVCenter
                            font.pixelSize: 14
                            color: range.current ? Theme.onAccent : "white"
                        }
                    }
                }
            }
        }

        Highlight {
            Layout.fillWidth: true
            Layout.leftMargin: 16
            Layout.rightMargin: 16
            Layout.preferredHeight: width * 0.62
            kind: qsTr("Top artist")
            entry: StatsController.topArtist
            image: StatsController.topArtist.image || ""
            playButton: true
            onPlay: page.playArtist(StatsController.topArtist.title)
            onOpen: page.openArtist(StatsController.topArtist.title)
        }

        RowLayout {
            Layout.fillWidth: true
            Layout.leftMargin: 16
            Layout.rightMargin: 16
            spacing: 12
            visible: StatsController.topAlbum.title !== undefined

            Highlight {
                Layout.fillWidth: true
                Layout.preferredWidth: 1
                Layout.preferredHeight: width
                kind: qsTr("Top album")
                entry: StatsController.topAlbum
                image: StatsController.topAlbum.image || ""
                onOpen: page.openAlbum(LibraryController.albums.rowForTrack(StatsController.topAlbum.url), "")
            }
            Highlight {
                Layout.fillWidth: true
                Layout.preferredWidth: 1
                Layout.preferredHeight: width
                kind: qsTr("Top track")
                entry: StatsController.topTrack
                image: StatsController.topTrack.image || ""
                onOpen: page.openSong(StatsController.topTrack.url)
            }
        }

        GridLayout {
            Layout.fillWidth: true
            Layout.leftMargin: 16
            Layout.rightMargin: 16
            columns: 2
            columnSpacing: 12
            rowSpacing: 12

            Tile {
                icon: "clock"
                value: page.hours(StatsController.totalListenedMs)
                label: qsTr("Listening time")

                Canvas { // time per day along the bottom edge
                    id: chart

                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.bottom: parent.bottom
                    height: 26
                    property var points: page.daily
                    onPointsChanged: requestPaint()
                    onWidthChanged: requestPaint()
                    onPaint: {
                        const ctx = getContext("2d")
                        ctx.reset()
                        const n = points.length
                        if (n < 2)
                            return
                        ctx.beginPath()
                        ctx.moveTo(0, height)
                        for (let i = 0; i < n; ++i)
                            ctx.lineTo(i / (n - 1) * width, height - 2 - points[i].ms / page.dailyMax * (height - 4))
                        ctx.lineTo(width, height)
                        ctx.closePath()
                        ctx.fillStyle = Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.35)
                        ctx.fill()
                    }
                }
            }
            Tile {
                icon: "play"
                value: StatsController.totalPlays.toLocaleString(Qt.locale(), "f", 0)
                label: qsTr("Total plays")
            }
            Tile {
                icon: "library"
                value: StatsController.uniqueAlbums.toLocaleString(Qt.locale(), "f", 0)
                label: qsTr("Unique albums")
            }
            Tile {
                icon: "music_note"
                value: StatsController.uniqueArtists.toLocaleString(Qt.locale(), "f", 0)
                label: qsTr("Unique artists")
            }
        }

        TopList { title: qsTr("Top artists"); kind: "artist"; model: StatsController.topArtists }
        TopList { title: qsTr("Top albums"); kind: "album"; model: StatsController.topAlbums }
        TopList { title: qsTr("Top songs"); kind: "song"; model: StatsController.topTracks }

        Item { Layout.preferredHeight: 170 } // room under the floating player and tabs
    }
}
