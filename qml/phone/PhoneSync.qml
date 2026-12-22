import QtQuick
import QtQuick.Controls.Material
import QtQuick.Controls.impl
import QtQuick.Layouts
import MusicPlayer

// More → Sync, as in MiniMoon: Prepare compares this phone with grim. on the computer at Host,
// Sync makes the phone's music folder a copy of the computer's.
Item {
    id: page

    signal back()

    readonly property bool hasPlan: WifiSyncController.prepared
                                    && WifiSyncController.toAdd + WifiSyncController.toUpdate + WifiSyncController.toDelete > 0
    // Leaving the page keeps a sync running (the tab bar ring shows it); only Find stops.
    Component.onDestruction: WifiSyncController.stopFinding()

    component Device: ColumnLayout {
        property string icon
        property string title
        property string subtitle

        spacing: 4
        Rectangle {
            Layout.alignment: Qt.AlignHCenter
            Layout.bottomMargin: 10
            width: 92
            height: 92
            radius: 46
            color: Theme.card
            border.color: Qt.rgba(1, 1, 1, 0.1)
            IconImage {
                anchors.centerIn: parent
                source: "../icons/" + parent.parent.icon + ".svg"
                sourceSize: Qt.size(44, 44)
                color: "white"
            }
        }
        Label {
            Layout.alignment: Qt.AlignHCenter
            text: parent.title
            font.pixelSize: 17
            font.bold: true
        }
        Label {
            Layout.alignment: Qt.AlignHCenter
            text: parent.subtitle
            color: Theme.muted
            font.pixelSize: 14
        }
    }

    component Count: ColumnLayout {
        property int value
        property string label
        property color tint

        spacing: 2
        Label {
            Layout.fillWidth: true
            horizontalAlignment: Text.AlignHCenter
            text: parent.value
            color: parent.tint
            font.pixelSize: 40
            font.bold: true
        }
        Label {
            Layout.fillWidth: true
            horizontalAlignment: Text.AlignHCenter
            text: parent.label
            color: Theme.muted
            font.pixelSize: 15
        }
    }

    function size(bytes) {
        const gb = Math.abs(bytes) / (1024 * 1024 * 1024)
        return gb >= 1 ? gb.toFixed(1) + " GB" : Math.round(Math.abs(bytes) / (1024 * 1024)) + " MB"
    }
    readonly property bool fits: WifiSyncController.bytesNeeded <= WifiSyncController.bytesFree

    Flickable {
        anchors.fill: parent
        contentHeight: column.implicitHeight + 24
        boundsBehavior: Flickable.StopAtBounds
        clip: true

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
                text: qsTr("Sync")
                font.pixelSize: 20
                font.bold: true
            }
        }

        // Computer → this phone.
        Item {
            Layout.fillWidth: true
            Layout.topMargin: 30
            Layout.preferredHeight: computer.implicitHeight

            Device {
                id: computer

                x: parent.width * 0.25 - width / 2
                icon: "server"
                title: WifiSyncController.computerName !== "" ? WifiSyncController.computerName : qsTr("Computer")
                subtitle: WifiSyncController.computerFiles >= 0 ? qsTr("%1 files").arg(WifiSyncController.computerFiles) : "grim."
            }
            Device {
                id: phone

                x: parent.width * 0.75 - width / 2
                icon: "phone"
                title: qsTr("This phone")
                subtitle: qsTr("%1 files").arg(WifiSyncController.phoneFiles >= 0 ? WifiSyncController.phoneFiles : LibraryController.tracks.count)
            }
            Repeater { // dashes between the two circles, the arrow in the middle
                model: 2
                Item {
                    required property int index
                    readonly property real gap: parent.width * 0.25 - 46 - 18 - 12

                    x: index === 0 ? parent.width * 0.25 + 52 : parent.width / 2 + 24
                    y: 45
                    width: gap
                    height: 2
                    clip: true
                    Row {
                        spacing: 6
                        Repeater {
                            model: 20
                            Rectangle { width: 8; height: 2; color: Theme.accent; opacity: 0.7 }
                        }
                    }
                }
            }
            Rectangle {
                x: parent.width / 2 - 18
                y: 28
                width: 36
                height: 36
                radius: 18
                color: Theme.accent
                IconImage {
                    anchors.centerIn: parent
                    source: "../icons/back.svg"
                    rotation: 180
                    sourceSize: Qt.size(20, 20)
                    color: "white"
                }
            }
        }

        RowLayout {
            Layout.fillWidth: true
            Layout.topMargin: 36
            Layout.leftMargin: 20
            Layout.rightMargin: 20

            Count { Layout.fillWidth: true; Layout.preferredWidth: 1; value: WifiSyncController.toAdd; label: qsTr("To Add"); tint: "#66bb6a" }
            Count { Layout.fillWidth: true; Layout.preferredWidth: 1; value: WifiSyncController.toUpdate; label: qsTr("To Update"); tint: Theme.accent }
            Count { Layout.fillWidth: true; Layout.preferredWidth: 1; value: WifiSyncController.toDelete; label: qsTr("To Delete"); tint: "#ef5350" }
        }

        // Prepare first; once it found changes the same button syncs them.
        Button {
            Layout.fillWidth: true
            Layout.topMargin: 30
            Layout.leftMargin: 20
            Layout.rightMargin: 20
            Layout.preferredHeight: 68
            enabled: WifiSyncController.busy || WifiSyncController.host !== ""
            text: WifiSyncController.busy ? qsTr("Stop") : page.hasPlan ? qsTr("Sync") : qsTr("Prepare")
            font.pixelSize: 18
            font.bold: true
            Material.background: Theme.accent
            Material.foreground: Theme.onAccent
            Material.roundedScale: Material.FullScale
            onClicked: WifiSyncController.busy ? WifiSyncController.cancel()
                     : !page.hasPlan ? WifiSyncController.prepare()
                     : WifiSyncController.toDelete > 0 ? deletePreview.open() : WifiSyncController.sync()
        }
        Label { // what the plan takes, against the free space; Sync refuses one that does not fit
            Layout.fillWidth: true
            Layout.topMargin: 10
            horizontalAlignment: Text.AlignHCenter
            visible: page.hasPlan && !WifiSyncController.busy
            text: (WifiSyncController.bytesNeeded >= 0 ? qsTr("Needs %1").arg(page.size(WifiSyncController.bytesNeeded))
                                                       : qsTr("Frees %1").arg(page.size(WifiSyncController.bytesNeeded)))
                  + "  ·  " + qsTr("%1 free").arg(page.size(WifiSyncController.bytesFree))
                  + (page.fits ? "" : "  ·  " + qsTr("not enough space"))
            color: page.fits ? Theme.muted : "#ef5350"
            font.pixelSize: 14
        }
        ProgressBar {
            Layout.fillWidth: true
            Layout.leftMargin: 30
            Layout.rightMargin: 30
            Layout.topMargin: 10
            visible: WifiSyncController.busy && WifiSyncController.progress > 0
            value: WifiSyncController.progress
        }
        Label {
            Layout.fillWidth: true
            Layout.leftMargin: 20
            Layout.rightMargin: 20
            Layout.topMargin: 10
            horizontalAlignment: Text.AlignHCenter
            wrapMode: Text.Wrap
            elide: Text.ElideMiddle
            maximumLineCount: 2
            visible: text !== ""
            text: WifiSyncController.status
            color: Theme.muted
            font.pixelSize: 14
        }
        Label { // "Last synced 5 min ago"
            id: lastSynced

            property double now: Date.now()

            function ago(when) {
                const minutes = Math.floor((now - when.getTime()) / 60000)
                if (minutes < 1) return qsTr("just now")
                if (minutes < 60) return qsTr("%1 min ago").arg(minutes)
                if (minutes < 48 * 60) return qsTr("%1 h ago").arg(Math.floor(minutes / 60))
                return qsTr("%1 days ago").arg(Math.floor(minutes / 1440))
            }

            Layout.fillWidth: true
            Layout.topMargin: 4
            horizontalAlignment: Text.AlignHCenter
            visible: !isNaN(WifiSyncController.lastSynced.getTime()) && !WifiSyncController.busy
            text: visible ? qsTr("Last synced %1").arg(ago(WifiSyncController.lastSynced)) : ""
            color: Theme.muted
            font.pixelSize: 13
            Timer { interval: 30000; repeat: true; running: lastSynced.visible; onTriggered: lastSynced.now = Date.now() }
        }

        ItemDelegate { // which artists' folders and playlists this phone keeps
            Layout.fillWidth: true
            Layout.topMargin: 20
            leftPadding: 20
            rightPadding: 20
            enabled: !WifiSyncController.busy
            onClicked: chooser.open()
            contentItem: RowLayout {
                Label {
                    Layout.fillWidth: true
                    text: qsTr("Music on this phone")
                    font.pixelSize: 17
                }
                Label {
                    readonly property int artists: WifiSyncController.selectedFolders.length
                    readonly property int playlists: WifiSyncController.selectedPlaylists.length

                    text: artists + playlists === 0 ? qsTr("All")
                          : [artists > 0 ? qsTr("%1 artists").arg(artists) : "",
                             playlists > 0 ? qsTr("%1 playlists").arg(playlists) : ""].filter(t => t !== "").join(", ")
                    color: Theme.muted
                    font.pixelSize: 15
                }
            }
        }
        SwitchDelegate {
            Layout.fillWidth: true
            leftPadding: 20
            text: qsTr("Auto-sync while charging")
            font.pixelSize: 17
            checked: WifiSyncController.autoSync
            onToggled: WifiSyncController.autoSync = checked
        }
        Label {
            Layout.fillWidth: true
            Layout.leftMargin: 20
            Layout.rightMargin: 90
            visible: WifiSyncController.autoSync
            wrapMode: Text.Wrap
            text: qsTr("Never deletes songs by itself: it notifies you, and Prepare shows them.")
            color: Theme.muted
            font.pixelSize: 13
        }
        SwitchDelegate {
            Layout.fillWidth: true
            leftPadding: 20
            text: qsTr("Keep songs not from the computer")
            font.pixelSize: 17
            checked: WifiSyncController.keepLocal
            onToggled: WifiSyncController.keepLocal = checked
        }

        Label {
            Layout.leftMargin: 20
            Layout.topMargin: 30
            text: qsTr("Server")
            font.pixelSize: 20
            font.bold: true
        }
        RowLayout {
            Layout.fillWidth: true
            Layout.leftMargin: 20
            Layout.rightMargin: 20
            Layout.topMargin: 6
            Label {
                text: qsTr("Host")
                font.pixelSize: 17
            }
            TextField {
                Layout.fillWidth: true
                horizontalAlignment: Text.AlignRight
                placeholderText: "192.168.0.10"
                text: WifiSyncController.host
                inputMethodHints: Qt.ImhNoAutoUppercase | Qt.ImhPreferNumbers
                enabled: !WifiSyncController.busy
                onEditingFinished: WifiSyncController.host = text
                font.pixelSize: 17
            }
            Button {
                text: WifiSyncController.searching ? qsTr("Searching…") : qsTr("Find")
                enabled: !WifiSyncController.searching && !WifiSyncController.busy
                flat: true
                onClicked: WifiSyncController.findComputers()
            }
        }
        // Computers that answered Find; tapping one makes it the host.
        Flow {
            Layout.fillWidth: true
            Layout.leftMargin: 20
            Layout.rightMargin: 20
            spacing: 8
            visible: WifiSyncController.computers.length > 0
            Repeater {
                model: WifiSyncController.computers
                Button {
                    required property var modelData
                    text: modelData.name + "  " + modelData.address
                    highlighted: modelData.address === WifiSyncController.host
                    enabled: !WifiSyncController.busy
                    onClicked: WifiSyncController.host = modelData.address
                }
            }
        }
        Label {
            Layout.fillWidth: true
            Layout.leftMargin: 20
            Layout.rightMargin: 20
            wrapMode: Text.Wrap
            color: Theme.muted
            font.pixelSize: 14
            text: qsTr("Turn on Settings → Sync to phone → Let phones sync in grim. on the computer, then press Find (or type the address it shows). Songs not on the computer are deleted from this phone.")
        }
    }
    }

    Popup { // Music on this phone: everything, or the songs of the ticked playlists and artists (top folders)
        id: chooser

        property var picked: [] // artists
        property var pickedLists: [] // playlist ids
        readonly property bool everything: picked.length + pickedLists.length === 0

        parent: Overlay.overlay
        modal: true
        dim: true
        focus: true // Back closes the sheet, not the page under it
        x: 0
        y: parent ? parent.height - height : 0
        width: parent ? parent.width : 0
        height: parent ? parent.height * 0.8 : 0
        padding: 0
        topPadding: 16
        Overlay.modal: Rectangle { color: Qt.rgba(0, 0, 0, 0.6); Behavior on opacity { NumberAnimation { duration: 200 } } }
        background: Rectangle {
            color: Theme.card
            radius: 22
        }
        onAboutToShow: {
            picked = Array.from(WifiSyncController.selectedFolders)
            // Drops ones deleted on the computer. By name: chosen when the computer still sent no ids.
            const lists = WifiSyncController.playlists
            const chosen = Array.from(WifiSyncController.selectedPlaylists)
            pickedLists = lists.length === 0 ? chosen
                                             : lists.filter(p => chosen.includes(p.id) || chosen.includes(p.name)).map(p => p.id)
        }
        onClosed: {
            const key = list => Array.from(list).sort().join("\n")
            if (key(picked) === key(WifiSyncController.selectedFolders)
                && key(pickedLists) === key(WifiSyncController.selectedPlaylists))
                return
            WifiSyncController.selectedFolders = picked
            WifiSyncController.selectedPlaylists = pickedLists
            WifiSyncController.prepare() // a fresh plan for the new choice
        }

        contentItem: ColumnLayout {
            spacing: 0

            RowLayout {
                Layout.fillWidth: true
                Layout.leftMargin: 20
                Layout.rightMargin: 12
                Label {
                    Layout.fillWidth: true
                    text: qsTr("Music on this phone")
                    font.pixelSize: 20
                    font.bold: true
                }
                Button {
                    text: qsTr("All")
                    flat: true
                    Material.foreground: Theme.accent
                    onClicked: chooser.picked = chooser.pickedLists = []
                }
                Button {
                    text: qsTr("Done")
                    flat: true
                    Material.foreground: Theme.accent
                    onClicked: chooser.close()
                }
            }
            Label {
                Layout.fillWidth: true
                Layout.margins: 20
                visible: WifiSyncController.folders.length === 0
                wrapMode: Text.Wrap
                color: Theme.muted
                text: qsTr("Press Prepare first: the list comes from the computer.")
            }
            ListView {
                Layout.fillWidth: true
                Layout.fillHeight: true
                clip: true
                model: WifiSyncController.playlists.filter(p => p.files > 0)
                           .map(p => ({kind: "playlist", id: p.id, name: p.name, bytes: p.bytes}))
                       .concat(WifiSyncController.folders.map(f => ({kind: "artist", id: f.name, name: f.name, bytes: f.bytes})))
                section.property: "kind"
                section.delegate: Label {
                    required property string section

                    leftPadding: 20
                    topPadding: 14
                    bottomPadding: 4
                    text: section === "playlist" ? qsTr("Playlists") : qsTr("Artists")
                    color: Theme.accent
                    font.pixelSize: 13
                    font.letterSpacing: 2
                    font.capitalization: Font.AllUppercase
                }
                delegate: CheckDelegate {
                    required property var modelData
                    readonly property bool artist: modelData.kind === "artist"

                    function isPicked() {
                        return artist ? chooser.everything || chooser.picked.includes(modelData.id)
                                      : chooser.pickedLists.includes(modelData.id)
                    }

                    width: ListView.view.width
                    leftPadding: 20
                    rightPadding: 20
                    text: modelData.name + "   " + page.size(modelData.bytes)
                    checked: isPicked()
                    onToggled: {
                        const toggled = list => checked ? list.concat([modelData.id]) : list.filter(id => id !== modelData.id)
                        if (artist) {
                            // From "everything", unticking one means every other one stays.
                            const all = WifiSyncController.folders.map(f => f.name)
                            const list = toggled(chooser.everything ? all : chooser.picked)
                            chooser.picked = list.length === all.length ? [] : list
                            if (list.length === all.length)
                                chooser.pickedLists = []
                        } else {
                            chooser.pickedLists = toggled(chooser.pickedLists)
                        }
                        checked = Qt.binding(isPicked)
                    }
                }
            }
        }
    }

    Connections {
        target: WifiSyncController
        function onPairingNeeded(message) {
            pairing.message = message
            codeField.clear()
            pairing.open()
        }
    }
    Dialog { // the computer's code, once per computer
        id: pairing

        property string message

        parent: Overlay.overlay
        anchors.centerIn: parent
        width: Math.min(parent.width - 48, 380)
        modal: true
        Overlay.modal: Rectangle { color: Qt.rgba(0, 0, 0, 0.6); Behavior on opacity { NumberAnimation { duration: 200 } } } // dims (Material's dark theme lightens)
        title: qsTr("Pair with the computer")
        standardButtons: Dialog.Cancel | Dialog.Ok
        onOpened: codeField.forceActiveFocus()
        onAccepted: WifiSyncController.pair(codeField.text)

        ColumnLayout {
            width: parent.width

            Label {
                Layout.fillWidth: true
                wrapMode: Text.Wrap
                color: Theme.muted
                text: pairing.message
            }
            TextField {
                id: codeField

                Layout.fillWidth: true
                horizontalAlignment: Text.AlignHCenter
                font.pixelSize: 24
                font.letterSpacing: 6
                maximumLength: 6
                inputMethodHints: Qt.ImhDigitsOnly
                Accessible.name: qsTr("Code")
                onAccepted: pairing.accept()
            }
        }
    }

    Dialog { // what Sync is about to delete, before anything goes
        id: deletePreview

        parent: Overlay.overlay
        anchors.centerIn: parent
        width: Math.min(parent.width - 48, 380)
        modal: true
        Overlay.modal: Rectangle { color: Qt.rgba(0, 0, 0, 0.6); Behavior on opacity { NumberAnimation { duration: 200 } } } // dims (Material's dark theme lightens)
        title: qsTr("Delete %n songs?", "", WifiSyncController.toDelete)
        standardButtons: Dialog.Cancel | Dialog.Ok
        onAccepted: WifiSyncController.sync()

        ListView {
            implicitWidth: 300
            implicitHeight: Math.min(contentHeight, 360)
            clip: true
            model: WifiSyncController.deleteList
            delegate: Label {
                required property string modelData
                width: ListView.view.width
                text: modelData
                color: Theme.muted
                elide: Text.ElideMiddle
                topPadding: 3
                bottomPadding: 3
            }
        }
    }
}
