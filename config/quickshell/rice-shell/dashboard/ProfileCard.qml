pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import Quickshell
import "material"

Rectangle {
    id: root

    implicitWidth: 200
    implicitHeight: 68
    radius: Tokens.cardRadius
    color: Tokens.dashboardCard
    border.width: 1
    border.color: Tokens.cardLine

    RowLayout {
        anchors.fill: parent
        anchors.margins: Tokens.spaceMd
        spacing: Tokens.spaceMd

        Rectangle {
            Layout.preferredWidth: 40
            Layout.preferredHeight: 40
            Layout.alignment: Qt.AlignVCenter
            radius: width / 2
            color: Qt.rgba(Tokens.accent.r, Tokens.accent.g, Tokens.accent.b, 0.14)

            Text {
                anchors.centerIn: parent
                text: "󰀄"
                font.family: Tokens.iconFamily
                font.pixelSize: 21
                color: Tokens.accent
            }
        }

        ColumnLayout {
            Layout.fillWidth: true
            Layout.minimumWidth: 0
            spacing: 2

            Text {
                Layout.fillWidth: true
                text: Quickshell.env("USER") || qsTr("User")
                font.family: Tokens.fontFamily
                font.pixelSize: 15
                font.weight: Font.DemiBold
                color: Tokens.text_primary
                elide: Text.ElideRight
                textFormat: Text.PlainText
            }

            Text {
                Layout.fillWidth: true
                text: qsTr("CachyOS · Hyprland")
                font.family: Tokens.fontFamily
                font.pixelSize: Tokens.textSmall
                color: Tokens.text_secondary
                elide: Text.ElideRight
                textFormat: Text.PlainText
            }
        }
    }
}
