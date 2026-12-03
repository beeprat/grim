import QtQuick
import QtQuick.Controls.Material
import QtQuick.Controls.impl // IconImage
import QtQuick.Effects
import QtQuick.Layouts
import MusicPlayer

// Full-screen now playing, laid out like MiniMoon: the cover's main colors fade to black down the page; grab handle, big
// rounded cover (or the lyrics), title with a menu button, thin seek bar with elapsed / remaining time,
// transport and a bottom row of extras. Swipe down closes it.
Popup {
    id: popup

    property bool showLyrics: false

    modal: true
    Overlay.modal: Rectangle { color: Qt.rgba(0, 0, 0, 0.7) } // seen above the page while it is swiped down
    padding: 24
    topPadding: 16
    bottomPadding: 56 // clear of Android's gesture bar
    background: Rectangle {
        color: "black"
        clip: true

        // The cover decoded at 3x3 pixels and stretched: a soft field of its main colors.
        Image {
            id: tint

            anchors.fill: parent
            source: PlayerController.coverUrl
            sourceSize: Qt.size(6, 6)
            smooth: true
            visible: false
        }
        MultiEffect {
            anchors.fill: parent
            source: tint
            blurEnabled: true
            blur: 1
            blurMax: 64
            brightness: -0.2
            saturation: 0.2
        }
        Rectangle { // to black, top to bottom
            anchors.fill: parent
            gradient: Gradient {
                GradientStop { position: 0.0; color: Qt.rgba(0, 0, 0, 0.15) }
                GradientStop { position: 0.55; color: Qt.rgba(0, 0, 0, 0.75) }
                GradientStop { position: 1.0; color: "black" }
            }
        }
    }
    enter: Transition {
        NumberAnimation { property: "y"; from: popup.height; to: 0; duration: 220; easing.type: Easing.OutCubic }
    }
    exit: Transition {
        NumberAnimation { property: "y"; to: popup.height; duration: 180 } // from wherever a swipe left it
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

        Item { // close button, then where the song plays from
            Layout.fillWidth: true
            Layout.preferredHeight: 70

            Glyph {
                x: -10
                anchors.verticalCenter: parent.verticalCenter
                iconName: "back"
                iconSize: 26
                rotation: -90 // points down: the page slides down when closed
                Accessible.name: qsTr("Close")
                onClicked: popup.close()
            }
            Glyph { // equalizer: shown while it is on (Settings → Equalizer)
                anchors.right: sleepGlyph.left
                anchors.verticalCenter: parent.verticalCenter
                visible: Effects.showInNowPlaying
                iconName: "tune"
                iconSize: 22
                tint: Effects.equalizerGains.some(g => g !== 0) ? Theme.accent : Qt.rgba(1, 1, 1, 0.75)
                Accessible.name: qsTr("Equalizer")
                onClicked: eqSheet.open()

                Popup {
                    id: eqSheet

                    parent: Overlay.overlay
                    modal: true
                    dim: true
                    x: 0
                    y: parent ? parent.height - height : 0
                    width: parent ? parent.width : 0
                    padding: 12
                    topPadding: 16
                    bottomPadding: 28
                    Overlay.modal: Rectangle { color: Qt.rgba(0, 0, 0, 0.6) }
                    enter: Transition { NumberAnimation { property: "opacity"; from: 0; to: 1; duration: 160 } }
                    exit: Transition { NumberAnimation { property: "opacity"; to: 0; duration: 120 } }
                    background: Rectangle {
                        color: Theme.card
                        radius: 22
                    }
                    contentItem: PhoneEqualizerPanel {}
                }
            }
            Glyph { // sleep timer: lit while one is set
                id: sleepGlyph

                anchors.right: parent.right
                anchors.rightMargin: -10
                anchors.verticalCenter: parent.verticalCenter
                iconName: "timer"
                iconSize: 22
                tint: ApplicationWindow.window && (ApplicationWindow.window.sleepAtMs > 0
                                                   || ApplicationWindow.window.sleepAtTrackEnd)
                      ? Theme.accent : Qt.rgba(1, 1, 1, 0.75)
                Accessible.name: qsTr("Sleep timer")
                onClicked: sleepMenu.popup()

                Menu {
                    id: sleepMenu

                    Repeater {
                        model: [15, 30, 45, 60]
                        delegate: MenuItem {
                            required property int modelData
                            text: qsTr("%1 minutes").arg(modelData)
                            onTriggered: ApplicationWindow.window.setSleepTimer(modelData)
                        }
                    }
                    MenuItem {
                        text: qsTr("End of this song")
                        onTriggered: ApplicationWindow.window.setSleepTimer(-1)
                    }
                    MenuItem {
                        text: qsTr("Off")
                        enabled: ApplicationWindow.window && (ApplicationWindow.window.sleepAtMs > 0
                                                              || ApplicationWindow.window.sleepAtTrackEnd)
                        onTriggered: ApplicationWindow.window.setSleepTimer(0)
                    }
                }
            }
            ColumnLayout {
                anchors.centerIn: parent
                width: parent.width - 120
                spacing: 2
                Label {
                    Layout.fillWidth: true
                    horizontalAlignment: Text.AlignHCenter
                    text: qsTr("PLAYING FROM ALBUM")
                    color: Theme.accent
                    font.pixelSize: 11
                    font.letterSpacing: 3
                    visible: PlayerController.album !== ""
                }
                Label {
                    Layout.fillWidth: true
                    horizontalAlignment: Text.AlignHCenter
                    text: PlayerController.album
                    font.pixelSize: 15
                    elide: Text.ElideRight
                }
            }
        }

        // Spare height is shared by four gaps (here, above the controls, above the extras, at the bottom),
        // so tall screens spread out instead of leaving one big hole.
        Item { Layout.fillHeight: !popup.showLyrics; Layout.maximumHeight: 40 }

        Item { // a square for the cover; the lyrics take all the spare height instead
            Layout.fillWidth: true
            Layout.fillHeight: popup.showLyrics
            Layout.preferredHeight: popup.showLyrics ? -1 : width
            Layout.topMargin: 6

            Item { // the cover, rounded; swipe it sideways for the next / previous song
                id: coverBox

                x: 0
                anchors.top: parent.top
                width: parent.width
                height: width
                visible: !popup.showLyrics
                opacity: 1 - Math.min(0.6, Math.abs(x) / width)

                DragHandler {
                    yAxis.enabled: false
                    xAxis.minimum: -coverBox.width
                    xAxis.maximum: coverBox.width
                    onActiveChanged: {
                        if (active)
                            return
                        if (coverBox.x < -90)
                            PlayerController.next()
                        else if (coverBox.x > 90)
                            PlayerController.previous()
                        coverBack.start()
                    }
                }
                NumberAnimation {
                    id: coverBack
                    target: coverBox
                    property: "x"
                    to: 0
                    duration: 220
                    easing.type: Easing.OutCubic
                }

                CoverArt {
                    id: bigCover

                    anchors.fill: parent
                    source: PlayerController.coverUrl
                    visible: false
                    layer.enabled: true
                    layer.smooth: true
                    layer.textureSize: Qt.size(width * Screen.devicePixelRatio, height * Screen.devicePixelRatio)
                }
                Rectangle {
                    id: bigMask

                    anchors.fill: parent
                    radius: 12
                    visible: false
                    layer.enabled: true
                    layer.smooth: true
                    layer.textureSize: Qt.size(width * Screen.devicePixelRatio, height * Screen.devicePixelRatio)
                }
                MultiEffect {
                    anchors.fill: parent
                    source: bigCover
                    maskEnabled: true
                    maskSource: bigMask
                }
            }

            Rectangle {
                id: lyricsFade

                anchors.fill: lyricsList
                visible: false
                layer.enabled: true
                gradient: Gradient {
                    // no fade at an end the list is already at (the first line shows in full)
                    GradientStop { position: 0.0; color: lyricsList.atYBeginning ? "black" : "transparent" }
                    GradientStop { position: 0.12; color: "black" }
                    GradientStop { position: 0.88; color: "black" }
                    GradientStop { position: 1.0; color: lyricsList.atYEnd ? "black" : "transparent" }
                }
            }
            ListView {
                id: lyricsList

                anchors.fill: parent
                anchors.topMargin: 20
                visible: popup.showLyrics
                clip: true
                spacing: 10
                boundsBehavior: Flickable.StopAtBounds
                model: PlayerController.lyrics
                cacheBuffer: 100000 // every line exists, so scrollTo knows where each one is

                // Synced: glide so the sung line sits a third down (ListView's own highlight range jumped
                // first, then animated). Not while the finger scrolls.
                function scrollTo(index, animate) {
                    const line = itemAtIndex(index)
                    if (!PlayerController.lyricsSynced || !line || moving)
                        return
                    const target = Math.max(originY, Math.min(line.y - height * 0.33,
                                                              originY + contentHeight - height))
                    glide.stop()
                    if (animate) {
                        glide.to = target
                        glide.start()
                    } else {
                        contentY = target
                    }
                }
                NumberAnimation { id: glide; target: lyricsList; property: "contentY"; duration: 350; easing.type: Easing.OutCubic }
                Connections {
                    target: PlayerController
                    function onLyricIndexChanged() { lyricsList.scrollTo(PlayerController.lyricIndex, true) }
                }
                onVisibleChanged: if (visible) Qt.callLater(scrollTo, PlayerController.lyricIndex, false)
                // top and bottom fade out instead of cutting the lines off
                layer.enabled: visible
                layer.effect: MultiEffect {
                    maskEnabled: true
                    maskSource: lyricsFade
                    maskThresholdMin: 0.5
                    maskSpreadAtMin: 1
                }

                delegate: Label {
                    required property var modelData
                    required property int index

                    width: lyricsList.width
                    text: modelData.text
                    wrapMode: Text.Wrap
                    font.pixelSize: 18
                    font.bold: true
                    color: !PlayerController.lyricsSynced || index === PlayerController.lyricIndex
                           ? "white" : Qt.rgba(1, 1, 1, 0.35)

                    TapHandler { // synced: jump to this line
                        enabled: PlayerController.lyricsSynced && modelData.time >= 0
                        onTapped: PlayerController.seek(modelData.time)
                    }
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
            Layout.topMargin: 40
            spacing: 12

            ColumnLayout {
                Layout.fillWidth: true
                spacing: 2
                Label {
                    Layout.fillWidth: true
                    text: PlayerController.title
                    font.pixelSize: 21
                    font.bold: true
                    elide: Text.ElideRight
                }
                Label {
                    Layout.fillWidth: true
                    text: PlayerController.artist
                    TapHandler {
                        onTapped: {
                            popup.close()
                            ApplicationWindow.window.openArtist(PlayerController.artist)
                        }
                    }
                    color: Qt.rgba(1, 1, 1, 0.65)
                    font.pixelSize: 17
                    elide: Text.ElideRight
                }
            }
            HeartButton {
                url: PlayerController.url
                iconSize: 22
                icon.color: Theme.accent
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
                    color: Theme.accent
                }
            }
            handle: Rectangle {
                x: seek.leftPadding + seek.visualPosition * seek.availableWidth - width / 2
                y: seek.topPadding + seek.availableHeight / 2 - height / 2
                width: 16
                height: 16
                radius: 8
                color: Theme.accent
            }
        }
        RowLayout { // times, a little below the bar
            Layout.fillWidth: true
            Layout.topMargin: 6
            Label {
                text: ApplicationWindow.window.formatMs(seek.value)
                color: Qt.rgba(1, 1, 1, 0.6)
                font.pixelSize: 12
            }
            Item { Layout.fillWidth: true }
            Label {
                text: "-" + ApplicationWindow.window.formatMs(Math.max(0, PlayerController.durationMs - seek.value))
                color: Qt.rgba(1, 1, 1, 0.6)
                font.pixelSize: 12
            }
        }

        Item { Layout.fillHeight: !popup.showLyrics }

        RowLayout {
            Layout.fillWidth: true
            Layout.topMargin: 10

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
                iconSize: 36
                Accessible.name: qsTr("Previous")
                onClicked: PlayerController.previous()
            }
            Item { Layout.fillWidth: true }
            RoundButton {
                Layout.preferredWidth: 80
                Layout.preferredHeight: 80
                Accessible.name: PlayerController.playing ? qsTr("Pause") : qsTr("Play")
                icon.source: PlayerController.playing ? "../icons/pause.svg" : "../icons/play.svg"
                icon.width: 36
                icon.height: 36
                icon.color: Theme.onAccent
                Material.background: Theme.accent
                Material.elevation: 0
                onClicked: PlayerController.togglePlay()
            }
            Item { Layout.fillWidth: true }
            Glyph {
                iconName: "next"
                iconSize: 36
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

        Item { Layout.fillHeight: !popup.showLyrics }

        RowLayout { // the next song (tap plays it), and the lyrics toggle
            Layout.fillWidth: true
            Layout.topMargin: 14
            spacing: 12

            ItemDelegate {
                id: upNext

                readonly property var entry: PlayerController.upNext.length > 0
                                             ? LibraryController.tracksFor(PlayerController.upNext.slice(0, 1))[0] : null

                Layout.fillWidth: true
                Layout.preferredHeight: 60
                padding: 8
                enabled: true
                onClicked: { // the whole queue
                    popup.close()
                    ApplicationWindow.window.openQueue()
                }
                background: Rectangle { radius: 14; color: Qt.rgba(1, 1, 1, 0.08) }
                contentItem: RowLayout {
                    spacing: 10
                    CoverArt {
                        Layout.preferredWidth: 44
                        Layout.preferredHeight: 44
                        source: upNext.entry ? upNext.entry.coverUrl : ""
                        visible: upNext.entry !== null
                    }
                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: 1
                        Label {
                            text: qsTr("UP NEXT")
                            color: Theme.accent
                            font.pixelSize: 10
                            font.letterSpacing: 2
                        }
                        Label {
                            Layout.fillWidth: true
                            text: upNext.entry ? upNext.entry.title + "  ·  " + upNext.entry.artist : qsTr("Nothing queued")
                            color: Qt.rgba(1, 1, 1, 0.8)
                            font.pixelSize: 14
                            elide: Text.ElideRight
                        }
                    }
                }
            }
            Glyph {
                iconName: "lyrics"
                iconSize: 22
                tint: popup.showLyrics ? Theme.accent : Qt.rgba(1, 1, 1, 0.75)
                Accessible.name: qsTr("Lyrics")
                onClicked: popup.showLyrics = !popup.showLyrics
            }
        }
        Item { Layout.preferredHeight: 20 }
    }

    DragHandler { // swipe down: the page follows the finger, and closes if let go far enough down
        id: swipe

        readonly property real pulled: Math.max(0, centroid.scenePosition.y - centroid.scenePressPosition.y)

        target: null
        enabled: !popup.showLyrics // the lyrics scroll instead
        xAxis.enabled: false
        onPulledChanged: if (active) popup.y = pulled
        onActiveChanged: {
            if (active)
                return
            if (popup.y > 120)
                popup.close()
            else
                settle.start()
        }
    }
    NumberAnimation { id: settle; target: popup; property: "y"; to: 0; duration: 180; easing.type: Easing.OutCubic }
}
