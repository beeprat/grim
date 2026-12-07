import QtQuick
import QtQuick.Controls.Material
import QtQuick.Controls.impl // IconImage
import QtQuick.Layouts
import MusicPlayer

// Search tab, laid out like MiniMoon: matching albums (cover, name, artist, a blue play arrow) above a
// search field at the bottom. Tapping a row opens the album; the arrow plays it.
Item {
    id: page

    signal openAlbum(int row, url highlight)
    signal openArtist(string name)

    // Every song once per page (the filter only narrows albums); artists and songs are matched here.
    readonly property var allTracks: LibraryController.tracksFor(LibraryController.albums.allUrls())
    readonly property string query: LibraryController.filter.toLowerCase()
    readonly property var songs: query === "" ? []
        : allTracks.filter(t => t.title.toLowerCase().includes(query)).slice(0, 8)
    readonly property var artists: {
        if (query === "")
            return []
        const seen = {}
        const found = []
        for (const t of allTracks) {
            const name = t.artist
            if (name && !seen[name] && name.toLowerCase().includes(query)) {
                seen[name] = true
                found.push(name)
                if (found.length === 6)
                    break
            }
        }
        return found
    }

    Component.onDestruction: LibraryController.filter = "" // the Albums tab shares the filter
    StackView.onActivated: field.forceActiveFocus() // straight to typing

    ListView {
        id: results

        anchors.fill: parent
        anchors.bottomMargin: field.height + 180
        clip: true
        model: LibraryController.filter === "" ? null : LibraryController.albums

        header: ColumnLayout {
            width: results.width
            spacing: 0

            component Heading: Label {
                Layout.leftMargin: 20
                Layout.topMargin: 24
                Layout.bottomMargin: 8
                color: Theme.muted
                font.pixelSize: 22
                font.bold: true
            }

            Heading {
                text: qsTr("Search your library")
                visible: page.query === ""
            }

            Heading { text: qsTr("Artists"); visible: page.artists.length > 0 }
            Repeater {
                model: page.artists
                delegate: ItemDelegate {
                    required property string modelData
                    Layout.fillWidth: true
                    leftPadding: 20
                    text: modelData
                    font.pixelSize: 18
                    icon.source: "../icons/statistics.svg"
                    icon.color: Theme.accent
                    onClicked: page.openArtist(modelData)
                }
            }

            Heading { text: qsTr("Songs"); visible: page.songs.length > 0 }
            Repeater {
                model: page.songs
                delegate: ItemDelegate {
                    id: song

                    required property var modelData
                    Layout.fillWidth: true
                    Layout.preferredHeight: 64
                    leftPadding: 20
                    rightPadding: 20
                    onClicked: page.openAlbum(LibraryController.albums.rowForTrack(modelData.url), modelData.url)
                    onPressAndHold: ApplicationWindow.window.openTrackMenu([modelData.url], modelData.title, modelData.artist)
                    contentItem: RowLayout {
                        spacing: 16
                        CoverArt {
                            Layout.preferredWidth: 46
                            Layout.preferredHeight: 46
                            source: song.modelData.coverUrl
                        }
                        ColumnLayout {
                            Layout.fillWidth: true
                            spacing: 0
                            Label { Layout.fillWidth: true; text: song.modelData.title; elide: Text.ElideRight; font.pixelSize: 17 }
                            Label { Layout.fillWidth: true; text: song.modelData.artist; elide: Text.ElideRight; color: Theme.muted; font.pixelSize: 14 }
                        }
                    }
                }
            }

            Heading { text: qsTr("Albums"); visible: page.query !== "" && results.count > 0 }
        }

        delegate: ItemDelegate {
            id: row

            required property int index
            required property string title
            required property string artist
            required property string coverUrl

            width: results.width
            height: 84
            leftPadding: 20
            rightPadding: 20
            onClicked: page.openAlbum(index, "")
            onPressAndHold: ApplicationWindow.window.albumMenu(index)

            Rectangle { // line under the text, as in MiniMoon
                x: 20 + 60 + 16
                anchors.bottom: parent.bottom
                width: parent.width - x - 20
                height: 1
                color: Qt.rgba(1, 1, 1, 0.1)
            }

            contentItem: RowLayout {
                spacing: 16
                CoverArt {
                    Layout.preferredWidth: 60
                    Layout.preferredHeight: 60
                    source: row.coverUrl
                }
                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: 0
                    Label {
                        Layout.fillWidth: true
                        text: row.title
                        elide: Text.ElideRight
                        font.pixelSize: 20
                    }
                    Label {
                        Layout.fillWidth: true
                        text: row.artist
                        elide: Text.ElideRight
                        font.pixelSize: 16
                    }
                }
                AbstractButton {
                    implicitWidth: 44
                    implicitHeight: 44
                    Accessible.name: qsTr("Play")
                    onClicked: {
                        ApplicationWindow.window.setPlayingFrom("album", row.title)
                        PlayerController.playTrack(LibraryController.albums.tracksOf(row.index).map(t => t.url), 0)
                    }
                    contentItem: IconImage {
                        source: "../icons/play.svg"
                        sourceSize: Qt.size(26, 26)
                        color: Theme.accent
                    }
                }
            }
        }
    }

    PhoneSearchField {
        id: field

        anchors.left: parent.left
        anchors.right: parent.right
        anchors.bottom: parent.bottom
        anchors.margins: 12
        anchors.bottomMargin: 12
        focus: true
    }
}
