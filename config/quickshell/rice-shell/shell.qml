//@ pragma UseQApplication
//@ pragma DefaultEnv QS_PIPEWIRE_IMMEDIATE_RECONNECT = 1
pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Hyprland
import Quickshell.Networking
import Quickshell.Bluetooth
import Quickshell.Services.UPower
import Quickshell.Services.Pipewire
import "theme"
import "services"
import "bar"
import "island"
import "island/IslandState.js" as IslandState
import "dashboard"
import "launcher"
import "launcher/LauncherSearch.js" as LauncherSearch
import "launcher/UniversalSearch.js" as UniversalSearch
import "overlays"
import "settings"
import "modules/cod29"

ShellRoot {
    id: root
    reloadableId: "riceShellRoot"
    readonly property var desktopBackend: Quickshell.env("RICE_DESKTOP_BACKEND") === "1" ? DesktopBackend : null
    readonly property var riceProfileService: typeof RiceProfiles !== "undefined" ? RiceProfiles : null
    Component.onCompleted: {
        SystemTelemetry.start();
        root.riceProfileService?.start();
        if (root.desktopBackend) {
            Audio.desktopBackend = root.desktopBackend;
            Media.desktopBackend = root.desktopBackend;
            SystemTelemetry.desktopBackend = root.desktopBackend;
            Tokens.desktopBackend = root.desktopBackend;
            root.desktopBackend.start();
        }
    }

    Binding {
        target: root.riceProfileService
        property: "telemetry"
        value: SystemTelemetry
    }
    Binding {
        target: root.riceProfileService
        property: "focusRunning"
        value: presentationState.focusRunning
    }
    readonly property bool effectiveReduceMotion: settingsHost.preferences.reduceMotion
        || root.riceProfileService?.reduceMotion === true

    Connections {
        target: root.desktopBackend
        ignoreUnknownSignals: true
        function onUiAction(action: string): void {
            if (action === "launcher") root.toggleLauncher(null);
        }
    }

    LowBatteryNotice {}
    PinnedImage {}
    DeviceActivities {
        id: devices
        output: Hyprland.focusedMonitor?.name ?? Quickshell.screens[0]?.name ?? ""
        captures: CaptureActivity.active
        quiet: DesktopControls.doNotDisturb || !presentationState.liveActivities
        modalOpen: root.interactiveModal
        readonly property var battery: SystemTelemetry.battery
        percentage: SystemTelemetry.charge
        powerState: !battery.ready || !battery.isPresent || !battery.isLaptopBattery ? ""
            : SystemTelemetry.usingBattery ? "unplugged" : battery.state === UPowerDeviceState.FullyCharged ? "charged"
            : battery.state === UPowerDeviceState.Charging ? "charging" : "connected"
        connected: !Bluetooth.defaultAdapter ? null : Bluetooth.defaultAdapter.devices.values
            .filter(device => device.connected).map(device => ({
                id: device.address, title: device.name || device.deviceName || qsTr("Bluetooth device"),
                audio: /headset|headphones|audio/.test(device.icon || ""),
                level: device.batteryAvailable && Number.isFinite(device.battery) ? Math.round(device.battery * 100) : -1
            }))
    }
    LauncherStore { id: launcherStore }
    PersistentProperties {
        id: retainedTray
        reloadableId: "riceFileTray"
        property string unpinnedJson: "[]"
        onLoaded: {
            FileTray.retention = retainedTray;
            FileTray.exclusions = Qt.binding(() => launcherStore.ready && launcherStore.writable
                ? launcherStore.excludedPaths : ["/"]);
            CaptureResults.exclusions = Qt.binding(() => FileTray.exclusions);
            FileTray.refresh();
        }
    }
    PersistentProperties {
        id: riceAwake
        reloadableId: "riceAwake"
        property string boot: ""
        property double deadline: -1
        onReloaded: DesktopControls.restoreCaffeine(boot, deadline)
    }
    Connections {
        target: DesktopControls
        function onCaffeineDeadlineChanged(): void {
            riceAwake.boot = DesktopControls.caffeineBoot;
            riceAwake.deadline = DesktopControls.caffeineDeadline;
        }
    }
    Binding {
        target: Media
        property: "queueEnabled"
        value: settingsHost.preferences.values.showMediaQueue
    }
    Binding {
        target: DesktopControls
        property: "notificationMutes"
        value: settingsHost.preferences.values.notificationMutes
    }
    Binding {
        target: SessionPrivacy
        property: "replyOpen"
        value: !!notificationLoader.item?.replyOpen
    }
    Connections {
        target: SessionPrivacy
        function onAccessRevoked(): void { notificationLoader.item?.revokeDrafts(); }
    }
    readonly property bool editingReply: SessionPrivacy.replyOpen
    onEditingReplyChanged: {
        if (editingReply) presentationState.acquireHold("notificationCenter", "replyEdit");
        else presentationState.releaseOwner("notificationCenter");
    }
    Connections {
        target: DesktopControls
        function onNotificationMuteRequested(appKey, muted): void {
            const prefs = settingsHost.preferences;
            const next = Object.assign(Object.create(null), prefs.values.notificationMutes);
            if (muted) next[appKey] = true;
            else delete next[appKey];
            if (!prefs.editable || !prefs.validValue("notificationMutes", next)) {
                prefs.issue = qsTr("Cannot update muted apps. Check Settings or unmute an app first.");
                return;
            }
            prefs.propose("notificationMutes", next);
        }
        function onNotificationReplyEditorRequested(notificationId, generation): void {
            const island = root.instanceOnScreen(root.islandInstances, null);
            if (!island || !root.dismissOtherModals(island)) return;
            if (!island.dashboardExpanded || island.dashboardCurrentTab !== "Notifications")
                island.toggleDashboard("Notifications");
            island.openReply(notificationId, generation);
        }
    }

    ShellPresentation {
        id: presentationState
        onEditHome: targetScreen => root.toggleSideDrawer("edit-home", targetScreen)
        onEditDesktopWidgets: targetScreen => root.editDesktopWidgets(targetScreen)
        powerMonitor: SystemTelemetry
        riceProfiles: root.riceProfileService
        preferences: settingsHost.preferences
        focusRunning: liveActivityRegistry.focus?.status === "running" && liveActivityRegistry.focus.phase !== "break"
    }
    // Restore DND values before reconciling the new engine's context.
    property bool dndRestored: false
    Connections {
        target: presentationState.dndRuntime
        function onLoaded(): void {
            const runtime = presentationState.dndRuntime;
            DesktopControls.restoreDnd(runtime.manual, runtime.until, runtime.activeReasons, runtime.overrides);
            runtime.manual = Qt.binding(() => DesktopControls.dndEnabled);
            runtime.until = Qt.binding(() => DesktopControls.dndUntil);
            runtime.activeReasons = Qt.binding(() => DesktopControls.activeDndReasons);
            runtime.overrides = Qt.binding(() => DesktopControls.dndOverrides);
            root.dndRestored = true;
        }
    }
    // Do not reconcile temporary defaults until runtime, focus and preferences
    // have been restored. Otherwise an active override could be lost on reload.
    readonly property int contextDndReasons: dndRestored && liveActivityRegistry.restored
        && settingsHost.preferences.status !== "loading" && presentationState.automaticDndReady
        ? presentationState.automaticDndReasons : -1
    onContextDndReasonsChanged: syncAutomaticDnd()
    function syncAutomaticDnd(): void {
        if (contextDndReasons >= 0) DesktopControls.setAutomaticDnd(contextDndReasons);
    }
    PersistentProperties {
        id: retainedActivities
        reloadableId: "riceLiveActivities"
        property string focusJson: ""
        property string stopwatchJson: ""
        property int completedMinutes: 0
        property string lastWatch: ""
        property string externalJson: ""
        property string recordingKey: ""
        property string recordingMonitor: ""
        property double recordingStartBoot: -1
        property double recordingEndBoot: -1
    }

    LiveActivities {
        id: liveActivityRegistry
        storage: retainedActivities
        outputs: Quickshell.screens.map(screen => screen.name)
        focusedOutput: Hyprland.focusedMonitor?.name ?? ""
        recorder: ScreenRecorder
    }
    readonly property var launcherIndex: LauncherSearch.indexApps(DesktopEntries.applications.values)
    Variants {
        model: Quickshell.screens

        TopEdgeWorkspaceStrip {
            required property var modelData
            targetScreen: modelData
            reducedMotion: root.effectiveReduceMotion
        }
    }

    PersistentProperties {
        id: retainedNotificationHistory
        reloadableId: "riceNotificationHistory"
        property string entriesJson: "[]"
        property string deadlinesJson: "{}"
    }

    Connections {
        target: retainedNotificationHistory
        function onReloaded(): void {
            var entries = [];
            try { entries = JSON.parse(retainedNotificationHistory.entriesJson); }
            catch (error) { console.warn("Discarding invalid retained notification history"); }
            DesktopControls.restoreNotificationHistory(entries);
        }
    }

    Connections {
        target: DesktopControls
        function onNotificationHistoryChanged(): void {
            retainedNotificationHistory.entriesJson = JSON.stringify(DesktopControls.notificationHistory);
        }
    }

    // Lists of active window instances for multi-monitor IPC dispatch
    property list<Island> islandInstances: []
    property list<QtObject> desktopTools: []
    property QtObject widgetEditor: null
    PwNodePeakMonitor {
        id: islandAudioPeak
        node: Audio.sink
        enabled: !presentationState.efficiencyPresentation && Media.isPlaying
            && root.islandInstances.some(island => island?.waveformActive)
    }
    property list<ConnectivityMenu> connectivityMenuInstances: []
    property list<Bar> barInstances: []
    property list<Launcher> launcherInstances: []
    property list<WindowSwitcher> switcherInstances: []
    ClipboardHistory { id: clipboard; reducedMotion: root.effectiveReduceMotion }
    readonly property var launcherClipboard: UniversalSearch.clipboardIndex(clipboard.entries)
    property var launcherEmoji: []
    FileView {
        path: "/usr/share/oh-my-zsh/plugins/emoji/gemoji_db.json"
        printErrors: false
        watchChanges: true
        onFileChanged: reload()
        onLoadFailed: root.launcherEmoji = []
        onLoaded: root.launcherEmoji = UniversalSearch.emojiIndex(text())
    }

    // Expose IPC handler reference and convenience dispatchers for child components
    property alias ipcHandler: riceIpc

    property bool reloadAfterDrag: false
    FileDragSession {
        id: fileDrag
        presentationState: root.presentation
        onBusyChanged: if (!busy && root.reloadAfterDrag) Qt.callLater(root.resumeReload)
    }
    readonly property alias presentation: presentationState
    function resumeReload(): void {
        if (fileDrag.busy || !reloadAfterDrag) return;
        reloadAfterDrag = false;
        ThemeCommandQueue.requestShellReload();
    }
    Connections {
        target: ThemeCommandQueue
        function onReloadRequested(): void {
            if (fileDrag.busy) reloadAfterDrag = true;
            else Quickshell.reload(false);
        }
    }

    // A bar click targets its own monitor; IPC and keyboard shortcuts target focus.
    function instanceOnScreen(instances: var, requestedScreen: var): var {
        var screenName = requestedScreen ? requestedScreen.name
            : (Hyprland.focusedMonitor ? Hyprland.focusedMonitor.name : "");
        return instances.find(inst => inst?.targetScreen?.name === screenName)
            ?? instances.find(inst => !!inst) ?? null;
    }

    function dispatchOsd(icon: string, progress: real, kind: string): void {
        if (!presentationState.allowsOsd(kind)) return;
        var island = instanceOnScreen(islandInstances, null);
        if (island) island.triggerOsd(icon, progress, kind);
    }

    function openConnectivityMenu(type: string, anchorItem: Item, screen: var): void {
        var screenName = screen ? screen.name : "";
        const menu = connectivityMenuInstances.find(inst => inst?.targetScreen?.name === screenName);
        if (menu && dismissOtherModals(menu)) menu.open(type, anchorItem);
    }

    readonly property bool interactiveModal: hasInteractiveModal()
    property int modalGeneration: 0
    function hasInteractiveModal(): bool {
        if (widgetEditor) return true;
        if (barInstances.some(bar => bar?.trayFocused)) return true;
        for (var i = 0; i < islandInstances.length; i++) {
            const island = islandInstances[i];
            if (island?.modalOpen) return true;
        }
        for (var j = 0; j < launcherInstances.length; j++) {
            if (launcherInstances[j]?.visible && !launcherInstances[j].closing) return true;
        }
        if (clipboard.presented || clipboard.busy || clipboard.pastePending
                || switcherInstances.some(switcher => switcher && switcher.visible)) return true;
        return connectivityMenuInstances.some(menu => menu && menu.opened);
    }

    function dismissOtherModals(target: var): bool {
        // A clipboard operation owns the foreground until its transaction settles.
        if (clipboard !== target && (clipboard.busy || clipboard.pastePending)) return false;
        modalGeneration++;
        if (widgetEditor && widgetEditor !== target) widgetEditor.finish(false);
        for (const bar of barInstances) if (bar && bar !== target && bar.trayFocused) bar.releaseTray();
        if (clipboard !== target && clipboard.presented) clipboard.dismiss();
        for (var menu of connectivityMenuInstances) {
            if (menu && menu !== target) menu.close();
        }
        for (var i = 0; i < islandInstances.length; i++) {
            var island = islandInstances[i];
            if (!island) continue;
            if (island !== target) island.dismissDashboard();
            island.collapse();
        }
        for (var j = 0; j < launcherInstances.length; j++) {
            var launcher = launcherInstances[j];
            if (launcher && launcher !== target) launcher.dismiss();
        }
        for (var switcher of switcherInstances) {
            if (switcher && switcher !== target) switcher.dismiss();
        }
        return true;
    }

    function stepWindowSwitcher(direction: int): void {
        var active = switcherInstances.find(switcher => switcher && switcher.visible);
        if (active) {
            active.step(direction);
            return;
        }
        var inst = instanceOnScreen(switcherInstances, null);
        if (!inst) return;
        if (!dismissOtherModals(inst)) return;
        inst.open(direction);
    }

    function commitWindowSwitcher(): void {
        if (switcherSuperLeft.pressed || switcherSuperRight.pressed) return;
        var active = switcherInstances.find(switcher => switcher && switcher.visible);
        if (active) active.accept(active.selectedAddress);
    }

    GlobalShortcut {
        appid: "rice"
        name: "window-switcher-next"
        onPressed: root.stepWindowSwitcher(1)
    }

    GlobalShortcut {
        appid: "rice"
        name: "window-switcher-prev"
        onPressed: root.stepWindowSwitcher(-1)
    }

    GlobalShortcut {
        id: switcherSuperLeft
        appid: "rice"
        name: "window-switcher-super-left"
        onReleased: root.commitWindowSwitcher()
    }

    GlobalShortcut {
        id: switcherSuperRight
        appid: "rice"
        name: "window-switcher-super-right"
        onReleased: root.commitWindowSwitcher()
    }

    function toggleClipboard(screen: var): void {
        if (clipboard.presented) { clipboard.dismiss(); return; }
        if (clipboard.busy || clipboard.pastePending) return;
        if (!dismissOtherModals(clipboard)) return;
        clipboard.showOn(screen || Quickshell.screens.find(screen => screen.name === Hyprland.focusedMonitor?.name) || Quickshell.screens[0]);
    }

    function focusTray(): void {
        const bar = instanceOnScreen(barInstances, null);
        if (bar && dismissOtherModals(bar)) bar.focusTray();
    }
    GlobalShortcut { appid: "rice"; name: "tray"; onPressed: root.focusTray() }
    GlobalShortcut { appid: "rice"; name: "clipboard"; onPressed: root.toggleClipboard(null) }
    GlobalShortcut { appid: "rice"; name: "control-center"; onPressed: root.toggleDashboard("Home", null) }

    function toggleLauncher(screen: var): void {
        var inst = instanceOnScreen(launcherInstances, screen);
        if (!inst) return;
        if (inst.visible && !inst.closing) {
            if (clipboard.busy || clipboard.pastePending) return;
            inst.dismiss();
            return;
        }
        if (!dismissOtherModals(inst)) return;
        inst.toggle();
    }

    property Launcher audioRequester: null
    property int audioSession: -1

    function trackAudio(launcher: Launcher): void {
        if (!Audio.changeBusy) return;
        audioRequester = launcher;
        audioSession = launcher.session;
        launcher.feedback = qsTr("Adjusting audio…");
    }

    function finishLauncherAudio(): void {
        if (!audioRequester || Audio.changeBusy) return;
        launcherFeedback(audioRequester, audioSession, Audio.error || qsTr("Audio updated"));
        audioRequester = null;
    }

    property Launcher brightnessRequester: null
    property int brightnessSession: -1

    function launcherFeedback(launcher: Launcher, session: int, message: string): void {
        if (launcher && launcher.visible && !launcher.closing && launcher.session === session)
            launcher.feedback = message;
    }

    function finishLauncherBrightness(message: string): void {
        launcherFeedback(brightnessRequester, brightnessSession, message);
        brightnessRequester = null;
        brightnessFeedbackTimeout.stop();
    }

    Timer {
        id: brightnessFeedbackTimeout
        interval: 2500
        onTriggered: root.finishLauncherBrightness(DesktopControls.brightnessError || "Could not confirm brightness")
    }

    Process {
        id: launcherVolume
        property Launcher requester: null
        property int session: -1
        property int sinkId: -1
        property real target: -1

        function finish(message: string): void {
            root.launcherFeedback(requester, session, message);
            requester = null;
            volumeTimeout.stop();
        }

        function acknowledge(): void {
            if (requester && !running && Audio.available && Audio.sink.id === sinkId
                    && Math.abs(Audio.volume - target) < 0.005)
                finish("Volume " + Math.round(Audio.volume * 100) + "%");
        }

        function request(launcher: Launcher, percent: real): void {
            if (requester || running) {
                launcher.feedback = "Volume adjustment in progress";
                return;
            }
            requester = launcher;
            session = launcher.session;
            target = percent / 100;
            sinkId = Audio.sink.id;
            launcher.feedback = "Adjusting volume…";
            volumeTimeout.restart();
            exec(["wpctl", "set-volume", "--limit", "1.5", String(sinkId), String(target)]);
        }

        onExited: (code, status) => {
            if (code !== 0 || status !== 0) finish("Could not set volume");
            else Qt.callLater(acknowledge);
        }
    }
    Timer {
        id: volumeTimeout
        interval: 2000
        onTriggered: launcherVolume.finish("Could not confirm volume")
    }

    Process {
        id: copyResult
        property Launcher requester: null
        property int session: -1
        property string expression: ""
        property int historyRevision: -1
        property string value: ""

        function request(launcher: Launcher, result: string, input: string): void {
            if (running || value) {
                launcher.feedback = "Clipboard copy in progress";
                return;
            }
            requester = launcher;
            session = launcher.session;
            historyRevision = launcherStore.calculationRevision;
            expression = input;
            value = result;
            launcher.feedback = "Copying…";
            command = ["wl-copy", "--", result];
            running = true;
            Qt.callLater(checkStart);
        }

        function checkStart(): void {
            if (!running && value) finish(false);
        }

        function finish(success: bool): void {
            if (!value) return;
            if (success && historyRevision === launcherStore.calculationRevision)
                launcherStore.recordCalculation(expression, value);
            root.launcherFeedback(requester, session, success ? "Copied to clipboard" : "Could not copy result");
            requester = null;
            value = "";
            expression = "";
        }
        onExited: (code, status) => finish(code === 0 && status === 0)
        onRunningChanged: if (!running) Qt.callLater(checkStart)
    }

    readonly property bool launcherWifiAvailable: Networking.wifiHardwareEnabled
        && Networking.devices.values.some(device => device.type === DeviceType.Wifi)
        && !Hotspot.active && !Hotspot.busy
    readonly property bool launcherBluetoothAvailable: !!Bluetooth.defaultAdapter
        && Bluetooth.defaultAdapter.state !== BluetoothAdapterState.Blocked
        && Bluetooth.defaultAdapter.state !== BluetoothAdapterState.Enabling
        && Bluetooth.defaultAdapter.state !== BluetoothAdapterState.Disabling

    readonly property var launcherActionStatuses: {
        const output = !Audio.available ? "Output unavailable"
            : Audio.muted ? "Muted" : Math.round(Audio.volume * 100) + "%";
        const backlight = DesktopControls.brightnessPending ? "Adjusting brightness…"
            : DesktopControls.brightnessAvailable
            ? Math.round(DesktopControls.brightnessLevel * 100) + "%" : "Backlight unavailable";
        return {
            "dnd": DesktopControls.doNotDisturb ? "On" : "Off",
            "dndReason": DesktopControls.dndReason,
            "volume-up": output, "volume-down": output, "volume-mute": output,
            "mic-mute": !Audio.micAvailable ? "Microphone unavailable" : Audio.micMuted ? "Muted" : "On",
            "brightness-up": backlight, "brightness-down": backlight,
            "night-light": DesktopControls.nightLightActive ? "On" : "Off",
            "awake": DesktopControls.caffeineActive ? "On" : "Off",
            "volume-mute-on": output, "volume-mute-off": output,
            "mic": Audio.micAvailable ? Math.round(Audio.micVolume * 100) + "%" : "Unavailable",
            "mic-up": Audio.micAvailable ? Math.round(Audio.micVolume * 100) + "%" : "Unavailable",
            "mic-down": Audio.micAvailable ? Math.round(Audio.micVolume * 100) + "%" : "Unavailable",
            "mic-mute-on": Audio.micMuted ? "Muted" : "On", "mic-mute-off": Audio.micMuted ? "Muted" : "On",
            "wifi": Hotspot.active ? "Used by hotspot" : Networking.wifiEnabled ? "On" : "Off",
            "bluetooth": Bluetooth.defaultAdapter?.enabled ? "On" : "Off",
            "hotspot": Hotspot.tileStatus,
            "media-toggle": Media.hasPlayer ? Media.trackTitle : "No active player",
            "media-play": Media.hasPlayer ? Media.trackTitle : "No active player",
            "media-pause": Media.hasPlayer ? Media.trackTitle : "No active player",
            "media-next": Media.hasPlayer ? Media.trackTitle : "No active player",
            "media-prev": Media.hasPlayer ? Media.trackTitle : "No active player",
            "theme-dark": Tokens.mode === "dark" ? "Current" : "",
            "theme-light": Tokens.mode === "light" ? "Current" : "",
            "profile-saver": SystemTelemetry.profile === PowerProfile.PowerSaver ? "Current" : "",
            "profile-balanced": SystemTelemetry.profile === PowerProfile.Balanced ? "Current" : "",
            "profile-performance": SystemTelemetry.profile === PowerProfile.Performance ? "Current" : "",
            "profile-gaming": root.riceProfileService?.activeProfile === "gaming" ? "Current" : "",
            "profile-coding-focus": root.riceProfileService?.activeProfile === "coding-focus" ? "Current" : "",
            "profile-auto": root.riceProfileService?.automatic === true ? "Current" : ""
        };
    }

    function runLauncherAction(launcher: Launcher, action: string, argument: real): void {
        if (!launcher || !launcher.visible || launcher.closing) return;
        if (action.startsWith("settings-")) {
            if (!root.openSettings(action.slice(9), launcher.targetScreen))
                launcher.feedback = "Settings page unavailable";
            return;
        }
        switch (action) {
        case "focus-start": {
            const issue = liveActivityRegistry.startFocus(argument, launcher.targetScreen?.name ?? "");
            if (issue) launcher.feedback = issue;
            else launcher.dismiss();
            break;
        }
        case "dnd":
        case "dnd-on":
        case "dnd-off":
            if (action === "dnd") riceIpc.toggleDnd();
            else DesktopControls.setDndEnabled(action === "dnd-on");
            launcher.feedback = DesktopControls.doNotDisturb
                ? qsTr("Do Not Disturb — %1").arg(DesktopControls.dndStatus) : qsTr("Do Not Disturb off");
            break;
        case "volume-up":
        case "volume-down":
        case "volume-set":
        case "volume-mute":
            if (!Audio.available) {
                launcher.feedback = "Audio output unavailable";
                break;
            }
            if (action === "volume-up") riceIpc.volumeUp();
            else if (action === "volume-down") riceIpc.volumeDown();
            else if (action === "volume-mute") riceIpc.volumeMute();
            else if (Number.isFinite(argument) && argument >= 0 && argument <= 150) {
                launcherVolume.request(launcher, argument);
                break;
            }
            launcher.feedback = "";
            break;
        case "volume-mute-on":
        case "volume-mute-off":
            if (!Audio.available || Audio.changeBusy) { launcher.feedback = "Audio unavailable or busy"; break; }
            if (Audio.muted !== (action === "volume-mute-on")) {
                Audio.requestOutputMute();
                trackAudio(launcher);
            }
            break;
        case "mic-mute":
        case "mic-mute-on":
        case "mic-mute-off":
        case "mic-up":
        case "mic-down":
        case "mic-set":
            if (!Audio.micAvailable || Audio.micBusy) { launcher.feedback = "Microphone unavailable or busy"; break; }
            if (action === "mic-mute" || action === "mic-mute-on" || action === "mic-mute-off") {
                if (action === "mic-mute" || Audio.micMuted !== (action === "mic-mute-on")) Audio.toggleMicMute();
            } else if (action === "mic-set") {
                if (Number.isFinite(argument) && argument >= 0 && argument <= 100) Audio.setMicVolume(argument / 100);
            } else Audio.setMicVolume(Audio.micVolume + (action === "mic-up" ? 0.05 : -0.05));
            trackAudio(launcher);
            break;
        case "media-toggle":
        case "media-play":
        case "media-pause":
        case "media-next":
        case "media-prev":
        case "media-loop":
            if (!Media.hasPlayer) { launcher.feedback = "No active media player"; break; }
            if (action === "media-toggle") Media.togglePlaying();
            else if (action === "media-play" && Media.activePlayer.canPlay && !Media.isPlaying && !Media.nativeAction("play")) Media.activePlayer.play();
            else if (action === "media-pause" && Media.activePlayer.canPause && Media.isPlaying && !Media.nativeAction("pause")) Media.activePlayer.pause();
            else if (action === "media-next") Media.next();
            else if (action === "media-prev") Media.previous();
            else if (action === "media-loop") Media.cycleLoop();
            break;
        case "wifi-on":
        case "wifi-off":
            if (!root.launcherWifiAvailable) { launcher.feedback = "Wi-Fi unavailable or used by hotspot"; break; }
            Networking.wifiEnabled = action === "wifi-on";
            launcher.feedback = "Wi-Fi change requested";
            break;
        case "bluetooth-on":
        case "bluetooth-off":
            if (!root.launcherBluetoothAvailable) { launcher.feedback = "Bluetooth unavailable or busy"; break; }
            if (!root.desktopBackend?.call("bluetooth", ["power", Bluetooth.defaultAdapter.adapterId, action === "bluetooth-on" ? "on" : "off"]))
                Bluetooth.defaultAdapter.enabled = action === "bluetooth-on";
            launcher.feedback = "Bluetooth change requested";
            break;
        case "theme-dark":
        case "theme-light": {
            const mode = action === "theme-dark" ? "dark" : "light";
            if (Tokens.mode === mode) { launcher.feedback = "Theme already active"; break; }
            if (ThemeCommandQueue.requestThemeMode(mode, Tokens.mode))
                launcher.feedback = "Theme change requested";
            else launcher.feedback = "Theme unavailable";
            break;
        }
        case "profile-saver":
        case "profile-balanced":
        case "profile-performance":
            const riceProfile = action === "profile-saver" ? "battery-saver" : action.slice(8);
            if (!root.riceProfileService?.supported(riceProfile)) {
                launcher.feedback = action === "profile-performance"
                    ? "Performance profile unavailable" : "Power profile service is unavailable";
                break;
            }
            root.riceProfileService.select(riceProfile);
            launcher.feedback = "Power profile requested";
            break;
        case "profile-gaming":
        case "profile-coding-focus":
            if (!root.riceProfileService?.supported(action.slice(8))) {
                launcher.feedback = "Rice profile unavailable";
                break;
            }
            root.riceProfileService.select(action.slice(8));
            launcher.feedback = "Rice profile requested";
            break;
        case "profile-auto":
            root.riceProfileService?.setAutomatic(true);
            launcher.feedback = "Automatic Rice profiles enabled";
            break;
        case "session":
            launcher.dismiss();
            root.togglePowerMenu(launcher.targetScreen);
            break;
        case "lock":
            launcher.dismiss();
            utilityDelay.command = [(Quickshell.env("XDG_CONFIG_HOME") || Quickshell.env("HOME") + "/.config")
                                    + "/hypr/scripts/start-rice-shell.sh", "lock"];
            utilityDelay.restart();
            break;
        case "workspace-next":
        case "workspace-prev":
        case "workspace-empty":
        case "scratchpad":
            launcher.dismiss();
            if (Hyprland.usingLua) {
                const dispatcher = action === "scratchpad" ? "hl.dsp.workspace.toggle_special()"
                    : action === "workspace-next" ? 'hl.dsp.focus({ workspace = "m+1" })'
                    : action === "workspace-prev" ? 'hl.dsp.focus({ workspace = "m-1" })'
                    : 'hl.dsp.focus({ workspace = "emptym" })';
                Hyprland.dispatch(dispatcher);
            } else {
                Hyprland.dispatch(action === "scratchpad" ? "togglespecialworkspace"
                    : "workspace " + (action === "workspace-next" ? "m+1" : action === "workspace-prev" ? "m-1" : "emptym"));
            }
            break;
        case "night-light":
        case "night-light-on":
        case "night-light-off":
            if (action === "night-light") DesktopControls.toggleNightLight();
            else DesktopControls.setNightLight(action === "night-light-on");
            break;
        case "awake":
        case "awake-on":
        case "awake-off":
            if (action === "awake") DesktopControls.toggleCaffeine();
            else if (action === "awake-on") DesktopControls.enableCaffeine();
            else DesktopControls.cancelCaffeine();
            break;
        case "brightness-up":
        case "brightness-down":
        case "brightness-set":
            if (action === "brightness-set" && (!Number.isFinite(argument) || argument < 5 || argument > 100)) break;
            if (brightnessRequester || DesktopControls.brightnessPending) {
                launcher.feedback = "Brightness adjustment in progress";
                break;
            }
            if (!DesktopControls.brightnessAvailable) {
                launcher.feedback = DesktopControls.brightnessError || "Backlight unavailable";
                DesktopControls.refreshBrightness(false);
                break;
            }
            brightnessRequester = launcher;
            brightnessSession = launcher.session;
            launcher.feedback = "Adjusting brightness…";
            brightnessFeedbackTimeout.restart();
            DesktopControls.setBrightness(action === "brightness-set" ? argument / 100
                : DesktopControls.brightnessLevel + (action === "brightness-up" ? 0.1 : -0.1));
            break;
        case "open-settings":
            root.openSettings("", launcher.targetScreen);
            break;
        case "system":
        case "power":
        case "notifications":
        case "home":
        case "config":
        case "audio":
        case "wifi":
        case "bluetooth":
        case "hotspot":
            if (!instanceOnScreen(islandInstances, launcher.targetScreen)) {
                launcher.feedback = "Control Center unavailable";
                break;
            }
            launcher.dismiss();
            if (["audio", "wifi", "bluetooth", "hotspot"].includes(action)) root.toggleSideDrawer(action, launcher.targetScreen);
            else root.toggleDashboard(action[0].toUpperCase() + action.slice(1), launcher.targetScreen);
            break;
        case "windows": {
            const switcher = instanceOnScreen(switcherInstances, launcher.targetScreen);
            if (!switcher) {
                launcher.feedback = "Window switcher unavailable";
                break;
            }
            if (!dismissOtherModals(switcher)) break;
            switcher.open(1);
            break;
        }
        case "clipboard":
            root.toggleClipboard(launcher.targetScreen);
            break;
        case "screen-ocr":
        case "screen-qr":
            captureGate.waitFor(launcher, [ThemeCommandQueue.configHome + "/hypr/scripts/screen-ocr.sh",
                action === "screen-qr" ? "qr" : "ocr"]);
            break;
        case "screenshot":
        case "screenshot-full":
        case "wallpaper": {
            const home = Quickshell.env("HOME");
            const command = action === "screenshot" ? [home + "/.config/hypr/scripts/screenshot-region.sh"]
                : action === "screenshot-full" ? [home + "/.config/hypr/scripts/screenshot-region.sh", "full"]
                : root.wallpaperPickerCommand(launcher.targetScreen);
            if (action !== "wallpaper") {
                captureGate.waitFor(launcher, command);
                break;
            }
            launcher.dismiss();
            utilityDelay.command = command;
            utilityDelay.restart();
            break;
        }
        case "clear-recents":
        case "clear-calculations":
            if (!launcherStore.ready || !launcherStore.writable) { launcher.feedback = "History unavailable"; break; }
            launcherStore.clearHistory(action === "clear-calculations");
            launcher.feedback = "History clear requested";
            break;
        case "clear-notifications":
            DesktopControls.clearNotificationHistory();
            launcher.feedback = "Notification history cleared";
            break;
        case "regenerate-theme":
            ThemeCommandQueue.regenerateTheme();
            launcher.feedback = "Palette regeneration requested";
            break;
        case "reload-hyprland":
            ThemeCommandQueue.reloadHyprland();
            launcher.feedback = "Hyprland reload requested";
            break;
        case "reload":
            launcher.dismiss();
            riceIpc.islandNotify("Rice Shell", "Shell reload requested");
            riceIpc.reloadShell();
            break;
        }
    }

    // The launcher unmaps its surface. The Island stays mapped until the Dashboard morph settles.
    QtObject {
        id: captureGate
        property QtObject source: null
        property var queuedCommand: null
        property int generation: 0
        readonly property bool hidden: !!source && (queuedCommand ? !source.visible : !source.dashboardShowing)
        readonly property bool reopened: !!source && (queuedCommand
            ? source.visible && !source.closing : source.dashboardExpanded)
        onReopenedChanged: if (reopened) source = null
        onHiddenChanged: if (hidden) Qt.callLater(finish)

        function waitFor(panel, argv): void {
            if (source) return;
            generation = root.modalGeneration;
            queuedCommand = argv;
            if (argv) panel.dismiss();
            else panel.dismissDashboard();
            source = panel;
        }

        function finish(): void {
            if (!hidden) return;
            const command = queuedCommand;
            source = null;
            if (root.interactiveModal || root.modalGeneration !== generation) return;
            if (command) Quickshell.execDetached(command);
            else if (ScreenRecorder.statusKnown && !ScreenRecorder.pending && !ScreenRecorder.recording)
                ScreenRecorder.toggle();
        }
    }

    Timer {
        id: utilityDelay
        property var command: []
        interval: 130
        onTriggered: Quickshell.execDetached(command)
    }

    function openSettings(route: string, screen): bool {
        return settingsHost.open(route, screen || Quickshell.screens.find(candidate =>
            candidate.name === (Hyprland.focusedMonitor ? Hyprland.focusedMonitor.name : "")));
    }

    function wallpaperPickerCommand(screen): var {
        const output = screen?.name || Hyprland.focusedMonitor?.name || "";
        return ["bash", ThemeCommandQueue.configHome + "/hypr/scripts/start-rice-shell.sh", "wallpaper", output];
    }

    SettingsHost {
        id: settingsHost
        launcherState: launcherStore
        shellPresentation: presentationState
        claimFocus: () => root.dismissOtherModals(null)
        canOpen: !clipboard.busy && !clipboard.pastePending && !root.interactiveModal
        ownerGeneration: root.modalGeneration
        onOpenWallpaper: screen => {
            utilityDelay.command = root.wallpaperPickerCommand(screen);
            utilityDelay.restart();
        }
    }

    Binding {
        target: Tokens
        property: "reduceMotion"
        value: settingsHost.preferences.reduceMotion
            || root.riceProfileService?.reduceMotion === true
    }

    function toggleDashboard(tab: string, screen: var): void {
        var inst = instanceOnScreen(islandInstances, screen);
        if (!inst) return;
        var targetTab = IslandState.normalizeDashboardTab(tab || presentationState.dashboardTab);
        if (tab && targetTab !== tab)
            console.warn("Unknown Dashboard tab '" + tab + "'; opening Home");
        if (inst.dashboardExpanded && inst.dashboardCurrentTab === targetTab) {
            if (clipboard.busy || clipboard.pastePending) return;
            inst.toggleDashboard(targetTab);
            return;
        }
        if (!dismissOtherModals(inst)) return;
        inst.toggleDashboard(targetTab);
    }

    function togglePowerMenu(screen: var): void {
        const island = instanceOnScreen(islandInstances, screen);
        if (!island || clipboard.busy || clipboard.pastePending) return;
        if (island.powerMenu.opened) island.powerMenu.dismissMenu();
        else if (dismissOtherModals(null)) island.powerMenu.showMenu();
    }

    function toggleSideDrawer(type: string, screen: var): void {
        var inst = instanceOnScreen(islandInstances, screen);
        if (!inst) return;
        var drawer = IslandState.normalizeSideDrawer(type);
        if (!drawer) {
            console.warn("Ignoring unknown side drawer: " + type);
            return;
        }
        if (drawer === "media-queue" && !Media.queueEnabled) return;
        if (drawer === "file-tray" && !FileTray.trayEnabled) return;
        if (drawer === "edit-home" && !presentationState.allowHomeLayout) return;
        if (!dismissOtherModals(inst)) return;
        inst.toggleSideDrawer(drawer);
    }

    function editDesktopWidgets(screen): bool {
        const widgets = instanceOnScreen(desktopTools, screen)?.widgets;
        if (!widgets || widgetEditor || presentationState.settingsPickerOpen || !dismissOtherModals(widgets)) return false;
        if (!widgets.begin()) return false;
        widgetEditor = widgets;
        return true;
    }

    // Public IPC Handler for the rice desktop shell
    IpcHandler {
        id: riceIpc
        target: "rice"
        readonly property bool windowSwitcherShortcuts: true
        readonly property bool clipboardShortcut: true

        readonly property string status: "ok"
        readonly property string version: "1.0.0"
        readonly property string shell: "quickshell-rice"
        readonly property string themeMode: Tokens.mode
        readonly property int screenCount: Quickshell.screens.length

        function focusTray(): void { root.focusTray(); }
        function focusDock(): bool {
            const dock = root.instanceOnScreen(root.desktopTools, null)?.dock;
            return !!dock && !root.interactiveModal && dock.focusDock();
        }
        function editDesktopWidgets(): bool { return root.editDesktopWidgets(null); }
        function captureResult(payload: string): string { return CaptureResults.receive(payload); }
        function toggleRecording(mode: string, audio: string): void {
            ScreenRecorder.toggle(mode, audio);
        }
        function stopwatchSplit(label: string): bool { return liveActivityRegistry.split(label); }
        function activityStart(payload: string): string { return liveActivityRegistry.external("start", payload); }
        function activityUpdate(payload: string): string { return liveActivityRegistry.external("update", payload); }
        function activityEnd(payload: string): string { return liveActivityRegistry.external("end", payload); }
        function activityList(): string { return liveActivityRegistry.list(); }

        function desktopState(): string {
            return JSON.stringify({
                dnd: DesktopControls.doNotDisturb,
                dndReason: DesktopControls.dndReason,
                night: DesktopControls.nightLightActive,
                awake: DesktopControls.caffeineActive,
                lastSummary: DesktopControls.lastSummary,
                alerts: islandInstances.map(i => i.activeAlert ? i.activeAlert.summary || "" : "")
            });
        }

        function toggleDnd(): void { DesktopControls.setDndEnabled(!DesktopControls.doNotDisturb); }
        function enableTimedDnd(minutes: int): void { DesktopControls.enableTimedDnd(minutes); }
        function toggleNightLight(): void { DesktopControls.toggleNightLight(); }
        function toggleCaffeine(): void { DesktopControls.toggleCaffeine(); }
        function reloadShell(): void { ThemeCommandQueue.requestShellReload(); }

        function health(): void {
            console.log("rice health: status=" + status + " screens=" + screenCount + " mode=" + themeMode);
        }

        function islandToggle(): void {
            if (clipboard.busy || clipboard.pastePending) return;
            var island = root.instanceOnScreen(islandInstances, null);
            if (!island) return;
            if (island.dashboardExpanded) island.dismissDashboard();
            else if (island.pinnedModalOpen) island.collapse();
            else if (island.hasMedia && root.dismissOtherModals(island))
                island.pinActivity("media");
            else if (!island.hasMedia) root.toggleDashboard("Home", island.targetScreen);
        }

        function islandOsd(icon: string, progress: real): void {
            root.dispatchOsd(icon, progress, "volume");
        }

        function islandNotify(summary: string, body: string): bool {
            if (summary.length > 512 || body.length > 4096) return false;
            var island = root.instanceOnScreen(islandInstances, null);
            if (island) island.triggerNotification(summary, body, "", "");
            return !!island;
        }

        function islandNotification(notificationId: int, summary: string, body: string,
                                     appName: string, appIcon: string, actionsJson: string): bool {
            var island = islandInstances.find(instance => instance?.hasNotification(notificationId))
                ?? root.instanceOnScreen(islandInstances, null);
            if (actionsJson.length > 16384 || summary.length > 512 || body.length > 4096
                    || appName.length > 256 || appIcon.length > 1024) return false;
            let actions;
            try { actions = JSON.parse(actionsJson); } catch (_) { return false; }
            if (!Array.isArray(actions) || actions.length > 16 || actions.some(a =>
                typeof a?.id !== "string" || a.id.length > 256
                || typeof a?.text !== "string" || a.text.length > 256)) return false;
            if (island) island.triggerNotification(summary, body, appName, appIcon,
                notificationId, actions);
            return !!island;
        }

        function toggleLauncher(): void {
            root.toggleLauncher(null);
        }

        function toggleEmoji(): void {
            const launcher = root.instanceOnScreen(root.launcherInstances, null);
            if (!launcher || clipboard.busy || clipboard.pastePending) return;
            if (launcher.visible && !launcher.closing && launcher.activeRequest.scope === "emoji") {
                launcher.dismiss();
                return;
            }
            if (!root.dismissOtherModals(launcher)) return;
            if (!launcher.visible || launcher.closing) launcher.toggle();
            launcher.selectMode("emoji: ");
            if (!launcher.searchSources.enabled("emoji"))
                launcher.feedback = qsTr("Enable Emoji in Launcher settings.");
            else if (!root.launcherEmoji.length)
                launcher.feedback = qsTr("Emoji data is unavailable.");
        }

        function stepWindowSwitcher(direction: int): void {
            root.stepWindowSwitcher(direction);
        }

        function cancelWindowSwitcher(): bool {
            var active = root.switcherInstances.find(switcher => switcher && switcher.visible);
            if (!active) return false;
            active.dismiss();
            return true;
        }

        function toggleDashboard(tab: string): void {
            root.toggleDashboard(tab, null);
        }

        function dismissDashboard(): void {
            if (clipboard.busy || clipboard.pastePending) return;
            for (var i = 0; i < islandInstances.length; i++) {
                if (islandInstances[i]) islandInstances[i].dismissDashboard();
            }
        }

        function toggleSideDrawer(type: string): void {
            root.toggleSideDrawer(type || "wifi", null);
        }

        function toggleNotifications(): void {
            root.toggleDashboard("Notifications", null);
        }

        function openSettings(route: string): bool {
            return root.openSettings(route, null);
        }

        function toggleSession(): void {
            toggleDashboard("Config");
        }

        function togglePowerMenu(): void {
            root.togglePowerMenu(null);
        }

        function volumeUp(): void {
            Audio.volumeUp(0.05);
        }

        function volumeDown(): void {
            Audio.volumeDown(0.05);
        }

        function volumeMute(): void {
            Audio.toggleMute();
        }

        function brightnessChanged(): void {
            DesktopControls.refreshBrightness(true);
        }
    }

    Variants {
        model: presentationState.showDock || presentationState.showDesktopWidgets ? Quickshell.screens : []
        delegate: Component {
            Scope {
                id: tools
                required property var modelData
                readonly property var targetScreen: modelData
                readonly property alias widgets: widgetLoader.item
                readonly property alias dock: dockLoader.item
                Component.onCompleted: root.desktopTools.push(tools)
                Component.onDestruction: {
                    const index = root.desktopTools.indexOf(tools);
                    if (index >= 0) root.desktopTools.splice(index, 1);
                }
                Loader {
                    id: widgetLoader
                    active: presentationState.showDesktopWidgets
                    source: active ? "widgets/WidgetHost.qml" : ""
                    onLoaded: {
                        item.targetScreen = tools.targetScreen;
                        item.preferences = settingsHost.preferences;
                        item.focusActivity = Qt.binding(() => liveActivityRegistry.focusActivity);
                        item.dialogOpen = Qt.binding(() => presentationState.settingsPickerOpen);
                        item.finished.connect(() => {
                            if (root.widgetEditor === widgetLoader.item) root.widgetEditor = null;
                        });
                    }
                }
                Loader {
                    id: dockLoader
                    active: presentationState.showDock
                    Component.onCompleted: setSource("dock/Dock.qml", {targetScreen:tools.targetScreen, store:launcherStore})
                    onLoaded: {
                        item.obstructed = Qt.binding(() => root.interactiveModal || presentationState.settingsPickerOpen);
                        item.reduceMotion = Qt.binding(() => root.effectiveReduceMotion);
                    }
                }
            }
        }
    }

    // Top Bar instantiated across all active Wayland monitors
    Variants {
        model: Quickshell.screens

        delegate: Component {
            Bar {
                id: screenBar
                required property var modelData
                Component.onCompleted: root.barInstances.push(screenBar)
                Component.onDestruction: {
                    const index = root.barInstances.indexOf(screenBar);
                    if (index >= 0) root.barInstances.splice(index, 1);
                }
                targetScreen: modelData
                presentation: presentationState
                reduceMotion: root.effectiveReduceMotion
                connectivityMenuPage: {
                    const menu = root.connectivityMenuInstances.find(candidate =>
                        candidate?.targetScreen === modelData);
                    return menu?.opened ? menu.page : "";
                }

                onRequestLauncher: () => {
                    root.toggleLauncher(modelData);
                }

                onRequestDashboard: (tab) => {
                    root.toggleDashboard(tab, modelData);
                }

                onRequestSideDrawer: (type) => {
                    root.toggleSideDrawer(type, modelData);
                }

                onTrayMenuOpenChanged: {
                    if (trayMenuOpen && !root.dismissOtherModals(screenBar)) screenBar.releaseTray();
                }
                onRequestSettings: route => root.openSettings(route, modelData)
                onRequestConnectivityMenu: (type, anchorItem) => {
                    root.openConnectivityMenu(type, anchorItem, modelData);
                }

            }
        }
    }

    Variants {
        model: Quickshell.screens

        delegate: Component {
            ConnectivityMenu {
                id: screenConnectivityMenu
                desktopBackend: root.desktopBackend
                required property var modelData
                targetScreen: modelData

                onSettingsRequested: (route) => root.openSettings(route, modelData)

                Component.onCompleted: root.connectivityMenuInstances.push(screenConnectivityMenu)
                Component.onDestruction: {
                    var index = root.connectivityMenuInstances.indexOf(screenConnectivityMenu);
                    if (index >= 0) root.connectivityMenuInstances.splice(index, 1);
                }
            }
        }
    }

    // Dynamic Island overlay instantiated on all active monitors
    Variants {
        model: Quickshell.screens

        delegate: Component {
            Island {
                id: screenIsland
                desktopBackend: root.desktopBackend
                required property var modelData
                targetScreen: modelData
                reduceMotion: root.effectiveReduceMotion
                efficiencyPresentation: presentationState.efficiencyPresentation
                audioPeak: islandAudioPeak.enabled ? islandAudioPeak.peak : 0
                showMediaPreview: presentationState.showMediaPreview
                shellPresentation: presentationState
                dragSession: fileDrag
                dragEnabled: FileTray.trayEnabled && !!Quickshell.env("WAYLAND_DISPLAY") && Quickshell.env("RICE_NATIVE_FILE_DRAG") !== "0"
                notificationController: notificationLoader.item
                islandDate: root.instanceOnScreen(root.barInstances, modelData)?.islandDate ?? new Date()
                playerIcon: {
                    const id = shelfEnabled && hasMedia ? Media.activePlayer?.desktopEntry : "";
                    const icon = id ? DesktopEntries.byId(id)?.icon : "";
                    return icon ? Quickshell.iconPath(icon, true) : "";
                }
                onRequestFileTray: root.toggleSideDrawer("file-tray", modelData)
                onRequestCaptures: root.toggleSideDrawer("capture-results", modelData)
                onRequestRecording: captureGate.waitFor(screenIsland, null)
                completedMinutes: liveActivityRegistry.completedMinutes
                lastWatch: liveActivityRegistry.storageError || liveActivityRegistry.lastWatch
                activities: liveActivityRegistry.activities.concat(
                    devices.privacy.map(row => Object.assign({}, row, { monitor: modelData.name })),
                    devices.notice || [])
                liveActivities: presentationState.liveActivities
                showFocusActivity: presentationState.showFocusActivity
                showExternalActivities: presentationState.showExternalActivities
                suppressBanners: root.interactiveModal
                powerMenu.windowCount: screenIsland.powerMenu.opened ? Hyprland.toplevels.values.length : -1
                powerMenu.restoreEnabled: settingsHost.preferences.values.automaticSessionRestore === true
                powerMenu.restoreReady: settingsHost.preferences.status === "ok" && !settingsHost.preferences.busy
                powerMenu.onActionFailed: message => {
                    if (root.dismissOtherModals(null)) screenIsland.powerMenu.showMenu(message);
                }
                onRequestPin: screenIsland.pinAllowed = root.dismissOtherModals(screenIsland)
                onActivityControl: (key, action) => liveActivityRegistry.control(key, action)
                onBrowseMediaRequested: {
                    const launcher = root.instanceOnScreen(root.launcherInstances, modelData);
                    if (launcher && root.dismissOtherModals(launcher)) {
                        if (!launcher.visible || launcher.closing) launcher.toggle();
                        launcher.searchText = "";
                        launcher.selectCategory("Multimedia");
                    }
                }
                onStopwatchStartRequested: {
                    screenIsland.focusStartError = liveActivityRegistry.startStopwatch(modelData.name);
                }
                onFocusStartRequested: (minutes, isBreak) => {
                    screenIsland.focusStartError = liveActivityRegistry.startFocus(minutes, modelData.name, isBreak);
                }
                onRequestSettings: root.openSettings("appearance", modelData)
                onRequestPowerMenu: root.togglePowerMenu(modelData)

                onRequestDashboard: (tab) => {
                    root.toggleDashboard(tab, modelData);
                }

                Component.onCompleted: {
                    root.islandInstances.push(screenIsland);
                }
                Component.onDestruction: {
                    var idx = root.islandInstances.indexOf(screenIsland);
                    if (idx >= 0) root.islandInstances.splice(idx, 1);
                }
            }
        }
    }

    // Application Search Launcher instantiated on all active monitors
    Variants {
        model: Quickshell.screens

        delegate: Component {
            Launcher {
                id: screenLauncher
                required property var modelData
                targetScreen: modelData
                store: launcherStore
                clipboardAvailable: clipboard.database.length > 0
                clipboardIndex: clipboard.fresh ? root.launcherClipboard : []
                emojiIndex: root.launcherEmoji
                onSettingRequested: route => root.openSettings(route, screenLauncher.targetScreen)
                reduceMotion: root.effectiveReduceMotion
                sharedIndex: root.launcherIndex
                actionStatuses: root.launcherActionStatuses
                actionAvailability: ({
                    "volume-up": Audio.available, "volume-down": Audio.available,
                    "volume-mute": Audio.available, "mic-mute": Audio.micAvailable,
                    "brightness-up": DesktopControls.brightnessAvailable,
                    "brightness-down": DesktopControls.brightnessAvailable,
                    "volume-mute-on": Audio.available && !Audio.changeBusy,
                    "volume-mute-off": Audio.available && !Audio.changeBusy,
                    "mic-mute-on": Audio.micAvailable && !Audio.micBusy,
                    "mic-mute-off": Audio.micAvailable && !Audio.micBusy,
                    "mic-up": Audio.micAvailable && !Audio.micBusy,
                    "mic-down": Audio.micAvailable && !Audio.micBusy,
                    "media-toggle": Media.canToggle, "media-play": !!Media.activePlayer?.canPlay,
                    "media-pause": !!Media.activePlayer?.canPause,
                    "media-next": Media.canNext, "media-prev": Media.canPrev,
                    "media-loop": !!Media.activePlayer?.loopSupported,
                    "wifi-on": root.launcherWifiAvailable, "wifi-off": root.launcherWifiAvailable,
                    "bluetooth-on": root.launcherBluetoothAvailable, "bluetooth-off": root.launcherBluetoothAvailable,
                    "theme-dark": Tokens.isValid, "theme-light": Tokens.isValid,
                    "profile-saver": SystemTelemetry.profile >= 0,
                    "profile-balanced": SystemTelemetry.profile >= 0,
                    "profile-performance": SystemTelemetry.profile >= 0 && SystemTelemetry.hasPerformanceProfile,
                    "profile-gaming": root.riceProfileService?.supported("gaming") === true,
                    "profile-coding-focus": root.riceProfileService?.supported("coding-focus") === true,
                    "profile-auto": root.riceProfileService?.available === true,
                    "clear-recents": launcherStore.ready && launcherStore.writable && launcherStore.savedRecents.length > 0,
                    "clear-calculations": launcherStore.ready && launcherStore.writable && launcherStore.savedCalculations.length > 0,
                    "clear-notifications": DesktopControls.notificationHistory.length > 0
                })
                onActionsModeChanged: {
                    if (actionsMode && !DesktopControls.brightnessAvailable)
                        DesktopControls.refreshBrightness(false);
                }
                onQuickActionRequested: (action, argument) => root.runLauncherAction(screenLauncher, action, argument)
                onCopyResultRequested: (result, expression) => copyResult.request(screenLauncher, result, expression)

                Component.onCompleted: {
                    root.launcherInstances.push(screenLauncher);
                }
                Component.onDestruction: {
                    var idx = root.launcherInstances.indexOf(screenLauncher);
                    if (idx >= 0) root.launcherInstances.splice(idx, 1);
                }
            }
        }
    }

    Variants {
        model: Quickshell.screens

        delegate: Component {
            WindowSwitcher {
                id: switcher
                required property ShellScreen modelData
                targetScreen: modelData
                reducedMotion: root.effectiveReduceMotion

                Component.onCompleted: root.switcherInstances.push(switcher)
                Component.onDestruction: {
                    var idx = root.switcherInstances.indexOf(switcher);
                    if (idx >= 0) root.switcherInstances.splice(idx, 1);
                }
            }
        }
    }

    Connections {
        target: Audio
        function onChangeBusyChanged(): void {
            if (!Audio.changeBusy) Qt.callLater(root.finishLauncherAudio);
        }
        function onVolumeChanged(): void { launcherVolume.acknowledge(); }
        function onMicMuteChangedByBackend(muted: bool): void {
            root.dispatchOsd(muted ? "󰍭" : "󰍬", muted ? 0 : 1, "microphone");
        }
        function onOsdRequested(icon: string, progress: real): void {
            root.dispatchOsd(icon, progress, "volume");
        }
    }

    Connections {
        target: DesktopControls
        function onErrorOccurred(message: string): void {
            if (message === "Failed to set brightness" && root.brightnessRequester)
                root.finishLauncherBrightness(message);
            riceIpc.islandNotify("Control Center", message);
        }
        function onBrightnessRefreshed(level: real, showOsd: bool): void {
            if (root.brightnessRequester && !DesktopControls.brightnessPending)
                root.finishLauncherBrightness("Brightness: " + Math.round(level * 100) + "%");
            if (showOsd) root.dispatchOsd("󰃠", level, "brightness");
        }
    }

    // Receive desktop notifications and apply the shared DND state.
    Loader {
        id: notificationLoader
        active: Quickshell.env("ENABLE_NOTIFICATIONS") !== "0"
        Component.onCompleted: setSource("overlays/Notifications.qml", {desktopBackend: root.desktopBackend})
        onLoaded: {
            item.expiryState = retainedNotificationHistory;
            item.dashboardOpen = Qt.binding(() => root.islandInstances.some(i => i?.dashboardExpanded));
            item.safeToPresent = Qt.binding(() => SessionPrivacy.safeToPresent);
            item.notificationReceived.connect(riceIpc.islandNotification);
            item.notificationRetired.connect(notificationId => {
                for (const island of root.islandInstances) island?.retireNotification(notificationId);
            });
        }
    }
}
