pragma ComponentBehavior: Bound

import QtQuick

Item {
    id: root
    visible: false

    property var presentationState: null
    readonly property bool busy: ticket !== 0
    signal started(int ticket)
    signal finished(int ticket, int action)

    property int ticket: 0
    property int nextTicket: 0
    property bool nativeStarted: false
    property string uriList: ""
    property url dragImage: ""

    function begin(mimeData: var, imageUrl: url, origin: string): int {
        const data = mimeData?.["text/uri-list"];
        if (busy || !origin || typeof data !== "string" || !data.length || data.length > 1572864)
            return 0;
        ticket = nextTicket = nextTicket === 2147483647 ? 1 : nextTicket + 1;
        const accepted = ticket;
        uriList = data;
        dragImage = imageUrl;
        presentationState?.acquireHold("file-drag-session", "fileDrag");
        Qt.callLater(startNative);
        return accepted;
    }

    function startNative(): void {
        if (ticket && !nativeStarted)
            Drag.active = true;
    }

    // The compositor owns cancellation once it accepts the native drag.
    function cancel(): void {
        if (ticket && !nativeStarted)
            complete(ticket, Qt.IgnoreAction);
    }

    function complete(ending: int, action: int): void {
        if (!ending || ending !== ticket) return;
        uriList = "";
        dragImage = "";
        nativeStarted = false;
        presentationState?.releaseHold("file-drag-session", "fileDrag");
        finished(ending, action);
        ticket = 0;
    }

    Drag.dragType: Drag.Automatic
    Drag.mimeData: ({"text/uri-list": root.uriList})
    Drag.imageSource: dragImage
    Drag.supportedActions: Qt.CopyAction
    Drag.proposedAction: Qt.CopyAction
    Drag.onDragStarted: {
        nativeStarted = true;
        root.started(ticket);
    }
    Drag.onDragFinished: action => {
        const ending = ticket;
        // Qt updates Drag.active and releases its native objects after this handler.
        Qt.callLater(() => root.complete(ending, action));
    }

    Component.onDestruction: presentationState?.releaseOwner("file-drag-session")
}
