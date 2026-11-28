import QtQuick
import QtQuick.Controls.Material
import MusicPlayer

// Round icon-only button; `active` tints it with the accent (shuffle/repeat on). A `toggle` that is off is
// dimmed with grey accents, where the accent alone cannot show on.
ToolButton {
    id: button

    required property string iconName // file in qml/icons without .svg
    property string tip
    property bool active: false
    property bool toggle: false
    property int iconSize: 20

    display: AbstractButton.IconOnly
    icon.source: Qt.resolvedUrl("../icons/" + iconName + ".svg")
    icon.width: iconSize
    icon.height: iconSize
    icon.color: active ? Theme.on : toggle ? Theme.off : Material.foreground
    opacity: enabled ? 1 : 0.35
    Accessible.name: tip

}
