import QtQuick
import QtQuick.Layouts
import QtQuick.Controls.Material
import MusicPlayer

// Volume with mute toggle; the mouse wheel anywhere on the card changes it by 5 %.
Card {
    id: card

    property real volumeBeforeMute: 1

    implicitHeight: 52

    // Taller than wide: the same row turned a quarter, louder upwards. Icons and text are turned back.
    readonly property bool upright: height > width * 1.2
    readonly property real length: upright ? height : width

    // The effects popup opens above the button (classic place) or wherever the window has room.
    function toggleEffects() {
        if (effectsPopup.opened) {
            effectsPopup.close()
            return
        }
        const s = Theme.uiScale
        const here = card.mapToItem(null, 0, 0)
        const at = effectsButton.mapToItem(card, effectsButton.width / 2, effectsButton.height / 2)
        const left = here.x / s
        const top = here.y / s
        const windowWidth = card.Window.width / s
        const windowHeight = card.Window.height / s
        const w = effectsPopup.width
        const h = effectsPopup.implicitHeight
        const x = Math.max(8 - left, Math.min(windowWidth - left - w - 8, at.x + effectsButton.width / 2 - w))
        let y = at.y - effectsButton.height / 2 - h - 6
        if (top + y < 48)
            y = Math.min(card.height + 6, windowHeight - top - h - 8)
        effectsPopup.x = x
        effectsPopup.y = y
        effectsPopup.open()
    }

    WheelHandler {
        target: null
        acceptedModifiers: Qt.NoModifier // Ctrl + wheel stays the UI zoom
        onWheel: (event) => PlayerController.volume += 0.05 * event.angleDelta.y / 120
    }

    RowLayout {
        anchors.centerIn: parent
        anchors.horizontalCenterOffset: card.upright ? 0 : -4 // the margins it always had: 8 left, 16 right
        width: card.length - (card.length < 200 ? 8 : 24)
        height: card.upright ? card.width : card.height
        rotation: card.upright ? -90 : 0
        spacing: 4

        // Settings → Effects → "Show effects button". Lit while any effect is on.
        IconButton {
            id: effectsButton

            visible: Effects.showInNowPlaying && card.length >= 160
            Layout.maximumHeight: parent.height
            rotation: card.upright ? 90 : 0
            iconName: "tune"
            tip: qsTr("Effects")
            toggle: true
            active: Effects.anyOn
            onClicked: card.toggleEffects()
        }

        IconButton {
            Layout.maximumHeight: parent.height
            visible: card.length >= 120
            rotation: card.upright ? 90 : 0
            iconName: PlayerController.volume > 0 ? "volume" : "volume_off"
            tip: PlayerController.volume > 0 ? qsTr("Mute") : qsTr("Unmute")
            onClicked: {
                if (PlayerController.volume > 0) {
                    card.volumeBeforeMute = PlayerController.volume
                    PlayerController.volume = 0
                } else {
                    PlayerController.volume = card.volumeBeforeMute
                }
            }
        }

        Slider {
            id: volumeSlider

            Layout.fillWidth: true
            Layout.maximumHeight: parent.height
            from: 0
            to: PlayerController.volumeBoost ? 2 : 1
            value: PlayerController.volume
            // With the boost on, 100 % has a dot and catches the drag.
            onMoved: {
                PlayerController.volume = PlayerController.volumeBoost && Math.abs(value - 1) <= 0.06 ? 1 : value
                value = Qt.binding(() => PlayerController.volume)
            }

            SliderDot {
                slider: volumeSlider
                at: 1
                visible: PlayerController.volumeBoost
                width: 5
                height: 5
            }
        }

        Label {
            Layout.preferredWidth: 34
            visible: card.length >= 200
            rotation: card.upright ? 90 : 0
            horizontalAlignment: card.upright ? Text.AlignHCenter : Text.AlignRight
            text: Math.round(PlayerController.volume * 100) + "%"
            opacity: 0.6
            font.pixelSize: 12
        }
    }

    // Over the pages: the card is too narrow for three sliders (placed by toggleEffects()).
    Popup {
        id: effectsPopup

        width: 440
        // Not "outside the popup": pressing the button would close it, and the click that
        // follows would open it again. Outside the button, so the button toggles it.
        closePolicy: Popup.CloseOnEscape | Popup.CloseOnPressOutsideParent
        padding: 14
        // Popups live in the window overlay, outside the Ctrl+wheel zoom: scale like the
        // rest. Its position is already mapped through the zoom, so grow from that corner.
        scale: Theme.uiScale
        transformOrigin: Popup.TopLeft
        // Material's open/close animations animate `scale`, which would undo the zoom.
        enter: Transition {
            NumberAnimation { property: "opacity"; from: 0; to: 1; duration: 120 }
        }
        exit: Transition {
            NumberAnimation { property: "opacity"; from: 1; to: 0; duration: 100 }
        }
        background: PopupBackground {}

        contentItem: EffectsControls {
            switchWidth: 140
        }
    }
}
