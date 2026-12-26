pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import "material"

RowLayout {
    id: root

    required property string title
    required property string icon
    signal closeRequested()
    function focusClose(reason: int): void { closeButton.forceActiveFocus(reason); }

    spacing: Tokens.spaceSm

    Rectangle {
        Layout.preferredWidth: 36
        Layout.preferredHeight: 36
        radius: Tokens.controlRadius
        color: Tokens.selectedFill
        Accessible.ignored: true

        Text {
            anchors.centerIn: parent
            text: root.icon
            font.family: Tokens.iconFamily
            font.pixelSize: 18
            color: Tokens.accent
        }
    }

    Text {
        Layout.fillWidth: true
        text: root.title
        color: Tokens.text_primary
        font.family: Tokens.fontFamily
        font.pixelSize: Tokens.textTitle
        font.weight: Font.DemiBold
        elide: Text.ElideRight
    }

    RoundedButton {
        id: closeButton
        implicitWidth: 32
        implicitHeight: 32
        padding: 0
        horizontalPadding: 0
        font.pixelSize: 16
        text: "󰅖"
        Accessible.name: qsTr("Close %1 menu").arg(root.title)
        onClicked: root.closeRequested()
        Keys.onReturnPressed: (event) => {
            if (!event.isAutoRepeat) closeButton.clicked();
            event.accepted = true;
        }
        HoverHandler { cursorShape: Qt.PointingHandCursor }
    }
}
