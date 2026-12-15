pragma ComponentBehavior: Bound

import QtQuick
import "../theme"
import "../services"

Rectangle {
    id: root

    required property color foreground
    visible: repeater.count > 0
    implicitWidth: icons.implicitWidth + 2 * Tokens.spaceSm
    implicitHeight: 22
    radius: height / 2
    color: Qt.alpha(foreground, 0.14)
    border.color: Qt.alpha(foreground, 0.32)

    Row {
        id: icons
        anchors.centerIn: parent
        spacing: Tokens.spaceXs

        Repeater {
            id: repeater
            model: !CaptureActivity.monitoringAvailable
                ? [{ kind: "unavailable", icon: "󰅛", label: qsTr("Capture monitoring unavailable") }]
                : [
                { kind: "microphone", icon: "󰍬", label: qsTr("Microphone in use") },
                { kind: "camera", icon: "󰄀", label: qsTr("Camera in use") },
                { kind: "screen", icon: "󰍹", label: qsTr("Portal screen sharing active") }
            ].filter(entry => CaptureActivity.active.includes(entry.kind))

            Text {
                required property var modelData
                objectName: "bar-capture-" + modelData.kind
                text: modelData.icon
                font.family: Tokens.iconFamily
                width: 16
                height: root.height
                horizontalAlignment: Text.AlignHCenter
                verticalAlignment: Text.AlignVCenter
                font.pixelSize: 14
                color: root.foreground
                Accessible.role: Accessible.StaticText
                Accessible.name: modelData.label
            }
        }
    }
}
