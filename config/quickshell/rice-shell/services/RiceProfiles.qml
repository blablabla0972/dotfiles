pragma Singleton
pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Hyprland
import Quickshell.Services.UPower

Scope {
    id: root

    property var telemetry: null
    property bool focusRunning: false
    readonly property string manualProfile: retained.manualProfile
    readonly property string automaticContext: retained.context
    property string activeProfile: "balanced"
    property string windowClass: ""
    property string pendingProfile: ""
    property string operation: ""
    property string verifiedNative: ""
    property bool verified: false
    property var queued: null
    property string error: ""
    property bool started: false

    readonly property bool available: (telemetry?.profile ?? -1) >= 0
    readonly property bool performanceAvailable: telemetry?.hasPerformanceProfile === true
    readonly property bool automatic: retained.automatic
    readonly property bool efficiencyPresentation: activeProfile === "battery-saver"
    readonly property bool reduceMotion: activeProfile === "battery-saver" || activeProfile === "coding-focus"
    readonly property string profileScript: Quickshell.env("RICE_PROFILE_SCRIPT")
        || Quickshell.shellDir + "/../../hypr/scripts/rice-profile.sh"
    readonly property string status: automatic
        ? qsTr("Automatic · %1").arg(title(activeProfile))
        : qsTr("Manual · %1").arg(title(activeProfile))
    readonly property var profiles: [
        { id: "balanced", title: qsTr("Balanced"), icon: "󰾅",
            detail: qsTr("Everyday responsiveness with balanced power use.") },
        { id: "performance", title: qsTr("Performance"), icon: "󱐋",
            detail: qsTr("Maximum speed for demanding work.") },
        { id: "battery-saver", title: qsTr("Battery Saver"), icon: "󰌪",
            detail: qsTr("Lower power use and lighter presentation effects.") },
        { id: "gaming", title: qsTr("Gaming"), icon: "󰊗",
            detail: qsTr("Performance power while a game is focused.") },
        { id: "coding-focus", title: qsTr("Coding / Focus"), icon: "󰆍",
            detail: qsTr("Steady power and quiet presentation for focused work.") }
    ]

    PersistentProperties {
        id: retained
        reloadableId: "riceProfiles"
        property string manualProfile: ""
        property string context: ""
        property bool automatic: true
    }

    function title(profile: string): string {
        const entry = profiles.find(item => item.id === profile);
        return entry?.title ?? qsTr("Balanced");
    }

    function valid(profile: string): bool {
        return profiles.some(item => item.id === profile);
    }

    function supported(profile: string): bool {
        return valid(profile) && available && (profile !== "performance" && profile !== "gaming"
            || performanceAvailable);
    }

    function nativeName(profile: string): string {
        if (profile === "battery-saver") return "power-saver";
        if (profile === "performance" || profile === "gaming") return "performance";
        return "balanced";
    }

    function nativeEnum(profile: string): int {
        const name = nativeName(profile);
        return name === "power-saver" ? PowerProfile.PowerSaver
            : name === "performance" ? PowerProfile.Performance : PowerProfile.Balanced;
    }

    function nativeValue(name: string): int {
        return name === "power-saver" ? PowerProfile.PowerSaver
            : name === "performance" ? PowerProfile.Performance
            : name === "balanced" ? PowerProfile.Balanced : -1;
    }

    function fromNative(value: int): string {
        return value === PowerProfile.PowerSaver ? "battery-saver"
            : value === PowerProfile.Performance ? "performance" : "balanced";
    }

    function select(profile: string): void {
        if (!supported(profile)) {
            error = qsTr("This profile is unavailable on this device.");
            return;
        }
        request("manual", profile);
    }

    function setAutomatic(value: bool): void {
        if (!value) {
            select(activeProfile);
            return;
        }
        if (pendingProfile) {
            queued = { action: "auto", profile: "" };
            return;
        }
        retained.automatic = true;
        error = "";
        schedule();
    }

    function cycle(): void {
        if (!available) return;
        const choices = ["battery-saver", "balanced"];
        if (performanceAvailable) choices.push("performance");
        const index = choices.indexOf(nativeName(activeProfile) === "power-saver" ? "battery-saver"
            : nativeName(activeProfile) === "performance" ? "performance" : "balanced");
        for (let offset = 1; offset <= choices.length; offset++) {
            const candidate = choices[(index + offset + choices.length) % choices.length];
            if (supported(candidate)) { select(candidate); return; }
        }
    }

    function schedule(): void {
        if (started) refreshTimer.restart();
    }

    function contextFor(window): string {
        const raw = String(window?.class ?? window?.initialClass ?? window?.appId ?? "").toLowerCase();
        if (telemetry?.usingBattery && telemetry.charge > 0 && telemetry.charge <= 20)
            return "battery-saver";
        if (/(^|[^a-z0-9])(steam_app|gamescope|lutris|heroic|proton|wine|minecraft|cs2|dota|valorant|league)([^a-z0-9]|$)/.test(raw))
            return "gaming";
        if (root.focusRunning || /(^|[^a-z0-9])(code|codium|vscodium|zed|emacs|neovim|nvim|vim|jetbrains|pycharm|android-studio|codex|texteditor)([^a-z0-9]|$)/.test(raw))
            return "coding-focus";
        return "";
    }

    function start(): void {
        if (started) return;
        started = true;
        syncProfile();
        schedule();
    }

    function syncProfile(): void {
        if (!available) return;
        if (pendingProfile) {
            const target = operation === "restore" ? nativeValue(verifiedNative) : nativeEnum(pendingProfile);
            if (verified && target >= 0 && telemetry.profile === target) finish(true);
            return;
        }
        const selected = automaticContext || manualProfile;
        if (valid(selected) && nativeEnum(selected) === telemetry.profile) {
            activeProfile = selected;
        } else {
            activeProfile = fromNative(telemetry.profile);
            retained.manualProfile = activeProfile;
            retained.context = "";
        }
    }

    function evaluate(window): void {
        if (!automatic || !available || operation === "manual" || queued?.action === "manual") return;
        const context = contextFor(window);
        request("set", supported(context) ? context : "");
    }

    function request(action: string, profile: string): void {
        if (pendingProfile) {
            queued = { action: action, profile: profile };
            return;
        }
        if (action === "auto") {
            setAutomatic(true);
            return;
        }
        if (action === "set") {
            if (profile === automaticContext) return;
            if (!profile) {
                action = "restore";
                profile = manualProfile;
            }
        }
        if (!supported(profile)) return;
        error = "";
        operation = action;
        pendingProfile = profile;
        verifiedNative = "";
        writer.command = ["timeout", "-k", "1s", "27s", profileScript, action].concat(action === "restore" ? [] : [profile]);
        writer.running = true;
    }

    function finish(success: bool): void {
        pendingTimer.stop();
        if (success) {
            if (operation === "manual") {
                retained.manualProfile = pendingProfile;
                retained.automatic = false;
            }
            retained.context = operation === "set" ? pendingProfile : "";
            activeProfile = operation === "restore"
                ? (valid(manualProfile) && nativeEnum(manualProfile) === nativeValue(verifiedNative)
                    ? manualProfile : fromNative(nativeValue(verifiedNative)))
                : pendingProfile;
            if (operation === "restore") retained.manualProfile = activeProfile;
        } else {
            error = qsTr("Could not change the power profile.");
        }
        verified = false;
        operation = "";
        pendingProfile = "";
        if (!success) syncProfile();
        const next = queued;
        queued = null;
        if (next) request(next.action, next.profile);
    }

    onTelemetryChanged: syncProfile()

    Timer {
        id: refreshTimer
        interval: 240
        repeat: false
        onTriggered: {
            if (activeWindow.running) return;
            activeWindow.running = true;
        }
    }

    Timer {
        id: pendingTimer
        interval: 5000
        onTriggered: root.finish(false)
    }

    Process {
        id: writer
        stdout: StdioCollector { id: result }
        onExited: function(code) {
            if (!root.pendingProfile || !root.operation) return;
            root.verifiedNative = result.text.trim();
            if (code || root.nativeValue(root.verifiedNative) < 0
                    || (root.operation !== "restore" && root.verifiedNative !== root.nativeName(root.pendingProfile))) {
                root.finish(false);
                return;
            }
            root.verified = true;
            pendingTimer.restart();
            root.syncProfile();
        }
    }

    Process {
        id: activeWindow
        command: ["timeout", "1s", "hyprctl", "-j", "activewindow"]
        stdout: StdioCollector { id: activeWindowOutput }
        onExited: function(code) {
            if (code) {
                root.windowClass = "";
                root.error = qsTr("Could not inspect the focused window.");
                return;
            }
            let window = {};
            try { window = JSON.parse(activeWindowOutput.text); } catch (error) { }
            root.windowClass = window.class || window.initialClass || window.appId || "";
            root.evaluate(window);
        }
    }

    Connections {
        target: Hyprland
        function onRawEvent(event): void {
            if (["activewindowv2", "workspace", "focusedmon", "configreloaded"].includes(event.name))
                root.schedule();
        }
    }
    Connections {
        target: root.telemetry
        ignoreUnknownSignals: true
        function onUsingBatteryChanged(): void { root.schedule(); }
        function onChargeChanged(): void { root.schedule(); }
        function onPowerChanged(): void { root.schedule(); }
        function onProfileMonitoredChanged(): void { root.schedule(); }
        function onProfileChanged(): void { root.syncProfile(); }
    }
    Connections {
        target: root
        function onFocusRunningChanged(): void { root.schedule(); }
    }
}
