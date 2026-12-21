pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import Quickshell.Io

Process {
    id: job
    property var request: null
    property bool warm: false
    readonly property string wire: request ? JSON.stringify(request) : ""
    readonly property bool loading: !!wire && (queued || !!sent)
    readonly property var unavailable: ({error: "Search source unavailable"})
    property var result: ({})
    property int revision: 0
    property int sentRevision: -1
    property string sent: ""
    property bool queued: false
    property string workerPhase: "idle"

    onWarmChanged: if (warm) send(); else if (!wire) stop()
    onWireChanged: {
        revision++;
        queued = !!wire && wire.length < 76000;
        result = wire && !queued ? unavailable : ({});
        if (queued) Qt.callLater(send);
        else if (!wire && !warm) stop();
    }

    function stop(): void {
        if (!running || workerPhase === "stopping") return;
        workerPhase = "stopping";
        running = false;
    }

    function send(): void {
        if (workerPhase === "idle" && (warm || queued)) {
            workerPhase = "starting";
            running = true;
        }
        if (workerPhase !== "ready" || !queued || sent) return;
        queued = false;
        sentRevision = revision;
        sent = wire;
        deadline.restart();
        write(sent + "\n");
    }

    function receive(line: string): void {
        if (workerPhase !== "ready" || !sent) return;
        deadline.stop();
        const current = sentRevision === revision;
        sent = "";
        if (current) {
            queued = false;
            try { result = JSON.parse(line); }
            catch (_) { result = unavailable; }
        }
        send();
    }

    function finish(): void {
        const resume = queued && (workerPhase === "stopping" || (workerPhase === "ready" && !!sent));
        const failed = wire && (queued || (!!sent && sentRevision === revision));
        workerPhase = "idle";
        sent = "";
        deadline.stop();
        if (resume) Qt.callLater(send);
        else {
            queued = false;
            if (failed) result = unavailable;
        }
    }

    readonly property Timer deadline: Timer { interval: job.queued ? 90 : 2500; onTriggered: job.stop() }
    readonly property string backendDir: Quickshell.env("RICE_BACKEND_DIR") || ((Quickshell.env("HOME") || "") + "/.local/lib/rice-shell/rust-backends")
    readonly property bool nativeBackend: Quickshell.env("RICE_RUST_BACKENDS") !== "0"
        && Quickshell.shellDir.endsWith("/rice-shell")
    command: nativeBackend ? [backendDir + "/rice-launcher", "--stream"]
        : ["python3", "-B", Quickshell.shellDir + "/launcher/universal_search.py", "--stream"]

    stdinEnabled: true
    stdout: SplitParser { onRead: line => job.receive(line) }
    onStarted: if (workerPhase === "starting") { workerPhase = "ready"; send(); }
    onRunningChanged: if (!running && workerPhase === "starting") finish()
    onExited: finish()
}
