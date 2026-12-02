import QtQuick
import QtQuick.Controls.Material
import QtQuick.Controls.impl // IconImage
import QtQuick.Effects
import QtQuick.Layouts
import MusicPlayer

// Full-screen now playing, laid out like MiniMoon: the blurred cover tints the page; grab handle, big
// rounded cover (or the lyrics), title with a menu button, thin seek bar with elapsed / remaining time,
// transport and a bottom row of extras. Swipe down closes it.
Popup {
    id: popup

    property bool showLyrics: false

    modal: true
    padding: 28
    topPadding: 16
    bottomPadding: 56 // clear of Android's gesture bar
    background: Rectangle {
        color: "black"
        clip: true

        CoverArt {
            id: tint

            anchors.fill: parent
            source: PlayerController.coverUrl
            visible: false
        }
        MultiEffect {
            anchors.fill: parent
            source: tint
            blurEnabled: true
            blur: 1
            blurMax: 64
            brightness: -0.45
            saturation: 0.2
        }
        Rectangle {
            anchors.fill: parent
            gradient: Gradient {
                GradientStop { position: 0.0; color: Qt.rgba(0, 0, 0, 0.35) }
                GradientStop { position: 1.0; color: Qt.rgba(0, 0, 0, 0.9) }
            }
        }
    }
    enter: Transition {
        NumberAnimation { property: "y"; from: popup.height; to: 0; duration: 220; easing.type: Easing.OutCubic }
    }
    exit: Transition {
        NumberAnimation { property: "y"; from: 0; to: popup.height; duration: 180 }
    }
    onShowLyricsChanged: PlayerController.lyricsShown = showLyrics && visible
    onVisibleChanged: PlayerController.lyricsShown = showLyrics && visible

    component Glyph: AbstractButton {
        id: glyph

        property string iconName
        property int iconSize: 28
        property color tint: "white"

        implicitWidth: iconSize + 20
        implicitHeight: iconSize + 20
        contentItem: IconImage {
            source: "../icons/" + glyph.iconName + ".svg"
            sourceSize: Qt.size(glyph.iconSize, glyph.iconSize)
            color: glyph.tint
            opacity: glyph.pressed ? 0.6 : 1
        }
    }

    contentItem: ColumnLayout {
        spacing: 0

        Rectangle { // grab handle
            Layout.alignment: Qt.AlignHCenter
            Layout.preferredWidth: 42
            Layout.preferredHeight: 5
            radius: 3
            color: Qt.rgba(1, 1, 1, 0.3)

            TapHandler { onTapped: popup.close() }
        }

        Item {
            Layout.fillWidth: true
            Layout.fillHeight: true

            CoverArt {
                anchors.centerIn: parent
                width: Math.min(parent.width * 0.92, parent.height)
                height: width
                source: PlayerController.coverUrl
                visible: !popup.showLyrics
            }

            ListView {
                id: lyricsList

                anchors.fill: parent
                anchors.topMargin: 20
                visible: popup.showLyrics
                clip: true
                spacing: 14
                model: PlayerController.lyrics
                currentIndex: PlayerController.lyricIndex
                highlightRangeMode: PlayerController.lyricsSynced ? ListView.ApplyRange : ListView.NoHighlightRange
                preferredHighlightBegin: height * 0.3
                preferredHighlightEnd: height * 0.4
                highlightMoveDuration: 300

                delegate: Label {
                    required property var modelData
                    required property int index

                    width: lyricsList.width
                    text: modelData.text
                    wrapMode: Text.Wrap
                    font.pixelSize: 24
                    font.bold: true
                    color: !PlayerController.lyricsSynced || index === PlayerController.lyricIndex
                           ? "white" : Qt.rgba(1, 1, 1, 0.35)
                }

                Label {
                    anchors.centerIn: parent
                    visible: lyricsList.count === 0
                    text: PlayerController.lyricsLoading ? qsTr("Loading…") : qsTr("No lyrics")
                    color: Theme.muted
                    font.pixelSize: 18
                }
            }
        }

        RowLayout {
            Layout.fillWidth: true
            Layout.topMargin: 28
            spacing: 12

            ColumnLayout {
                Layout.fillWidth: true
                spacing: 2
                Label {
                    Layout.fillWidth: true
                    text: PlayerController.title
                    font.pixelSize: 26
                    font.bold: true
                    elide: Text.ElideRight
                }
                Label {
                    Layout.fillWidth: true
                    text: PlayerController.artist
                    color: Qt.rgba(1, 1, 1, 0.65)
                    font.pixelSize: 22
                    elide: Text.ElideRight
                }
            }
            HeartButton {
                url: PlayerController.url
                iconSize: 24
            }
        }

        Slider {
            id: seek

            Layout.fillWidth: true
            Layout.topMargin: 16
            Layout.leftMargin: -6
            Layout.rightMargin: -6
            from: 0
            to: Math.max(1, PlayerController.durationMs)
            onMoved: PlayerController.seek(value)

            Binding on value { // follows playback except while the finger holds it
                value: PlayerController.positionMs
                when: !seek.pressed
            }

            background: Rectangle {
                x: seek.leftPadding
                y: seek.topPadding + seek.availableHeight / 2 - height / 2
                width: seek.availableWidth
                height: seek.pressed ? 10 : 6
                radius: height / 2
                color: Qt.rgba(1, 1, 1, 0.25)

                Rectangle {
                    width: seek.visualPosition * parent.width
                    height: parent.height
                    radius: height / 2
                    color: "white"
                }
            }
            handle: Item {}
        }
        RowLayout {
            Layout.fillWidth: true
            Label {
                text: ApplicationWindow.window.formatMs(seek.value)
                color: Qt.rgba(1, 1, 1, 0.6)
                font.pixelSize: 14
            }
            Item { Layout.fillWidth: true }
            Label {
                text: "-" + ApplicationWindow.window.formatMs(Math.max(0, PlayerController.durationMs - seek.value))
                color: Qt.rgba(1, 1, 1, 0.6)
                font.pixelSize: 14
            }
        }

        RowLayout {
            Layout.fillWidth: true
            Layout.topMargin: 18

            Glyph {
                iconName: "shuffle"
                iconSize: 26
                tint: PlayerController.shuffle ? Theme.accent : Qt.rgba(1, 1, 1, 0.75)
                Accessible.name: qsTr("Shuffle")
                onClicked: PlayerController.shuffle = !PlayerController.shuffle
            }
            Item { Layout.fillWidth: true }
            Glyph {
                iconName: "previous"
                iconSize: 40
                Accessible.name: qsTr("Previous")
                onClicked: PlayerController.previous()
            }
            Item { Layout.fillWidth: true }
            RoundButton {
                Layout.preferredWidth: 84
                Layout.preferredHeight: 84
                Accessible.name: PlayerController.playing ? qsTr("Pause") : qsTr("Play")
                icon.source: PlayerController.playing ? "../icons/pause.svg" : "../icons/play.svg"
                icon.width: 40
                icon.height: 40
                icon.color: "white"
                Material.background: Qt.rgba(1, 1, 1, 0.12)
                Material.elevation: 0
                onClicked: PlayerController.togglePlay()
            }
            Item { Layout.fillWidth: true }
            Glyph {
                iconName: "next"
                iconSize: 40
                Accessible.name: qsTr("Next")
                onClicked: PlayerController.next()
            }
            Item { Layout.fillWidth: true }
            Glyph {
                iconName: PlayerController.repeat === PlayerController.RepeatOne ? "repeat_one" : "repeat"
                iconSize: 26
                tint: PlayerController.repeat !== PlayerController.RepeatOff ? Theme.accent : Qt.rgba(1, 1, 1, 0.75)
                Accessible.name: qsTr("Repeat")
                onClicked: PlayerController.repeat = (PlayerController.repeat + 1) % 3
            }
        }

        RowLayout {
            Layout.fillWidth: true
            Layout.topMargin: 14
            Layout.bottomMargin: 8

            Glyph {
                iconName: "lyrics"
                iconSize: 28
                tint: popup.showLyrics ? Theme.accent : Qt.rgba(1, 1, 1, 0.75)
                Accessible.name: qsTr("Lyrics")
                onClicked: popup.showLyrics = !popup.showLyrics
            }
            Item { Layout.fillWidth: true }
        }
    }

    DragHandler { // swipe down to close
        target: null
        xAxis.enabled: false
        onActiveChanged: if (!active && centroid.position.y - centroid.pressPosition.y > 120)
                             popup.close()
    }
}
