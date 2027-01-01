import QtQuick
import QtQuick.Controls.Material
import MusicPlayer

// Right-click menu for a track, or for an album (several tracks): play, view album,
// rate (single track only), volume adjustment, open containing folder, add to playlist.
// One instance lives in Main; pages open it with ApplicationWindow.window.openTrackMenu().
CompactMenu {
    // Not "menu": every MenuItem has its own `menu` property (its parent menu), which
    // shadows such an id inside the submenus.
    id: root

    property var urls: [] // file:// URLs; the first one is "the" track for album/folder/rating
    property bool isAlbum: false // opened on an album: offers deleting it
    readonly property url firstUrl: urls.length > 0 ? urls[0] : ""

    // Opened from the album page, which already shows the album.
    property bool albumOpen: false

    signal viewAlbumRequested(url fileUrl)
    signal newPlaylistRequested(var fileUrls)
    signal newCollectionRequested(var fileUrls)
    signal removedFromCollection(string name, var fileUrls)
    signal deleteAlbumRequested(var fileUrls)
    signal deleteSongsRequested(var fileUrls)
    signal gainRequested(var fileUrls)
    signal editInfoRequested(var fileUrls)

    CompactMenuItem {
        text: root.urls.length > 1 ? qsTr("Play album") : qsTr("Play")
        onTriggered: PlayerController.playQueue(root.urls, 0)
    }

    CompactMenuItem {
        text: qsTr("Play next")
        onTriggered: PlayerController.enqueue(root.urls, false)
    }

    CompactMenuItem {
        text: qsTr("Add to queue")
        onTriggered: PlayerController.enqueue(root.urls, true)
    }

    CompactMenuItem {
        // Not while that album's page is already open.
        visible: !root.albumOpen
        height: visible ? implicitHeight : 0
        text: qsTr("View album")
        onTriggered: root.viewAlbumRequested(root.firstUrl)
    }

    CompactMenu {
        id: rateMenu

        implicitWidth: 170

        title: qsTr("Rate")
        enabled: root.urls.length === 1

        StarRating {
            url: root.firstUrl
            size: 24
            leftPadding: 16
            rightPadding: 16
            topPadding: 4
        }

        MenuSeparator {}

        CompactMenuItem {
            text: qsTr("Clear rating")
            onTriggered: LibraryController.setRating(root.firstUrl, 0)
        }
    }

    // Every track the menu was opened on (a whole album too).
    CompactMenuItem {
        text: qsTr("Volume adjustment…")
        onTriggered: root.gainRequested(root.urls)
    }

    CompactMenuItem {
        text: qsTr("Edit info…")
        onTriggered: root.editInfoRequested(root.urls)
    }

    CompactMenuItem {
        text: qsTr("Find cover online")
        onTriggered: LibraryController.findCover(root.urls)
    }

    CompactMenuItem {
        readonly property var albumUrls: LibraryController.albums.albumUrlsOf(root.firstUrl)

        text: qsTr("Use album cover")
        // shortcut: reads the album's covers each time the menu's songs change; cache if menus lag on big albums.
        visible: root.urls.length > 0 && LibraryController.albumCoverDiffers(root.urls, albumUrls)
        height: visible ? implicitHeight : 0
        onTriggered: LibraryController.useAlbumCover(root.urls, albumUrls)
    }

    CompactMenuItem {
        text: qsTr("Open containing folder")
        onTriggered: LibraryController.showInFolder(root.firstUrl)
    }

    CompactMenu {
        id: playlistMenu

        implicitWidth: 170

        title: qsTr("Add to playlist")

        // Favorites and every playlist, rebuilt when the list changes.
        Instantiator {
            model: PlaylistController.playlists

            delegate: CompactMenuItem {
                required property var modelData

                text: modelData.name
                onTriggered: PlaylistController.addTracks(modelData.id, root.urls)
            }

            onObjectAdded: (index, item) => playlistMenu.insertItem(index, item)
            onObjectRemoved: (index, item) => playlistMenu.removeItem(item)
        }

        MenuSeparator {}

        CompactMenuItem {
            text: qsTr("New playlist…")
            onTriggered: root.newPlaylistRequested(root.urls)
        }
    }

    CompactMenu {
        id: collectionMenu

        implicitWidth: 170

        title: qsTr("Add album to collection")

        Instantiator {
            model: LibraryController.collections

            delegate: CompactMenuItem {
                required property string modelData

                text: modelData
                onTriggered: LibraryController.changeCollection(modelData, root.urls, true)
            }

            onObjectAdded: (index, item) => collectionMenu.insertItem(index, item)
            onObjectRemoved: (index, item) => collectionMenu.removeItem(item)
        }

        MenuSeparator {}

        CompactMenuItem {
            text: qsTr("New collection…")
            onTriggered: root.newCollectionRequested(root.urls)
        }
    }

    CompactMenuItem {
        visible: LibraryController.collection !== ""
        height: visible ? implicitHeight : 0
        text: qsTr("Remove album from collection")
        onTriggered: {
            const name = LibraryController.collection
            const urls = root.urls
            LibraryController.changeCollection(name, urls, false)
            root.removedFromCollection(name, urls) // Main shows Undo: a menu has no window to ask
        }
    }

    CompactMenuItem {
        visible: root.isAlbum
        height: visible ? implicitHeight : 0
        text: qsTr("Delete album…")
        Material.foreground: Material.color(Material.Red, Material.Shade300)
        onTriggered: root.deleteAlbumRequested(root.urls)
    }

    // Single songs (or a selection): the files only; their folder stays while it holds other music.
    CompactMenuItem {
        visible: !root.isAlbum
        height: visible ? implicitHeight : 0
        text: root.urls.length > 1 ? qsTr("Delete %1 songs…").arg(root.urls.length) : qsTr("Delete song…")
        Material.foreground: Material.color(Material.Red, Material.Shade300)
        onTriggered: root.deleteSongsRequested(root.urls)
    }
}
