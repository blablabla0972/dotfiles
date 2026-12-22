pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import Quickshell.Widgets
import "../theme"
import "Registry.js" as Registry

RadioButton {
    id: mode

    required property string scheme
    required property url wallpaper
    readonly property var colors: Tokens.fixedColors(scheme)
    readonly property color paper: colors.surface_high ?? (scheme === "dark" ? "#242424" : "#ffffff")
    readonly property color ink: colors.text_primary ?? (scheme === "dark" ? "#ffffff" : "#242424")

    implicitWidth: 118
    implicitHeight: 94
    padding: 4
    hoverEnabled: true
    indicator: Item {}
    background: Rectangle {
        radius: Tokens.cardRadius
        color: mode.down ? Tokens.pressedFill : mode.hovered ? Tokens.hoverFill : "transparent"
        border.width: mode.visualFocus ? 2 : 0
        border.color: Registry.readable(Tokens.focus_ring, Tokens.cardFill, 3)
    }
    contentItem: ColumnLayout {
        spacing: 4
        Rectangle {
            Layout.fillWidth: true
            Layout.fillHeight: true
            radius: Tokens.controlRadius + 3
            color: "transparent"
            border.width: mode.checked ? 2 : 1
            border.color: mode.checked ? Registry.readable(Tokens.accent_focus, Tokens.cardFill, 3)
                : mode.hovered ? Tokens.text_secondary : Tokens.panelLine

            ClippingRectangle {
                id: mini
                anchors.fill: parent
                anchors.margins: 4
                radius: Tokens.controlRadius - 1
                color: mode.colors.background ?? mode.paper
                Image {
                    parent: mini.GraphicsInfo.api === GraphicsInfo.Software ? mini : mini.contentItem
                    anchors.fill: parent
                    asynchronous: true
                    source: mode.wallpaper
                    sourceSize.width: 256
                    fillMode: Image.PreserveAspectCrop

                    // The Island and a small settings window stay legible over any wallpaper.
                    Rectangle {
                        anchors.horizontalCenter: parent.horizontalCenter
                        y: 4
                        width: 26
                        height: 5
                        radius: 3
                        color: mode.paper
                    }
                    Rectangle {
                        anchors.centerIn: parent
                        anchors.verticalCenterOffset: 4
                        width: Math.round(parent.width * 0.72)
                        height: Math.round(parent.height * 0.60)
                        radius: 4
                        color: mode.paper
                        border.color: Qt.alpha(mode.ink, 0.22)
                        Rectangle {
                            x: 3; y: 3
                            width: Math.round(parent.width * 0.26)
                            height: parent.height - 6
                            radius: 2
                            color: Qt.alpha(mode.ink, 0.12)
                            Rectangle {
                                x: 2; y: 4
                                width: parent.width - 4; height: 4
                                radius: 2
                                color: Qt.alpha(mode.ink, 0.55)
                            }
                        }
                        Column {
                            x: Math.round(parent.width * 0.37)
                            anchors.verticalCenter: parent.verticalCenter
                            spacing: 4
                            Rectangle { width: 18; height: 4; radius: 2; color: mode.ink }
                            Rectangle { width: 36; height: 3; radius: 2; color: Qt.alpha(mode.ink, 0.28) }
                            Rectangle { width: 29; height: 3; radius: 2; color: Qt.alpha(mode.ink, 0.28) }
                        }
                    }
                }
            }
        }
        RowLayout {
            Layout.alignment: Qt.AlignHCenter
            spacing: Tokens.spaceXs
            SettingsIcon {
                Layout.preferredWidth: 15
                Layout.preferredHeight: 15
                name: mode.checked ? "check" : mode.scheme === "dark" ? "moon" : "sun"
                color: caption.color
            }
            Label {
                id: caption
                text: mode.text
                font.pixelSize: Tokens.textBody
                font.weight: mode.checked ? Font.DemiBold : Font.Medium
                color: Registry.readable(mode.checked ? Tokens.text_primary : Tokens.text_secondary, Tokens.cardFill, 4.5)
            }
        }
    }
}
