pragma Singleton
pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import Quickshell.Io

Scope {
    id: root

    property var exclusions: []
    readonly property var items: state.rows
    readonly property var pin: state.pin
    readonly property bool editorOpen: state.editorOpen
    readonly property bool busy: state.action !== null || state.editorOpen || (state.job !== null && state.job.operation !== "ingest")
    readonly property string message: state.message
    readonly property bool safeToPresent: SessionPrivacy.safeToPresent
    readonly property string backend: Quickshell.env("RICE_HELPERS_BINARY") || ""
    readonly property var workerCommand: backend ? [backend, "capture-result", "work"]
        : ["python3", "-B", Quickshell.shellDir + "/services/capture_result.py", "work"]
    signal previewRequested(var rows, int index)

    QtObject {
        id: state
        property var rows: []
        property var acceptedIds: []
        property var pending: []
        property var job: null
        property var action: null
        property var drawerOwners: []
        property var pin: null
        property string message: ""
        property int policyRevision: 0
        property int viewRevision: 0
        property bool editorOpen: false
    }

    Binding {
        target: SessionPrivacy
        property: "captureOpen"
        value: state.drawerOwners.length > 0 || state.pin !== null || state.editorOpen
    }

    onSafeToPresentChanged: {
        if (!safeToPresent) {
            cancelDrawerActions();
            if (editor.running) editor.running = false;
        }
    }

    // A fresh lock query hides the window. Only a lock or a failed query discards the pin.
    Connections {
        target: SessionPrivacy
        function onAccessRevoked(): void { root.unpin(); }
    }

    onExclusionsChanged: {
        state.policyRevision++;
        state.rows = [];
        cancelDrawerActions();
        unpin();
        if (editor.running) editor.running = false;
    }

    function watchDrawer(owner, open: bool): void {
        const owners = state.drawerOwners.filter(value => value !== owner);
        if (open) owners.push(owner);
        state.drawerOwners = owners;
        if (!owners.length) cancelDrawerActions();
    }

    function cancelDrawerActions(): void {
        state.viewRevision++;
        state.action = null;
        state.message = "";
        if (state.job && state.job.operation !== "ingest") state.job.running = false;
    }

    function unpin(): void { state.pin = null; }

    function receive(payload: string): string {
        const invalid = '{"ok":false,"error":"Invalid capture receipt"}';
        if (payload.length > 4096) return invalid;
        let row;
        try { row = JSON.parse(payload); } catch (_) { return invalid; }
        const fields = ["captureId", "kind", "path", "originPath", "identity", "monitor", "status"];
        if (!row || Object.keys(row).length !== fields.length
                || !fields.every(key => Object.prototype.hasOwnProperty.call(row, key))
                || typeof row.captureId !== "string" || !/^[A-Za-z0-9][A-Za-z0-9_.-]{0,63}$/.test(row.captureId)
                || !["screenshot", "recording"].includes(row.kind)
                || !(row.monitor === null || (typeof row.monitor === "string" && row.monitor.length <= 128))) return invalid;
        if (row.status === "success") {
            if (typeof row.path !== "string" || !row.path.startsWith("/")
                    || !(row.originPath === null || (typeof row.originPath === "string" && row.originPath.startsWith("/")))
                    || typeof row.identity !== "string" || !/^\d+:\d+$/.test(row.identity)) return invalid;
        } else if (row.kind !== "recording" || row.status !== "failed"
                || row.path !== null || row.originPath !== null || row.identity !== null) return invalid;

        if (state.acceptedIds.includes(row.captureId) || state.job?.row.captureId === row.captureId
                || state.pending.some(value => value.captureId === row.captureId)) {
            return '{"ok":true,"duplicate":true}';
        }
        if (state.pending.length >= 8) return '{"ok":false,"error":"Capture queue is full"}';
        state.pending = state.pending.concat([row]);
        Qt.callLater(next);
        return '{"ok":true,"queued":true}';
    }

    function request(action: string, captureId: string): void {
        if (busy || !safeToPresent || !state.drawerOwners.length) return;
        const row = items.find(value => value.captureId === captureId);
        if (!row || row.status !== "success") return;
        if (!["preview", "tray", "reveal", "edit", "pin"].includes(action)) return;
        if (["pin", "edit"].includes(action) && row.kind !== "screenshot") return;
        if (action === "pin" && pin?.captureId === captureId) { unpin(); return; }
        state.message = "";
        if (action === "reveal") {
            FileTray.openReference(row, true);
        } else if (action === "edit") {
            state.editorOpen = true;
            editor.policyRevision = state.policyRevision;
            editor.input = requestData("edit", row);
            editor.running = true;
        } else {
            state.action = {action, row};
            Qt.callLater(next);
        }
    }

    function requestData(operation, row): string {
        return JSON.stringify({operation, row, exclusions: exclusions.slice(0, 64)}) + "\n";
    }

    function next(): void {
        if (state.job || (!state.action && !state.pending.length)) return;
        const action = state.action;
        const row = action ? action.row : state.pending[0];
        if (!action) state.pending = state.pending.slice(1);
        state.action = null;
        const operation = action?.action ?? "ingest";
        const workerOperation = ["preview", "tray"].includes(operation) ? "check" : operation;
        state.job = worker.createObject(root, {
            operation, row, policyRevision: state.policyRevision, viewRevision: state.viewRevision,
            input: requestData(workerOperation, row),
        });
        state.job.running = true;
        deadline.restart();
    }

    function response(code, status, output): var {
        if (code === 0 && status === 0) {
            try { return JSON.parse(output); } catch (_) {}
        }
        return {ok: false, error: qsTr("Capture action did not finish.")};
    }

    function complete(job, result): void {
        deadline.stop();
        state.job = null;
        if (job.policyRevision === state.policyRevision) {
            if (job.operation === "ingest") {
                if (result.ok) {
                    state.acceptedIds = [result.row.captureId].concat(state.acceptedIds).slice(0, 64);
                    state.rows = [result.row].concat(state.rows).slice(0, 8);
                }
            } else if (safeToPresent && job.viewRevision === state.viewRevision) {
                finishAction(job.operation, job.row, result);
            }
        }
        job.destroy();
        Qt.callLater(next);
    }

    function previewRow(row): var { return Object.assign({}, row, {kind: "files"}); }

    function finishAction(operation, row, result): void {
        if (!result.ok) {
            state.message = result.error;
            return;
        }
        if (operation === "tray") {
            FileTray.addUrls([previewRow(row)]);
        } else if (operation === "preview") {
            const rows = items.filter(item => item.status === "success").map(previewRow);
            const index = rows.findIndex(item => item.captureId === row.captureId);
            if (index >= 0) previewRequested(rows, index);
        } else if (operation === "pin") {
            state.pin = {captureId: row.captureId, name: row.name, source: "data:image/png;base64," + result.image};
        }
    }

    Component {
        id: worker
        Process {
            id: job
            required property string operation
            required property var row
            required property int policyRevision
            required property int viewRevision
            required property string input
            command: root.workerCommand
            stdinEnabled: true
            stdout: StdioCollector { id: output }
            onStarted: write(input)
            onExited: (code, status) => root.complete(job, root.response(code, status, output.text))
        }
    }

    Timer {
        id: deadline
        interval: 3000
        onTriggered: if (state.job) state.job.signal(9)
    }

    Process {
        id: editor
        property int policyRevision: 0
        property string input: ""
        command: root.workerCommand
        stdinEnabled: true
        stdout: StdioCollector { id: editOutput }
        onStarted: write(input)
        onExited: (code, status) => {
            if (root.safeToPresent && policyRevision === state.policyRevision) {
                const result = root.response(code, status, editOutput.text);
                state.message = result.ok ? (result.path ? qsTr("Edited copy saved.") : "") : result.error;
            }
            state.editorOpen = false;
        }
    }
}
