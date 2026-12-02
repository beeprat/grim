import QtQuick
import QtQuick.Controls.Material
import QtQuick.Controls.impl // IconImage
import QtQuick.Effects
import QtQuick.Layouts
import MusicPlayer

// Phone start page: greeting and "Home" with a play-all button, a featured album (cover on a record,
// Play pill), quick-action tiles, then Recently added (tiles), Recently played (cards with a play button)
// and Recently released (tiles).
Flickable {
    id: home

    property var recentlyAdded: []
    property var recentlyPlayed: []
    property var recentlyReleased: []
    readonly property var featured: recentlyAdded.length > 0 ? recentlyAdded[0] : null

    signal openAlbum(int row)

    function reload() {
        const albums = LibraryController.albums
        recentlyAdded = albums.recentlyAdded(20)
        recentlyPlayed = StatsController.homeAlbums(true, 20)
        // shortcut: sorts every album in JS; add an AlbumsModel::recentlyReleased if libraries get huge.
        recentlyReleased = albums.recentlyAdded(1000000).filter(a => a.year > 0)
                                 .sort((a, b) => b.year - a.year).slice(0, 20)
    }


    clip: true
    contentWidth: width
    flickableDirection: Flickable.VerticalFlick
    contentHeight: column.implicitHeight
    boundsBehavior: Flickable.StopAtBounds
    Component.onCompleted: reload()

    Connections {
        target: LibraryController.albums
        function onCountChanged() { home.reload() }
    }

    Rectangle { // accent glow behind the header, as in the mock-up
        width: home.width
        height: 520
        gradient: Gradient {
            orientation: Gradient.Horizontal
            GradientStop { position: 0.3; color: "transparent" }
            GradientStop { position: 1.0; color: Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.22) }
        }
        Rectangle {
            anchors.fill: parent
            gradient: Gradient {
                GradientStop { position: 0.5; color: "transparent" }
                GradientStop { position: 1.0; color: Theme.window }
            }
        }
    }

    component RowTitle: Label {
        Layout.leftMargin: 20
        Layout.topMargin: 22
        Layout.bottomMargin: 10
        font.pixelSize: 22
        font.bold: true
    }

    component TileRow: ListView {
        id: tiles

        property var entries: []
        readonly property real tileWidth: (home.width - 20 - 3 * 12) / 4.15 // four tiles and a peek

        Layout.fillWidth: true
        Layout.preferredHeight: tileWidth + 80
        visible: entries.length > 0
        orientation: ListView.Horizontal
        leftMargin: 14
        rightMargin: 14
        spacing: 12
        clip: true
        model: entries

        delegate: ItemDelegate {
            id: tile

            required property var modelData

            width: tiles.tileWidth
            height: tiles.height
            padding: 0
            background: null
            onClicked: home.openAlbum(LibraryController.albums.rowForTrack(modelData.url))

            contentItem: ColumnLayout {
                spacing: 1
                CoverArt {
                    Layout.fillWidth: true
                    Layout.preferredHeight: tiles.tileWidth
                    Layout.bottomMargin: 6
                    source: tile.modelData.coverUrl
                }
                Label {
                    Layout.fillWidth: true
                    text: tile.modelData.title
                    wrapMode: Text.Wrap
                    maximumLineCount: 2
                    elide: Text.ElideRight
                    font.pixelSize: 13
                    font.weight: Font.DemiBold
                }
                Label {
                    Layout.fillWidth: true
                    text: tile.modelData.artist
                    elide: Text.ElideRight
                    font.pixelSize: 12
                    color: Theme.muted
                }
                Item { Layout.fillHeight: true }
            }
        }
    }

    ColumnLayout {
        id: column

        width: home.width
        spacing: 0

        Label {
            Layout.alignment: Qt.AlignHCenter
            Layout.topMargin: 18
            text: "grim." // app name, not translated
            font.pixelSize: 22
            font.bold: true
        }

        RowLayout {
            Layout.fillWidth: true
            Layout.topMargin: 18
            Layout.leftMargin: 20
            Layout.rightMargin: 20
            visible: home.featured !== null
            spacing: 0

            Item {
                id: disc

                readonly property real side: Math.min(160, home.width * 0.3)

                Layout.preferredWidth: side * 1.45
                Layout.preferredHeight: side

                Rectangle { // the record
                    x: parent.side * 0.45
                    width: parent.side
                    height: width
                    radius: width / 2
                    color: "#111"
                    border.color: "#2a2a2a"
                    border.width: 1
                    Repeater {
                        model: 4
                        Rectangle {
                            required property int index
                            anchors.centerIn: parent
                            width: parent.width * (0.88 - index * 0.12)
                            height: width
                            radius: width / 2
                            color: "transparent"
                            border.color: Qt.rgba(1, 1, 1, 0.06)
                        }
                    }
                    Rectangle {
                        anchors.centerIn: parent
                        width: parent.width * 0.34
                        height: width
                        radius: width / 2
                        color: Theme.accent
                        Rectangle {
                            anchors.centerIn: parent
                            width: 6; height: 6; radius: 3
                            color: "#111"
                        }
                    }
                }
                CoverArt {
                    width: parent.side
                    height: width
                    source: home.featured ? home.featured.coverUrl : ""
                    TapHandler {
                        onTapped: home.openAlbum(LibraryController.albums.rowForTrack(home.featured.url))
                    }
                }
            }

            ColumnLayout {
                Layout.fillWidth: true
                Layout.maximumWidth: home.width - 40 - 14 - disc.Layout.preferredWidth
                Layout.leftMargin: 14
                spacing: 4

                Label {
                    Layout.fillWidth: true
                    text: qsTr("FEATURED ALBUM")
                    color: Theme.accent
                    font.pixelSize: 11
                    font.letterSpacing: 3
                    elide: Text.ElideRight
                }
                Label {
                    Layout.fillWidth: true
                    text: home.featured ? home.featured.title : ""
                    font.pixelSize: 26
                    font.bold: true
                    wrapMode: Text.Wrap
                    maximumLineCount: 3
                    elide: Text.ElideRight
                    lineHeight: 0.95
                }
                Label {
                    Layout.fillWidth: true
                    text: home.featured ? home.featured.artist : ""
                    color: Theme.muted
                    font.pixelSize: 16
                    elide: Text.ElideRight
                }
            }
        }

        Rectangle {
            Layout.fillWidth: true
            Layout.topMargin: 22
            Layout.leftMargin: 20
            Layout.rightMargin: 20
            Layout.preferredHeight: 1
            color: Qt.rgba(1, 1, 1, 0.12)
        }

        RowLayout { // library counts
            Layout.fillWidth: true
            Layout.topMargin: 18
            Layout.leftMargin: 16
            Layout.rightMargin: 16
            spacing: 10

            Repeater {
                model: [
                    { value: LibraryController.albums.count, label: qsTr("Albums"), icon: "library" },
                    { value: LibraryController.tracks.count, label: qsTr("Tracks"), icon: "music_note" },
                    { value: Math.round(StatsController.allTimeListenedMs / 3600000), label: qsTr("hours"), icon: "clock" }
                ]
                delegate: Rectangle {
                    required property var modelData

                    Layout.fillWidth: true
                    Layout.preferredWidth: 1
                    Layout.preferredHeight: 58
                    radius: 14
                    color: Qt.rgba(1, 1, 1, 0.05)
                    border.color: Qt.rgba(1, 1, 1, 0.06)

                    RowLayout {
                        anchors.centerIn: parent
                        spacing: 10
                        IconImage {
                            source: "../icons/" + modelData.icon + ".svg"
                            sourceSize: Qt.size(24, 24)
                            color: Theme.accent
                        }
                    ColumnLayout {
                        spacing: 0
                        Label {
                            Layout.alignment: Qt.AlignHCenter
                            text: modelData.value.toLocaleString(Qt.locale(), "f", 0)
                            font.pixelSize: 19
                            font.bold: true
                        }
                        Label {
                            Layout.alignment: Qt.AlignHCenter
                            text: modelData.label
                            color: Theme.muted
                            font.pixelSize: 12
                        }
                    }
                    }
                }
            }
        }

        RowTitle { text: qsTr("Recently added") + "  ›"; visible: home.recentlyAdded.length > 0 }
        TileRow { entries: home.recentlyAdded }

        RowTitle { text: qsTr("Recently played") + "  ›"; visible: home.recentlyPlayed.length > 0 }
        TileRow { entries: home.recentlyPlayed }

        RowTitle { text: qsTr("Recently released") + "  ›"; visible: home.recentlyReleased.length > 0 }
        TileRow { entries: home.recentlyReleased }

        Item { Layout.preferredHeight: 170 } // room under the floating player and tabs
    }
}
