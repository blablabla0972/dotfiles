pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import Quickshell.Io

Process {
    id: job

    property var request: null
    readonly property string wire: request ? JSON.stringify(request) : ""
    readonly property bool loading: !!wire && !Object.keys(result).length
    property var result: ({})
    property string sent: ""
    property bool restarting: false
    signal discarding()
    readonly property string backendDir: Quickshell.env("RICE_BACKEND_DIR") || ((Quickshell.env("HOME") || "") + "/.local/lib/rice-shell/rust-backends")
    readonly property bool nativeBackend: Quickshell.env("RICE_RUST_BACKENDS") !== "0"
        && Quickshell.shellDir.endsWith("/rice-shell")

    command: nativeBackend ? [backendDir + "/rice-launcher", "--quick-look"]
        : ["python3", "-B", Quickshell.shellDir + "/launcher/universal_search.py", "--quick-look"]
    stdinEnabled: true
    stdout: SplitParser { onRead: line => job.receive(line) }

    onWireChanged: retry()
    onStarted: {
        if (restarting || !sent || sent !== wire) running = false;
        else write(sent + "\n");
    }
    onExited: {
        deadline.stop();
        const resume = restarting;
        restarting = false;
        sent = "";
        if (resume && wire) Qt.callLater(start);
        else if (wire && (result.mediaPath || !Object.keys(result).length)) {
            if (result.mediaPath) discarding();
            failed();
        }
    }

    function failed(): void {
        result = {error: qsTr("Preview unavailable")};
    }

    function retry(): void {
        discarding();
        result = ({});
        if (sent) {
            restarting = !!wire;
            running = false;
        } else if (wire) Qt.callLater(start);
    }

    function start(): void {
        if (!wire || sent) return;
        if (wire.length >= 76000) {
            failed();
            return;
        }
        sent = wire;
        running = true;
        deadline.restart();
    }

    function receive(line): void {
        if (!sent || restarting || wire !== sent) return;
        deadline.stop();
        try { result = JSON.parse(line); }
        catch (_) { failed(); }
    }

    property Timer deadline: Timer {
        interval: 5500
        onTriggered: {
            job.failed();
            job.running = false;
        }
    }
}
