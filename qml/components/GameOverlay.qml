import QtCore
import QtQuick
import QtQuick.Controls.Material
import QtQuick.Layouts
import QtQuick.Shapes
import MusicPlayer

// A drawer in a screen edge over a borderless game: only a tab with the cover shows, and hovering it slides the
// player out from that edge. Dragging it moves it; it docks to the nearest of the four edges. It never takes focus
// from the game, and exists only while switched on (Main.qml's Loader).
Window {
    id: overlay

    signal dismissed()
    signal opened() // the card itself was clicked

    property point fallbackMonitor // top left of the screen to use until it has been dragged somewhere

    Settings {
        id: place

        category: "overlay"
        property string edge: "right"
        property real along: 0.1 // 0..1 of the way down, or across
        property string screenName
    }

    readonly property var monitor: Qt.application.screens.find(s => s.name === place.screenName)
        ?? Qt.application.screens.find(s => s.virtualX === fallbackMonitor.x && s.virtualY === fallbackMonitor.y)
        ?? Qt.application.screens[0]
    readonly property string edge: ["left", "top", "bottom"].includes(place.edge) ? place.edge : "right"
    readonly property bool upright: edge === "left" || edge === "right"
    readonly property real along: Math.max(0, Math.min(1, place.along))

    property bool dragging: false

    // The drawer moves inside this fixed window: resizing the window itself stutters. 0 = the tab, 1 = open.
    property real grown: dragging || hover.hovered || volume.pressed || leave.running || gone > 0 ? 1 : 0
    Behavior on grown { NumberAnimation { duration: 240; easing.type: Easing.OutCubic } }
    property real shown: 0 // the tab comes out of the edge when the overlay appears
    NumberAnimation on shown { id: enter; from: 0; to: 1; duration: 320; easing.type: Easing.OutCubic }
    // Outside the tab the window must not catch the game's mouse, except while the drawer is out.
    readonly property bool wide: dragging || hover.hovered || volume.pressed || grown > 0
    readonly property int flare: 14 // the curve that runs the drawer into the screen edge
    readonly property int strip: 34 // depth of the tab, and of the arrow's strip in the open drawer
    readonly property int span: 72 + 2 * flare // length of the tab along the edge
    readonly property real swap: 0.25 // of `grown`: the tab leaves until here, the drawer comes in after
    // How far the drawer still is beyond its edge, 1 to 0.
    readonly property real away: Math.max(gone, 1 - Math.max(0, grown - swap) / (1 - swap))
    property real gone: 0 // 1 once it has slid back into the edge after a click
    readonly property real tabAway: Math.max(1 - shown, Math.min(1, grown / swap))
    // Which way the edge is, and how far a shape drawn for the right edge turns to face it.
    readonly property int towardX: edge === "right" ? 1 : edge === "left" ? -1 : 0
    readonly property int towardY: edge === "bottom" ? 1 : edge === "top" ? -1 : 0
    readonly property int turn: ({ right: 0, left: 180, top: -90, bottom: 90 })[edge]

    // The stage holds the drawer against the edge. The window around it keeps one size: resizing it while it
    // moves to another edge flickers.
    readonly property real stageWidth: upright ? 230 + strip : 230 + 2 * flare
    readonly property real stageHeight: upright ? 166 + 2 * flare : 166 + strip
    readonly property real stageX: edge === "right" ? width - stageWidth : edge === "left" ? 0 : (width - stageWidth) / 2
    readonly property real stageY: edge === "bottom" ? height - stageHeight : edge === "top" ? 0 : (height - stageHeight) / 2
    // Out of sight for the moment it turns: the window moves before the picture in it is redrawn.
    Timer {
        id: turning

        interval: 60
        onTriggered: overlay.opacity = 1
    }

    function clip() {
        const w = upright ? strip : span
        const h = upright ? span : strip
        const x = edge === "right" ? stageWidth - w : edge === "left" ? 0 : (stageWidth - w) / 2
        const y = edge === "bottom" ? stageHeight - h : edge === "top" ? 0 : (stageHeight - h) / 2
        SettingsController.clipWindow(overlay, stageX + (wide ? 0 : x), stageY + (wide ? 0 : y),
                                      wide ? stageWidth : w, wide ? stageHeight : h)
    }
    onWideChanged: clip()
    onEdgeChanged: Qt.callLater(clip)
    Component.onCompleted: clip()

    // Follows the mouse while dragged, always docked, so it is never cut off. The screen is split into four unseen
    // sections, one per edge: crossing into another turns the drawer to that edge. `grab` is where the window was
    // taken hold of, from its centre.
    function dock(at, grab) {
        const s = Qt.application.screens.find(s => at.x >= s.virtualX && at.x < s.virtualX + s.width
                                              && at.y >= s.virtualY && at.y < s.virtualY + s.height) ?? monitor
        const gaps = { right: s.virtualX + s.width - at.x, left: at.x - s.virtualX,
                       top: at.y - s.virtualY, bottom: s.virtualY + s.height - at.y }
        let nearest = Object.keys(gaps).reduce((a, b) => gaps[b] < gaps[a] ? b : a)
        // A little past the line before turning, or it flickers between two edges on it.
        if (s.name === monitor.name && gaps[edge] < gaps[nearest] + 40)
            nearest = edge
        const flat = nearest === "top" || nearest === "bottom"
        const size = flat ? width : height
        const centre = flat ? at.x - grab.x - s.virtualX : at.y - grab.y - s.virtualY
        place.along = Math.max(0, Math.min(1, (centre - size / 2) / ((flat ? s.width : s.height) - size)))
        if (nearest !== edge || s.name !== monitor.name) {
            opacity = 0
            turning.restart()
        }
        place.screenName = s.name
        place.edge = nearest
    }

    // grim. is back on screen: the drawer (if out) or just the tab goes back into the edge.
    function retract() {
        if (leave.running || sink.running)
            return
        if (grown > 0) {
            leave.start()
        } else {
            enter.stop()
            sink.start()
        }
    }

    NumberAnimation {
        id: sink

        target: overlay
        property: "shown"
        to: 0
        duration: 260
        easing.type: Easing.InCubic
        onFinished: overlay.dismissed()
    }

    NumberAnimation {
        id: leave

        target: overlay
        property: "gone"
        to: 1
        duration: 260
        easing.type: Easing.InCubic
        onFinished: overlay.dismissed()
    }

    function formatTime(ms) {
        const seconds = Math.floor(ms / 1000)
        return Math.floor(seconds / 60) + ":" + String(seconds % 60).padStart(2, "0")
    }

    width: 230 + strip // the widest and tallest the stage gets
    height: 166 + strip
    screen: monitor
    x: edge === "right" ? monitor.virtualX + monitor.width - width
       : edge === "left" ? monitor.virtualX : monitor.virtualX + along * (monitor.width - width)
    y: edge === "bottom" ? monitor.virtualY + monitor.height - height
       : edge === "top" ? monitor.virtualY : monitor.virtualY + along * (monitor.height - height)
    visible: true
    color: "transparent"
    flags: Qt.Tool | Qt.FramelessWindowHint | Qt.WindowStaysOnTopHint | Qt.WindowDoesNotAcceptFocus
    transientParent: null // or it hides together with a minimized main window

    Material.theme: Material.Dark
    Material.accent: Theme.accent

    // A shape that runs out of the screen edge: a concave curve at both ends, round corners on the far side. Drawn
    // for the right edge and turned to the others. The path ends a pixel past the edge so no gap shows, and the
    // edge itself gets no outline.
    component DrawerButton: IconButton {
        background: Item {} // no hover highlight or ripple
        scale: down ? 0.8 : 1 // the click shows: the button dips and springs back
        Behavior on scale { NumberAnimation { duration: 110; easing.type: Easing.OutBack; easing.overshoot: 0.3 } }
        icon.color: toggle && !active ? Qt.alpha(overlay.Material.foreground, 0.35) : overlay.Material.foreground
    }

    component EdgeShape: Item {
        id: holder

        property real corner: 28

        Shape {
            id: outline

            anchors.centerIn: parent
            width: overlay.upright ? holder.width : holder.height
            height: overlay.upright ? holder.height : holder.width
            rotation: overlay.turn
            preferredRendererType: Shape.CurveRenderer

            readonly property real edge: width + 1
            readonly property real flare: overlay.flare
            readonly property real corner: holder.corner

            ShapePath {
                fillColor: Theme.card
                strokeColor: Theme.subtle
                strokeWidth: 1
                startX: outline.edge
                startY: 0

                PathQuad { x: outline.edge - outline.flare; y: outline.flare; controlX: outline.edge; controlY: outline.flare }
                PathLine { x: outline.corner; y: outline.flare }
                PathQuad { x: 0; y: outline.flare + outline.corner; controlX: 0; controlY: outline.flare }
                PathLine { x: 0; y: outline.height - outline.flare - outline.corner }
                PathQuad { x: outline.corner; y: outline.height - outline.flare; controlX: 0; controlY: outline.height - outline.flare }
                PathLine { x: outline.edge - outline.flare; y: outline.height - outline.flare }
                PathQuad { x: outline.edge; y: outline.height; controlX: outline.edge; controlY: outline.height - outline.flare }
            }
        }
    }

    // Fills the window: the mask decides where the mouse reaches it, the tab or the whole drawer.
    Item {
        x: overlay.stageX
        y: overlay.stageY
        width: overlay.stageWidth
        height: overlay.stageHeight

        HoverHandler { id: hover }

        // The wheel changes the volume by 5 %, anywhere on the drawer.
        WheelHandler {
            target: null
            onWheel: (event) => PlayerController.volume += 0.05 * event.angleDelta.y / 120
        }

        // Under everything else, so the buttons and the progress bar keep their own clicks. A click opens grim.;
        // a drag moves the overlay.
        MouseArea {
            property point from
            property point grab
            property bool moved

            anchors.fill: parent
            onPressed: {
                from = SettingsController.cursorPos()
                grab = Qt.point(from.x - overlay.x - overlay.width / 2, from.y - overlay.y - overlay.height / 2)
                moved = false
            }
            onPositionChanged: {
                const at = SettingsController.cursorPos()
                if (!moved && Math.hypot(at.x - from.x, at.y - from.y) < 8)
                    return
                moved = true
                overlay.dragging = true
                overlay.dock(at, grab)
            }
            onReleased: overlay.dragging = false
            onCanceled: overlay.dragging = false
            onClicked: {
                if (moved || leave.running)
                    return
                overlay.opened()
                leave.start()
            }
        }

        // The tab slips into the edge before the drawer comes out: the two are never on screen together.
        EdgeShape {
            width: overlay.upright ? overlay.strip : overlay.span
            height: overlay.upright ? overlay.span : overlay.strip
            x: (overlay.edge === "right" ? overlay.stageWidth - width : overlay.edge === "left" ? 0
                : (overlay.stageWidth - width) / 2) + overlay.towardX * overlay.strip * overlay.tabAway
            y: (overlay.edge === "bottom" ? overlay.stageHeight - height : overlay.edge === "top" ? 0
                : (overlay.stageHeight - height) / 2) + overlay.towardY * overlay.strip * overlay.tabAway
            corner: 20
            visible: overlay.tabAway < 1

            CoverArt {
                anchors.centerIn: parent
                width: 22
                height: 22
                source: PlayerController.coverUrl
            }
        }

        // The drawer, one rigid piece sliding in from beyond the screen edge.
        EdgeShape {
            x: overlay.towardX * overlay.stageWidth * overlay.away
            y: overlay.towardY * overlay.stageHeight * overlay.away
            width: overlay.stageWidth
            height: overlay.stageHeight
            visible: overlay.away < 1

            // The arrow sits in the strip along the edge, pointing away from the player.
            // Drawn, not a text "<": a glyph does not sit in the middle of its box.
            Shape {
                width: 12
                height: 12
                x: overlay.edge === "right" ? parent.width - (overlay.strip + width) / 2
                   : overlay.edge === "left" ? (overlay.strip - width) / 2 : (parent.width - width) / 2
                y: overlay.edge === "bottom" ? parent.height - (overlay.strip + height) / 2
                   : overlay.edge === "top" ? (overlay.strip - height) / 2 : (parent.height - height) / 2
                rotation: ({ right: 0, left: 180, top: 90, bottom: -90 })[overlay.edge]
                preferredRendererType: Shape.CurveRenderer

                ShapePath {
                    fillColor: "transparent"
                    strokeColor: Qt.alpha(overlay.Material.foreground, 0.7)
                    strokeWidth: 1.6
                    capStyle: ShapePath.RoundCap
                    joinStyle: ShapePath.RoundJoin
                    startX: 8
                    startY: 1

                    PathLine { x: 3; y: 6 }
                    PathLine { x: 8; y: 11 }
                }
            }

            Item {
                x: overlay.edge === "left" ? overlay.strip : overlay.upright ? 0 : overlay.flare
                y: overlay.edge === "top" ? overlay.strip : overlay.upright ? overlay.flare : 0
                width: 230
                height: 166

            CoverArt {
                x: 14
                y: 14
                width: 44
                height: 44
                source: PlayerController.coverUrl
            }

            Column {
                x: 68
                y: 36 - height / 2
                width: parent.width - x - 8

                Label {
                    width: parent.width
                    text: PlayerController.hasTrack ? PlayerController.title : qsTr("Nothing playing")
                    elide: Text.ElideRight
                    font.pixelSize: 13
                    font.weight: Font.DemiBold
                }

                Label {
                    width: parent.width
                    text: PlayerController.artist
                    elide: Text.ElideRight
                    opacity: 0.6
                    font.pixelSize: 12
                }
            }

            Item {
                x: 14
                y: 72
                width: parent.width - 22
                height: 86

                Rectangle {
                    width: parent.width
                    height: 4
                    radius: 2
                    color: Theme.subtle

                    Rectangle {
                        width: PlayerController.durationMs > 0
                               ? parent.width * Math.min(1, PlayerController.positionMs / PlayerController.durationMs) : 0
                        height: parent.height
                        radius: 2
                        color: overlay.Material.foreground
                    }

                    // Where a click would seek to.
                    Rectangle {
                        visible: seekArea.containsMouse && PlayerController.durationMs > 0
                        x: Math.max(0, Math.min(parent.width - width, seekArea.mouseX - width / 2))
                        y: (parent.height - height) / 2
                        width: 2
                        height: 12
                        radius: 1
                        color: Qt.alpha(overlay.Material.foreground, 0.5)
                    }

                    MouseArea {
                        id: seekArea

                        anchors.fill: parent
                        anchors.topMargin: -6
                        anchors.bottomMargin: -6
                        hoverEnabled: true
                        onClicked: (mouse) => PlayerController.seek(PlayerController.durationMs * mouse.x / width)
                    }
                }

                Label {
                    y: 8
                    text: overlay.formatTime(PlayerController.positionMs)
                    opacity: 0.6
                    font.pixelSize: 10
                }

                Label {
                    y: 8
                    anchors.right: parent.right
                    text: overlay.formatTime(PlayerController.durationMs)
                    opacity: 0.6
                    font.pixelSize: 10
                }

                Row {
                    y: 18
                    anchors.horizontalCenter: parent.horizontalCenter
                    spacing: 2

                    DrawerButton {
                        anchors.verticalCenter: parent.verticalCenter
                        width: 36
                        iconName: "shuffle"
                        tip: qsTr("Shuffle")
                        toggle: true
                        active: PlayerController.shuffle
                        onClicked: PlayerController.shuffle = !PlayerController.shuffle
                    }
                    DrawerButton {
                        anchors.verticalCenter: parent.verticalCenter
                        width: 36
                        iconName: "previous"
                        iconSize: 22
                        tip: qsTr("Previous")
                        enabled: PlayerController.hasTrack
                        onClicked: PlayerController.previous()
                    }
                    DrawerButton {
                        anchors.verticalCenter: parent.verticalCenter
                        width: 40
                        iconName: PlayerController.playing ? "pause" : "play"
                        iconSize: 26
                        tip: PlayerController.playing ? qsTr("Pause") : qsTr("Play")
                        enabled: PlayerController.hasTrack
                        onClicked: PlayerController.togglePlay()

                        Rectangle {
                            anchors.centerIn: parent
                            width: 40
                            height: 40
                            radius: 20
                            color: Theme.subtle
                            z: -1
                        }
                    }
                    DrawerButton {
                        anchors.verticalCenter: parent.verticalCenter
                        width: 36
                        iconName: "next"
                        iconSize: 22
                        tip: qsTr("Next")
                        enabled: PlayerController.hasTrack
                        onClicked: PlayerController.next()
                    }
                    DrawerButton {
                        anchors.verticalCenter: parent.verticalCenter
                        width: 36
                        iconName: PlayerController.repeat === PlayerController.RepeatOne ? "repeat_one" : "repeat"
                        tip: PlayerController.repeat === PlayerController.RepeatOff ? qsTr("Repeat: off")
                             : PlayerController.repeat === PlayerController.RepeatAll ? qsTr("Repeat: all")
                             : qsTr("Repeat: one")
                        toggle: true
                        active: PlayerController.repeat !== PlayerController.RepeatOff
                        onClicked: PlayerController.repeat = (PlayerController.repeat + 1) % 3
                    }
                }

                // Volume, as in the main window: the speaker mutes, 100 % catches the drag with the boost on.
                RowLayout {
                    y: 60
                    width: parent.width
                    height: 26
                    spacing: 4

                    DrawerButton {
                        property real before: 1

                        Layout.preferredWidth: 28
                        Layout.preferredHeight: 26
                        padding: 0
                        topInset: 0
                        bottomInset: 0
                        iconName: PlayerController.volume > 0 ? "volume" : "volume_off"
                        iconSize: 16
                        tip: PlayerController.volume > 0 ? qsTr("Mute") : qsTr("Unmute")
                        onClicked: {
                            if (PlayerController.volume > 0) {
                                before = PlayerController.volume
                                PlayerController.volume = 0
                            } else {
                                PlayerController.volume = before
                            }
                        }
                    }
                    Slider {
                        id: volume

                        Layout.fillWidth: true
                        Layout.preferredHeight: 26
                        padding: 0
                        Material.accent: overlay.Material.foreground // white, not the accent
                        from: 0
                        to: PlayerController.volumeBoost ? 2 : 1
                        value: PlayerController.volume
                        // A plain dot: Material's handle glows on hover.
                        handle: Rectangle {
                            x: volume.leftPadding + volume.visualPosition * (volume.availableWidth - width)
                            y: volume.topPadding + (volume.availableHeight - height) / 2
                            implicitWidth: 13
                            implicitHeight: 13
                            radius: width / 2
                            color: overlay.Material.foreground
                        }
                        onMoved: {
                            PlayerController.volume = PlayerController.volumeBoost && Math.abs(value - 1) <= 0.06 ? 1 : value
                            value = Qt.binding(() => PlayerController.volume)
                        }
                    }
                    Label {
                        Layout.preferredWidth: 30
                        horizontalAlignment: Text.AlignRight
                        text: Math.round(PlayerController.volume * 100) + "%"
                        opacity: 0.6
                        font.pixelSize: 10
                    }
                }
            }
            }
        }
    }
}
