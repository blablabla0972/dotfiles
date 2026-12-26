pragma Singleton
pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import Quickshell.Io

QtObject {
    id: root

    readonly property bool enabled: Quickshell.env("RICE_DESKTOP_BACKEND") === "1"
    readonly property string binary: (Quickshell.env("RICE_BACKEND_DIR")
        || (Quickshell.env("HOME") + "/.local/lib/rice-shell/rust-backends")) + "/rice-desktop"
    property bool ready: false
    property bool notifications: false
    property bool notificationSync: false
    property bool watchesTheme: false
    property bool fallbackNotifications: !enabled

    signal notification(var message)
    signal notificationClosed(int notificationId)
    signal notificationResult(var message)
    signal notificationSnapshot(var message)
    signal mediaResult(int token, bool ok, string error)
    signal themeFilesChanged()
    signal uiAction(string action)
    property var queuedMedia: null

    function command(operation: string, args: var): list<string> {
        return [binary, "call", operation].concat(args);
    }

    function call(operation: string, args: var): bool {
        if (!ready) return false;
        Quickshell.execDetached(command(operation, args));
        return true;
    }

    function start(): void {
        if (enabled && !socket.connected) socket.connected = true;
    }

    function notificationAction(args: var): bool {
        if (!notifications || notificationSync || !socket.connected) return false;
        socket.write(JSON.stringify({op: "notification", args}) + "\n");
        socket.flush();
        return true;
    }

    function mediaAction(action: string, args: var, token: int): bool {
        if (!ready) return false;
        const request = { token, command: ["/usr/bin/timeout", "4s"].concat(command("media", [action].concat(args))) };
        if (mediaProcess.running) {
            queuedMedia = request;
            return true;
        }
        startMedia(request);
        return true;
    }

    function startMedia(request: var): void {
        mediaProcess.requestToken = request.token;
        mediaProcess.command = request.command;
        mediaProcess.running = true;
    }

    function disconnected(): void {
        ready = false;
        notifications = false;
        notificationSync = false;
        watchesTheme = false;
    }

    property Socket transport: Socket {
        id: socket
        path: Quickshell.env("XDG_RUNTIME_DIR") + "/rice-desktop/socket"
        onConnectedChanged: {
            if (connected) {
                const args = Quickshell.env("ENABLE_NOTIFICATIONS") === "0" ? [] : ["notifications"];
                socket.write(JSON.stringify({op: "subscribe", args}) + "\n");
                socket.flush();
            } else {
                root.disconnected();
            }
        }
        onError: root.disconnected()
        parser: SplitParser {
            onRead: line => {
                try {
                    const message = JSON.parse(line);
                    switch (message.event) {
                    case "ready":
                        root.notificationSync = !!message.daemonEpoch;
                        root.notifications = message.notifications === true;
                        root.fallbackNotifications = !root.notifications;
                        root.watchesTheme = message.watch === true;
                        root.ready = true;
                        break;
                    case "notification": root.notification(message); break;
                    case "notification-closed": root.notificationClosed(message.id); break;
                    case "notification-result": root.notificationResult(message); break;
                    case "notification-snapshot":
                        root.notificationSnapshot(message);
                        if (message.phase === "end") root.notificationSync = false;
                        break;
                    case "theme-files": root.themeFilesChanged(); break;
                    case "watch-disabled": root.watchesTheme = false; break;
                    case "ui": root.uiAction(message.action); break;
                    }
                } catch (error) {
                    console.warn("Rice desktop event could not be processed:", error);
                }
            }
        }
    }

    property Process mediaProcess: Process {
        id: mediaProcess
        property int requestToken: 0
        command: []
        stderr: StdioCollector { id: mediaError }
        onExited: (code) => {
            root.mediaResult(requestToken, code === 0, mediaError.text.trim());
            if (root.queuedMedia) {
                const next = root.queuedMedia;
                root.queuedMedia = null;
                root.startMedia(next);
            }
        }
    }

    property Timer retry: Timer {
        interval: 750
        repeat: true
        running: root.enabled && !root.ready
        onTriggered: root.start()
    }

    property Timer startup: Timer {
        interval: 2500
        running: root.enabled && !root.ready
        onTriggered: root.fallbackNotifications = true
    }
}
