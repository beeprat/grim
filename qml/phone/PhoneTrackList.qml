import QtQuick
import QtQuick.Controls.Material
import QtQuick.Controls.impl // IconImage
import QtQuick.Effects
import QtQuick.Layouts
import QtQuick.Shapes
import MusicPlayer

// Album or playlist: back button, centered rounded cover, name, artist in the accent color, genre and
// year, Play and Shuffle side by side, then the numbered songs with lines between them.
ListView {
    id: list

    property string heading
    property string subheading
    property string cover
    property var tracks: []
    property int year: 0 // set for albums; with it the genre line shows

    readonly property string details: {
        const parts = []
        if (tracks.length > 0 && tracks[0].genre)
            parts.push(tracks[0].genre)
        if (year > 0)
            parts.push(year)
        return year > 0 ? parts.join(" · ").toUpperCase() : ""
    }

    property url highlightUrl // a song to point out (opened from Listening): tinted, scrolled to
    property bool artistLink: false // album pages: the artist name opens the artist
    property string source // "album", "playlist" or "library": now playing's "Playing from"
    property bool albumsButton: false // the Tracks tab: a button back to the album grid
    // Album pages end with who wrote the songs: the composers, else the artist.
    readonly property string composers: {
        if (source !== "album")
            return ""
        const names = []
        for (const t of tracks)
            for (const name of (t.composer || "").split(", "))
                if (name !== "" && !names.includes(name))
                    names.push(name)
        return names.length > 0 ? names.join(", ") : subheading
    }

    signal back()
    signal openArtist(string name)
    signal showAlbums()

    Component.onCompleted: {
        const at = tracks.findIndex(t => t.url.toString() === highlightUrl.toString())
        if (at >= 0)
            Qt.callLater(() => list.positionViewAtIndex(at, ListView.Center))
        unhighlight.start()
    }
    Timer { id: unhighlight; interval: 1000; onTriggered: list.highlightUrl = "" }

    function urls() {
        return tracks.map(t => t.url)
    }

    function play(index, shuffle) {
        ApplicationWindow.window.setPlayingFrom(source, source === "library" ? "" : heading)
        PlayerController.shuffle = shuffle
        PlayerController.playTrack(urls(), index)
    }

    clip: true
    model: tracks
    boundsBehavior: Flickable.StopAtBounds
    footer: Label {
        width: list.width
        topPadding: 20
        bottomPadding: 24
        leftPadding: 20
        rightPadding: 20
        text: list.composers !== "" ? qsTr("Composer: %1").arg(list.composers) : ""
        wrapMode: Text.Wrap
        color: Theme.muted
        font.pixelSize: 14
    }

    Shape { // album pages: the cover's most common color glowing from behind the cover, out into black
        parent: list // not the scrolling content
        anchors.fill: parent
        z: -1
        visible: list.cover !== ""
        preferredRendererType: Shape.CurveRenderer

        DominantColor { id: coverColor; source: list.cover }
        ShapePath {
            strokeWidth: -1
            fillGradient: RadialGradient {
                centerX: list.width / 2
                centerY: 60 + list.width * 0.34 // the cover's middle
                centerRadius: list.width * 0.85
                focalX: centerX
                focalY: centerY
                GradientStop { position: 0; color: coverColor.dimmed }
                GradientStop { position: 1; color: "black" }
            }
            PathLine { x: list.width; y: 0 }
            PathLine { x: list.width; y: list.height }
            PathLine { x: 0; y: list.height }
            PathLine { x: 0; y: 0 }
        }
    }

    DragHandler { // swipe right: back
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

    header: ColumnLayout {
        width: list.width
        spacing: 0

        RowLayout {
            Layout.fillWidth: true
            Layout.leftMargin: 8
            Layout.rightMargin: 8
            Layout.topMargin: 6

            RoundButton {
                flat: true
                Accessible.name: qsTr("Back")
                icon.source: "../icons/back.svg"
                icon.width: 24
                icon.height: 24
                icon.color: Theme.accent
                onClicked: list.back()
            }
            Item { Layout.fillWidth: true }
            RoundButton { // Tracks tab: back to the album grid (the bottom bar follows)
                visible: list.albumsButton
                flat: true
                Accessible.name: qsTr("Albums")
                icon.source: "../icons/library.svg"
                icon.width: 24
                icon.height: 24
                icon.color: Theme.accent
                onClicked: list.showAlbums()
            }
        }

        Item { // cover with rounded corners (clip alone ignores the radius)
            Layout.alignment: Qt.AlignHCenter
            Layout.preferredWidth: list.width * 0.68
            Layout.preferredHeight: list.width * 0.68
            visible: list.cover !== ""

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
            text: list.heading
            font.pixelSize: 22
            font.bold: true
            wrapMode: Text.Wrap
            maximumLineCount: 2
            elide: Text.ElideRight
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
            Layout.fillWidth: true
            Layout.margins: 16
            Layout.topMargin: 18
            spacing: 16

            Pill {
                text: qsTr("Play")
                icon.source: "../icons/play.svg"
                onClicked: list.play(0, false)
            }
            Pill {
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
        // On an album the artist line shows only for guests (another artist than the album's).
        readonly property bool showArtist: modelData.artist !== "" && modelData.artist !== list.subheading

        width: list.width
        height: showArtist ? 72 : 58
        leftPadding: 20
        rightPadding: 20
        onClicked: list.play(index, PlayerController.shuffle)
        onPressAndHold: ApplicationWindow.window.openTrackMenu([modelData.url], modelData.title, modelData.artist)
        background: Rectangle {
            color: row.modelData.url.toString() === list.highlightUrl.toString()
                   ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.18)
                   : row.pressed ? Qt.rgba(1, 1, 1, 0.06) : "transparent"
            Behavior on color { ColorAnimation { duration: 400 } }
        }

        Rectangle { // line above each song
            x: 20
            width: parent.width - 40
            height: 1
            color: Qt.rgba(1, 1, 1, 0.1)
        }

        contentItem: RowLayout {
            spacing: 16
            Label {
                Layout.preferredWidth: 22
                text: row.index + 1
                color: Theme.muted
                font.pixelSize: 16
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
                    text: row.modelData.artist
                    elide: Text.ElideRight
                    color: Theme.muted
                    font.pixelSize: 16
                    visible: row.showArtist
                }
            }
            Label {
                text: ApplicationWindow.window.formatMs(row.modelData.durationMs)
                color: Theme.muted
                font.pixelSize: 17
            }
        }
    }
}
