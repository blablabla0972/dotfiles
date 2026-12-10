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
    readonly property var activeWorkspace: targetMonitor ? targetMonitor.activeWorkspace : null
    readonly property int focusedWsId: activeWorkspace ? activeWorkspace.id : 0
    readonly property int monitorId: targetMonitor?.lastIpcObject?.id ?? -1
    property bool reduceMotion: false
    property int dropWorkspaceId: 0
    property color ink: Tokens.accent
    property color inverseInk: Tokens.on_accent
    // Hyprland's workspace model includes persistent 1–5 and active additions; named workspaces have negative IDs.
    readonly property var workspaceItems: {
        if (!targetMonitor) return [];
        var items = [];
        var all = workspaceList || [];
        for (var i = 0; i < all.length; i++) {
            var workspace = all[i];
            if (workspace && workspace.id > 0 && workspace.monitor
                    && workspace.monitor.name === targetMonitor.name)
                items.push(workspace);
        }
        if (activeWorkspace && activeWorkspace.id > 0
                && items.every(workspace => workspace.id !== activeWorkspace.id))
            items.push(activeWorkspace);
        return items.sort((a, b) => a.id - b.id);
    }

    function activateWorkspace(workspace: var): void {
        if (!targetMonitor || !workspace || workspace.id <= 0 || !workspace.monitor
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

    onXChanged: publishButtonBounds.restart()
    onWidthChanged: publishButtonBounds.restart()
    onMonitorIdChanged: publishButtonBounds.restart()
    Component.onCompleted: publishButtonBounds.restart()

    Timer {
        id: publishButtonBounds
        interval: 50
        onTriggered: {
            if (root.monitorId < 0) return;
            const bounds = [];
            for (let i = 0; i < workspaceButtons.count; ++i) {
                const button = workspaceButtons.itemAt(i);
                if (!button) continue;
                const x = button.mapToItem(null, 0, 0).x;
                if (x >= 0 && button.width > 0) bounds.push(`{${button.wsId},${x},${button.width}}`);
            }
            Quickshell.execDetached(["hyprctl", "eval",
                `local mission = hl.plugin.hymission; if mission and mission.set_workspace_bar then mission.set_workspace_bar(${root.monitorId},{${bounds.join(",")}}) end`]);
        }
    }

    Connections {
        target: Hyprland
        function onRawEvent(event): void {
            if (event.name === "riceworkspacedrop") root.dropWorkspaceId = Number(event.data) || 0;
            if (event.name === "configreloaded") publishButtonBounds.restart();
        }
    }

    Repeater {
        id: workspaceButtons
        model: root.workspaceItems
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
            Accessible.name: qsTr("Workspace %1").arg(wsId)
            Accessible.description: isCurrent ? qsTr("Current workspace")
                : isOccupied ? qsTr("Contains windows") : qsTr("Empty workspace")
            Accessible.onPressAction: root.activateWorkspace(wsBadge.modelData)

            Rectangle {
                anchors.centerIn: parent
                width: wsBadge.isCurrent || wsBadge.isDropTarget ? 21 : wsBadge.isOccupied ? 7 : 4
                height: wsBadge.isCurrent || wsBadge.isDropTarget ? 20 : width
                radius: wsBadge.isCurrent || wsBadge.isDropTarget ? Tokens.controlRadius : width / 2
                color: wsBadge.isDropTarget ? root.ink : wsBadge.isCurrent ? Qt.alpha(root.ink, 0.14)
                    : Qt.alpha(root.ink, wsBadge.isOccupied ? 0.72 : 0.35)
                Behavior on color {
                    enabled: !root.reduceMotion
                    ColorAnimation { duration: Tokens.fastMotion }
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
                text: wsBadge.modelData.name || wsBadge.wsId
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

    // Scroll wheel on workspaces to cycle
    WheelHandler {
        onWheel: (event) => {
            if (event.angleDelta.y !== 0) root.cycleWorkspace(event.angleDelta.y > 0 ? 1 : -1);
        }
    }
}
