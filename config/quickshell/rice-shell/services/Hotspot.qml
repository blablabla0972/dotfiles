pragma Singleton
pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import Quickshell.Io

QtObject {
    id: root

    property bool active: false
    property string deviceName: ""
    readonly property string devicePath: deviceName
    property string tileStatus: "Checking…"
    property bool canStart: false
    property bool busy: false
    property bool available: false
    property bool canConfigure: false
    property bool profileConfigured: false
    property bool confirmationRequired: false
    property string confirmationReason: ""
    property bool wifiEnabledByAttempt: false
    property bool wifiIdle: false
    property bool clientConflict: false
    property string ssid: ""
    property string security: ""
    property string upstreamStatus: "NetworkManager status is being checked."
    property string lifecycleState: "checking"
    property string errorMessage: ""
    property string pendingOperation: ""

    property int _requestSequence: 0
    property int _pendingRequest: -1
    property int _restartCount: 0
    property bool _reconciling: false
    property bool _discardWorker: false
    property string _confirmationToken: ""

    signal snapshotChanged()
    signal operationFinished(string operation, bool ok, string message)
    signal savedPasswordRead(int requestId, string password, string error)

    function refresh(): void {
        if (backendProcess.running) sendRequest("status", {});
        else if (!restartTimer.running) {
            _restartCount = 0;
            backendProcess.running = true;
        }
    }

    function toggle(): void {
        if (busy) return;
        confirmationRequired = false;
        _confirmationToken = "";
        wifiEnabledByAttempt = false;
        errorMessage = "";
        if (active) {
            sendRequest("stop", {});
        } else if (canStart) {
            sendRequest("start", {});
        }
    }

    function saveConfiguration(networkName: string, password: string): bool {
        if (busy) return false;
        errorMessage = "";
        return sendRequest("configure", {ssid: networkName, password: password});
    }

    function readSavedPassword(): int {
        return sendRequest("read-password", {}) ? _pendingRequest : -1;
    }

    function confirmStart(restoreWifiOnFailure: bool): void {
        if (!confirmationRequired || _confirmationToken.length === 0 || busy) return;
        const details = {confirmationToken: _confirmationToken};
        if (confirmationReason === "enable-radio" && restoreWifiOnFailure)
            details.restoreWifiOnFailure = true;
        confirmationRequired = false;
        _confirmationToken = "";
        errorMessage = "";
        sendRequest("start", details);
    }

    function cancelConfirmation(): void {
        confirmationRequired = false;
        _confirmationToken = "";
        errorMessage = "Start cancelled.";
    }

    function sendRequest(operation: string, details: var): bool {
        if (_discardWorker || (_reconciling && operation !== "status")) return false;
        if (_pendingRequest >= 0 || !backendProcess.running) {
            if (!backendProcess.running) errorMessage = "NetworkManager service is unavailable.";
            return false;
        }
        _requestSequence += 1;
        var requestId = _requestSequence;
        var request = {requestId: requestId, op: operation};
        for (var key in details) request[key] = details[key];
        var serialized = JSON.stringify(request) + "\n";
        _pendingRequest = requestId;
        pendingOperation = operation;
        busy = _reconciling || operation !== "status";
        if (operation === "start") {
            lifecycleState = "starting";
            tileStatus = "Starting…";
        } else if (operation === "stop") {
            lifecycleState = "stopping";
            tileStatus = "Stopping…";
        }
        operationTimeout.restart();
        backendProcess.write(serialized);
        request = null;
        serialized = "";
        return true;
    }

    function applySnapshot(snapshotValue: var): void {
        var oldDeviceName = deviceName;
        available = snapshotValue.available === true;
        active = snapshotValue.active === true;
        canStart = snapshotValue.canStart === true;
        canConfigure = snapshotValue.canConfigure === true;
        profileConfigured = snapshotValue.profileConfigured === true;
        deviceName = String(snapshotValue.deviceName || "");
        tileStatus = String(snapshotValue.tileStatus || "Unavailable");
        ssid = String(snapshotValue.ssid || "");
        security = String(snapshotValue.security || "");
        upstreamStatus = String(snapshotValue.upstreamStatus || "");
        lifecycleState = String(snapshotValue.state || "unavailable");
        clientConflict = snapshotValue.clientConflict === true;
        wifiIdle = snapshotValue.wifiIdle === true;
        if (!wifiIdle && snapshotValue.wifiWaiting !== true) wifiEnabledByAttempt = false;
        if (snapshotValue.error) errorMessage = String(snapshotValue.error);
        if (confirmationRequired && ((confirmationReason === "enable-radio" ? snapshotValue.wifiEnabled !== false : !clientConflict)
                                     || oldDeviceName !== deviceName)) {
            confirmationRequired = false;
            _confirmationToken = "";
            errorMessage = "Wi-Fi state changed; review the hotspot before starting.";
        }
        snapshotChanged();
    }

    function discardWorker(): void {
        _discardWorker = true;
        backendProcess.signal(9);
    }

    function handleBackendLine(line: string): void {
        if (_discardWorker) return;
        var message;
        try {
            message = JSON.parse(line);
        } catch (error) {
            errorMessage = "Hotspot service returned an invalid status.";
            return;
        }
        const isReply = message.requestId !== undefined && message.requestId !== null;
        if (isReply && message.requestId !== _pendingRequest) return;
        // Ignore unsolicited startup data until the replacement has answered
        // a new status request. Never replay the interrupted operation.
        const recovering = _reconciling;
        if (recovering) {
            if (!isReply || pendingOperation !== "status") return;
            if (message.ok !== true || !message.snapshot || typeof message.snapshot.available !== "boolean"
                    || message.snapshot.state === "starting" || message.snapshot.state === "stopping") {
                discardWorker();
                return;
            }
            _reconciling = false;
        }
        if (message.snapshot) {
            if (!available && message.ok === true && message.snapshot.available === true) errorMessage = "";
            applySnapshot(message.snapshot);
        }
        if (isReply) {
            if (message.ok === true && pendingOperation === "status") _restartCount = 0;
            _pendingRequest = -1;
            operationTimeout.stop();
            recoveryTimeout.stop();
            busy = false;
            var operation = pendingOperation;
            pendingOperation = "";
            if (recovering) return;
            if (operation === "read-password") {
                const password = message.ok === true && typeof message.password === "string" ? message.password : "";
                savedPasswordRead(message.requestId, password, password ? ""
                    : String(message.error || "Could not read the saved hotspot password."));
                return;
            }
            if (message.confirmationRequired === true) {
                confirmationReason = String(message.confirmationReason || "client-conflict");
                confirmationRequired = true;
                _confirmationToken = String(message.confirmationToken || "");
            }
            if (operation === "status" && !message.snapshot) {
                wifiIdle = false;
                wifiEnabledByAttempt = false;
            }
            if (message.wifiEnabledByAttempt === true)
                wifiEnabledByAttempt = message.snapshot != null && (wifiIdle || message.snapshot.wifiWaiting === true);
            else if (operation !== "status" && message.ok === true) wifiEnabledByAttempt = false;
            if (message.error) {
                errorMessage = String(message.error);
                if (wifiEnabledByAttempt && !message.confirmationRequired && !errorMessage.includes("Wi-Fi may remain enabled"))
                    errorMessage += " Wi-Fi may remain enabled; turn it off manually if desired.";
            } else if (message.ok === true && !(operation === "status" && wifiEnabledByAttempt)) {
                errorMessage = "";
            }
            operationFinished(operation, message.ok === true,
                              String(message.error || ""));
        } else {
            if (message.snapshot && message.snapshot.error) {
                errorMessage = String(message.snapshot.error);
            }
        }
    }

    property Process backendProcess: Process {
        command: ["python3", Quickshell.shellDir + "/services/hotspot_backend.py"]
        running: true
        stdinEnabled: true
        stdout: SplitParser {
            onRead: line => root.handleBackendLine(line)
        }
        stderr: SplitParser {
            // The helper sends only credential-free diagnostics to stderr; discard them.
            onRead: _line => {}
        }
        onStarted: {
            if (root._reconciling) root.sendRequest("status", {});
        }
        onExited: (code) => {
            var op = root.pendingOperation;
            root._discardWorker = false;
            if (op) root._reconciling = true;
            root.busy = root._reconciling && root._restartCount < 2;
            root._pendingRequest = -1;
            root.pendingOperation = "";
            root.operationTimeout.stop();
            root.recoveryTimeout.stop();
            root.confirmationRequired = false;
            root._confirmationToken = "";
            root.applySnapshot({tileStatus: "Service unavailable"});
            if (op && op !== "status") {
                root.errorMessage = "Hotspot service stopped before confirming the result. Check the current network state.";
                root.operationFinished(op, false, root.errorMessage);
            }
            if (root._restartCount < 2) {
                root._restartCount += 1;
                root.restartTimer.restart();
            } else {
                root.errorMessage = code === 0
                    ? "Hotspot service stopped." : "Hotspot service could not start.";
            }
        }
    }

    property Timer operationTimeout: Timer {
        interval: 20000
        repeat: false
        onTriggered: {
            // The worker may still mutate NetworkManager. Keep ownership until
            // its correlated reply or exit, including for a slow status query.
            root.busy = true;
            root.recoveryTimeout.restart();
            root.errorMessage = "NetworkManager request is taking longer than expected; waiting for its result.";
        }
    }

    // Allow a slow reply for another 40 seconds, then wait for confirmed
    // process exit before starting a replacement. Retries are capped above.
    property Timer recoveryTimeout: Timer {
        interval: 40000
        repeat: false
        onTriggered: root.discardWorker()
    }

    property Timer restartTimer: Timer {
        interval: 1200
        repeat: false
        onTriggered: root.backendProcess.running = true
    }
}
