import QtQuick
import QtQuick.Controls.Material
import QtQuick.Controls.impl
import QtQuick.Effects
import QtQuick.Layouts
import MusicPlayer

// More → Library: cover fan of the newest albums, counts, size per format, rescan.
Flickable {
    id: page

    signal back()

    readonly property var covers: LibraryController.albums.recentlyAdded(5)
    property var formats: []
    readonly property real totalBytes: formats.reduce((sum, f) => sum + f.bytes, 0)
    readonly property var formatColors: [Theme.accent, "#f0a83c", "#9e9e9e", "#66bb6a", "#ab47bc", "#26c6da"]

    function refresh() { formats = LibraryController.formatSizes(LibraryController.albums.allUrls()) }
    function size(bytes) {
        return bytes >= 1e9 ? (bytes / 1e9).toLocaleString(Qt.locale(), "f", 2) + " GB"
                            : (bytes / 1e6).toLocaleString(Qt.locale(), "f", 1) + " MB"
    }

    Component.onCompleted: refresh()
    Connections {
        target: LibraryController.albums
        function onCountChanged() { page.refresh() }
    }

    contentHeight: column.implicitHeight + 40
    boundsBehavior: Flickable.StopAtBounds

    CoverGlow { // the front album's color glowing from behind the fan, out into black (like album pages)
        width: page.width
        height: page.height
        visible: page.covers.length > 0
        source: visible ? page.covers[0].coverUrl : ""
        center: Qt.point(width / 2, 204) // the fan's middle: header 64 + margin 20 + half of 240
    }

    ColumnLayout {
        id: column

        width: parent.width
        spacing: 0

        Item {
            Layout.fillWidth: true
            Layout.preferredHeight: 64

            RoundButton {
                x: 8
                anchors.verticalCenter: parent.verticalCenter
                Accessible.name: qsTr("Back")
                icon.source: "../icons/back.svg"
                flat: true
                onClicked: page.back()
            }
            Label {
                anchors.centerIn: parent
                text: qsTr("Library")
                font.pixelSize: 20
                font.bold: true
            }
        }

        // Fan: the newest in the middle and on top, the others tilted outwards behind it.
        Item {
            Layout.fillWidth: true
            Layout.topMargin: 20
            Layout.preferredHeight: 240

            Repeater {
                model: [3, 1, 4, 2, 0] // drawn back to front
                Rectangle {
                    required property int modelData
                    readonly property int slot: [0, -1, 1, -2, 2][modelData] // place left/right of centre
                    readonly property real side: modelData === 0 ? 160 : (Math.abs(slot) === 1 ? 130 : 110)

                    visible: modelData < page.covers.length
                    width: side
                    height: side
                    // the outer ones end 24 px inside the screen edges (their tilt included)
                    x: page.width / 2 - side / 2 + slot * Math.min(page.width * 0.2, (page.width - 48 - 110 * 1.2) / 4)
                    y: (240 - side) / 2 + Math.abs(slot) * 8
                    rotation: slot * 7
                    z: -Math.abs(slot) // the middle on top (the shadow layers lost the drawing order)
                    radius: 14
                    color: Theme.card
                    clip: true
                    layer.enabled: true // a shadow under each, for depth
                    layer.effect: MultiEffect {
                        shadowEnabled: true
                        shadowColor: "black"
                        shadowOpacity: 0.8
                        shadowBlur: 0.8
                        shadowVerticalOffset: 8
                    }
                    Image {
                        anchors.fill: parent
                        source: parent.visible ? page.covers[parent.modelData].coverUrl : ""
                        sourceSize: Qt.size(300, 300)
                        fillMode: Image.PreserveAspectCrop
                        asynchronous: true
                        layer.enabled: true // clip cuts square: mask to the rounded card
                        layer.effect: MultiEffect {
                            maskEnabled: true
                            maskThresholdMin: 0.5
                            maskSpreadAtMin: 1
                            maskSource: coverMask
                        }
                    }
                    Rectangle { id: coverMask; anchors.fill: parent; radius: 14; visible: false; layer.enabled: true }
                }
            }
        }

        Label {
            Layout.alignment: Qt.AlignHCenter
            Layout.topMargin: 40
            text: qsTr("%1 Tracks").arg(LibraryController.tracks.count.toLocaleString(Qt.locale(), "f", 0))
            font.pixelSize: 44
            font.bold: true
        }
        Label {
            Layout.alignment: Qt.AlignHCenter
            Layout.topMargin: 4
            text: qsTr("%1 Albums").arg(LibraryController.albums.count) + " · " + page.size(page.totalBytes)
            color: Theme.muted
            font.pixelSize: 17
        }

        Button {
            Layout.fillWidth: true
            Layout.topMargin: 30
            Layout.leftMargin: 20
            Layout.rightMargin: 20
            Layout.preferredHeight: 68
            text: qsTr("Scan now")
            icon.source: "../icons/refresh.svg"
            font.pixelSize: 18
            font.bold: true
            Material.background: Theme.accent
            Material.foreground: Theme.onAccent
            Material.roundedScale: Material.FullScale
            onClicked: LibraryController.rescan()
        }

        Label {
            Layout.leftMargin: 20
            Layout.topMargin: 36
            text: qsTr("Formats")
            font.pixelSize: 20
            font.bold: true
        }

        Row { // one bar split by size
            Layout.fillWidth: true
            Layout.leftMargin: 20
            Layout.rightMargin: 20
            Layout.topMargin: 16
            Layout.preferredHeight: 14
            spacing: 2
            Repeater {
                model: page.formats
                Rectangle {
                    required property var modelData
                    required property int index

                    width: page.totalBytes > 0 ? Math.max(3, (page.width - 40 - 2 * (page.formats.length - 1)) * modelData.bytes / page.totalBytes) : 0
                    height: 14
                    radius: 7
                    color: page.formatColors[index % page.formatColors.length]
                }
            }
        }

        GridLayout {
            Layout.fillWidth: true
            Layout.leftMargin: 20
            Layout.rightMargin: 20
            Layout.topMargin: 16
            columns: 2
            rowSpacing: 12
            Repeater {
                model: page.formats
                RowLayout {
                    required property var modelData
                    required property int index

                    Layout.fillWidth: true
                    Layout.preferredWidth: 1
                    spacing: 10
                    Rectangle {
                        width: 14
                        height: 14
                        radius: 7
                        color: page.formatColors[parent.index % page.formatColors.length]
                    }
                    Label { text: parent.modelData.format; font.pixelSize: 17 }
                    Label {
                        Layout.fillWidth: true
                        text: page.size(parent.modelData.bytes)
                        color: Theme.muted
                        font.pixelSize: 17
                    }
                }
            }
        }
    }
}
