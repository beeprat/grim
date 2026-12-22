import QtQuick
import QtQuick.Controls.Material
import QtQuick.Layouts
import MusicPlayer

// Choosing what to download from an imported link: the playlist and save options on the left,
// its missing songs on the right. All are ticked at first.
Item {
    id: picker

    signal closeRequested()

    readonly property var result: SpotifyController.lastImport
    readonly property var missing: result.missing || []
    readonly property bool youtube: result.youtube === true // always saved as m4a
    // Indices into lastImport.missing.
    property var selected: []
    // What the list shows: the missing songs, searched and sorted.
    readonly property var rows: {
        const needle = searchField.text.trim().toLowerCase()
        // Songs already in the library have no row to tick (-1).
        const list = missing.map((song, i) => Object.assign({ row: i }, song))
            .concat((result.owned || []).map(song => Object.assign({ row: -1 }, song)))
            .sort((a, b) => a.order - b.order)
            .filter(s => (s.artist + " " + s.title).toLowerCase().includes(needle))
        const key = sortBox.currentValue
        if (key !== "")
            list.sort((a, b) => a[key].localeCompare(b[key]))
        return list
    }

    function totalMs(songs) {
        return songs.reduce((sum, song) => sum + song.durationMs, 0)
    }

    function length(ms) {
        const s = Math.round(ms / 1000)
        return Math.floor(s / 60) + ":" + String(s % 60).padStart(2, "0")
    }

    // Rough: grim.'s ffmpeg writes M4A and MP3 at 320 kbps, FLAC is around 900.
    readonly property int sizeMb: {
        const format = saveFormatBox.currentValue === "original" ? searchFormatBox.currentValue
                                                                 : saveFormatBox.currentValue
        const kbps = youtube ? 128 : format === "flac" ? 900 : 320
        return Math.round(totalMs(selected.map(i => missing[i]).filter(s => s)) / 1000 * kbps / 8 / 1000)
    }

    Connections {
        target: SpotifyController
        function onLastImportChanged() {
            if (SpotifyController.downloading)
                return
            searchField.text = ""
            picker.selected = [...Array(picker.missing.length).keys()]
        }
    }

    // The panel takes the cover's main color (black until it loads).
    DominantColor { id: coverColor; source: picker.result.cover || "" }

    Rectangle {
        id: side

        width: 250
        height: parent.height
        topLeftRadius: 16
        bottomLeftRadius: 16
        gradient: Gradient {
            GradientStop { position: 0.0; color: Qt.alpha(coverColor.color, 0.45) }
            GradientStop { position: 0.5; color: Qt.alpha(coverColor.color, 0.12) }
            GradientStop { position: 1.0; color: Qt.alpha(coverColor.color, 0.25) }
        }

        ColumnLayout {
            anchors.fill: parent
            anchors.margins: 24
            spacing: 10

            CoverArt {
                Layout.alignment: Qt.AlignHCenter
                Layout.preferredWidth: 180
                Layout.preferredHeight: 180
                source: picker.result.cover || ""
            }

            Label {
                Layout.fillWidth: true
                Layout.topMargin: 8
                text: picker.result.name || ""
                wrapMode: Text.Wrap
                maximumLineCount: 2
                elide: Text.ElideRight
                font.pixelSize: 22
                font.weight: Font.Bold
            }

            Label {
                Layout.fillWidth: true
                wrapMode: Text.Wrap
                opacity: 0.7
                text: picker.result.matched === 0
                      ? qsTr("None of the %1 songs of \"%2\" are in your library.").arg(picker.result.total).arg(picker.result.name)
                      : qsTr("%1 of %2 songs are already in your library.").arg(picker.result.matched ?? 0).arg(picker.result.total ?? 0)
            }

            Label {
                readonly property int minutes: Math.round(picker.totalMs(picker.missing) / 60000)

                text: qsTr("%1 songs").arg(picker.missing.length) + "  ·  ~ "
                      + (minutes >= 60 ? Math.floor(minutes / 60) + "h " : "") + (minutes % 60) + "m"
                opacity: 0.55
                font.pixelSize: 12
            }

            Item { Layout.fillHeight: true }

            Label { text: qsTr("Look for"); opacity: 0.7; visible: !picker.youtube }

            CompactComboBox {
                id: searchFormatBox

                visible: !picker.youtube
                Layout.fillWidth: true
                textRole: "name"
                valueRole: "value"
                model: [
                    { name: qsTr("Any"), value: "" },
                    { name: "FLAC", value: "flac" },
                    { name: "MP3", value: "mp3" },
                ]
                currentIndex: 1
            }

            Label { text: qsTr("Save as"); opacity: 0.7; visible: !picker.youtube }

            CompactComboBox {
                id: saveFormatBox

                visible: !picker.youtube
                Layout.fillWidth: true
                textRole: "name"
                valueRole: "value"
                model: [
                    { name: qsTr("Keep original"), value: "original" },
                    { name: "M4A (AAC)", value: "m4a" },
                    { name: "MP3", value: "mp3" },
                    { name: "FLAC", value: "flac" },
                ]
                currentIndex: Math.max(0, model.findIndex(f => f.value === SlskdController.downloadFormat))
            }

            Switch {
                text: qsTr("Save as playlist")
                checked: SpotifyController.makePlaylist
                onToggled: SpotifyController.makePlaylist = checked
            }
        }
    }

    // Where the panel's colors end.
    Rectangle {
        anchors.left: side.right
        width: 2
        height: parent.height
        color: Qt.alpha(coverColor.color, 0.8)
    }

    ColumnLayout {
        anchors.left: side.right
        anchors.right: parent.right
        anchors.top: parent.top
        anchors.bottom: parent.bottom
        anchors.margins: 20
        spacing: 10

        RowLayout {
            Layout.fillWidth: true

            Label {
                Layout.fillWidth: true
                text: qsTr("Download songs")
                font.pixelSize: 24
                font.weight: Font.Bold
            }

            RoundButton {
                flat: true
                Accessible.name: qsTr("Close")
                icon.source: "../icons/close.svg"
                onClicked: picker.closeRequested()
            }
        }

        Label {
            text: qsTr("Choose which songs you want to download.")
            opacity: 0.6
        }

        TextField {
            id: searchField

            Layout.fillWidth: true
            selectByMouse: true

            // Own hint: Material's placeholderText floats up on focus.
            Label {
                anchors.verticalCenter: parent.verticalCenter
                x: parent.leftPadding
                visible: searchField.text === ""
                text: qsTr("Search tracks...")
                opacity: 0.5
            }
        }

        RowLayout {
            Layout.fillWidth: true
            spacing: 8

            CheckBox {
                text: qsTr("Select all (%1)").arg(picker.missing.length)
                checked: picker.selected.length === picker.missing.length
                onClicked: picker.selected = checked ? [...Array(picker.missing.length).keys()] : []
            }

            Button {
                flat: true
                text: qsTr("Deselect all")
                onClicked: picker.selected = []
            }

            Item { Layout.fillWidth: true }

            CompactComboBox {
                id: sortBox

                Layout.preferredWidth: 170
                textRole: "name"
                valueRole: "value"
                model: [
                    { name: qsTr("Playlist order"), value: "" },
                    { name: qsTr("Title"), value: "title" },
                    { name: qsTr("Artist"), value: "artist" },
                ]
            }
        }

        Item {
            Layout.fillWidth: true
            Layout.fillHeight: true

            ListView {
                id: list

                anchors.fill: parent
                clip: true
                model: picker.rows
                ScrollBar.vertical: SlimScrollBar {}

                delegate: CheckBox {
                    id: songRow

                    required property var modelData
                    property string art
                    readonly property bool owned: modelData.row < 0

                    width: ListView.view.width - 10
                    height: 52
                    hoverEnabled: false
                    enabled: !owned
                    // Material's own vertical padding is too big for the 40 px cover: the box sat high.
                    topPadding: 0
                    bottomPadding: 0
                    Binding { target: songRow.indicator; property: "visible"; value: !songRow.owned }
                    text: modelData.artist + " – " + modelData.title // read aloud; also keeps the box on the left
                    checked: picker.selected.includes(modelData.row)
                    onClicked: picker.selected = checked ? picker.selected.concat([modelData.row])
                                                         : picker.selected.filter(i => i !== modelData.row)
                    Component.onCompleted: art = modelData.cover || SpotifyController.trackCover(modelData.uri)

                    Connections {
                        target: SpotifyController
                        function onTrackCoverFetched(uri, url) {
                            if (uri === songRow.modelData.uri)
                                songRow.art = url
                        }
                    }

                    contentItem: RowLayout {
                        spacing: 12

                        CoverArt {
                            Layout.leftMargin: songRow.indicator.width + songRow.spacing + 12
                            Layout.preferredWidth: 40
                            Layout.preferredHeight: 40
                            source: songRow.art
                        }

                        Label {
                            Layout.fillWidth: true
                            elide: Text.ElideRight
                            text: songRow.text
                            opacity: songRow.owned ? 0.45 : 1
                        }

                        Label {
                            visible: songRow.owned
                            text: qsTr("In library")
                            color: Theme.accent
                            font.pixelSize: 12
                        }

                        Label {
                            text: picker.length(songRow.modelData.durationMs)
                            opacity: 0.6
                            font.pixelSize: 12
                        }
                    }
                }
            }

            EdgeFade {
                flickable: list
                bottomHeight: 40
            }
        }

        Label {
            Layout.fillWidth: true
            visible: SpotifyController.errorText !== ""
            wrapMode: Text.Wrap
            text: SpotifyController.errorText
            color: Material.color(Material.Red, Material.Shade300)
        }

        RowLayout {
            Layout.fillWidth: true

            Label {
                Layout.fillWidth: true
                text: qsTr("Total size: ~ %1 MB").arg(picker.sizeMb)
                opacity: 0.6
                font.pixelSize: 12
            }

            AccentButton {
                text: qsTr("Download selected (%1)").arg(picker.selected.length)
                enabled: picker.selected.length > 0 // an empty list would download all
                onClicked: SpotifyController.downloadMissing(searchFormatBox.currentValue,
                                                             saveFormatBox.currentValue, picker.selected)
            }
        }
    }
}
