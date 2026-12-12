import QtQuick
import QtQuick.Controls.Material
import QtQuick.Controls.impl // IconImage
import MusicPlayer

// MiniMoon's pill search field; types into the library filter (albums and songs).
TextField {
    id: field

    property bool library: true // false: only `text` (a page filtering its own list)

    implicitHeight: 54
    leftPadding: 52
    rightPadding: 52
    font.pixelSize: 18
    text: library ? LibraryController.filter : ""
    onTextEdited: if (library) LibraryController.filter = text
    inputMethodHints: Qt.ImhNoPredictiveText
    // Keyboard gone (Back, another page): let go of the focus, or coming back to the page reopens the keyboard.
    Connections {
        target: Qt.inputMethod
        function onVisibleChanged() { if (!Qt.inputMethod.visible) field.focus = false }
    }

    background: Rectangle {
        radius: height / 2
        color: Qt.rgba(1, 1, 1, 0.08)
        border.color: Qt.rgba(1, 1, 1, 0.06)

        IconImage {
            x: 18
            anchors.verticalCenter: parent.verticalCenter
            source: "../icons/search.svg"
            sourceSize: Qt.size(22, 22)
            color: Theme.muted
        }
        Label { // own placeholder: Material's floats up above the field on focus
            x: field.leftPadding
            anchors.verticalCenter: parent.verticalCenter
            visible: field.text === "" && field.preeditText === ""
            text: qsTr("Search")
            color: Theme.muted
            font: field.font
        }
    }

    AbstractButton { // clears the search (the keyboard stays as it was)
        anchors.right: parent.right
        anchors.verticalCenter: parent.verticalCenter
        width: 52
        height: parent.height
        visible: field.text !== ""
        focusPolicy: Qt.NoFocus
        Accessible.name: qsTr("Clear")
        onClicked: {
            field.clear()
            if (field.library)
                LibraryController.filter = ""
        }
        contentItem: IconImage {
            source: "../icons/close.svg"
            sourceSize: Qt.size(20, 20)
            fillMode: Image.Pad
            color: Theme.muted
        }
    }
}
