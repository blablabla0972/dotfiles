pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import Quickshell.Hyprland
import "../theme"

Row {
    id: root
    spacing: 0

    required property var targetMonitor
    required property var workspaceList
    property Flickable viewport: null
    readonly property var activeWorkspace: targetMonitor ? targetMonitor.activeWorkspace : null
    readonly property int focusedWsId: activeWorkspace ? activeWorkspace.id : 0
    readonly property int monitorId: targetMonitor?.lastIpcObject?.id ?? -1
    property bool reduceMotion: false
    property int dropWorkspaceId: 0
    property color ink: Tokens.accent
    property color inverseInk: Tokens.on_accent
    // Hyprland's workspace model includes persistent 1–5 and active additions; named workspaces have negative IDs.
    function ordinary(workspace: var): bool {
        if (!workspace) return false;
        const name = workspace.name ?? "";
        return workspace.id > 0 || (workspace.id < 0 && !!name
            && name !== "special" && !name.startsWith("special:"));
    }

    function workspaceOrder(a: var, b: var): real {
        return (a.id < 0) - (b.id < 0) || a.id - b.id;
    }

    // Switching focus leaves the monitor's ordered list intact.
    readonly property var monitorItems: {
        if (!targetMonitor) return [];
        const name = targetMonitor.name;
        return (workspaceList || []).filter(ws => ordinary(ws) && ws.monitor?.name === name)
            .sort(workspaceOrder);
    }

    readonly property var workspaceItems: {
        const active = activeWorkspace;
        if (!ordinary(active) || monitorItems.some(ws => ws.id === active.id))
            return monitorItems;
        // Hyprland may publish focus before the workspace appears in the list.
        return monitorItems.concat([active]).sort(workspaceOrder);
    }

    ListModel {
        id: workspaceModel
        dynamicRoles: true
    }

    function syncWorkspaceModel(): void {
        const next = root.workspaceItems;
        for (let i = 0; i < next.length; ++i) {
            const wanted = next[i];
            const current = i < workspaceModel.count ? workspaceModel.get(i).modelData : null;
            if (current === wanted) continue;
            if (current?.id === wanted.id) {
                workspaceModel.setProperty(i, "modelData", wanted);
                continue;
            }
            let existing = -1;
            for (let j = i + 1; j < workspaceModel.count; ++j) {
                if (workspaceModel.get(j).modelData?.id === wanted.id) {
                    existing = j;
                    break;
                }
            }
            if (existing < 0) {
                workspaceModel.insert(i, { modelData: wanted });
            } else {
                workspaceModel.move(existing, i, 1);
                if (workspaceModel.get(i).modelData !== wanted)
                    workspaceModel.setProperty(i, "modelData", wanted);
            }
        }
        if (workspaceModel.count > next.length)
            workspaceModel.remove(next.length, workspaceModel.count - next.length);
    }

    onWorkspaceItemsChanged: syncWorkspaceModel()

    function activateWorkspace(workspace: var): void {
        if (!targetMonitor || !ordinary(workspace) || !workspace.monitor
                || workspace.monitor.name !== targetMonitor.name)
            return;
        if (typeof workspace.activate === "function") workspace.activate();
    }

    function cycleWorkspace(direction: int): void {
        var items = workspaceItems;
        if (!targetMonitor || items.length === 0 || direction === 0) return;
        var currentIndex = items.findIndex(workspace => workspace.id === focusedWsId);
        if (currentIndex < 0) currentIndex = direction > 0 ? -1 : 0;
        var nextIndex = (currentIndex + (direction > 0 ? 1 : -1) + items.length) % items.length;
        activateWorkspace(items[nextIndex]);
    }

    property string lastPublishedBounds: ""
    onXChanged: publishButtonBounds.restart()
    onWidthChanged: publishButtonBounds.restart()
    onMonitorIdChanged: {
        lastPublishedBounds = "";
        publishButtonBounds.restart();
    }
    onFocusedWsIdChanged: Qt.callLater(revealActive)
    Component.onCompleted: {
        syncWorkspaceModel();
        publishButtonBounds.restart();
    }

    function revealActive(): void {
        if (!viewport?.overflowing) return;
        for (let i = 0; i < workspaceButtons.count; ++i) {
            const button = workspaceButtons.itemAt(i);
            if (button?.wsId === focusedWsId) {
                viewport.reveal(button);
                return;
            }
        }
    }

    Connections {
        target: root.viewport
        function onContentXChanged(): void { publishButtonBounds.start(); }
        function onWidthChanged(): void {
            Qt.callLater(root.revealActive);
            publishButtonBounds.start();
        }
        function onXChanged(): void { publishButtonBounds.start(); }
    }

    Timer {
        id: publishButtonBounds
        interval: 50
        onTriggered: {
            if (root.monitorId < 0) return;
            const bounds = [];
            const viewport = root.viewport;
            const left = viewport ? viewport.mapToItem(null, 0, 0).x : 0;
            const right = viewport ? left + viewport.width : Infinity;
            for (let i = 0; i < workspaceButtons.count; ++i) {
                const button = workspaceButtons.itemAt(i);
                if (!button) continue;
                const x = button.mapToItem(null, 0, 0).x;
                const start = Math.max(left, x);
                const end = Math.min(right, x + button.width);
                if (end > start) bounds.push(`{${button.wsId},${start},${end - start}}`);
            }
            const payload = bounds.join(",");
            if (payload === root.lastPublishedBounds) return;
            root.lastPublishedBounds = payload;
            Quickshell.execDetached(["hyprctl", "eval",
                `local mission = hl.plugin.hymission; if mission and mission.set_workspace_bar then mission.set_workspace_bar(${root.monitorId},{${payload}}) end`]);
        }
    }

    Connections {
        target: Hyprland
        function onRawEvent(event): void {
            if (event.name === "riceworkspacedrop") root.dropWorkspaceId = Number(event.data) || 0;
            if (event.name === "configreloaded") {
                root.lastPublishedBounds = "";
                publishButtonBounds.restart();
            }
        }
    }

    Repeater {
        id: workspaceButtons
        // Preserve delegate identity when Hyprland publishes a new workspace snapshot.
        model: workspaceModel
        onItemAdded: publishButtonBounds.restart()
        onItemRemoved: publishButtonBounds.restart()

        Item {
            id: wsBadge
            required property var modelData
            readonly property int wsId: modelData.id
            readonly property bool isCurrent: root.focusedWsId === wsId
            readonly property bool isDropTarget: root.dropWorkspaceId === wsId
            readonly property bool isOccupied: Number(modelData.lastIpcObject?.windows ?? 0) > 0

            width: 23
            height: 28
            Accessible.role: Accessible.Button
            Accessible.name: qsTr("Workspace %1").arg(modelData.name || wsId)
            Accessible.description: isCurrent ? qsTr("Current workspace")
                : isOccupied ? qsTr("Contains windows") : qsTr("Empty workspace")
            Accessible.onPressAction: root.activateWorkspace(wsBadge.modelData)

            Rectangle {
                anchors.centerIn: parent
                readonly property real dot: wsBadge.isOccupied ? 7 : 4
                property real emphasis: wsBadge.isCurrent || wsBadge.isDropTarget ? 1 : 0
                Behavior on emphasis {
                    enabled: !root.reduceMotion
                    NumberAnimation { duration: Tokens.pressMotion; easing.type: Easing.OutCubic }
                }
                width: dot + (21 - dot) * emphasis
                height: dot + (20 - dot) * emphasis
                radius: dot / 2 + (Tokens.controlRadius - dot / 2) * emphasis
                color: wsBadge.isDropTarget ? root.ink : wsBadge.isCurrent ? Qt.alpha(root.ink, 0.14)
                    : Qt.alpha(root.ink, wsBadge.isOccupied ? 0.72 : 0.35)
                Behavior on color {
                    enabled: !root.reduceMotion
                    ColorAnimation { duration: Tokens.pressMotion }
                }
            }

            Rectangle {
                anchors.fill: parent
                anchors.margins: 1
                radius: Tokens.controlRadius
                color: Qt.alpha(root.ink, wsTap.pressed ? 0.15 : wsHover.hovered ? 0.08 : 0)
            }

            Text {
                anchors.centerIn: parent
                width: 19
                visible: wsBadge.isCurrent || wsBadge.isDropTarget
                horizontalAlignment: Text.AlignHCenter
                elide: Text.ElideRight
                text: wsBadge.wsId > 0 && root.viewport && root.viewport.width < root.implicitWidth
                    ? wsBadge.wsId : wsBadge.modelData.name || wsBadge.wsId
                color: wsBadge.isDropTarget ? root.inverseInk : root.ink
                font.family: Tokens.fontFamily
                font.pixelSize: Tokens.textSmall
                font.weight: Font.DemiBold
            }

            HoverHandler { id: wsHover; cursorShape: Qt.PointingHandCursor }
            TapHandler {
                id: wsTap
                onTapped: root.activateWorkspace(wsBadge.modelData)
            }
        }
    }

    // Horizontal gestures belong to the overflow rail. One badge height or one detent moves once.
    property real wheelSteps: 0
    property bool wheelLocked: false
    function scroll(angle: real, pixels: real): void {
        wheelSteps += pixels ? pixels / Math.max(1, height) : angle / 120;
        if (Math.abs(wheelSteps) >= 1) {
            cycleWorkspace(Math.sign(wheelSteps));
            wheelSteps %= 1;
        }
    }
    WheelHandler {
        acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
        // Blocking a phase can suppress subsequent pixel-only updates in Qt Quick.
        blocking: false
        onActiveChanged: if (!active) { root.wheelSteps = 0; root.wheelLocked = false; }
        onWheel: event => {
            const pixels = event.pixelDelta;
            const delta = pixels.x || pixels.y ? pixels : event.angleDelta;
            root.wheelLocked = Math.abs(delta.y) > Math.abs(delta.x);
            if (!root.wheelLocked) return;
            root.scroll(event.angleDelta.y, pixels.y);
        }
    }
    HoverHandler { onHoveredChanged: if (!hovered) root.wheelSteps = 0 }
}
