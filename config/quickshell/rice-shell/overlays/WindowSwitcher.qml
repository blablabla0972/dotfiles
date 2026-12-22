pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import Quickshell
import Quickshell.Hyprland
import Quickshell.Wayland
import "../theme"
import "WindowSwitcherState.js" as State

PanelWindow {
    id: root

    required property ShellScreen targetScreen
    screen: targetScreen
    visible: false
    color: "transparent"
    anchors { top: true; bottom: true; left: true; right: true }
    exclusionMode: ExclusionMode.Ignore
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.namespace: "rice-window-switcher"
    WlrLayershell.keyboardFocus: visible ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None

    property bool reducedMotion: false
    property real reveal: 1
    property int openingNumber: 0
    property string origin: ""
    property string originWorkspace: ""
    property string selectedAddress: ""
    readonly property var windows: visible || origin
        ? State.orderedWindows(Hyprland.toplevels.values, origin, originWorkspace) : []
    readonly property int selectedIndex: windows.findIndex(window => window.address === selectedAddress)

    function open(direction: int): void {
        if (visible) {
            step(direction);
            return;
        }
        openingNumber++;
        originWorkspace = Hyprland.focusedWorkspace?.name ?? "";
        origin = Hyprland.activeToplevel?.address ?? "";
        visible = true;
        selectedAddress = State.stepAddress(windows, origin, direction);
        backdrop.forceActiveFocus(Qt.ShortcutFocusReason);
        if (!reducedMotion) entrance.start();
    }

    function step(direction: int): void {
        selectedAddress = State.stepAddress(windows, selectedAddress, direction);
    }

    function dismiss(): void {
        openingNumber++;
        if (!visible) return;
        visible = false;
        entrance.stop();
        reveal = 1;
        origin = "";
        originWorkspace = "";
        selectedAddress = "";
    }

    function accept(address: string): void {
        if (!visible) return;
        const commands = State.activationCommands(windows, address, Hyprland.usingLua);
        dismiss();
        const opening = openingNumber;
        // Release exclusive keyboard focus before activating the selected client.
        if (commands.length) Qt.callLater(() => {
            if (root && root.openingNumber === opening)
                commands.forEach(command => Hyprland.dispatch(command));
        });
    }

    onReducedMotionChanged: {
        if (!reducedMotion) return;
        entrance.stop();
        reveal = 1;
    }

    NumberAnimation {
        id: entrance
        target: root
        property: "reveal"
        from: 0
        to: 1
        duration: Tokens.popupEnterMotion
        easing.type: Easing.OutCubic
    }

    onWindowsChanged: {
        if (visible && !windows.some(window => window.address === selectedAddress))
            selectedAddress = windows[0]?.address ?? "";
    }

    Rectangle {
        id: backdrop
        anchors.fill: parent
        focus: true
        color: Qt.alpha(Tokens.scrim, 0.46 * root.reveal)

        Keys.onPressed: event => {
            switch (event.key) {
            case Qt.Key_Tab:
                root.step(event.modifiers & Qt.ShiftModifier ? -1 : 1);
                break;
            case Qt.Key_Backtab:
            case Qt.Key_Left:
                root.step(-1);
                break;
            case Qt.Key_Right:
                root.step(1);
                break;
            case Qt.Key_Up:
                root.step(-grid.columns);
                break;
            case Qt.Key_Down:
                root.step(grid.columns);
                break;
            case Qt.Key_Escape:
                root.dismiss();
                break;
            case Qt.Key_Return:
            case Qt.Key_Enter:
            case Qt.Key_Space:
                root.accept(root.selectedAddress);
                break;
            default:
                return;
            }
            event.accepted = true;
        }

        TapHandler {
            onTapped: (point) => {
                if (!panel.contains(panel.mapFromItem(backdrop, point.position))) root.dismiss();
            }
        }

        GlassSurface {
            id: panel
            anchors.centerIn: parent
            width: Math.max(1, Math.min(backdrop.width - 2 * Tokens.spaceXl, grid.columns * 332 + 2 * Tokens.spaceLg))
            height: Math.max(1, Math.min(body.implicitHeight + 2 * Tokens.spaceLg, backdrop.height - 2 * Tokens.spaceLg))
            radius: Tokens.panelRadius
            opacity: root.reveal
            scale: 0.98 + 0.02 * root.reveal

            ColumnLayout {
                id: body
                anchors.fill: parent
                anchors.margins: Tokens.spaceLg
                spacing: Tokens.spaceMd

                RowLayout {
                    Layout.fillWidth: true
                    Layout.leftMargin: Tokens.spaceXs
                    Layout.rightMargin: Tokens.spaceXs
                    spacing: Tokens.spaceMd

                    Text {
                        Layout.fillWidth: true
                        text: root.windows.length ? qsTr("Switch windows") : qsTr("No open windows")
                        elide: Text.ElideRight
                        color: Tokens.text_primary
                        font.family: Tokens.fontFamily
                        font.pixelSize: Tokens.textTitle
                        font.weight: Font.DemiBold
                        Accessible.role: Accessible.Heading
                    }

                    Text {
                        visible: panel.width > 240
                        text: root.windows.length && panel.width > 540
                            ? qsTr("Tab to move · Enter to switch") : qsTr("Esc to close")
                        color: Tokens.text_secondary
                        font.family: Tokens.fontFamily
                        font.pixelSize: Tokens.textSmall
                    }
                }

                GridView {
                    id: grid
                    readonly property int columns: Math.max(1, Math.min(3, root.windows.length,
                        Math.floor((backdrop.width - 2 * Tokens.spaceXl - 2 * Tokens.spaceLg) / 250)))
                    readonly property int rowCount: Math.ceil(count / columns)
                    readonly property int visibleRows: Math.max(1, Math.min(rowCount, backdrop.height >= 800 ? 3 : 2))
                    visible: root.windows.length > 0
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    Layout.preferredHeight: visibleRows * cellHeight
                    cellWidth: Math.max(1, Math.floor(width / columns))
                    cellHeight: Math.max(72, Math.min(Math.round(cellWidth * 9 / 16) + Tokens.rowHeight,
                        Math.floor((backdrop.height - 116) / visibleRows)))
                    model: root.windows
                    currentIndex: root.selectedIndex
                    clip: true
                    cacheBuffer: 0
                    keyNavigationEnabled: false
                    boundsBehavior: Flickable.StopAtBounds
                    Accessible.name: qsTr("Open windows")
                    ScrollBar.vertical: ScrollBar {}

                    delegate: Rectangle {
                        id: row
                        required property HyprlandToplevel modelData
                        required property int index
                        readonly property bool selected: index === root.selectedIndex
                        readonly property bool wasActive: modelData.address === root.origin
                        readonly property Toplevel toplevel: modelData.wayland
                        readonly property string appId: toplevel?.appId || modelData.lastIpcObject.class || ""
                        readonly property var app: appId ? DesktopEntries.heuristicLookup(appId) : null
                        readonly property string title: modelData.title || app?.name || appId || qsTr("Untitled window")
                        readonly property string workspace: modelData.workspace?.name || ""

                        width: Math.max(1, grid.cellWidth - Tokens.spaceSm)
                        height: grid.cellHeight - Tokens.spaceSm
                        radius: Tokens.cardRadius
                        color: rowTap.pressed ? Tokens.pressedFill : selected ? Tokens.selectedFill
                            : rowHover.hovered ? Tokens.hoverFill : Tokens.cardFill
                        border.width: selected ? 2 : 1
                        border.color: selected ? Tokens.focus_ring : Tokens.panelLine
                        Behavior on color {
                            enabled: !root.reducedMotion
                            ColorAnimation { duration: Tokens.fastMotion }
                        }

                        Accessible.role: Accessible.ListItem
                        Accessible.name: workspace ? qsTr("%1, workspace %2").arg(title).arg(workspace) : title
                        Accessible.description: wasActive ? qsTr("Active window") : ""
                        Accessible.selected: selected
                        Accessible.onPressAction: row.activate()

                        function activate(): void {
                            root.accept(modelData.address);
                        }

                        HoverHandler { id: rowHover }
                        TapHandler { id: rowTap; onTapped: row.activate() }

                        ColumnLayout {
                            anchors.fill: parent
                            anchors.margins: Tokens.spaceSm
                            spacing: Tokens.spaceXs

                            Rectangle {
                                id: previewFrame
                                Layout.fillWidth: true
                                Layout.fillHeight: true
                                color: Tokens.background
                                radius: Tokens.controlRadius

                                ScreencopyView {
                                    id: preview
                                    anchors.centerIn: parent
                                    constraintSize: Qt.size(Math.max(1, previewFrame.width - Tokens.spaceSm),
                                        Math.max(1, previewFrame.height - Tokens.spaceSm))
                                    captureSource: root.visible ? row.toplevel : null
                                    paintCursor: false
                                    visible: hasContent
                                }

                                Image {
                                    anchors.centerIn: parent
                                    width: Math.min(40, previewFrame.width, previewFrame.height)
                                    height: width
                                    visible: !preview.hasContent
                                    source: appIcon.source
                                    fillMode: Image.PreserveAspectFit
                                    asynchronous: true
                                }
                            }

                            RowLayout {
                                Layout.fillWidth: true
                                spacing: 6

                                Image {
                                    id: appIcon
                                    Layout.preferredWidth: 16
                                    Layout.preferredHeight: 16
                                    source: Quickshell.iconPath(row.app?.icon || row.appId || "application-x-executable",
                                        "application-x-executable")
                                    fillMode: Image.PreserveAspectFit
                                    asynchronous: true
                                }

                                Text {
                                    Layout.fillWidth: true
                                    text: row.title
                                    textFormat: Text.PlainText
                                    elide: Text.ElideRight
                                    color: Tokens.text_primary
                                    font.family: Tokens.fontFamily
                                    font.pixelSize: Tokens.textBody
                                    font.weight: Font.Medium
                                }
                                Text {
                                    visible: row.workspace.length > 0
                                    Layout.maximumWidth: Math.min(110, row.width / 3)
                                    text: qsTr("Workspace %1").arg(row.workspace)
                                    textFormat: Text.PlainText
                                    elide: Text.ElideRight
                                    color: row.wasActive ? Tokens.accent : Tokens.text_secondary
                                    font.family: Tokens.fontFamily
                                    font.pixelSize: Tokens.textSmall
                                }
                            }

                        }
                    }
                }
            }
        }
    }
}
