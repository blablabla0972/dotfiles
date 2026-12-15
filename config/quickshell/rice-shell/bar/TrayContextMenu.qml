pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import Quickshell
import "../theme"

PopupWindow {
    id: root

    property var anchorWindow: null
    property var menuHandle: null
    property Item owner: null
    readonly property bool ownerValid: !owner || (owner.visible && owner.modelData?.hasMenu
        && owner.modelData.menu === menuHandle)
    onOwnerValidChanged: if (visible && !ownerValid) closeMenu()
    onMenuHandleChanged: if (visible && !menuHandle) closeMenu()
    // Observe the parents, including the root, while a submenu is displayed.
    readonly property int validDepth: {
        for (let i = 0; i < menuPath.length; ++i) {
            const opener = i ? submenuOpeners.objectAt(i - 1) : menuOpener;
            const entry = menuPath[i];
            if (!entry?.hasChildren || !opener?.children.values.includes(entry)) return i;
        }
        return menuPath.length;
    }
    onValidDepthChanged: Qt.callLater(() => {
        if (validDepth < menuPath.length) menuPath = menuPath.slice(0, validDepth);
    })
    property real clickX: 0
    property real clickY: 0
    property var menuPath: []
    property var activeSubmenuOpener: null
    property int selectedIndex: -1
    function updateActiveSubmenu() {
        activeSubmenuOpener = menuPath.length
            ? submenuOpeners.objectAt(menuPath.length - 1) : null;
    }
    onMenuPathChanged: {
        selectedIndex = -1;
        menuFlickable.contentY = 0;
        activeSubmenuOpener = null;
        Qt.callLater(updateActiveSubmenu);
    }

    color: "transparent"
    visible: false
    grabFocus: true
    implicitWidth: anchorWindow
        ? Math.max(1, Math.min(244, anchorWindow.width - 16)) : 244
    implicitHeight: anchorWindow
        ? Math.max(1, Math.min(menuList.implicitHeight + 16, 520,
            anchorWindow.screen.height - anchorWindow.height - (anchorWindow.barInset ?? 0) - 16))
        : Math.min(menuList.implicitHeight + 16, 520)

    onVisibleChanged: {
        if (visible) {
            surface.forceActiveFocus(Qt.PopupFocusReason);
            if (!Tokens.reduceMotion) appear.restart();
        }
        else {
            appear.stop();
            surface.reveal = 1;
            selectedIndex = -1;
            owner = null;
            menuHandle = null;
            menuPath = [];
        }
    }

    anchor {
        window: root.anchorWindow
        rect.x: root.anchorWindow
            ? Math.max(8, Math.min(root.clickX, root.anchorWindow.width - root.width - 8))
            : 8
        rect.y: root.anchorWindow
            ? Math.max(root.clickY + 6, root.anchorWindow.height + 6)
            : 8
        rect.width: 1
        rect.height: 1
    }

    function openMenu(menu, x, y, icon = null) {
        if (!menu || !anchorWindow) {
            closeMenu();
            return;
        }
        owner = null;
        menuHandle = menu;
        owner = icon;
        menuPath = [];
        clickX = x;
        clickY = y;
        visible = true;
    }

    function moveSelection(direction: int): void {
        if (!menuRepeater.count) return;
        let index = selectedIndex < 0 ? (direction > 0 ? -1 : 0) : selectedIndex;
        for (let step = 0; step < menuRepeater.count; step++) {
            index = (index + direction + menuRepeater.count) % menuRepeater.count;
            const row = menuRepeater.itemAt(index);
            if (!row || !row.actionable) continue;
            selectedIndex = index;
            if (row.y < menuFlickable.contentY) menuFlickable.contentY = row.y;
            else if (row.y + row.height > menuFlickable.contentY + menuFlickable.height)
                menuFlickable.contentY = row.y + row.height - menuFlickable.height;
            return;
        }
    }

    function activateEntry(entry: var): void {
        if (!visible || !ownerValid || validDepth !== menuPath.length || !entry || !entry.enabled || entry.isSeparator) return;
        if (entry.hasChildren) menuPath = menuPath.concat([entry]);
        else {
            entry.triggered();
            closeMenu();
        }
    }

    function activateSelection(requireSubmenu: bool): void {
        const row = selectedIndex >= 0 ? menuRepeater.itemAt(selectedIndex) : null;
        if (row && (!requireSubmenu || row.modelData.hasChildren)) activateEntry(row.modelData);
    }

    function goBack(): void {
        if (menuPath.length) menuPath = menuPath.slice(0, -1);
    }

    function closeMenu() {
        visible = false;
        menuHandle = null;
        menuPath = [];
    }

    QsMenuOpener {
        id: menuOpener
        menu: root.menuHandle
    }

    Instantiator {
        id: submenuOpeners
        model: root.menuPath
        onObjectAdded: (index, object) => root.updateActiveSubmenu()
        onObjectRemoved: (index, object) => {
            if (root.activeSubmenuOpener === object) root.activeSubmenuOpener = null;
            Qt.callLater(root.updateActiveSubmenu);
        }
        delegate: QsMenuOpener {
            required property var modelData
            menu: modelData
        }
    }

    Shortcut {
        sequence: "Escape"
        context: Qt.WindowShortcut
        enabled: root.visible
        onActivated: root.closeMenu()
    }

    GlassSurface {
        id: surface
        property real reveal: 1
        transformOrigin: Item.Top
        opacity: Tokens.reduceMotion ? 1 : reveal
        scale: 0.975 + 0.025 * opacity
        NumberAnimation on reveal {
            id: appear
            running: false
            from: 0
            to: 1
            duration: Tokens.popupEnterMotion
            easing.type: Easing.OutCubic
        }
        anchors.fill: parent
        radius: Tokens.cardRadius

        Keys.onUpPressed: root.moveSelection(-1)
        Keys.onDownPressed: root.moveSelection(1)
        Keys.onLeftPressed: root.goBack()
        Keys.onRightPressed: root.activateSelection(true)
        Keys.onReturnPressed: event => {
            if (!event.isAutoRepeat) root.activateSelection(false);
        }
        Keys.onEnterPressed: event => {
            if (!event.isAutoRepeat) root.activateSelection(false);
        }
        Keys.onSpacePressed: event => {
            if (!event.isAutoRepeat) root.activateSelection(false);
        }

        Flickable {
            id: menuFlickable
            objectName: "trayMenuViewport"
            anchors.fill: parent
            anchors.margins: 8
            contentWidth: width
            contentHeight: menuList.implicitHeight
            clip: true
            interactive: contentHeight > height
            boundsBehavior: Flickable.StopAtBounds

            Column {
                id: menuList
                width: parent.width
                spacing: 2

                Item {
                    width: menuList.width
                    height: root.menuPath.length ? 32 : 0
                    visible: root.menuPath.length > 0

                    RowLayout {
                        anchors.fill: parent
                        anchors.leftMargin: 8
                        anchors.rightMargin: 8
                        spacing: 8

                        Text {
                            text: "‹"
                            color: Tokens.accent
                            font.pixelSize: 21
                            Layout.preferredWidth: 16
                            horizontalAlignment: Text.AlignHCenter
                        }

                        Text {
                            text: root.menuPath.length
                                ? root.menuPath[root.menuPath.length - 1]?.text ?? ""
                                : ""
                            color: Tokens.text_secondary
                            font.pixelSize: 12
                            elide: Text.ElideRight
                            Layout.fillWidth: true
                        }
                    }

                    TapHandler {
                        acceptedButtons: Qt.LeftButton
                        onTapped: root.goBack()
                    }
                }

                Repeater {
                    id: menuRepeater
                    model: root.menuPath.length
                        ? (root.activeSubmenuOpener ? root.activeSubmenuOpener.children : null)
                        : menuOpener.children

                    delegate: Item {
                        id: menuRow
                        required property var modelData
                        required property int index
                        readonly property bool actionable: modelData.enabled && !modelData.isSeparator
                        readonly property bool keyboardSelected: root.selectedIndex === index

                        Accessible.role: modelData.isSeparator ? Accessible.Separator : Accessible.MenuItem
                        Accessible.name: modelData.text
                        Accessible.onPressAction: root.activateEntry(modelData)
                        width: menuList.width
                        height: modelData.isSeparator ? 10 : Tokens.rowHeight
                        opacity: modelData.isSeparator || modelData.enabled ? 1 : 0.5

                        Rectangle {
                            anchors.fill: parent
                            anchors.leftMargin: 2
                            anchors.rightMargin: 2
                            radius: Tokens.controlRadius
                            color: rowTap.pressed ? Tokens.pressedFill : menuRow.keyboardSelected ? Tokens.selectedFill
                                : rowHover.hovered ? Tokens.hoverFill : "transparent"
                            border.width: menuRow.keyboardSelected ? 1 : 0
                            border.color: Tokens.focus_ring
                            visible: !menuRow.modelData.isSeparator
                        }

                        Rectangle {
                            anchors.verticalCenter: parent.verticalCenter
                            x: 8
                            width: parent.width - 16
                            height: 1
                            color: Tokens.outline
                            opacity: 0.55
                            visible: menuRow.modelData.isSeparator
                        }

                        RowLayout {
                            anchors.fill: parent
                            anchors.leftMargin: 10
                            anchors.rightMargin: 10
                            spacing: 9
                            visible: !menuRow.modelData.isSeparator

                            Item {
                                Layout.preferredWidth: 18
                                Layout.preferredHeight: 18

                                Image {
                                    anchors.centerIn: parent
                                    width: 16
                                    height: 16
                                    source: menuRow.modelData.icon || ""
                                    sourceSize.width: 32
                                    sourceSize.height: 32
                                    visible: Boolean(menuRow.modelData.icon)
                                    fillMode: Image.PreserveAspectFit
                                }
                            }

                            Text {
                                text: menuRow.modelData.text
                                color: menuRow.modelData.enabled ? Tokens.text_primary : Tokens.text_secondary
                                font.family: Tokens.fontFamily
                                font.pixelSize: Tokens.textBody
                                elide: Text.ElideRight
                                verticalAlignment: Text.AlignVCenter
                                Layout.fillWidth: true
                            }

                            Text {
                                text: menuRow.modelData.hasChildren
                                    ? "›"
                                    : menuRow.modelData.buttonType === QsMenuButtonType.RadioButton
                                        ? (menuRow.modelData.checkState === Qt.Checked ? "●" : "○")
                                    : menuRow.modelData.buttonType !== QsMenuButtonType.CheckBox ? ""
                                    : menuRow.modelData.checkState === Qt.Checked ? "✓"
                                    : menuRow.modelData.checkState === Qt.Unchecked ? "□"
                                    : menuRow.modelData.checkState === Qt.PartiallyChecked ? "−" : ""
                                color: Tokens.accent
                                font.pixelSize: 17
                                horizontalAlignment: Text.AlignRight
                                Layout.preferredWidth: 14
                            }
                        }

                        HoverHandler {
                            id: rowHover
                            enabled: menuRow.modelData.enabled && !menuRow.modelData.isSeparator
                        }

                        TapHandler {
                            id: rowTap
                            acceptedButtons: Qt.LeftButton
                            enabled: menuRow.modelData.enabled && !menuRow.modelData.isSeparator
                            onTapped: root.activateEntry(menuRow.modelData)
                        }
                    }
                }
            }
        }
    }
}
