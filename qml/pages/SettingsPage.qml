import QtCore
import QtQuick
import QtQuick.Dialogs
import QtQuick.Layouts
import QtQuick.Controls.Material
import QtQuick.Controls.impl
import MusicPlayer

Item {
    id: page

    // The cache grows while browsing; show its current size on each visit.
    onVisibleChanged: if (visible) SettingsController.refreshCacheSize()
    Component.onCompleted: SettingsController.refreshCacheSize()

    // One category shows at a time, picked from the list beside the cards.
    property string tab: "general"
    onTabChanged: settingsFlick.contentY = 0
    readonly property var tabs: [
        { key: "general", name: qsTr("General"), icon: "settings" },
        { key: "appearance", name: qsTr("Appearance"), icon: "dashboard" },
        { key: "playback", name: qsTr("Playback"), icon: "play" },
        { key: "library", name: qsTr("Library"), icon: "library" },
        { key: "sync", name: qsTr("Sync"), icon: "phone" },
        { key: "accounts", name: qsTr("Accounts"), icon: "server" },
        { key: "experimental", name: qsTr("Experimental"), icon: "tune" }
    ]
    readonly property bool narrow: width < 620

    // Every section is its own card, like the rest of the app's panels.
    component SettingsPanel: Card {
        default property alias content: panelColumn.data
        property string group
        property bool shown: true

        visible: shown && page.tab === group
        Layout.fillWidth: true
        implicitHeight: panelColumn.implicitHeight + 40

        ColumnLayout {
            id: panelColumn

            anchors.left: parent.left
            anchors.right: parent.right
            anchors.top: parent.top
            anchors.margins: 20
            spacing: 8
        }
    }

    component SectionTitle: ColumnLayout {
        property alias text: title.text

        Layout.fillWidth: true
        Layout.bottomMargin: 6
        spacing: 10

        Label {
            id: title

            font.pixelSize: 16
            font.weight: Font.DemiBold
        }
        Rectangle {
            Layout.fillWidth: true
            implicitHeight: 1
            color: Theme.subtle
        }
    }

    // A setting on its own row: the name on the left, its switch at the card's right edge.
    component Toggle: Switch {
        id: toggle

        Layout.fillWidth: true
        leftPadding: 0
        rightPadding: 0
        // Material puts the switch first: moved to the right. (Mirroring it would draw on and off reversed.)
        Binding {
            target: toggle.indicator
            property: "x"
            value: toggle.width - toggle.indicator.width
        }
        contentItem: Label {
            leftPadding: 0
            rightPadding: toggle.indicator.width + 12
            text: toggle.text
            wrapMode: Text.Wrap
            horizontalAlignment: Text.AlignLeft
            verticalAlignment: Text.AlignVCenter
        }
    }

    // A value the user copies to the phone: a small caption, the value large, and room for a button.
    component SyncTile: Rectangle {
        id: tile

        property string caption
        property string value
        property string note
        default property alias extra: side.data

        Layout.fillWidth: true
        Layout.preferredWidth: 1 // equal halves
        implicitHeight: tileRow.implicitHeight + 28
        radius: Math.min(Theme.radius, 12)
        color: Theme.hover

        RowLayout {
            id: tileRow

            anchors.fill: parent
            anchors.margins: 14

            ColumnLayout {
                Layout.fillWidth: true
                spacing: 2

                Label {
                    text: tile.caption
                    opacity: 0.6
                    font.pixelSize: 12
                }
                Label {
                    Layout.fillWidth: true
                    elide: Text.ElideRight
                    text: tile.value
                    font.pixelSize: 26
                    font.weight: Font.DemiBold
                }
                Label {
                    Layout.fillWidth: true
                    visible: tile.note !== ""
                    wrapMode: Text.Wrap
                    text: tile.note
                    opacity: 0.6
                    font.pixelSize: 12
                }
            }

            Row { id: side }
        }
    }

    component Hint: Label {
        Layout.fillWidth: true
        wrapMode: Text.Wrap
        opacity: 0.6
        font.pixelSize: 12
    }

    // A bare mailto: link does nothing where no mail program is set up (it only opens the browser), so the
    // address is shown, can be copied, and Gmail can be opened directly.
    Dialog {
        id: feedbackDialog

        readonly property string address: "sarkelixirbiz@gmail.com"

        parent: Overlay.overlay
        anchors.centerIn: parent
        scale: Theme.uiScale
        transformOrigin: Popup.TopLeft
        enter: Transition { NumberAnimation { property: "opacity"; from: 0; to: 1; duration: 120 } }
        exit: Transition { NumberAnimation { property: "opacity"; from: 1; to: 0; duration: 100 } }
        width: 420
        padding: 24
        // Darkens all but the title bar, whose buttons keep working (as PatchNotes does): not modal, the
        // dimmed area itself takes the clicks.
        modal: false
        dim: true
        focus: true // for Escape
        closePolicy: Popup.CloseOnEscape
        Overlay.modeless: Item {
            Rectangle {
                anchors.fill: parent
                anchors.topMargin: 36 // TitleBar.qml's height
                color: Qt.rgba(0, 0, 0, 0.6)

                MouseArea {
                    anchors.fill: parent
                    hoverEnabled: true
                    onClicked: feedbackDialog.close()
                    onWheel: (wheel) => wheel.accepted = true
                }
            }
        }
        background: Rectangle {
            color: Theme.card
            radius: Theme.radius
        }
        onAboutToShow: copyButton.copied = false

        contentItem: ColumnLayout {
            spacing: 16

            RowLayout {
                Layout.fillWidth: true

                Label {
                    Layout.fillWidth: true
                    text: qsTr("Send feedback")
                    font.pixelSize: 20
                    font.weight: Font.DemiBold
                }

                IconButton {
                    tip: qsTr("Close")
                    iconName: "close"
                    iconSize: 18
                    onClicked: feedbackDialog.close()
                }
            }

            Label {
                Layout.fillWidth: true
                wrapMode: Text.Wrap
                opacity: 0.7
                text: qsTr("Found a bug or have an idea? Send an e-mail with the subject \"grim Feedback\".")
            }

            // The address, with its copy button inside the same box.
            Rectangle {
                Layout.fillWidth: true
                implicitHeight: 52
                radius: Math.min(Theme.radius, 12)
                color: Theme.hover

                RowLayout {
                    anchors.fill: parent
                    anchors.leftMargin: 14
                    anchors.rightMargin: 6

                    TextInput {
                        id: addressField

                        Layout.fillWidth: true
                        readOnly: true
                        selectByMouse: true
                        clip: true
                        color: Material.foreground
                        selectionColor: Theme.accent
                        font.pixelSize: 15
                        text: feedbackDialog.address
                    }

                    Button {
                        id: copyButton

                        property bool copied: false

                        flat: true
                        text: copied ? qsTr("Copied") : qsTr("Copy")
                        onClicked: {
                            addressField.selectAll()
                            addressField.copy()
                            addressField.deselect()
                            copied = true
                        }
                    }
                }
            }

            ColumnLayout {
                Layout.fillWidth: true
                spacing: 0

                AccentButton {
                    Layout.fillWidth: true
                    text: qsTr("Write in Gmail")
                    onClicked: Qt.openUrlExternally("https://mail.google.com/mail/?view=cm&fs=1&to="
                                                    + feedbackDialog.address + "&su=grim%20Feedback")
                }

                Button {
                    Layout.fillWidth: true
                    flat: true
                    text: qsTr("Open mail app")
                    onClicked: Qt.openUrlExternally("mailto:" + feedbackDialog.address + "?subject=grim%20Feedback")
                }
            }
        }
    }

    FileDialog {
        id: backgroundDialog

        title: qsTr("Choose a background image")
        nameFilters: [qsTr("Images and videos (*.jpg *.jpeg *.png *.webp *.bmp *.gif *.webm *.mp4)")]
        currentFolder: StandardPaths.writableLocation(StandardPaths.PicturesLocation)
        onAccepted: {
            const copy = SettingsController.importBackground(selectedFile)
            backgroundError.text = copy === "" ? qsTr("This picture could not be used.") : ""
            if (copy !== "")
                Theme.backgroundImage = copy
        }
    }

    FolderDialog {
        id: folderDialog

        title: qsTr("Choose the music folder")
        currentFolder: "file:///" + SettingsController.libraryFolder
        onAccepted: folderMessage.text = SettingsController.setLibraryFolder(selectedFolder)
    }

    FolderDialog {
        id: extraFolderDialog

        title: qsTr("Add folder…")
        onAccepted: folderMessage.text = SettingsController.addExtraFolder(selectedFolder)
    }

    GridLayout {
        anchors.fill: parent
        columns: page.narrow ? 1 : 2
        columnSpacing: 12
        rowSpacing: 12

        Card {
            Layout.preferredWidth: page.narrow ? -1 : 200
            Layout.fillWidth: page.narrow
            Layout.fillHeight: !page.narrow
            Layout.preferredHeight: page.narrow ? nav.implicitHeight + 24 : -1

            ColumnLayout {
                id: nav

                anchors.left: parent.left
                anchors.right: parent.right
                anchors.top: parent.top
                anchors.bottom: page.narrow ? undefined : parent.bottom
                anchors.margins: 12
                spacing: 8

                Label {
                    Layout.leftMargin: 8
                    text: qsTr("Settings")
                    font.pixelSize: 24
                    font.weight: Font.DemiBold
                }

                Flow {
                    Layout.fillWidth: true
                    spacing: 4

                    Repeater {
                        model: page.tabs

                        delegate: ItemDelegate {
                            id: entry

                            required property var modelData
                            readonly property bool current: page.tab === modelData.key

                            width: page.narrow ? implicitWidth : nav.width
                            height: 42
                            text: modelData.name
                            icon.source: "../icons/" + modelData.icon + ".svg"
                            icon.width: 20
                            icon.height: 20
                            icon.color: current ? Theme.on : Theme.off
                            font.weight: current ? Font.DemiBold : Font.Normal
                            spacing: 12
                            onClicked: page.tab = modelData.key
                            background: Rectangle {
                                radius: Math.min(Theme.radius, 12)
                                color: entry.current ? Theme.selected : entry.hovered ? Theme.hover : "transparent"
                            }
                        }
                    }
                }

                Item { Layout.fillHeight: true } // pushes the button to the foot of the card

                Button {
                    Layout.alignment: Qt.AlignHCenter
                    text: qsTr("Send feedback")
                    onClicked: feedbackDialog.open()
                }
            }
        }

        Item {
            Layout.fillWidth: true
            Layout.fillHeight: true

        Flickable {
            id: settingsFlick

            anchors.fill: parent
            contentHeight: column.implicitHeight
            clip: true
            boundsBehavior: Flickable.StopAtBounds

            FastWheelScroll { flickable: settingsFlick } // same wheel speed as the library

            ColumnLayout {
                id: column

                width: parent.width
                spacing: 12

                SettingsPanel {
                    group: "appearance"
                    SectionTitle { text: qsTr("Appearance") }

                    // Theme, accent and background as drop-downs, to keep the section short.
                    GridLayout {
                        columns: 2
                        columnSpacing: 12
                        rowSpacing: 8

                        Label { text: qsTr("Theme"); opacity: 0.8; Layout.preferredWidth: 140 }

                        // Sets the background and accent below together; "Custom" once they no longer match one.
                        CompactComboBox {
                            Layout.preferredWidth: 220
                            textRole: "name"
                            model: Theme.themes
                            currentIndex: Theme.themes.findIndex(t => t.background === Theme.backgroundIndex
                                                                     && t.accent === Theme.accentIndex)
                            displayText: currentIndex >= 0 ? currentText : qsTr("Custom")
                            onActivated: (index) => Theme.applyTheme(index)
                        }

                        Label { text: qsTr("Accent"); opacity: 0.8 }

                        CompactComboBox {
                            Layout.preferredWidth: 220
                            textRole: "name"
                            model: Theme.accents
                            currentIndex: Theme.accentIndex
                            onActivated: (index) => Theme.accentIndex = index
                            // The accent as a dot in front of the name.
                            leftPadding: 34
                            Rectangle {
                                x: 14
                                anchors.verticalCenter: parent.verticalCenter
                                width: 12
                                height: 12
                                radius: 6
                                color: Theme.accent
                            }
                        }

                        Label { text: qsTr("Background"); opacity: 0.8 }

                        CompactComboBox {
                            Layout.preferredWidth: 220
                            textRole: "name"
                            model: Theme.backgrounds
                            currentIndex: Theme.backgroundIndex
                            onActivated: (index) => Theme.backgroundIndex = index
                        }
                    }

                    RowLayout {
                        Layout.topMargin: 4
                        spacing: 12

                        Label { text: qsTr("Corner roundness"); opacity: 0.8; Layout.preferredWidth: 140 }

                        Slider {
                            Layout.preferredWidth: 220
                            from: 0
                            to: 24
                            stepSize: 2
                            snapMode: Slider.SnapAlways
                            value: Theme.radius
                            onMoved: Theme.radius = value
                        }

                        Label { text: Theme.radius + " px"; opacity: 0.6 }
                    }

                    RowLayout {
                        spacing: 12

                        Label { text: qsTr("Interface size"); opacity: 0.8; Layout.preferredWidth: 140 }

                        Slider {
                            id: uiScaleSlider

                            Layout.preferredWidth: 220
                            from: 0.6
                            to: 2.0
                            stepSize: 0.1
                            snapMode: Slider.SnapAlways
                            value: Theme.uiScale
                            // Resizing everything while dragging is slow and moves the slider under the
                            // mouse: apply on release (keys apply at once).
                            function apply() { Theme.uiScale = Math.round(value * 100) / 100 }
                            onMoved: if (!pressed) apply()
                            onPressedChanged: if (!pressed) apply()
                        }

                        Label { text: Math.round(uiScaleSlider.value * 100) + "%"; opacity: 0.6 }
                    }

                    Hint {
                        text: qsTr("Ctrl + mouse wheel also changes the interface size.")
                    }

                    Label { Layout.topMargin: 4; text: qsTr("Background image"); opacity: 0.8 }

                    RowLayout {
                        spacing: 8

                        Button {
                            text: Theme.backgroundImage === "" ? qsTr("Choose…") : qsTr("Change…")
                            onClicked: backgroundDialog.open()
                        }

                        Button {
                            visible: Theme.backgroundImage !== ""
                            flat: true
                            text: qsTr("Remove")
                            onClicked: {
                                SettingsController.importBackground("")
                                Theme.backgroundImage = ""
                            }
                        }

                        Label {
                            id: backgroundError

                            visible: text !== ""
                            color: Material.color(Material.Red, Material.Shade300)
                            font.pixelSize: 12
                        }
                    }

                    RowLayout {
                        visible: Theme.backgroundImage !== ""
                        spacing: 12

                        Label { text: qsTr("Blur"); opacity: 0.8; Layout.preferredWidth: 140 }

                        Slider {
                            Layout.preferredWidth: 220
                            from: 0
                            to: 1
                            value: Theme.backgroundBlur
                            onMoved: Theme.backgroundBlur = Math.round(value * 100) / 100
                        }

                        Label { text: Math.round(Theme.backgroundBlur * 100) + "%"; opacity: 0.6 }
                    }

                    RowLayout {
                        visible: Theme.backgroundImage !== ""
                        spacing: 12

                        Label { text: qsTr("Size"); opacity: 0.8; Layout.preferredWidth: 140 }

                        CompactComboBox {
                            Layout.preferredWidth: 220
                            textRole: "label"
                            valueRole: "value"
                            model: [
                                { label: qsTr("Fill (crop the edges)"), value: Image.PreserveAspectCrop },
                                { label: qsTr("Fit (whole image)"), value: Image.PreserveAspectFit },
                                { label: qsTr("Stretch"), value: Image.Stretch }
                            ]
                            currentIndex: Math.max(0, indexOfValue(Theme.backgroundFill))
                            onActivated: Theme.backgroundFill = currentValue
                        }
                    }

                    Hint {
                        text: qsTr("Shown behind the panels, blurred as much as the slider says. A copy is kept with your data, so the original can be moved or deleted.")
                    }

                    Toggle {
                        Layout.topMargin: 4
                        text: qsTr("Arrange panels")
                        checked: Theme.arrangePanels
                        onToggled: Theme.arrangePanels = checked
                    }

                    Hint {
                        text: qsTr("Shows a button in the sidebar that lets you move and resize the panels (every page but Statistics and Settings). A layout you made stays when this is off; the button's reset brings back the default.")
                    }
                }

                SettingsPanel {
                    group: "library"
                    SectionTitle { text: qsTr("Library") }

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 8

                        TextField {
                            Layout.fillWidth: true
                            readOnly: true
                            text: SettingsController.libraryFolder.replace(/\//g, "\\") // Windows-style for display
                        }

                        Button {
                            text: qsTr("Change…")
                            onClicked: folderDialog.open()
                        }

                        Button {
                            text: qsTr("Check library…")
                            onClicked: ApplicationWindow.window.checkLibrary()
                        }
                    }

                    Hint {
                        text: qsTr("Every music file in this folder and its subfolders shows up in the library. Finished Soulseek downloads are moved here, converted first to the format picked on the Soulseek page (M4A 320 kbps by default); a converted original goes to the Recycle Bin.")
                    }

                    // More folders to play from; downloads and sync stay with the one above.
                    Repeater {
                        model: SettingsController.extraFolders

                        RowLayout {
                            required property var modelData
                            required property int index

                            Layout.fillWidth: true
                            spacing: 8

                            CheckBox {
                                checked: modelData.enabled
                                onToggled: SettingsController.setExtraFolderEnabled(index, checked)
                            }

                            Label {
                                Layout.fillWidth: true
                                text: modelData.path.replace(/\//g, "\\")
                                color: modelData.enabled ? Material.foreground : Theme.muted
                                elide: Text.ElideMiddle
                            }

                            Button {
                                text: qsTr("Remove")
                                flat: true
                                onClicked: SettingsController.removeExtraFolder(index)
                            }
                        }
                    }

                    Button {
                        text: qsTr("Add folder…")
                        onClicked: extraFolderDialog.open()
                    }

                    Hint { // why the last picked folder was refused
                        id: folderMessage
                        visible: text !== ""
                    }

                    Hint {
                        visible: SettingsController.extraFolders.length > 0
                        text: qsTr("Songs in these folders show up in the library too. Untick one to hide its songs.")
                    }
                }

                SettingsPanel {
                    group: "sync"
                    SectionTitle { text: qsTr("Sync to phone") }

                    Toggle {
                        text: qsTr("Let phones sync")
                        checked: WifiSyncController.serving
                        onToggled: WifiSyncController.serving = checked
                    }

                    Hint {
                        visible: !WifiSyncController.serving
                        text: qsTr("Turn this on to send your music, playlists and history to grim. on your phone over Wi-Fi.")
                    }

                    // What to type on the phone, large enough to read from across the desk.
                    GridLayout {
                        Layout.fillWidth: true
                        visible: WifiSyncController.serving
                        columns: page.width < 900 ? 1 : 2
                        columnSpacing: 12
                        rowSpacing: 12

                        SyncTile {
                            caption: qsTr("Address")
                            value: WifiSyncController.address
                        }

                        SyncTile {
                            caption: qsTr("Code for a new phone")
                            value: WifiSyncController.pairingCode !== ""
                                   ? WifiSyncController.pairingCode.replace(/^(\d{3})/, "$1 ")
                                   : "—"
                            note: WifiSyncController.pairingCode !== "" ? "" : qsTr("Too many wrong codes were tried.")

                            Button {
                                flat: true
                                text: qsTr("New code")
                                onClicked: WifiSyncController.newPairingCode()
                            }
                        }
                    }

                    Label {
                        Layout.fillWidth: true
                        visible: text !== ""
                        wrapMode: Text.Wrap
                        opacity: 0.6
                        font.pixelSize: 12
                        text: WifiSyncController.status
                    }

                    Label {
                        Layout.topMargin: 8
                        visible: phones.count > 0
                        text: qsTr("Paired phones")
                        font.weight: Font.DemiBold
                    }

                    Repeater {
                        id: phones

                        model: WifiSyncController.pairedPhones

                        Rectangle {
                            required property var modelData

                            Layout.fillWidth: true
                            implicitHeight: 52
                            radius: Math.min(Theme.radius, 12)
                            color: Theme.hover

                            RowLayout {
                                anchors.fill: parent
                                anchors.leftMargin: 14
                                anchors.rightMargin: 6
                                spacing: 12

                                IconImage {
                                    source: "../icons/phone.svg"
                                    sourceSize: Qt.size(22, 22)
                                    color: Theme.on
                                }

                                Label {
                                    Layout.fillWidth: true
                                    elide: Text.ElideRight
                                    text: modelData.name
                                }

                                Button {
                                    flat: true
                                    text: qsTr("Remove")
                                    onClicked: WifiSyncController.unpair(modelData.id)
                                }
                            }
                        }
                    }
                }

                SettingsPanel {
                    group: "sync"
                    shown: PhoneSyncController.supported && PhoneSyncController.unlocked
                    SectionTitle { text: qsTr("iPhone sync") }

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 8

                        Button {
                            text: qsTr("Check iPhone")
                            enabled: PhoneSyncController.state !== PhoneSyncController.Checking
                                     && PhoneSyncController.state !== PhoneSyncController.Syncing
                            onClicked: PhoneSyncController.check(SettingsController.libraryFolder)
                        }

                        AccentButton {
                            visible: PhoneSyncController.state === PhoneSyncController.Ready
                            text: qsTr("Sync")
                            onClicked: PhoneSyncController.sync()
                        }

                        Button {
                            visible: PhoneSyncController.state === PhoneSyncController.Ready
                                     || PhoneSyncController.state === PhoneSyncController.Syncing
                            flat: true
                            text: PhoneSyncController.state === PhoneSyncController.Syncing ? qsTr("Stop") : qsTr("Cancel")
                            onClicked: PhoneSyncController.cancel()
                        }

                        Label {
                            Layout.fillWidth: true
                            wrapMode: Text.Wrap
                            opacity: 0.8
                            text: {
                                if (PhoneSyncController.state !== PhoneSyncController.Ready)
                                    return PhoneSyncController.message
                                const mb = Math.round(PhoneSyncController.copyBytes / 1048576)
                                return qsTr("%1 new, %2 updated (%3 MB), %4 to delete, %5 duplicates skipped.")
                                        .arg(PhoneSyncController.added.length).arg(PhoneSyncController.updated.length)
                                        .arg(mb).arg(PhoneSyncController.removed.length)
                                        .arg(PhoneSyncController.duplicates.length)
                            }
                        }
                    }

                    CheckBox {
                        text: qsTr("Don't copy duplicates")
                        checked: PhoneSyncController.skipDuplicates
                        onToggled: PhoneSyncController.skipDuplicates = checked
                    }

                    // What Sync will do, file by file.
                    ListView {
                        id: syncChanges

                        readonly property var entries: {
                            const list = []
                            const add = (paths, kind) => { for (const p of paths) list.push({kind: kind, path: p}) }
                            add(PhoneSyncController.added, qsTr("New"))
                            add(PhoneSyncController.updated, qsTr("Updated"))
                            add(PhoneSyncController.removed, qsTr("Delete"))
                            add(PhoneSyncController.duplicates, qsTr("Duplicate, skipped"))
                            return list
                        }

                        Layout.fillWidth: true
                        Layout.preferredHeight: Math.min(contentHeight, 260)
                        visible: PhoneSyncController.state === PhoneSyncController.Ready && entries.length > 0
                        clip: true
                        model: entries
                        ScrollBar.vertical: SlimScrollBar {}

                        delegate: RowLayout {
                            required property var modelData

                            width: ListView.view.width
                            spacing: 12

                            Label {
                                Layout.preferredWidth: 130
                                text: modelData.kind
                                color: modelData.kind === qsTr("Delete") ? Theme.danger : Theme.accent
                                font.pixelSize: 12
                            }
                            Label {
                                Layout.fillWidth: true
                                text: modelData.path
                                elide: Text.ElideMiddle
                                opacity: 0.8
                                font.pixelSize: 12
                            }
                        }
                    }

                    ProgressBar {
                        Layout.fillWidth: true
                        visible: PhoneSyncController.state === PhoneSyncController.Syncing
                        value: PhoneSyncController.progress
                    }

                    Hint {
                        text: qsTr("Makes MiniMoon on an iPhone (connected by cable) hold the same songs as the library, in the same folders: new and changed songs are copied, songs no longer in the library are deleted from the iPhone. Covers and the app's other files are left alone. Restart MiniMoon afterwards to see the changes.")
                    }
                }

                SettingsPanel {
                    group: "general"
                    SectionTitle { text: qsTr("Language") }

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 8

                        ComboBox {
                            id: languageBox

                            Layout.preferredWidth: 220
                            // "English" is the built-in texts; the rest are translation files.
                            model: [qsTr("English")].concat(SettingsController.languages)
                            currentIndex: SettingsController.language === ""
                                          ? 0 : SettingsController.languages.indexOf(SettingsController.language) + 1
                            onActivated: (index) => SettingsController.language = index === 0 ? "" : SettingsController.languages[index - 1]
                        }
                    }
                }

                SettingsPanel {
                    group: "playback"
                    SectionTitle { text: qsTr("Playback") }

                    Toggle {
                        text: qsTr("Mono")
                        checked: PlayerController.mono
                        onToggled: PlayerController.mono = checked
                    }

                    Toggle {
                        text: qsTr("Volume up to 200%")
                        checked: PlayerController.volumeBoost
                        onToggled: PlayerController.volumeBoost = checked
                    }

                    Toggle {
                        text: qsTr("Clean limiter")
                        checked: PlayerController.cleanLimiter
                        onToggled: PlayerController.cleanLimiter = checked
                    }

                    Hint {
                        text: qsTr("Smoothly limits loud peaks instead of hard clipping, so loud tracks and boosted volume don't crackle.")
                    }

                    Toggle {
                        visible: Qt.platform.os === "windows"
                        text: qsTr("Overlay (Ctrl+Shift+F8)")
                        checked: SettingsController.gameOverlay
                        onToggled: SettingsController.gameOverlay = checked
                    }

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 12

                        Label { text: qsTr("Crossfade") }

                        Slider {
                            id: crossfadeSlider

                            Layout.fillWidth: true
                            Layout.maximumWidth: 320
                            from: 0
                            to: 12
                            // Tenths of a second; no snapping, which would draw 120 tick marks.
                            stepSize: 0.1
                            value: SettingsController.crossfadeSeconds
                            onMoved: SettingsController.crossfadeSeconds = Math.round(value * 10) / 10
                        }

                        Label {
                            Layout.preferredWidth: 44
                            text: crossfadeSlider.value < 0.05 ? qsTr("Off") : qsTr("%1 s").arg(crossfadeSlider.value.toFixed(1))
                            opacity: 0.7
                        }
                    }

                    Hint {
                        text: qsTr("The end of a song fades into the next one. Skipping a song by hand stays instant.")
                    }
                }

                SettingsPanel {
                    group: "playback"
                    SectionTitle { text: qsTr("Effects") }

                    Toggle {
                        text: qsTr("Show effects button")
                        checked: Effects.showInNowPlaying
                        onToggled: Effects.showInNowPlaying = checked
                    }

                    Hint {
                        text: qsTr("Shows a button next to the volume that opens Speed and Reverb. Effects apply to everything that plays, and only while this is on.")
                    }
                }

                SettingsPanel {
                    group: "playback"
                    SectionTitle { text: qsTr("Lyrics") }

                    Toggle {
                        text: qsTr("Look up lyrics online")
                        checked: SettingsController.onlineLyrics
                        onToggled: SettingsController.onlineLyrics = checked
                    }

                    Hint {
                        text: qsTr("For songs without lyrics in the file, the artist, title, album and length are sent to lrclib.net. Found lyrics are kept on this PC.")
                    }
                }

                SettingsPanel {
                    group: "library"
                    SectionTitle { text: qsTr("Cache") }

                    RowLayout {
                        spacing: 12

                        Label {
                            text: qsTr("Album covers, artist photos and lyrics: %1 MB")
                                  .arg((SettingsController.cacheBytes / (1024 * 1024)).toFixed(1))
                        }

                        Button {
                            text: qsTr("Clear cache")
                            enabled: SettingsController.cacheBytes > 0
                            onClicked: SettingsController.clearCache()
                        }
                    }

                    Hint {
                        text: qsTr("Small copies of album covers, downloaded artist photos and lyrics found online, kept so the app loads them fast. Clearing frees the space; they are made or downloaded again when needed.")
                    }
                }

                SettingsPanel {
                    group: "general"
                    SectionTitle { text: qsTr("Window") }

                    Toggle {
                        visible: Qt.platform.os === "windows"
                        text: qsTr("Start with Windows")
                        checked: SettingsController.startWithWindows
                        onToggled: SettingsController.startWithWindows = checked
                    }

                    Toggle {
                        text: qsTr("Minimize to system tray")
                        checked: SettingsController.minimizeToTray
                        onToggled: SettingsController.minimizeToTray = checked
                    }

                    Hint {
                        text: qsTr("Minimizing hides the window; click the tray icon to bring it back.")
                    }
                }

                SettingsPanel {
                    group: "accounts"
                    SectionTitle { text: qsTr("Last.fm") }

                    // The API key and secret live in lastfm.txt in the data folder (see LastFmController).
                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 8

                        Label {
                            Layout.fillWidth: true
                            wrapMode: Text.Wrap
                            text: LastFmController.userName !== ""
                                  ? qsTr("Scrobbling as %1").arg(LastFmController.userName)
                                  : LastFmController.awaitingApproval
                                    ? qsTr("Allow access in the browser page that opened, then press Finish.")
                                    : qsTr("Not connected")
                            opacity: LastFmController.userName !== "" ? 1 : 0.7
                        }

                        Button {
                            visible: LastFmController.userName === "" && !LastFmController.awaitingApproval
                            text: qsTr("Connect account")
                            onClicked: LastFmController.connectAccount()
                        }

                        Button {
                            visible: LastFmController.awaitingApproval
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
                        visible: LastFmController.errorText !== ""
                        wrapMode: Text.Wrap
                        text: LastFmController.errorText
                        color: Material.color(Material.Red, Material.Shade300)
                        font.pixelSize: 12
                    }

                    Hint {
                        text: LastFmController.pendingCount > 0
                              ? qsTr("Songs are scrobbled after 15 seconds of listening. %1 waiting to be sent.").arg(LastFmController.pendingCount)
                              : qsTr("Songs are scrobbled after 15 seconds of listening.")
                    }
                }

                SettingsPanel {
                    group: "accounts"
                    SectionTitle { text: qsTr("Discord") }

                    Toggle {
                        text: qsTr("Show what I'm listening to on Discord")
                        checked: DiscordController.enabled
                        onToggled: DiscordController.enabled = checked
                    }

                    // The IDs live in discord.txt (DiscordController.keysFile); a problem, like a missing ID, shows here.
                    Label {
                        Layout.fillWidth: true
                        visible: DiscordController.errorText !== ""
                        wrapMode: Text.Wrap
                        text: DiscordController.errorText
                        color: Material.color(Material.Red, Material.Shade300)
                        font.pixelSize: 12
                    }
                }

                SettingsPanel {
                    group: "accounts"
                    SectionTitle { text: qsTr("Soulseek") }

                    // Only the Soulseek login: grim. downloads and runs slskd itself.
                    Hint {
                        visible: !SlskdController.managed
                        text: qsTr("No account needed beforehand: pick any username and password and press Connect. Soulseek makes the account the first time you log in. Already have one? Use it.")
                    }

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 8

                        TextField {
                            id: userField

                            Layout.preferredWidth: 200
                            placeholderText: SlskdController.managed ? qsTr("Soulseek username") : qsTr("Pick a username")
                            text: SlskdController.username
                            onAccepted: if (saveLogin.enabled) saveLogin.clicked()
                        }

                        TextField {
                            id: passwordField

                            Layout.fillWidth: true
                            // Never shown back: an empty field keeps the stored password.
                            placeholderText: SlskdController.managed ? qsTr("Password (saved)") : qsTr("Pick a password")
                            echoMode: TextInput.Password
                            // Enter = the button.
                            onAccepted: if (saveLogin.enabled) saveLogin.clicked()
                        }

                        Button {
                            id: saveLogin

                            text: SlskdController.managed ? qsTr("Save") : qsTr("Connect")
                            enabled: !SlskdController.managedBusy && userField.text.trim() !== ""
                                     && (SlskdController.managed ? userField.text !== SlskdController.username || passwordField.text !== ""
                                                                 : passwordField.text !== "")
                            onClicked: {
                                SlskdController.useManaged(userField.text, passwordField.text)
                                passwordField.text = ""
                            }
                        }
                    }

                    RowLayout {
                        spacing: 8

                        Label {
                            text: SlskdController.managedStatus
                            color: SlskdController.managedFailed ? Material.color(Material.Red, Material.Shade300) : Material.foreground
                            opacity: SlskdController.managedFailed ? 1 : 0.7
                            font.pixelSize: 12
                            wrapMode: Text.Wrap
                            Layout.maximumWidth: 460
                        }

                        Button {
                            visible: SlskdController.managedFailed
                            flat: true
                            text: qsTr("Try again")
                            onClicked: SlskdController.restartManaged()
                        }
                    }

                    // slskd's own web page, behind a login of its own.
                    Toggle {
                        id: webSwitch

                        text: qsTr("slskd web page")
                        enabled: SlskdController.managed
                        checked: SlskdController.webUi
                        onToggled: if (!checked) SlskdController.setWebUi(false)
                    }

                    RowLayout {
                        Layout.fillWidth: true
                        visible: webSwitch.checked
                        spacing: 8

                        TextField {
                            id: webUserField

                            Layout.preferredWidth: 200
                            placeholderText: qsTr("Web page username")
                            text: SlskdController.webUsername
                            onAccepted: if (saveWeb.enabled) saveWeb.clicked()
                        }

                        TextField {
                            id: webPasswordField

                            Layout.fillWidth: true
                            // Never shown back: an empty field keeps the stored password.
                            placeholderText: SlskdController.webUi ? qsTr("Password (saved)") : qsTr("Password")
                            echoMode: TextInput.Password
                            onAccepted: if (saveWeb.enabled) saveWeb.clicked()
                        }

                        Button {
                            id: saveWeb

                            text: SlskdController.webUi ? qsTr("Save") : qsTr("Turn on")
                            enabled: webUserField.text.trim() !== ""
                                     && (SlskdController.webUi ? webUserField.text !== SlskdController.webUsername || webPasswordField.text !== ""
                                                               : webPasswordField.text !== "")
                            onClicked: {
                                SlskdController.setWebUi(true, webUserField.text, webPasswordField.text)
                                webPasswordField.text = ""
                            }
                        }
                    }

                    Label {
                        visible: SlskdController.webUi && webSwitch.checked
                        text: "<a href=\"%1\">%1</a>".arg(SlskdController.webUrl)
                        textFormat: Text.RichText
                        font.pixelSize: 12
                        onLinkActivated: (link) => Qt.openUrlExternally(link)

                        HoverHandler { cursorShape: Qt.PointingHandCursor }
                    }

                    Hint {
                        text: qsTr("grim. downloads slskd (AGPL-3.0, source at github.com/slskd/slskd) and runs it only while grim. is open, reachable only from this PC. The password is kept in the system's credential store. Downloads go to the library folder. For more and faster downloads, allow incoming TCP port 50300 in your router.")
                    }
                }

                SettingsPanel {
                    group: "experimental"
                    SectionTitle { text: qsTr("Experimental") }

                    Toggle {
                        text: qsTr("Private session")
                        checked: Theme.privateButton
                        onToggled: {
                            Theme.privateButton = checked
                            if (!checked)
                                PlayerController.privateSession = false // no hidden lock left on
                        }
                    }

                    Hint {
                        text: qsTr("Shows a lock in the title bar. While it is closed, nothing you play goes to Discord or Last.fm.")
                    }
                }

                // Signature: deliberately not qsTr(), so translation files never pick it up.
                Label {
                    visible: page.tab === "general"
                    Layout.fillWidth: true
                    Layout.topMargin: -8 // right under the last card (the column spaces cards 12 px apart)
                    text: "grim. - GRIMSIXSTAR, beeprat. - 2026. - " + Qt.application.version // the CMake project version
                    opacity: 0.35
                    font.pixelSize: 11
                }
            }
        }

        // Fades at the top once scrolled and at the bottom, as in the library.
        EdgeFade {
            flickable: settingsFlick
        }
        }
    }
}
