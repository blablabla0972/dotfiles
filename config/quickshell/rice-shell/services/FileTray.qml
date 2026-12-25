pragma Singleton
pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import Quickshell.Io
import "../launcher/LaunchCommand.js" as LaunchCommand

Scope {
    id: root

    readonly property bool trayEnabled: Quickshell.env("RICE_FILE_TRAY") !== "0"
    readonly property bool islandShortcut: trayEnabled && Quickshell.env("RICE_ISLAND_TRAY") !== "0"
    property var retention: null
    property var exclusions: []
    readonly property var items: state.rows
    readonly property bool busy: !!state.active || state.queue.length > 0 || launch.running
    readonly property string error: state.error
    signal dragPrepared(int revision, string uri)

    QtObject {
        id: state
        property var rows: []
        property var unpinned: []
        property var queue: []
        property var active: null
        property int revision: 0
        property int policyRevision: 0
        property string error: ""
    }

    onExclusionsChanged: {
        state.policyRevision++;
        Qt.callLater(refresh);
    }

    function addUrls(urls: var): void {
        if (!urls || !urls.length) return;
        submit("add", {urls: Array.from(urls).slice(0, 129).map(value => {
            if (value && typeof value === "object" && typeof value.path === "string")
                return {path: value.path, originPath: value.originPath ?? null,
                    identity: value.identity, fileVersion: value.fileVersion};
            return String(value).slice(0, 49173);
        })});
    }
    function remove(ids: var): void { submit("remove", {ids: Array.from(ids).slice(0, 128)}); }
    function setPinned(id: string, pinned: bool): void { submit("pin", {id, pinned}); }
    function clearUnpinned(): void { submit("clear", {}); }
    function refresh(): void { submit("refresh", {}); }
    function openReference(row, revealFolder = false): void {
        if (!row || busy) return;
        submit(revealFolder ? "reveal-reference" : "open-reference", {
            row: {path: row.path, originPath: row.originPath, identity: row.identity, fileVersion: row.fileVersion}
        });
    }
    function open(id: string): void { submit("open", {id}); }
    function reveal(id: string): void { submit("reveal", {id}); }
    function copyUri(id: string): void { submit("copy-uri", {id}); }
    function prepareDrag(id: string): int { return busy ? 0 : submit("drag", {id}); }

    function submit(operation: string, fields: var): int {
        if (!trayEnabled && !operation.endsWith("-reference")) return 0;
        if (operation === "refresh" && state.queue.some(entry => entry.operation === operation)) return 0;
        if (state.queue.length >= 32 && operation !== "refresh") {
            state.error = qsTr("File tray is busy. Try again.");
            return 0;
        }
        state.revision = state.revision === 2147483647 ? 1 : state.revision + 1;
        state.queue = state.queue.concat([Object.assign({operation, revision: state.revision}, fields)]);
        Qt.callLater(next);
        return state.revision;
    }

    function next(): void {
        if (state.active || launch.running || !state.queue.length) return;
        const [entry, ...remaining] = state.queue;
        state.active = entry;
        state.queue = remaining;
        state.error = "";
        entry.policyRevision = state.policyRevision;
        let retained = state.unpinned;
        if (retention?.unpinnedJson) {
            try { retained = JSON.parse(retention.unpinnedJson); }
            catch (_) { retained = []; }
        }
        worker.input = JSON.stringify(Object.assign({unpinned: retained, exclusions}, entry));
        deadline.restart();
        worker.running = true;
    }

    function complete(code: int): void {
        if (!state.active) return;
        deadline.stop();
        const entry = state.active;
        let response = {};
        try { if (code === 0) response = JSON.parse(output.text); }
        catch (_) {}
        if (response.revision === entry.revision) {
            if (Array.isArray(response.unpinned)) {
                state.unpinned = response.unpinned;
                if (retention) retention.unpinnedJson = JSON.stringify(state.unpinned);
            }
        } else {
            response = {error: qsTr("File tray is unavailable")};
        }
        if (entry.policyRevision === state.policyRevision) {
            if (Array.isArray(response.items) && JSON.stringify(state.rows) !== JSON.stringify(response.items))
                state.rows = response.items;
            state.error = response.error || "";
            if (response.command && (!entry.operation.endsWith("-reference") || SessionPrivacy.safeToPresent)) {
                const context = LaunchCommand.launchContext({command: response.command}, "", Quickshell.env("HOME"));
                launch.workingDirectory = context.workingDirectory;
                launch.exec(context.command);
                if (!launch.running) state.error = qsTr("Could not open file");
            }
        }
        worker.input = "";
        state.active = null;
        if (entry.operation === "drag")
            dragPrepared(entry.revision, entry.policyRevision === state.policyRevision ? response.uri || "" : "");
        Qt.callLater(next);
    }

    Process {
        id: worker
        property string input: ""
        readonly property string backend: Quickshell.env("RICE_HELPERS_BINARY") || ""
        command: backend ? [backend, "file-tray", "--once"]
            : ["python3", "-B", Quickshell.shellDir + "/services/file_tray.py", "--once"]
        stdinEnabled: true
        stdout: StdioCollector { id: output }
        onStarted: write(input + "\n")
        onExited: (code, status) => root.complete(status === 0 ? code : -1)
    }

    Timer {
        id: deadline
        interval: 4000
        onTriggered: {
            if (worker.running) worker.running = false;
            else root.complete(-1);
        }
    }

    Process {
        id: launch
        onExited: (code, status) => {
            if (code !== 0 || status !== 0) state.error = qsTr("Could not open file");
            Qt.callLater(root.next);
        }
    }
}
