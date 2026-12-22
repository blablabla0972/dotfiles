pragma Singleton
pragma ComponentBehavior: Bound

import Quickshell
import Quickshell.Io
import QtQml
import "../theme"

QtObject {
    id: root

    readonly property string configHome: Quickshell.env("XDG_CONFIG_HOME")
        || ((Quickshell.env("HOME") || "") + "/.config")
    readonly property string themeScript: configHome + "/hypr/scripts/generate-theme.py"
    readonly property string backendDir: Quickshell.env("RICE_BACKEND_DIR")
        || ((Quickshell.env("HOME") || "") + "/.local/lib/rice-shell/rust-backends")
    readonly property bool nativeBackend: Quickshell.env("RICE_RUST_BACKENDS") !== "0"
        && Quickshell.shellDir.endsWith("/rice-shell")
    property var pendingCommands: []
    property string result: ""
    property bool reloadPending: false
    property bool recoveryRequired: false
    readonly property bool running: process.running || confirmation.running
    readonly property int pendingCount: pendingCommands.length

    property int nextThemeRequest: 0
    property var current: null
    signal reloadRequested()
    signal themeModeFinished(int requestId, string outcome, string actualMode)

    property Timer confirmation: Timer {
        interval: 1500
        onTriggered: root.finishMode("unconfirmed")
    }

    property Connections modeChanges: Connections {
        target: Tokens
        function onParsedDataChanged(): void { root.confirmMode(); }
    }

    function requestThemeMode(mode: string, expectedMode: string): int {
        if (recoveryRequired || (mode !== "dark" && mode !== "light") || mode === expectedMode
                || !Tokens.isValid || Tokens.mode !== expectedMode) return 0;
        const id = ++nextThemeRequest;
        enqueue(themeCommand(["--theme-mode-changed", "--mode", mode]),
            { id: id, mode: mode, expectedMode: expectedMode });
        return id;
    }

    function confirmMode(): void {
        if (confirmation.running && Tokens.isValid && Tokens.mode === current.ticket.mode)
            finishMode("applied");
    }

    function finishMode(outcome: string): void {
        confirmation.stop();
        const id = current.ticket.id;
        current = null;
        result = outcome === "applied" ? "Command completed" : "Theme change " + outcome;
        themeModeFinished(id, outcome, Tokens.isValid ? Tokens.mode : "");
        Qt.callLater(root.startNextCommand);
    }

    property var process: Process {
        onRunningChanged: {
            if (!running) Qt.callLater(root.commandStopped);
        }
        onExited: (exitCode) => {
            if (exitCode === 124 || exitCode === 137) {
                root.recoveryRequired = true;
                if (root.current?.ticket) root.finishMode("unconfirmed");
                else root.current = null;
                root.result = qsTr("Command timed out. Verify the current appearance before retrying. Restart Rice Shell to resume commands.");
                return;
            }
            if (root.current && root.current.ticket) {
                if (exitCode !== 0) root.finishMode("failed");
                else {
                    root.confirmation.start();
                    Tokens.reloadTheme();
                    root.confirmMode();
                }
                return;
            }
            root.current = null;
            root.result = exitCode === 0
                ? "Command completed"
                : "Command failed (exit " + exitCode + ")";
        }
    }

    function commandStopped(): void {
        if (running) return;
        if (current && current.ticket) {
            finishMode("failed");
            return;
        }
        if (current) {
            current = null;
            result = "Command did not start";
        }
        startNextCommand();
    }

    function isThemeCommand(command: var): bool {
        if (!command || command.length === 0) return false;
        const first = typeof command[0] === "string"
            ? command[0].substring(command[0].lastIndexOf("/") + 1) : "";
        const second = command.length > 1 && typeof command[1] === "string"
            ? command[1].substring(command[1].lastIndexOf("/") + 1) : "";
        const name = first === "rice-theme" ? first : second;
        return name === "generate-theme.py" || name === "rice-theme";
    }

    function themeCommand(args: var): var {
        return (nativeBackend ? [backendDir + "/rice-theme"] : ["python3", themeScript]).concat(args);
    }

    function queueCommand(command: var): void {
        if (!Array.isArray(command) || command.length === 0) {
            result = "Invalid command";
            return;
        }

        enqueue(command, null);
    }

    function enqueue(command, ticket): void {
        if (recoveryRequired) return;
        if (isThemeCommand(command)) {
            var retained = [];
            for (var i = 0; i < pendingCommands.length; i++) {
                const request = pendingCommands[i];
                if (!isThemeCommand(request.command)) retained.push(request);
                else if (request.ticket) {
                    const id = request.ticket.id;
                    Qt.callLater(() => root.themeModeFinished(id, "superseded", Tokens.isValid ? Tokens.mode : ""));
                }
            }
            pendingCommands = retained;
        }
        pendingCommands = pendingCommands.concat([{ command: command.slice(), ticket: ticket }]);
        if (!running && !recoveryRequired) startNextCommand();
    }

    function startNextCommand(): void {
        if (running || current || confirmation.running) return;
        if (recoveryRequired) {
            if (reloadPending) {
                reloadPending = false;
                Qt.callLater(() => root.reloadRequested());
            }
            return;
        }
        if (pendingCommands.length > 0) {
            var next = pendingCommands[0];
            pendingCommands = pendingCommands.slice(1);
            current = next;
            if (next.ticket && (!Tokens.isValid || Tokens.mode !== next.ticket.expectedMode)) {
                const id = next.ticket.id;
                current = null;
                Qt.callLater(() => {
                    root.themeModeFinished(id, "conflict", Tokens.isValid ? Tokens.mode : "");
                    root.startNextCommand();
                });
                return;
            }
            process.command = ["timeout", "--kill-after=30s", isThemeCommand(next.command) ? "150s" : "15s", ...next.command];
            result = "";
            process.running = true;
            return;
        }
        if (reloadPending) {
            reloadPending = false;
            result = "Reloading Rice Shell";
            Qt.callLater(() => root.reloadRequested());
        }
    }

    function switchTheme(mode: string): void {
        if (mode !== "dark" && mode !== "light") {
            result = "Invalid theme mode";
            return;
        }
        queueCommand(themeCommand(["--theme-mode-changed", "--mode", mode]));
    }

    function regenerateTheme(): void {
        queueCommand(themeCommand(["--wallpaper-changed"]));
    }

    function reloadHyprland(): void {
        queueCommand(["hyprctl", "reload"]);
    }

    function requestShellReload(): void {
        if (!running && !current && (pendingCommands.length === 0 || recoveryRequired)) {
            reloadRequested();
            return;
        }
        reloadPending = true;
        result = "Shell reload waits for queued commands";
    }
}
