import QtQuick
import QtQuick.Controls.Material
import MusicPlayer

// Right-click menu in the app's style: compact rows on PopupBackground instead of Material's
// large sheet. Use CompactMenuItem for its items; submenus are CompactMenus too.
Menu {
    delegate: CompactMenuItem {}
    implicitWidth: 180
    topPadding: 4
    bottomPadding: 4
    background: PopupBackground {}
    // Popups live in the window overlay, outside the Ctrl+wheel zoom: scale like the rest.
    scale: Theme.uiScale
    transformOrigin: Popup.TopLeft
    // Material's open/close animations animate `scale`, which would undo the zoom.
    enter: Transition { NumberAnimation { property: "opacity"; from: 0; to: 1; duration: 120 } }
    exit: Transition { NumberAnimation { property: "opacity"; from: 1; to: 0; duration: 100 } }
}
