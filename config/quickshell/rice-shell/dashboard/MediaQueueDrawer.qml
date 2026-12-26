pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls as Controls
import QtQuick.Layouts
import Quickshell.Io
import "material"
import "../services"

FocusScope {
    id: root

    signal closeRequested()
    focus: true

    function initialFocus(): void { header.focusClose(Qt.PopupFocusReason); }
    Rectangle {
        anchors.fill: parent
        z: -1
        radius: 26
        color: Tokens.surface
        border.width: 1
        border.color: Qt.rgba(Tokens.outline.r, Tokens.outline.g, Tokens.outline.b, 0.38)
    }

    property bool active: false
    property var selection: null
    property var snapshot: null
    property string requestError: ""
    property int requestId: 0
    property int pendingAction: 0
    readonly property bool selectionMatches: active && !!Media.activePlayer
        && selection?.player === Media.activePlayer && selection.busName === Media.queueBusName
    readonly property var tracks: selectionMatches ? snapshot?.tracks ?? [] : []
    readonly property bool supported: selectionMatches && snapshot?.supported === true
    readonly property bool editable: supported && snapshot?.editable === true

    clip: true
    Accessible.role: Accessible.Pane
    Accessible.name: qsTr("Play queue")

    function readQueue(line: string): void {
        if (!selectionMatches) return;
        const reply = Media.parseQueueReply(line, selection.busName);
        if (reply?.playerOwner !== selection.owner) return;
        snapshot = reply;
        if (reply.requestId === pendingAction) {
            pendingAction = 0;
            requestError = reply.error;
        }
    }

    function requestAction(trackId: string, action: string): void {
        if (!editable || pendingAction || !worker.item?.running
                || !tracks.some(track => track.trackId === trackId)) return;
        requestError = "";
        pendingAction = ++requestId;
        worker.item.write(JSON.stringify({
            requestId: pendingAction,
            action: action,
            busName: selection.busName,
            playerOwner: selection.owner,
            trackId: trackId
        }) + "\n");
    }

    function message(): string {
        if (!selectionMatches) return qsTr("The selected player changed.");
        const code = supported ? requestError : snapshot?.error;
        switch (code) {
        case "unsupported": return qsTr("This player does not provide a queue.");
        case "owner-changed":
        case "stale-selection": return qsTr("The selected player changed.");
        case "track-gone": return qsTr("This track is no longer in the queue.");
        case "read-only": return qsTr("The player’s queue is read-only.");
        case "unavailable": return qsTr("The player’s queue is unavailable.");
        }
        if (code) return qsTr("The queue request failed.");
        if (!supported) return qsTr("Loading queue…");
        if (!tracks.length) return qsTr("The queue is empty.");
        return editable ? "" : qsTr("Read-only queue");
    }

    onActiveChanged: selection = active ? Media.queueSelection : null
    Component.onCompleted: if (active && !selection) selection = Media.queueSelection
    onSelectionMatchesChanged: {
        if (selectionMatches) return;
        selection = null;
        snapshot = null;
        requestError = "";
        pendingAction = 0;
    }

    Loader {
        id: worker
        active: root.selectionMatches
        sourceComponent: Process {
            command: Media.queueCommand("watch", root.selection?.busName ?? "", root.selection?.owner ?? "")
            stdinEnabled: true
            running: true
            stdout: SplitParser { onRead: line => root.readQueue(line) }
            onExited: {
                if (!root.selectionMatches) return;
                if (!root.snapshot?.error || root.snapshot.supported)
                    root.snapshot = { error: "unavailable" };
                root.pendingAction = 0;
            }
        }
    }

    ColumnLayout {
        anchors.fill: parent
        anchors.margins: 16
        spacing: 10

        DrawerHeader {
            id: header
            Layout.fillWidth: true
            title: qsTr("Play queue")
            icon: "󰲸"
            onCloseRequested: root.closeRequested()
        }

        Text {
            Layout.fillWidth: true
            visible: text.length > 0
            text: root.message()
            color: root.requestError ? Tokens.danger : Tokens.text_secondary
            font.family: Tokens.fontFamily
            font.pixelSize: Tokens.textBody
            textFormat: Text.PlainText
            wrapMode: Text.WordWrap
        }

        ListView {
            id: queueList
            Layout.fillWidth: true
            Layout.fillHeight: true
            clip: true
            spacing: 4
            model: root.tracks
            visible: root.supported
            Controls.ScrollBar.vertical: Controls.ScrollBar {}
            delegate: Rectangle {
                required property var modelData
                required property int index
                objectName: "queue-row-" + index
                width: queueList.width
                height: 48
                radius: Tokens.controlRadius
                color: rowHover.hovered ? Tokens.hoverFill : "transparent"

                HoverHandler { id: rowHover }
                RowLayout {
                    anchors.fill: parent
                    anchors.margins: 8
                    spacing: 8
                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: 2

                        Text {
                            Layout.fillWidth: true
                            text: modelData.title || qsTr("Unknown track")
                            textFormat: Text.PlainText
                            font.family: Tokens.fontFamily
                            font.pixelSize: Tokens.textBody
                            color: Tokens.text_primary
                            elide: Text.ElideRight
                        }
                        Text {
                            Layout.fillWidth: true
                            visible: text.length > 0
                            text: modelData.artist || ""
                            textFormat: Text.PlainText
                            font.family: Tokens.fontFamily
                            font.pixelSize: Tokens.textSmall
                            color: Tokens.text_secondary
                            elide: Text.ElideRight
                        }
                    }

                    Controls.ToolButton {
                        visible: root.editable
                        enabled: visible && !root.pendingAction
                        font.family: Tokens.iconFamily
                        text: "󰐊"
                        Accessible.name: qsTr("Play %1").arg(modelData.title || qsTr("track"))
                        onClicked: root.requestAction(modelData.trackId, "goto")
                    }
                    Controls.ToolButton {
                        objectName: "queue-remove-" + index
                        visible: root.editable
                        enabled: visible && !root.pendingAction
                        font.family: Tokens.iconFamily
                        text: "󰆴"
                        Accessible.name: qsTr("Remove %1").arg(modelData.title || qsTr("track"))
                        onClicked: root.requestAction(modelData.trackId, "remove")
                    }
                }
            }
        }
    }
}
