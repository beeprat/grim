import QtQuick
import QtQuick.Controls.Material
import QtQuick.Layouts
import MusicPlayer

// Listening tab: range chips, time listened and plays, then most played albums and songs.
Flickable {
    id: page

    clip: true
    contentHeight: column.implicitHeight
    boundsBehavior: Flickable.StopAtBounds
    Component.onCompleted: StatsController.refresh()

    component TopList: ColumnLayout {
        id: top

        property string title
        property var model

        Layout.fillWidth: true
        Layout.topMargin: 24
        spacing: 0

        Label {
            Layout.leftMargin: 20
            Layout.bottomMargin: 8
            text: top.title
            font.pixelSize: 22
            font.bold: true
        }
        Repeater {
            model: top.model
            delegate: RowLayout {
                required property int index
                required property string title
                required property string subtitle
                required property int playCount

                Layout.fillWidth: true
                Layout.leftMargin: 20
                Layout.rightMargin: 20
                Layout.preferredHeight: 58
                visible: index < 10
                spacing: 14

                Label {
                    Layout.preferredWidth: 24
                    text: index + 1
                    color: Theme.muted
                    font.pixelSize: 16
                }
                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: 0
                    Label {
                        Layout.fillWidth: true
                        text: title
                        elide: Text.ElideRight
                        font.pixelSize: 18
                    }
                    Label {
                        Layout.fillWidth: true
                        text: subtitle
                        elide: Text.ElideRight
                        color: Theme.muted
                        font.pixelSize: 15
                        visible: text !== ""
                    }
                }
                Label {
                    text: qsTr("%1 plays").arg(playCount)
                    color: Theme.muted
                    font.pixelSize: 15
                }
            }
        }
    }

    ColumnLayout {
        id: column

        width: page.width
        spacing: 0

        Label {
            Layout.topMargin: 24
            Layout.leftMargin: 20
            text: qsTr("Listening")
            font.pixelSize: 40
            font.bold: true
        }

        RowLayout {
            Layout.leftMargin: 20
            Layout.topMargin: 16
            spacing: 8

            Repeater {
                model: [
                    { days: 7, label: qsTr("Week") },
                    { days: 30, label: qsTr("Month") },
                    { days: 90, label: qsTr("3 months") },
                    { days: 0, label: qsTr("All time") }
                ]
                delegate: AbstractButton {
                    id: chip

                    required property var modelData
                    readonly property bool current: StatsController.rangeDays === modelData.days

                    implicitHeight: 38
                    implicitWidth: chipLabel.implicitWidth + 28
                    onClicked: StatsController.rangeDays = modelData.days
                    background: Rectangle {
                        radius: height / 2
                        color: chip.current ? Theme.accent : Qt.rgba(1, 1, 1, 0.1)
                    }
                    contentItem: Label {
                        id: chipLabel

                        text: chip.modelData.label
                        horizontalAlignment: Text.AlignHCenter
                        verticalAlignment: Text.AlignVCenter
                        font.pixelSize: 15
                        color: chip.current ? Theme.window : "white"
                    }
                }
            }
        }

        RowLayout {
            Layout.fillWidth: true
            Layout.leftMargin: 20
            Layout.rightMargin: 20
            Layout.topMargin: 24
            spacing: 14

            Repeater {
                model: [
                    { value: Math.round(StatsController.totalListenedMs / 3600000 * 10) / 10, label: qsTr("hours") },
                    { value: StatsController.totalPlays, label: qsTr("plays") }
                ]
                delegate: Rectangle {
                    required property var modelData

                    Layout.fillWidth: true
                    Layout.preferredHeight: 100
                    radius: 22
                    color: Qt.rgba(1, 1, 1, 0.08)

                    ColumnLayout {
                        anchors.left: parent.left
                        anchors.verticalCenter: parent.verticalCenter
                        anchors.leftMargin: 18
                        spacing: 0
                        Label {
                            text: modelData.value
                            font.pixelSize: 34
                            font.bold: true
                        }
                        Label {
                            text: modelData.label
                            color: Theme.muted
                            font.pixelSize: 16
                        }
                    }
                }
            }
        }

        TopList { title: qsTr("Top albums"); model: StatsController.topAlbums }
        TopList { title: qsTr("Top songs"); model: StatsController.topTracks }

        Item { Layout.preferredHeight: 170 } // room under the floating player and tabs
    }
}
