pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io

QtObject {
    id: privacy

    property bool previewOpen: false
    property bool replyOpen: false
    property bool captureOpen: false
    readonly property bool watching: previewOpen || replyOpen || captureOpen
    readonly property bool known: watching && state >= 0
    readonly property bool locked: known && state === 1
    readonly property bool safeToPresent: known && state === 0
    signal accessRevoked()
    property int state: -1
    property bool queryObsolete: false
    property bool queryPending: false
    property var previewOwners: []

    function watchPreview(owner, open: bool): void {
        const owners = previewOwners.filter(value => value !== owner);
        if (open) owners.push(owner);
        previewOwners = owners;
        previewOpen = owners.length > 0;
    }

    function reset(): void {
        state = -1;
        if (queryPending) {
            queryObsolete = true;
            query.running = false;
        }
        Qt.callLater(refresh);
    }

    function refresh(): void {
        if (!watching || queryPending) return;
        queryPending = true;
        queryObsolete = false;
        query.running = true;
        if (query.running) timeout.restart();
        else finish(-1, -1);
    }

    function finish(code, status): void {
        timeout.stop();
        queryPending = false;
        if (queryObsolete) {
            if (watching) Qt.callLater(refresh);
            return;
        }
        if (!watching) return;
        let nextState = -1;
        if (code === 0 && status === 0) {
            try {
                const locked = JSON.parse(output.text);
                if (typeof locked === "boolean") nextState = locked ? 1 : 0;
            } catch (_) {}
        }
        state = nextState;
        if (nextState !== 0) accessRevoked();
    }

    onWatchingChanged: reset()
    onPreviewOpenChanged: if (previewOpen) reset()
    onReplyOpenChanged: if (replyOpen) reset()
    onCaptureOpenChanged: if (captureOpen) reset()

    readonly property string backendDir: Quickshell.env("RICE_BACKEND_DIR") || ((Quickshell.env("HOME") || "") + "/.local/lib/rice-shell/rust-backends")
    readonly property bool nativeBackend: Quickshell.env("RICE_RUST_BACKENDS") !== "0"
        && Quickshell.shellDir.endsWith("/rice-shell")
    property Process query: Process {
        command: privacy.nativeBackend ? [privacy.backendDir + "/rice-launcher", "--lock-state"]
            : ["python3", "-B", Quickshell.shellDir + "/launcher/universal_search.py", "--lock-state"]

        stdout: StdioCollector { id: output }
        onExited: (code, status) => privacy.finish(code, status)
    }

    property Timer timeout: Timer {
        interval: 1000
        onTriggered: {
            privacy.state = -1;
            privacy.accessRevoked();
            if (privacy.query.running) {
                privacy.query.running = false;
            }
        }
    }

    property Timer poll: Timer {
        interval: 500
        running: privacy.watching
        repeat: true
        onTriggered: privacy.refresh()
    }
}
