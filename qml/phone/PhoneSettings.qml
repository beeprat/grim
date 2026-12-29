import QtQuick
import QtQuick.Controls.Material
import QtQuick.Layouts
import QtQuick.Dialogs
import MusicPlayer

// Phone settings: library folder and rescan, playback switches, cache. Looks are in More → Customization.
Flickable {
    id: page

    signal back()

    FolderDialog {
        id: folderDialog
        onAccepted: folderMessage.text = SettingsController.setLibraryFolder(selectedFolder)
    }
    FolderDialog {
        id: extraFolderDialog
        onAccepted: folderMessage.text = SettingsController.addExtraFolder(selectedFolder)
    }

    function backupName() { return "grim-" + Qt.formatDate(new Date(), "yyyy-MM-dd") + ".json" }
    function backUp(file) {
        const error = StatsController.exportTo(file, SettingsController.libraryFolder)
        ApplicationWindow.window.showToast(error !== "" ? error : qsTr("Backup saved"))
    }
    FileDialog {
        id: backupDialog
        fileMode: FileDialog.SaveFile
        defaultSuffix: "json"
        nameFilters: [qsTr("grim. backup (*.json)")]
        onAccepted: page.backUp(selectedFile)
    }
    FileDialog {
        id: restoreDialog
        nameFilters: [qsTr("grim. backup (*.json)")]
        onAccepted: ApplicationWindow.window.showToast(StatsController.importFrom(selectedFile, SettingsController.libraryFolder))
    }

    clip: false // the window fades the page out above the player and tabs
    contentWidth: width
    contentHeight: column.implicitHeight
    flickableDirection: Flickable.VerticalFlick
    boundsBehavior: Flickable.StopAtBounds
    Component.onCompleted: SettingsController.refreshCacheSize()

    component Section: Label {
        Layout.leftMargin: 20
        Layout.topMargin: 26
        Layout.bottomMargin: 6
        font.pixelSize: 13
        font.letterSpacing: 2
        font.capitalization: Font.AllUppercase
        color: Theme.accent
    }

    component SwitchRow: SwitchDelegate {
        Layout.fillWidth: true
        leftPadding: 20
        rightPadding: 14
        font.pixelSize: 17
    }

    ColumnLayout {
        id: column

        width: page.width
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
                text: qsTr("Settings")
                font.pixelSize: 20
                font.bold: true
            }
        }

        Section { text: qsTr("Library") }
        RowLayout {
            Layout.fillWidth: true
            Layout.leftMargin: 20
            Layout.rightMargin: 14
            spacing: 10

            Label {
                Layout.fillWidth: true
                Layout.preferredWidth: 1
                // scanning: the count follows a finished scan
                text: SettingsController.libraryFolder + "\n" + (LibraryController.scanning ? qsTr("Scanning…")
                      : qsTr("%n songs", "", LibraryController.tracks.count < 0 ? 0 : LibraryController.songCountIn(SettingsController.libraryFolder)))
                color: Theme.muted
                font.pixelSize: 15
                wrapMode: Text.WrapAnywhere
            }
            Button {
                visible: Qt.platform.os === "android" // iOS: always the app's Documents
                text: qsTr("Change…")
                flat: true
                onClicked: folderDialog.open()
            }
            Button {
                text: qsTr("Rescan")
                flat: true
                onClicked: LibraryController.rescan()
            }
        }
        // More folders to play from; sync only fills and empties the one above.
        Repeater {
            model: SettingsController.extraFolders

            RowLayout {
                required property var modelData
                required property int index

                Layout.fillWidth: true
                Layout.leftMargin: 8
                Layout.rightMargin: 14
                spacing: 4

                CheckBox {
                    checked: modelData.enabled
                    onToggled: SettingsController.setExtraFolderEnabled(index, checked)
                }
                Label {
                    Layout.fillWidth: true
                    Layout.preferredWidth: 1
                    text: modelData.path + "\n" + (LibraryController.scanning ? qsTr("Scanning…")
                          : qsTr("%n songs", "", LibraryController.tracks.count < 0 ? 0 : LibraryController.songCountIn(modelData.path)))
                    color: Theme.muted
                    font.pixelSize: 15
                    wrapMode: Text.WrapAnywhere
                }
                Button {
                    text: qsTr("Remove")
                    flat: true
                    onClicked: SettingsController.removeExtraFolder(index)
                }
            }
        }
        Button {
            Layout.leftMargin: 14
            visible: Qt.platform.os === "android"
            text: qsTr("Add folder…")
            flat: true
            onClicked: extraFolderDialog.open()
        }
        Button {
            Layout.leftMargin: 14
            text: qsTr("Find duplicates")
            flat: true
            onClicked: { duplicates.groups = LibraryController.duplicates(); duplicates.open() }
        }
        Label { // why the last picked folder was refused
            id: folderMessage
            visible: text !== ""
            Layout.fillWidth: true
            Layout.leftMargin: 14
            Layout.rightMargin: 14
            wrapMode: Text.Wrap
            color: Theme.danger
            font.pixelSize: 14
        }

        Section { text: qsTr("Playback") }
        SwitchRow {
            text: qsTr("Mono")
            checked: PlayerController.mono
            onToggled: PlayerController.mono = checked
        }
        SwitchRow {
            text: qsTr("Find lyrics online")
            checked: SettingsController.onlineLyrics
            onToggled: SettingsController.onlineLyrics = checked
        }
        RowLayout {
            Layout.fillWidth: true
            Layout.leftMargin: 20
            Layout.rightMargin: 20

            Label {
                text: qsTr("Crossfade")
                font.pixelSize: 17
            }
            Slider {
                id: crossfade

                Layout.fillWidth: true
                from: 0
                to: 12
                stepSize: 1
                snapMode: Slider.SnapAlways
                value: SettingsController.crossfadeSeconds
                onMoved: SettingsController.crossfadeSeconds = value
            }
            Label {
                Layout.preferredWidth: 72 // the longest translation of Off, so the slider stays put
                text: crossfade.value === 0 ? qsTr("Off") : crossfade.value + " s"
                color: Theme.muted
                horizontalAlignment: Text.AlignRight
            }
        }

        Section { text: qsTr("Last.fm") }
        SwitchRow { // until grim. is closed, as on the computer
            text: qsTr("Private session")
            checked: PlayerController.privateSession
            onToggled: PlayerController.privateSession = checked
        }
        Label {
            Layout.fillWidth: true
            Layout.leftMargin: 20
            Layout.rightMargin: 20
            wrapMode: Text.Wrap
            color: Theme.muted
            text: qsTr("Nothing you play goes to Last.fm.")
        }
        RowLayout { // LastFmController: approve in the browser, then Finish back here
            Layout.fillWidth: true
            Layout.leftMargin: 20
            Layout.rightMargin: 14

            Label {
                Layout.fillWidth: true
                wrapMode: Text.Wrap
                font.pixelSize: 17
                text: LastFmController.userName !== ""
                      ? qsTr("Scrobbling as %1").arg(LastFmController.userName)
                      : LastFmController.awaitingApproval
                        ? qsTr("Allow access in the browser page that opened, then press Finish.")
                        : qsTr("Not connected")
            }
            Button {
                visible: LastFmController.userName === "" && !LastFmController.awaitingApproval
                flat: true
                text: qsTr("Connect account")
                onClicked: LastFmController.connectAccount()
            }
            Button {
                visible: LastFmController.awaitingApproval
                flat: true
                text: qsTr("Finish")
                onClicked: LastFmController.finishConnect()
            }
            Button {
                visible: LastFmController.userName !== "" || LastFmController.awaitingApproval
                flat: true
                text: LastFmController.userName !== "" ? qsTr("Disconnect") : qsTr("Cancel")
                onClicked: LastFmController.disconnectAccount()
            }
        }
        Label {
            Layout.fillWidth: true
            Layout.leftMargin: 20
            Layout.rightMargin: 14
            visible: LastFmController.errorText !== "" || LastFmController.pendingCount > 0
            wrapMode: Text.Wrap
            font.pixelSize: 14
            color: LastFmController.errorText !== "" ? Theme.danger : Theme.muted
            text: LastFmController.errorText !== "" ? LastFmController.errorText
                  : qsTr("%n waiting to be sent.", "", LastFmController.pendingCount)
        }

        Section { text: qsTr("Language") }
        ComboBox {
            Layout.fillWidth: true
            Layout.leftMargin: 20
            Layout.rightMargin: 20
            Accessible.name: qsTr("Language")
            // "English" is the built-in texts; the rest are translation files.
            model: [qsTr("English")].concat(SettingsController.languages)
            currentIndex: SettingsController.languages.indexOf(SettingsController.language) + 1
            onActivated: index => SettingsController.language = index === 0 ? "" : SettingsController.languages[index - 1]
        }

        Section { text: qsTr("Storage") }
        RowLayout {
            Layout.fillWidth: true
            Layout.leftMargin: 20
            Layout.rightMargin: 14

            Label {
                Layout.fillWidth: true
                text: qsTr("Cache: %1 MB").arg((SettingsController.cacheBytes / (1024 * 1024)).toFixed(1))
                font.pixelSize: 17
            }
            Button {
                text: qsTr("Clear")
                flat: true
                enabled: SettingsController.cacheBytes > 0
                onClicked: SettingsController.clearCache()
            }
        }

        RowLayout {
            Layout.fillWidth: true
            Layout.leftMargin: 20
            Layout.rightMargin: 14

            Label {
                Layout.fillWidth: true
                wrapMode: Text.Wrap
                text: qsTr("Listening history, ratings and playlists")
                font.pixelSize: 17
            }
            Button {
                text: qsTr("Back up")
                flat: true
                onClicked: {
                    if (Qt.platform.os === "ios") { // no save dialog there: into the app's folder in Files
                        page.backUp("file://" + encodeURI(SettingsController.libraryFolder) + "/" + page.backupName())
                        return
                    }
                    backupDialog.selectedFile = page.backupName()
                    backupDialog.open()
                }
            }
            Button {
                text: qsTr("Restore")
                flat: true
                onClicked: restoreDialog.open()
            }
        }

        Label {
            Layout.alignment: Qt.AlignHCenter
            Layout.topMargin: 30
            text: "grim. " + Qt.application.version
            color: Theme.muted
            font.pixelSize: 13
        }

        Item { Layout.preferredHeight: 24 } // pages end above the floating player and tabs
    }

    // Songs in the library more than once (often one copy in each folder). A tap opens the song's menu.
    Dialog {
        id: duplicates

        property var groups: []

        parent: Overlay.overlay
        anchors.centerIn: parent
        width: Math.min(parent.width - 32, 440)
        modal: true
        Overlay.modal: Rectangle { color: Qt.rgba(0, 0, 0, 0.6); Behavior on opacity { NumberAnimation { duration: 200 } } } // dims (Material's dark theme lightens)
        title: groups.length === 0 ? qsTr("No duplicates") : qsTr("Duplicates: %1").arg(groups.length)
        standardButtons: Dialog.Close

        ListView {
            implicitWidth: 300
            implicitHeight: Math.min(contentHeight, duplicates.parent.height - 260)
            clip: true
            model: duplicates.groups
            spacing: 12
            delegate: ColumnLayout {
                required property var modelData

                width: ListView.view.width
                spacing: 0
                Label {
                    Layout.fillWidth: true
                    text: modelData.artist !== "" ? modelData.artist + " – " + modelData.title : modelData.title
                    font.bold: true
                    elide: Text.ElideRight
                }
                Repeater {
                    model: modelData.paths
                    ItemDelegate {
                        required property string modelData
                        required property int index

                        Layout.fillWidth: true
                        leftPadding: 0
                        contentItem: Label { // the folder tells the copies apart; the file name is the same
                            text: modelData.substring(0, modelData.lastIndexOf("/"))
                            color: Theme.muted
                            font.pixelSize: 13
                            elide: Text.ElideLeft
                        }
                        rightPadding: 44
                        onClicked: {
                            duplicates.close()
                            ApplicationWindow.window.openTrackMenu([parent.modelData.urls[index]], "", "", false)
                        }
                        ToolButton {
                            anchors.right: parent.right
                            anchors.verticalCenter: parent.verticalCenter
                            icon.source: "../icons/delete.svg"
                            icon.color: Theme.danger
                            onClicked: ApplicationWindow.window.askDelete([parent.parent.modelData.urls[parent.index]])
                        }
                    }
                }
            }
        }
    }

    Connections { // a copy deleted (also through Android's prompt)
        target: LibraryController
        function onDeleted() { if (duplicates.opened) duplicates.groups = LibraryController.duplicates() }
    }
}
