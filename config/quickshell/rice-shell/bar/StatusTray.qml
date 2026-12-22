pragma ComponentBehavior: Bound

import QtQuick
import Quickshell.Services.SystemTray
import "../theme"

Row {
    id: root
    required property var parentWindow
    property bool reduceMotion: false
    property bool hideNetworkApplet: false
    spacing: Tokens.spaceXs
    property bool keyboardMode: false
    readonly property alias contextMenu: trayContextMenu
    signal revealIcon(Item icon)

    function moveFocus(direction: int, current: int): void {
        for (let step = 1; step <= icons.count; ++step) {
            const next = icons.itemAt((current + step * direction + icons.count) % icons.count);
            if (!next?.visible) continue;
            keyboardMode = true;
            next.forceActiveFocus(Qt.ShortcutFocusReason);
            revealIcon(next);
            return;
        }
        keyboardMode = false;
    }
    function releaseFocus(): void {
        keyboardMode = false;
        if (trayContextMenu.visible) trayContextMenu.closeMenu();
    }
    onVisibleChanged: if (!visible && keyboardMode) releaseFocus()

    TrayContextMenu {
        id: trayContextMenu
        anchorWindow: root.parentWindow
        onVisibleChanged: if (!visible) root.keyboardMode = false
    }

    Repeater {
        id: icons
        model: SystemTray.items
        onItemRemoved: (index, item) => {
            if (item === trayContextMenu.owner) trayContextMenu.closeMenu();
            if (root.keyboardMode && item.focus) root.releaseFocus();
        }

        Item {
            id: trayItemDelegate
            required property SystemTrayItem modelData
            required property int index
            Accessible.role: Accessible.Button
            Accessible.name: modelData.title || modelData.id || qsTr("Tray icon")
            Accessible.onPressAction: dispatch(Qt.LeftButton, mapToItem(null, width / 2, height))
            onVisibleChanged: if (!visible && focus && root.keyboardMode) root.releaseFocus()
            Keys.onPressed: event => {
                if (!root.keyboardMode) return;
                const key = event.key;
                if (key === Qt.Key_Escape) root.releaseFocus();
                else if (key === Qt.Key_Left || key === Qt.Key_Backtab ||
                         (key === Qt.Key_Tab && (event.modifiers & Qt.ShiftModifier))) root.moveFocus(-1, index);
                else if (key === Qt.Key_Right || key === Qt.Key_Tab) root.moveFocus(1, index);
                else if (key === Qt.Key_Menu || (key === Qt.Key_F10 && (event.modifiers & Qt.ShiftModifier)))
                    dispatch(Qt.RightButton, mapToItem(null, width / 2, height));
                else if ([Qt.Key_Return, Qt.Key_Enter, Qt.Key_Space].includes(key)) {
                    if (!event.isAutoRepeat) dispatch(Qt.LeftButton, mapToItem(null, width / 2, height));
                } else return;
                event.accepted = true;
            }

            function dispatch(button: int, point: point): void {
                if (button === Qt.MiddleButton) modelData.secondaryActivate();
                else if (button === Qt.LeftButton && !modelData.onlyMenu) modelData.activate();
                else if (modelData.hasMenu) {
                    trayContextMenu.openMenu(modelData.menu, Math.round(point.x), Math.round(point.y), trayItemDelegate);
                    return;
                }
                root.keyboardMode = false;
            }

            visible: !root.hideNetworkApplet || modelData.id !== "nm-applet"
            width: 26
            height: 28

            Rectangle {
                anchors.fill: parent
                radius: Tokens.controlRadius
                border.width: root.keyboardMode && trayItemDelegate.activeFocus ? 2 : 0
                border.color: Tokens.accent
                color: trayPress.pressed ? Tokens.pressedFill
                    : trayContextMenu.owner === trayItemDelegate ? Tokens.menuSelected
                    : trayHover.hovered ? Tokens.hoverFill : "transparent"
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
                onTapped: (eventPoint, button) => trayItemDelegate.dispatch(button, eventPoint.scenePosition)
            }
        }
    }
}
