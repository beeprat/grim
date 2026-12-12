import QtQuick
import QtQuick.Controls.Material
import QtQuick.Layouts
import MusicPlayer

// Round sort button beside the search field (as the header's buttons); opens a menu of the orders
// (AlbumsModel.SortOrder), the current one ticked.
RoundButton {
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

    Layout.preferredWidth: 52
    Layout.preferredHeight: 52
    radius: 26
    icon.source: "../icons/sort.svg"
    icon.width: 24
    icon.height: 24
    icon.color: Theme.accent
    Material.background: Qt.rgba(1, 1, 1, 0.09)
    Material.elevation: 0
    Accessible.name: qsTr("Sort: %1").arg((orders.find(o => o.order === order) || orders[0]).label)
    onClicked: sortMenu.open()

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
                // the ticked one again: back to Artist, the default
                onTriggered: sortButton.picked(sortButton.order === modelData.order ? AlbumsModel.ByArtist : modelData.order)
            }
        }
    }
}
