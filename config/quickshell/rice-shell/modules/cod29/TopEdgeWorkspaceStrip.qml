pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Wayland
import Quickshell.Hyprland
import Quickshell.Io
import "../../theme"

PanelWindow {
    id: stripWindow

    required property ShellScreen targetScreen
    screen: targetScreen
    color: "transparent"
    implicitHeight: stripHeight + topInset

    anchors {
        top: true
        left: true
        right: true
    }

    exclusionMode: ExclusionMode.Ignore
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.namespace: "cod29-workspace-strip"
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.None

    property bool isStripVisible: false
    property bool reducedMotion: false
    onReducedMotionChanged: syncMotionPreference()
    property int highlightedWorkspaceId: -1
    property string socketPath: {
        var runtime = Quickshell.env("XDG_RUNTIME_DIR") || "/run/user/1000";
        var sig = Quickshell.env("HYPRLAND_INSTANCE_SIGNATURE");
        if (sig) return runtime + "/hypr/" + sig + "/cod29.sock";
        if (Quickshell.env("XDG_RUNTIME_DIR")) return runtime + "/hypr-cod29.sock";
        return "/tmp/hypr-cod29.sock";
    }

    visible: isStripVisible && targetScreen !== null
    mask: Region {}

    readonly property var targetMonitor: targetScreen ? Hyprland.monitorFor(targetScreen) : null
    readonly property int stripHeight: Math.min(250, Math.max(152, Math.round((targetScreen?.height ?? 0) * 0.25)))
    readonly property int topInset: Math.max(0, targetMonitor?.lastIpcObject?.reserved?.[1] ?? 0)
    readonly property var activeWorkspace: targetMonitor ? targetMonitor.activeWorkspace : null
    readonly property int focusedWsId: activeWorkspace ? activeWorkspace.id : 0
    onTopInsetChanged: syncBoundsTimer.restart()
    onWidthChanged: syncBoundsTimer.restart()
    onWorkspaceListChanged: syncBoundsTimer.restart()

    Connections {
        target: stripWindow.targetMonitor
        function onXChanged(): void { syncBoundsTimer.restart(); }
        function onYChanged(): void { syncBoundsTimer.restart(); }
    }

    // Dynamic list of workspaces ensuring 1..5 exist plus any active ones
    readonly property var workspaceList: {
        var map = {};
        for (var i = 1; i <= 5; i++) {
            map[i] = { id: i, name: String(i), workspace: null };
        }
        var all = Hyprland.workspaces ? Hyprland.workspaces.values : [];
        if (all) {
            for (var j = 0; j < all.length; j++) {
                var ws = all[j];
                if (ws && ws.id > 0) {
                    map[ws.id] = {
                        id: ws.id,
                        name: ws.name || String(ws.id),
                        workspace: ws
                    };
                }
            }
        }
        var list = Object.values(map);
        list.sort((a, b) => a.id - b.id);
        return list;
    }

    function handleIpcMessage(msg: string): void {
        if (!msg) return;
        var parts = msg.split(" ");
        var cmd = parts[0];
        var arg = parts.length > 1 ? parts[1] : "";

        switch (cmd) {
        case "SHOW_STRIP":
            stripWindow.isStripVisible = true;
            syncBoundsTimer.restart();
            break;
        case "HIDE_STRIP":
        case "RESET":
            stripWindow.isStripVisible = false;
            stripWindow.highlightedWorkspaceId = -1;
            break;
        case "TARGET_CHANGED":
        case "HIGHLIGHT":
            stripWindow.highlightedWorkspaceId = parseInt(arg) || -1;
            break;
        case "DROP_BOX":
        case "DRAG_POINTER":
            break;
        default:
            console.log("[COD-29 Strip] Unknown IPC command: " + msg);
        }
    }

    function syncMotionPreference(): void {
        if (ipcSocket.connected && targetScreen)
            ipcSocket.write("STRIP_MOTION " + targetScreen.name + " " + Number(reducedMotion) + "\n");
    }

    function syncCardBounds(): void {
        if (!ipcSocket.connected || !stripWindow.isStripVisible || !targetMonitor) return;
        var bounds = [];
        var list = stripWindow.workspaceList;
        for (var i = 0; i < cardsRepeater.count && i < list.length; i++) {
            var item = cardsRepeater.itemAt(i);
            if (item && item.width > 0 && item.height > 0) {
                var point = item.mapToItem(null, 0, 0);
                var viewport = item.preview.viewport;
                var offset = item.preview.mapToItem(null, viewport.x, viewport.y);
                bounds.push({
                    id: list[i].id,
                    x: Math.round(targetMonitor.x + point.x),
                    y: Math.round(targetMonitor.y + point.y),
                    w: Math.round(item.width),
                    h: Math.round(item.height),
                    preview: [targetMonitor.x + offset.x, targetMonitor.y + offset.y,
                              viewport.width, viewport.height].map(value => Number(value.toFixed(3)))
                });
            }
        }
        ipcSocket.write("REGISTER_BOUNDS " + JSON.stringify(bounds) + "\n");
    }

    // UNIX Domain Socket IPC Connection
    Socket {
        id: ipcSocket
        path: stripWindow.socketPath
        connected: true

        parser: SplitParser {
            splitMarker: "\n"
            onRead: data => {
                stripWindow.handleIpcMessage(data.trim());
            }
        }

        onConnectedChanged: {
            if (connected) {
                console.log("[COD-29 Strip] Connected to IPC socket: " + stripWindow.socketPath);
                stripWindow.syncMotionPreference();
                write("STRIP_READY\n");
                syncBoundsTimer.restart();
                retryTimer.stop();
            } else {
                stripWindow.handleIpcMessage("RESET");
                retryTimer.restart();
            }
        }

        onError: error => {
            stripWindow.handleIpcMessage("RESET");
            retryTimer.restart();
        }
    }

    Timer {
        id: retryTimer
        interval: 1500
        repeat: false
        onTriggered: {
            if (!ipcSocket.connected) {
                ipcSocket.connected = false;
                ipcSocket.connected = true;
            }
        }
    }

    Timer {
        id: syncBoundsTimer
        interval: 0
        repeat: false
        onTriggered: stripWindow.syncCardBounds()
    }

    // Main Floating Strip Container
    Rectangle {
        id: containerBox
        anchors.horizontalCenter: parent.horizontalCenter
        width: Math.max(1, Math.min(parent.width - 2 * Tokens.spaceLg, cardsLayout.implicitWidth + 2 * Tokens.spaceSm))
        height: stripWindow.stripHeight - 2 * Tokens.spaceSm
        y: stripWindow.topInset + Tokens.spaceSm
        radius: Tokens.panelRadius
        color: Qt.alpha(Tokens.panelFill, Math.max(0.92, Tokens.panelOpacity))
        border.color: Tokens.panelLine
        border.width: 1
        clip: true

        RowLayout {
            id: cardsLayout
            anchors.centerIn: parent
            spacing: Tokens.spaceSm

            Repeater {
                id: cardsRepeater
                model: stripWindow.workspaceList
                onCountChanged: syncBoundsTimer.restart()

                delegate: Rectangle {
                    id: cardItem
                    property alias preview: workspacePreview
                    required property var modelData
                    readonly property int wsId: modelData.id
                    readonly property bool isTarget: stripWindow.highlightedWorkspaceId === wsId
                    readonly property bool isCurrent: stripWindow.focusedWsId === wsId
                    readonly property var workspace: modelData.workspace
                    onWidthChanged: syncBoundsTimer.restart()
                    onHeightChanged: syncBoundsTimer.restart()

                    Layout.preferredWidth: Math.max(1, Math.min(366, (stripWindow.width - 2 * Tokens.spaceXl
                        - (cardsRepeater.count - 1) * cardsLayout.spacing) / Math.max(1, cardsRepeater.count)))
                    Layout.preferredHeight: containerBox.height - 2 * Tokens.spaceSm
                    radius: Tokens.cardRadius

                    color: isTarget ? Tokens.selectedFill : isCurrent ? Tokens.surface_high : Tokens.cardFill
                    border.color: isTarget ? Tokens.accent : Tokens.panelLine
                    border.width: isTarget ? 2 : 1
                    Behavior on color {
                        enabled: !stripWindow.reducedMotion
                        ColorAnimation { duration: Tokens.fastMotion }
                    }
                    Behavior on border.color {
                        enabled: !stripWindow.reducedMotion
                        ColorAnimation { duration: Tokens.fastMotion }
                    }

                    ColumnLayout {
                        anchors.fill: parent
                        anchors.margins: Tokens.spaceXs + 1
                        spacing: Tokens.spaceXs

                        WorkspacePreview {
                            id: workspacePreview
                            Layout.fillWidth: true
                            Layout.fillHeight: true
                            workspace: cardItem.workspace
                            strip: stripWindow
                            onViewportChanged: syncBoundsTimer.restart()
                        }

                        Text {
                            Layout.fillWidth: true
                            Layout.preferredHeight: 22
                            horizontalAlignment: Text.AlignHCenter
                            verticalAlignment: Text.AlignVCenter
                            elide: Text.ElideRight
                            text: cardItem.isTarget ? qsTr("Release to move to %1").arg(cardItem.modelData.name)
                                : cardItem.isCurrent ? qsTr("%1 · Current").arg(cardItem.modelData.name)
                                : cardItem.modelData.name
                            font.family: Tokens.fontFamily
                            font.pixelSize: Tokens.textSmall
                            font.weight: Font.DemiBold
                            color: cardItem.isTarget ? Tokens.accent
                                : cardItem.isCurrent ? Tokens.text_primary : Tokens.text_secondary
                        }
                    }
                }
            }
        }
    }
}
