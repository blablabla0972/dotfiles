pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Services.SystemTray
import "../theme"

Row {
    id: root
    required property var parentWindow
    property bool reduceMotion: false
    property bool hideNetworkApplet: false
    spacing: Tokens.spaceXs

    TrayContextMenu {
        id: trayContextMenu
        anchorWindow: root.parentWindow
    }

    Repeater {
        model: SystemTray.items

        Item {
            id: trayItemDelegate
            required property SystemTrayItem modelData

            visible: !root.hideNetworkApplet || modelData.id !== "nm-applet"
            width: 26
            height: 28

            Rectangle {
                anchors.fill: parent
                radius: Tokens.controlRadius
                color: trayPress.pressed ? Tokens.pressedFill : trayHover.hovered ? Tokens.hoverFill : "transparent"
                Behavior on color {
                    enabled: !root.reduceMotion
                    ColorAnimation { duration: trayPress.pressed ? Tokens.pressMotion : Tokens.fastMotion }
                }
            }

            Image {
                id: trayIcon
                anchors.centerIn: parent
                width: 18
                height: 18
                source: trayItemDelegate.modelData.icon || ""
                sourceSize.width: 36
                sourceSize.height: 36
                asynchronous: true
                fillMode: Image.PreserveAspectFit
            }

            HoverHandler { id: trayHover; cursorShape: Qt.PointingHandCursor }

            TapHandler {
                id: trayPress
                acceptedButtons: Qt.LeftButton | Qt.MiddleButton | Qt.RightButton
                onTapped: (eventPoint, button) => {
                    if (button === Qt.LeftButton) {
                        if (trayItemDelegate.modelData.onlyMenu) {
                            if (trayItemDelegate.modelData.hasMenu) {
                                trayContextMenu.openMenu(
                                    trayItemDelegate.modelData.menu,
                                    Math.round(eventPoint.scenePosition.x),
                                    Math.round(eventPoint.scenePosition.y)
                                );
                            }
                        } else {
                            trayItemDelegate.modelData.activate();
                        }
                    } else if (button === Qt.MiddleButton) {
                        trayItemDelegate.modelData.secondaryActivate();
                    } else if (button === Qt.RightButton && trayItemDelegate.modelData.hasMenu) {
                        trayContextMenu.openMenu(
                            trayItemDelegate.modelData.menu,
                            Math.round(eventPoint.scenePosition.x),
                            Math.round(eventPoint.scenePosition.y)
                        );
                    }
                }
            }
        }
    }
}
