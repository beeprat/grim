import QtQuick
import QtQuick.Controls.Material

// Drag a song's row onto the queue button to play it next. Not Qt's Drag: the window's DropArea takes
// those for files from outside and would play or copy the song.
DragHandler {
    id: handler

    property url url
    property string title

    target: null
    acceptedDevices: PointerDevice.Mouse
    dragThreshold: 8 // under the list's own, so a slanted drag is not taken as a scroll
    onActiveChanged: {
        const window = parent.ApplicationWindow.window
        if (active)
            window.dragSong(handler.title, centroid.scenePosition)
        else
            window.dropSong(handler.url)
    }
    onCentroidChanged: if (active) parent.ApplicationWindow.window.dragSong(handler.title, centroid.scenePosition)
}
