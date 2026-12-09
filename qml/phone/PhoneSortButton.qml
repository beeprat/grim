import QtQuick
import QtQuick.Controls.Material
import QtQuick.Layouts
import MusicPlayer

// "Sort: Artist" in the accent color; opens a menu of the orders (AlbumsModel.SortOrder).
AbstractButton {
    id: sortButton

    property int order: AlbumsModel.ByArtist
    signal picked(int order)

    readonly property var orders: [
        { order: AlbumsModel.ByArtist, label: qsTr("Artist") },
        { order: AlbumsModel.ByTitle, label: qsTr("Title") },
        { order: AlbumsModel.ByYear, label: qsTr("Year") },
        { order: AlbumsModel.ByAdded, label: qsTr("Recently added") },
        { order: AlbumsModel.ByRating, label: qsTr("Rating") },
        { order: AlbumsModel.ByGenre, label: qsTr("Genre") }
    ]

    Layout.alignment: Qt.AlignRight
    Layout.topMargin: -8
    Layout.bottomMargin: 8
    padding: 6
    onClicked: sortMenu.open()
    contentItem: Label {
        text: qsTr("Sort: %1").arg((sortButton.orders.find(o => o.order === sortButton.order) || sortButton.orders[0]).label)
        color: Theme.accent
        font.pixelSize: 15
    }

    Menu {
        id: sortMenu

        y: sortButton.height
        Repeater {
            model: sortButton.orders
            delegate: MenuItem {
                required property var modelData

                text: modelData.label
                checkable: true
                checked: sortButton.order === modelData.order
                onTriggered: sortButton.picked(modelData.order)
            }
        }
    }
}
