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
    property string lastBounds: ""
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
    onTopInsetChanged: stripWindow.queueBounds()
    onWidthChanged: stripWindow.queueBounds()
    onWorkspaceListChanged: stripWindow.queueBounds()

    Connections {
        target: stripWindow.targetMonitor
        function onXChanged(): void { stripWindow.queueBounds(); }
        function onYChanged(): void { stripWindow.queueBounds(); }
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
            // The native drag controller clears its hitboxes on each new drag.
            stripWindow.lastBounds = "";
            stripWindow.highlightedWorkspaceId = -1;
            stripWindow.isStripVisible = true;
            stripWindow.queueBounds();
            break;
        case "HIDE_STRIP":
        case "RESET":
            syncBoundsTimer.stop();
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

    function queueBounds(): void {
        if (isStripVisible && !syncBoundsTimer.running)
            syncBoundsTimer.start();
    }

    function syncCardBounds(): void {
        if (!ipcSocket.connected || !stripWindow.isStripVisible || !targetMonitor) return;
        var bounds = [];
        var list = stripWindow.workspaceList;
        for (var i = 0; i < cardsRepeater.count && i < list.length; i++) {
            var item = cardsRepeater.itemAt(i);
            if (!item) continue;
            var viewport = item.preview.viewport;
            // Do not publish the one-pixel delegate created during the first layout pass.
            // Native previews should only receive a complete card and viewport geometry.
            if (item.width <= 4 || item.height <= 4 || viewport.width <= 1 || viewport.height <= 1)
                continue;
            {
                var point = item.mapToItem(null, 0, 0);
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
        if (bounds.length === 0) return;
        const payload = JSON.stringify(bounds);
        if (payload === lastBounds) return;
        ipcSocket.write("REGISTER_BOUNDS " + payload + "\n");
        lastBounds = payload;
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
                stripWindow.queueBounds();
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
        // The preview surround stays black in both shell themes.
        readonly property var ink: Tokens.dark ? Tokens.colors : Tokens.fixedColors("dark")
        readonly property color accent: ink.accent ?? Tokens.accent
        readonly property color line: Tokens.dark ? Tokens.panelLine : Qt.alpha(accent, 0.2)
        color: "#000000"
        border.color: line
        border.width: 1
        clip: true

        // Measure independently of the elided labels, whose width depends on the footer.
        FontMetrics {
            id: statusFont
            font.family: Tokens.fontFamily
            font.pixelSize: Tokens.textSmall
        }
        FontMetrics {
            id: labelFont
            font.family: Tokens.fontFamily
            font.pixelSize: Tokens.textSmall
            font.weight: Font.DemiBold
        }

        RowLayout {
            id: cardsLayout
            anchors.centerIn: parent
            spacing: Tokens.spaceSm

            Repeater {
                id: cardsRepeater
                // Keep the card and its animations alive when a workspace object is replaced.
                model: stripWindow.workspaceList.length
                onCountChanged: stripWindow.queueBounds()

                delegate: Rectangle {
                    id: cardItem
                    property alias preview: workspacePreview
                    required property int index
                    readonly property var entry: stripWindow.workspaceList[index]
                    readonly property int wsId: entry?.id ?? 0
                    readonly property bool isTarget: stripWindow.highlightedWorkspaceId === wsId
                    readonly property bool isCurrent: stripWindow.focusedWsId === wsId
                    readonly property var workspace: entry?.workspace ?? null
                    readonly property int windowCount: workspace?.lastIpcObject?.windows ?? 0
                    onWidthChanged: stripWindow.queueBounds()
                    onHeightChanged: stripWindow.queueBounds()

                    Layout.preferredWidth: Math.max(1, Math.min(366, (stripWindow.width - 2 * Tokens.spaceXl
                        - (cardsRepeater.count - 1) * cardsLayout.spacing) / Math.max(1, cardsRepeater.count)))
                    Layout.preferredHeight: containerBox.height - 2 * Tokens.spaceSm
                    radius: Tokens.cardRadius

                    color: "transparent"
                    border.color: isCurrent ? Qt.alpha(containerBox.accent, 0.46) : containerBox.line
                    border.width: 1

                    // Native thumbnails paint above this layer. Keep feedback outside the image.
                    Rectangle {
                        anchors.fill: parent
                        radius: cardItem.radius
                        color: "transparent"
                        border.width: 2
                        border.color: containerBox.accent
                        opacity: cardItem.isTarget ? 1 : 0
                        Behavior on opacity {
                            enabled: stripWindow.isStripVisible && !stripWindow.reducedMotion
                            NumberAnimation { duration: Tokens.pressMotion; easing.type: Easing.OutCubic }
                        }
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
                            onViewportChanged: stripWindow.queueBounds()
                        }

                        Item {
                            id: footer
                            Layout.fillWidth: true
                            Layout.preferredHeight: 22
                            Layout.leftMargin: Tokens.spaceSm
                            Layout.rightMargin: Tokens.spaceXs
                            readonly property bool compact: width < 166
                            readonly property bool showHint: width >= 84

                            Rectangle {
                                id: currentDot
                                anchors.left: parent.left
                                anchors.verticalCenter: parent.verticalCenter
                                width: visible ? 6 : 0
                                height: width
                                radius: width / 2
                                color: containerBox.accent
                                visible: cardItem.isCurrent && footer.width >= 40
                            }

                            Text {
                                anchors.left: currentDot.right
                                anchors.leftMargin: currentDot.visible ? Tokens.spaceSm : 0
                                anchors.right: status.left
                                anchors.rightMargin: footer.showHint ? Tokens.spaceXs : 0
                                anchors.verticalCenter: parent.verticalCenter
                                text: footer.compact || cardItem.entry?.name !== String(cardItem.wsId)
                                    ? (cardItem.entry?.name ?? "") : qsTr("Workspace %1").arg(cardItem.wsId)
                                color: containerBox.ink.text_primary ?? Tokens.text_primary
                                elide: Text.ElideRight
                                font: labelFont.font
                            }

                            Item {
                                id: status
                                anchors.right: parent.right
                                height: parent.height
                                visible: footer.showHint
                                readonly property real actionWidth: Math.ceil(labelFont.advanceWidth(action.text)) + 2 * Tokens.spaceSm
                                width: visible ? Math.min(parent.width * 0.54, Math.max(actionWidth,
                                    Math.ceil(statusFont.advanceWidth(info.text)) + Tokens.spaceXs)) : 0

                                Text {
                                    id: info
                                    anchors.fill: parent
                                    anchors.rightMargin: Tokens.spaceXs
                                    visible: !cardItem.isTarget
                                    horizontalAlignment: Text.AlignRight
                                    verticalAlignment: Text.AlignVCenter
                                    elide: Text.ElideRight
                                    text: cardItem.isCurrent ? qsTr("Current") : footer.width < 128 && cardItem.windowCount > 0 ? String(cardItem.windowCount)
                                        : !cardItem.windowCount ? qsTr("Empty")
                                        : cardItem.windowCount === 1 ? qsTr("1 window") : qsTr("%1 windows").arg(cardItem.windowCount)
                                    font: statusFont.font
                                    color: containerBox.ink.text_secondary ?? Tokens.text_secondary
                                }

                                Rectangle {
                                    anchors.right: parent.right
                                    anchors.verticalCenter: parent.verticalCenter
                                    width: Math.min(parent.width, status.actionWidth)
                                    height: parent.height
                                    radius: height / 2
                                    visible: cardItem.isTarget
                                    color: containerBox.accent
                                    Text {
                                        id: action
                                        anchors.fill: parent
                                        horizontalAlignment: Text.AlignHCenter
                                        verticalAlignment: Text.AlignVCenter
                                        text: footer.compact ? qsTr("Drop") : qsTr("Drop here")
                                        elide: Text.ElideRight
                                        font: labelFont.font
                                        color: containerBox.ink.on_accent ?? Tokens.on_accent
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}
