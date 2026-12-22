pragma ComponentBehavior: Bound

import QtQuick
import Quickshell.Io
import "../services"

// Probe once per visible player. The drawer owns the live TrackList subscription.
Process {
    id: probe
    readonly property var player: Media.activePlayer
    property var pending: null
    property var capability: null
    function refresh(): void {
        if (running || !player || !Media.queueBusName) return;
        pending = player;
        command = Media.queueCommand("probe", Media.queueBusName, "");
        running = true;
    }
    Component.onCompleted: refresh()
    onPlayerChanged: {
        capability = null;
        Qt.callLater(refresh);
    }
    stdout: SplitParser {
        onRead: line => {
            if (probe.player !== probe.pending) return;
            const reply = Media.parseQueueReply(line, Media.queueBusName);
            if (reply?.supported && reply.playerOwner?.startsWith(":"))
                probe.capability = { player: probe.player, busName: reply.busName, owner: reply.playerOwner };
        }
    }
    onExited: code => {
        if (player !== pending) Qt.callLater(refresh);
        else if (code !== 0) capability = null;
    }
}
