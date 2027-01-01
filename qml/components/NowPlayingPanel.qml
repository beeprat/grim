import QtQuick
import QtQuick.Layouts
import QtQuick.Controls.Material
import MusicPlayer

// The current track: cover, title, album, artist, and the favorite / lyrics buttons.
// Fills its panel; the cover takes the room the text leaves.
Card {
    id: panel

    property bool queueHovered: false // a dragged song is over the queue button
    function overQueueButton(scenePos) {
        return queueButton.visible && queueButton.contains(queueButton.mapFromItem(null, scenePos.x, scenePos.y))
    }

    // The album or artist name was clicked; Main opens it in the library.
    signal albumClicked()
    signal artistClicked()

    // Set by the classic (default) layout: the cover size, as the side column had it; the panel's
    // implicitHeight then fits it. -1: the cover takes the room the text leaves.
    property real fixedCoverSide: -1
    // What the title, album and artist sizes scale with. Main passes the classic cover size, so the
    // text stays the same when the panel is moved or resized (it only follows window size and zoom).
    property real classicScale: -1
    readonly property real textScale: classicScale >= 0 ? classicScale
                                      : Math.min(300, wide ? (width - margin * 3) * 0.55 : width - margin * 2, height * 1.4)

    // The arranged panel takes any shape: cover beside the text when wide, buttons under it when narrow.
    readonly property bool wide: fixedCoverSide < 0 && width > height * 1.4 && width >= 260
    readonly property bool narrow: fixedCoverSide < 0 && width < 170
    readonly property real margin: fixedCoverSide < 0 && Math.min(width, height) < 180 ? 8 : 16

    implicitHeight: info.implicitHeight + 32

    GridLayout {
        id: info

        anchors.left: parent.left
        anchors.right: parent.right
        anchors.verticalCenter: parent.verticalCenter
        anchors.margins: panel.margin
        columns: panel.wide ? 2 : 1
        rowSpacing: 0
        columnSpacing: panel.margin

        CoverArt {
            id: cover

            // Square: as wide as the card, as tall as the room the text below leaves.
            readonly property real side: panel.fixedCoverSide >= 0 ? panel.fixedCoverSide
                                         : panel.wide ? Math.min(panel.height - panel.margin * 2, panel.width * 0.45)
                                         : Math.max(0, Math.min(panel.width - panel.margin * 2,
                                                                panel.height - panel.margin * 2 - 10 - textBlock.implicitHeight))

            visible: panel.fixedCoverSide >= 0 || side >= 40

            Layout.preferredWidth: side
            Layout.preferredHeight: side
            Layout.alignment: Qt.AlignHCenter
            Layout.bottomMargin: panel.wide ? 0 : 10
            source: PlayerController.coverUrl
        }

        // Title, album and artist on the left; the buttons stacked on the right, so long
        // titles get the full width instead of sharing it with three buttons.
        GridLayout {
            id: textBlock

            Layout.fillWidth: true
            columns: panel.narrow ? 1 : 2
            columnSpacing: 4
            rowSpacing: 4

            ColumnLayout {
                Layout.fillWidth: true
                Layout.alignment: Qt.AlignTop
                spacing: 0

                Label {
                    id: titleLabel

                    Layout.fillWidth: true
                    text: PlayerController.hasTrack ? PlayerController.title : qsTr("Nothing playing")
                    // Long titles get a second line before they are cut.
                    wrapMode: Text.Wrap
                    maximumLineCount: panel.fixedCoverSide < 0 && panel.height < 160 ? 1 : 2
                    elide: Text.ElideRight
                    font.pixelSize: Math.max(14, Math.round(panel.textScale * 0.07))
                    font.weight: Font.DemiBold
                    opacity: PlayerController.hasTrack ? 1 : 0.5
                }

                Label {
                    id: albumLabel

                    Layout.fillWidth: true
                    visible: text !== "" && (panel.fixedCoverSide >= 0 || panel.height >= 70) // a squeezed panel: title only
                    text: PlayerController.album
                    elide: Text.ElideRight
                    font.pixelSize: Math.max(12, Math.round(panel.textScale * 0.055))
                    font.underline: albumMouse.containsMouse
                    opacity: albumMouse.containsMouse ? 1 : 0.75

                    MouseArea {
                        id: albumMouse

                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: panel.albumClicked()
                    }

                }

                Label {
                    id: artistLabel

                    Layout.fillWidth: true
                    visible: text !== "" && (panel.fixedCoverSide >= 0 || panel.height >= 90)
                    text: PlayerController.artist
                    elide: Text.ElideRight
                    font.pixelSize: Math.max(11, Math.round(panel.textScale * 0.05))
                    font.underline: artistMouse.containsMouse
                    opacity: artistMouse.containsMouse ? 1 : 0.55

                    MouseArea {
                        id: artistMouse

                        // Only over the name, not the empty rest of the line.
                        width: Math.min(parent.contentWidth, parent.width)
                        height: parent.height
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: panel.artistClicked()
                    }

                }
            }

            GridLayout {
                Layout.alignment: panel.narrow ? Qt.AlignHCenter : Qt.AlignTop
                columns: panel.narrow ? 3 : 1
                rowSpacing: 0
                columnSpacing: 2

                // Compact: full-size tool buttons would make the stack much taller than the text.
                HeartButton {
                    Layout.preferredWidth: 26
                    // As tall as the title's first line: centered beside it.
                    Layout.preferredHeight: titleLabel.height / Math.max(1, titleLabel.lineCount)
                    padding: 0
                    topInset: 0
                    bottomInset: 0
                    background: Item {} // just the heart: no hover highlight or ripple here
                    visible: PlayerController.hasTrack
                    url: PlayerController.url
                }

                IconButton {
                    Layout.preferredWidth: 26
                    Layout.preferredHeight: albumLabel.visible ? albumLabel.height : 20
                    padding: 0
                    topInset: 0
                    bottomInset: 0
                    background: Item {}
                    iconName: "lyrics"
                    iconSize: 18
                    tip: ApplicationWindow.window.lyricsVisible ? qsTr("Hide lyrics") : qsTr("Show lyrics")
                    toggle: true
                    active: ApplicationWindow.window.lyricsVisible
                    onClicked: ApplicationWindow.window.lyricsVisible = !ApplicationWindow.window.lyricsVisible
                }

                IconButton {
                    Layout.preferredWidth: 26
                    Layout.preferredHeight: artistLabel.visible ? artistLabel.height : 20
                    padding: 0
                    topInset: 0
                    bottomInset: 0
                    background: Item {}
                    iconName: "playlist"
                    iconSize: 22 // its glyph is narrower than the others: matches them visually
                    tip: qsTr("Up next")
                    toggle: true
                    id: queueButton
                    active: ApplicationWindow.window.queueOpen || panel.queueHovered
                    onClicked: ApplicationWindow.window.toggleQueue()
                }
            }
        }

    }

    TapHandler {
        acceptedButtons: Qt.RightButton
        enabled: PlayerController.hasTrack
        onTapped: ApplicationWindow.window.openTrackMenu([PlayerController.url])
    }
}
