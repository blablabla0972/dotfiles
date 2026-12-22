pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import Quickshell.Hyprland
import Quickshell.Io
import Quickshell.Wayland
import "../theme"
import "../launcher/LaunchCommand.js" as LaunchCommand
import "DockState.js" as State

PanelWindow {
    id: dock

    required property ShellScreen targetScreen
    required property QtObject store
    property bool obstructed: false
    property bool reduceMotion: false

    screen: targetScreen
    anchors.bottom: true
    margins.bottom: State.margin
    implicitWidth: Math.max(1, restingRect.width)
    implicitHeight: State.plateHeight + headroom
    exclusionMode: ExclusionMode.Ignore
    color: "transparent"
    visible: !!targetScreen && restingRect.width > 0
    mask: Region { item: dock.shown ? plate : null }
    WlrLayershell.layer: WlrLayer.Top
    WlrLayershell.namespace: "rice-dock"
    WlrLayershell.keyboardFocus: shown && keyboardActive ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None

    readonly property int headroom: 18
    readonly property var windows: ToplevelManager.toplevels.values
    readonly property var favorites: store?.favorites ?? []
    readonly property var entries: {
        const apps = Array.from(DesktopEntries.applications.values);
        for (const id of favorites) {
            const entry = DesktopEntries.byId(id) ?? DesktopEntries.byId(State.desktopId(id));
            if (entry && !apps.includes(entry)) apps.push(entry);
        }
        return apps;
    }
    readonly property var tiles: State.tiles(favorites, entries, windows)
    readonly property var monitor: targetScreen && Quickshell.env("HYPRLAND_INSTANCE_SIGNATURE")
        ? Hyprland.monitors.values.find(item => item.name === targetScreen.name) ?? null : null
    readonly property var restingRect: State.restingRect({
        x: monitor?.x ?? targetScreen?.x ?? 0,
        y: monitor?.y ?? targetScreen?.y ?? 0,
        width: targetScreen?.width ?? 0,
        height: targetScreen?.height ?? 0
    }, tiles.length)
    readonly property bool covered: State.fullscreenOn(windows, targetScreen, Quickshell.screens.length)
        || (!!monitor && Hyprland.toplevels.values.some(window => window.monitor === monitor
            && (window.workspace === monitor.activeWorkspace || window.lastIpcObject?.pinned)
            && !window.wayland?.minimized && State.blocksDock(restingRect, window.lastIpcObject)))
    // Keep the layer surface attached across hides so focus still works after an output reconfiguration.
    readonly property bool shown: visible && tiles.length > 0 && !obstructed && !covered

    // Foreign toplevels lack geometry. One Dock refreshes Hyprland's shared client snapshot for all outputs.
    Timer {
        interval: 480
        repeat: true
        triggeredOnStart: true
        running: !!dock.monitor && dock.targetScreen === Quickshell.screens[0] && Hyprland.toplevels.values.length > 0
        onTriggered: Hyprland.refreshToplevels()
    }

    property bool keyboardActive: false
    property string selectedKey: ""
    property string launchError: ""
    readonly property int selectedIndex: tiles.findIndex(tile => tile.key === selectedKey)

    function select(index: int): void {
        if (!tiles.length) { selectedKey = ""; return; }
        const next = (index + tiles.length) % tiles.length;
        selectedKey = tiles[next].key;
        strip.positionViewAtIndex(next, ListView.Contain);
    }

    function focusDock(): bool {
        if (!shown) return false;
        if (selectedIndex < 0) select(0);
        keyboardActive = true;
        strip.forceActiveFocus(Qt.ShortcutFocusReason);
        return true;
    }

    function activateWindow(tile): void {
        keyboardActive = false;
        const target = State.activationTarget(tile.windows, targetScreen, ToplevelManager.activeToplevel);
        if (target) Qt.callLater(() => { if (target) target.activate(); });
    }

    function launchNew(tile): void {
        if (launch.appId) return;
        keyboardActive = false;
        launchError = "";
        const app = tile.entry;
        const context = LaunchCommand.launchContext(app, Quickshell.env("TERMINAL"), Quickshell.env("HOME"));
        if (!context) { reportLaunchError(); return; }
        launch.appId = app.id;
        launch.workingDirectory = context.workingDirectory;
        launch.exec(context.command);
        Qt.callLater(() => { if (!launch.running) launch.finish(false); });
    }

    function reportLaunchError(): void {
        launchError = qsTr("Could not launch application");
        clearError.restart();
    }

    function togglePin(tile): void {
        const id = tile.pinId || tile.entry?.id;
        if (id) store?.toggleFavorite(id);
    }

    function activate(tile): void {
        if (tile?.windows.length) activateWindow(tile);
        else if (tile) launchNew(tile);
    }

    onShownChanged: if (!shown) keyboardActive = false
    onTilesChanged: if (selectedIndex < 0) select(0)

    Process {
        id: launch
        property string appId: ""
        onExited: (code, status) => finish(code === 0 && status === 0)

        function finish(ok: bool): void {
            if (!appId) return;
            const id = appId;
            appId = "";
            if (ok) dock.store?.recordLaunch(id);
            else dock.reportLaunchError();
        }
    }

    Timer {
        id: clearError
        interval: 3200
        onTriggered: dock.launchError = ""
    }

    Rectangle {
        id: plate
        anchors { left: parent.left; right: parent.right; bottom: parent.bottom }
        height: State.plateHeight
        visible: dock.shown
        radius: Tokens.panelRadius
        color: Tokens.panelFill
        border.color: Tokens.panelLine
    }

    ListView {
        id: strip
        x: State.padding
        width: Math.max(0, parent.width - 2 * State.padding)
        height: parent.height
        visible: dock.shown
        orientation: ListView.Horizontal
        clip: true
        boundsBehavior: Flickable.StopAtBounds
        keyNavigationEnabled: false
        model: dock.tiles
        Accessible.name: qsTr("Dock")

        Keys.onPressed: event => {
            if (!dock.keyboardActive) return;
            const tile = dock.tiles[dock.selectedIndex];
            switch (event.key) {
            case Qt.Key_Left:
            case Qt.Key_Backtab:
                dock.select(dock.selectedIndex - 1);
                break;
            case Qt.Key_Right:
                dock.select(dock.selectedIndex + 1);
                break;
            case Qt.Key_Tab:
                dock.select(dock.selectedIndex + (event.modifiers & Qt.ShiftModifier ? -1 : 1));
                break;
            case Qt.Key_Home:
                dock.select(0);
                break;
            case Qt.Key_End:
                dock.select(dock.tiles.length - 1);
                break;
            case Qt.Key_Escape:
                dock.keyboardActive = false;
                break;
            case Qt.Key_Return:
            case Qt.Key_Enter:
            case Qt.Key_Space:
                if (tile && event.modifiers & Qt.ShiftModifier) dock.launchNew(tile);
                else dock.activate(tile);
                break;
            case Qt.Key_Menu:
                if (tile) dock.togglePin(tile);
                break;
            default:
                return;
            }
            event.accepted = true;
        }

        delegate: Item {
            id: tile
            required property var modelData
            required property int index
            readonly property string name: modelData.entry?.name || modelData.appId
            readonly property int windowCount: modelData.windows.length
            readonly property bool selected: dock.keyboardActive && dock.selectedKey === modelData.key

            width: State.tileWidth
            height: strip.height
            Accessible.role: Accessible.Button
            Accessible.name: name
            Accessible.description: qsTr("%n open window(s)", "", windowCount)
                + (modelData.pinId ? " · " + qsTr("Pinned") : "")
            Accessible.focusable: true
            Accessible.focused: selected
            Accessible.onPressAction: dock.activate(modelData)

            Rectangle {
                anchors { bottom: parent.bottom; bottomMargin: 6; horizontalCenter: parent.horizontalCenter }
                width: 42
                height: 40
                radius: Tokens.cardRadius
                color: tile.selected ? Tokens.selectedFill : mouse.containsMouse ? Tokens.hoverFill : "transparent"
                border.width: tile.selected ? 2 : 0
                border.color: Tokens.focus_ring

                Item {
                    anchors { horizontalCenter: parent.horizontalCenter; bottom: parent.bottom; bottomMargin: 9 }
                    width: 26
                    height: width
                    transformOrigin: Item.Bottom
                    scale: mouse.containsMouse && !dock.reduceMotion ? 1.2 : 1
                    Behavior on scale {
                        enabled: !dock.reduceMotion
                        NumberAnimation { duration: Tokens.fastMotion; easing.type: Easing.OutCubic }
                    }

                    Image {
                        id: icon
                        anchors.fill: parent
                        readonly property string name: tile.modelData.entry?.icon ?? ""
                        source: name ? Quickshell.iconPath(name) || (name.startsWith("/") ? name : "") : ""
                        fillMode: Image.PreserveAspectFit
                    }
                    Text {
                        anchors.centerIn: parent
                        visible: icon.status !== Image.Ready
                        text: tile.name.slice(0, 1).toUpperCase()
                        textFormat: Text.PlainText
                        color: Tokens.text_primary
                        font.pixelSize: Tokens.textTitle
                    }
                }

                Rectangle {
                    anchors { horizontalCenter: parent.horizontalCenter; bottom: parent.bottom; bottomMargin: 1 }
                    visible: tile.windowCount > 0
                    width: tile.windowCount > 1 ? 14 : 6
                    height: 3
                    radius: height / 2
                    color: Tokens.accent
                }

                Text {
                    anchors { top: parent.top; right: parent.right }
                    visible: !!tile.modelData.pinId
                    text: "󰐃"
                    color: Tokens.text_secondary
                    font.family: Tokens.iconFamily
                    font.pixelSize: Tokens.textSmall
                }
            }

            MouseArea {
                id: mouse
                anchors { left: parent.left; right: parent.right; bottom: parent.bottom }
                height: State.plateHeight
                hoverEnabled: true
                acceptedButtons: Qt.LeftButton | Qt.MiddleButton | Qt.RightButton
                onClicked: event => {
                    dock.select(tile.index);
                    if (event.button === Qt.RightButton) dock.togglePin(tile.modelData);
                    else if (event.button === Qt.MiddleButton || event.modifiers & Qt.ShiftModifier)
                        dock.launchNew(tile.modelData);
                    else dock.activate(tile.modelData);
                }
                onWheel: event => {
                    const delta = event.pixelDelta.x || event.pixelDelta.y
                        || (event.angleDelta.x || event.angleDelta.y) / 2;
                    strip.contentX = Math.max(0, Math.min(strip.contentWidth - strip.width, strip.contentX - delta));
                }
            }
        }
    }

    Rectangle {
        anchors.horizontalCenter: parent.horizontalCenter
        width: Math.min(parent.width, feedback.implicitWidth + 12)
        height: dock.headroom
        radius: height / 2
        visible: dock.shown && !!dock.launchError
        color: Tokens.panelFill
        Text {
            id: feedback
            anchors { fill: parent; leftMargin: 6; rightMargin: 6 }
            text: dock.launchError
            color: Tokens.text_primary
            font.pixelSize: Tokens.textSmall
            textFormat: Text.PlainText
            elide: Text.ElideRight
            horizontalAlignment: Text.AlignHCenter
            verticalAlignment: Text.AlignVCenter
        }
    }
}
