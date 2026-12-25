pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import QtQuick.Shapes
import QtQuick.Effects
import QtQuick.Templates as T
import Quickshell
import Quickshell.Hyprland
import Quickshell.Wayland
import "../theme"
import "../services"
import "../dashboard"
import "../dashboard/material" as DashboardMaterial
import "IslandState.js" as IslandState
import "../services/ActivityState.js" as Activities

PanelWindow {
    id: islandWindow
    property var desktopBackend: null

    required property ShellScreen targetScreen
    property alias powerMenu: sessionMenu
    property bool reduceMotion: false
    property bool efficiencyPresentation: false
    property real audioPeak: 0
    property var activities: []
    property int completedMinutes: 0
    property string lastWatch: ""
    property bool liveActivities: true
    property bool showFocusActivity: true
    property bool showExternalActivities: true
    property var shellPresentation: null
    property var dragSession: null
    property bool dragEnabled: false
    property var notificationController: null
    signal requestFileTray()
    signal requestCaptures()
    property date islandDate: new Date()
    property string playerIcon: ""
    readonly property bool shelfEnabled: shellPresentation?.preferences?.values?.islandShelf === true
    readonly property var shelfSize: IslandState.shelfGeometry(screenWidth, targetScreen?.height ?? 1080)
    readonly property bool expandedCard: activeMode === IslandState.State.EXPANDED
        || activeMode === IslandState.State.ACTIVITY_EXPANDED
    readonly property bool showingShelf: shelfEnabled && !dashboardShowing && (expandedCard || trayOpen)
    property bool trayOpen: false
    readonly property bool looking: trayOpen && !!shelfTray.item?.previewing
    property string trayOwner: ""
    onShelfEnabledChanged: if (!shelfEnabled && trayOpen) collapse()
    onTrayOpenChanged: {
        if (trayOpen) {
            trayOwner = "island-tray:" + (targetScreen?.name ?? "");
            shellPresentation?.acquireHold(trayOwner, "trayEdit");
        } else if (trayOwner) {
            shellPresentation?.releaseOwner(trayOwner);
            trayOwner = "";
        }
    }
    Component.onDestruction: if (trayOwner) shellPresentation?.releaseOwner(trayOwner)

    function showTray(): void {
        if (!FileTray.islandShortcut || dragSession?.busy || trayOpen) return;
        if (!shelfEnabled) {
            collapse();
            requestFileTray();
            return;
        }
        pinAllowed = true;
        requestPin();
        if (!pinAllowed) return;
        collapse();
        trayOpen = true;
        dismissTimer.stop();
        osdAlert = null;
        notificationBanners.dismissAll();
    }

    signal requestRecording()
    function openReply(id: int, generation: int): void { dashboard.openReply(id, generation); }
    // An overlay or its outside-click layer would otherwise steal the native drop or picker input.
    readonly property bool yieldInput: dashboard.childWindowOpen || dragSession?.nativeStarted === true
    readonly property bool interactionHeld: (shellPresentation?.holds?.length ?? 0) > 0
        || activityContent.item?.editingFocusDuration === true
        || seekingPreview
    readonly property bool seekingPreview: hoverPreview && expandedPlayer?.seeking === true
    readonly property bool handleOnly: IslandState.showIdleHandle(
        shellPresentation?.preferences?.values?.idleIslandAutoHide === true, activeMode,
        hoverHandler.hovered || fileDrop.containsDrag, interactionHeld, dashboardShowing, islandShape.morphing)
    onInteractionHeldChanged: {
        if (interactionHeld) hoverGrace.stop();
        else if (!hoverHandler.hovered && (hoverPreview || hoverActivityKey)) hoverGrace.restart();
    }
    property bool suppressBanners: false
    onSuppressBannersChanged: if (suppressBanners) notificationBanners?.dismissAll()
    readonly property var localActivities: liveActivities
        ? Activities.forOutput(activities, targetScreen?.name ?? "").filter(row =>
            ["recording", "privacy", "device"].includes(row.kind)
                || (["focus", "stopwatch"].includes(row.kind) ? showFocusActivity : showExternalActivities))
        : []
    property string pinnedActivityKey: ""
    readonly property var pinnedActivity: activityChoices.find(choice => choice.key === pinnedActivityKey)?.activity
    readonly property bool activityExpanded: !!pinnedActivity
    onActivityExpandedChanged: if (!activityExpanded && pinnedActivityKey) Qt.callLater(clearMissingPin)
    function clearMissingPin(): void {
        if (!pinnedActivity) pinnedActivityKey = "";
    }
    property string hoverActivityKey: ""
    property bool hoverTabDismissed: false
    property string focusStartError: ""
    property var focusDraft: ({focusMinutes: 25, breakMinutes: 5, breakSelected: false})
    readonly property var hoverChoice: hoverPreview
        ? activityChoices.find(choice => choice.key === hoverActivityKey) ?? activityChoices[0] : null
    readonly property var primaryActivity: pinnedActivity ?? (hoverChoice ? hoverChoice.activity ?? null : localActivities[0] ?? null)
    readonly property var activeChoices: localActivities.map(row => ({ key: Activities.identity(row), title: row.title, activity: row }))
        .concat(hasMedia ? [{ key: "media", title: qsTr("Media") }] : [])
    readonly property var focusReady: ({ id: "focus-ready", kind: "focus", generation: 0,
        title: qsTr("Focus timer"), status: "ready",
        subtitle: completedMinutes ? qsTr("Completed %1 min").arg(completedMinutes) : "" })
    readonly property string focusReadyKey: Activities.identity(focusReady)
    readonly property var activityChoices: {
        const choices = activeChoices.slice();
        if (liveActivities && showFocusActivity && !activities.some(row => row.kind === "focus"))
            choices.push({ key: focusReadyKey, title: focusReady.title, activity: focusReady });
        if (liveActivities && showMediaPreview && !hasMedia) {
            const card = { id: "media-ready", kind: "media", generation: 0, title: qsTr("Media"), status: "ready" };
            choices.push({ key: Activities.identity(card), title: card.title, activity: card });
        }
        if (liveActivities && showFocusActivity && !activities.some(row => row.kind === "stopwatch")) {
            const card = { id: "stopwatch-ready", kind: "stopwatch", generation: 0, title: qsTr("Stopwatch"), status: "ready", subtitle: lastWatch };
            choices.push({ key: Activities.identity(card), title: card.title, activity: card });
        }
        return choices;
    }
    onActivityChoicesChanged: {
        const focusKey = activityChoices.find(choice => choice.activity?.kind === "focus")?.key;
        if (focusKey && pinnedActivityKey === focusReadyKey) pinnedActivityKey = focusKey;
        if (focusKey && hoverActivityKey === focusReadyKey) hoverActivityKey = focusKey;
        if (!activityChoices.length) hoverPreview = false;
        if (hoverActivityKey && !activityChoices.some(choice => choice.key === hoverActivityKey)) hoverActivityKey = "";
    }
    readonly property var nextActivity: stepActivity(hoverPreview || isPinned || activityExpanded ? activityChoices : activeChoices, 1)
    function stepActivity(choices: var, direction: int): var {
        const count = choices.length;
        if (!count) return null;
        const key = isPinned || !primaryActivity ? (hasMedia ? "media" : "") : Activities.identity(primaryActivity);
        const index = choices.findIndex(choice => choice.key === key);
        if (index < 0) return choices[direction > 0 ? 0 : count - 1];
        return count > 1 ? choices[(index + direction + count) % count] : null;
    }
    readonly property bool hoverMenuAvailable: !hoverTabDismissed && !modalOpen && !dashboardShowing && !interactionHeld
        && !suppressBanners && activityChoices.length > 0
    readonly property bool hoverTabEnabled: hoverHandler.hovered && hoverMenuAvailable && !activeAlert
        && (activityChoices.length > 1 || (activityChoices.length === 1 && !activeChoices.length))
    function cycleHoveredActivity(direction: int): void {
        const choice = stepActivity(activityChoices, direction);
        if (!hoverTabEnabled || !choice) return;
        hoverDwell.stop();
        hoverActivityKey = choice.key;
        hoverPreview = true;
    }
    function selectNextActivity(): void {
        if (hoverPreview) cycleHoveredActivity(1);
        else if (nextActivity) pinActivity(nextActivity.key);
    }
    signal requestPin()
    property bool pinAllowed: true
    signal activityControl(string key, string action)
    signal focusStartRequested(int minutes, bool isBreak)
    signal stopwatchStartRequested()
    signal browseMediaRequested()

    function pinActivity(key: string): void {
        if (!activityChoices.some(choice => choice.key === key)) return;
        if (!modalOpen) {
            pinAllowed = true;
            requestPin();
            if (!pinAllowed) return;
        }
        tucked = false;
        focusStartError = "";
        if (key === "media") {
            isPinned = true;
            pinnedActivityKey = "";
        } else {
            hoverActivityKey = "";
            pinnedActivityKey = key;
            isPinned = false;
            hoverDwell.stop();
            hoverGrace.stop();
            hoverPreview = false;
            dismissTimer.stop();
            osdAlert = null;
            notificationBanners.dismissAll();
        }
    }

    readonly property bool activityFocusReady: activityExpanded && contentViewport.enabled
        && activityContent.status === Loader.Ready
    onActivityFocusReadyChanged: if (activityFocusReady) Qt.callLater(() => {
        if (islandWindow.activityFocusReady) activityContent.item.focusPrimaryControl();
    })
    readonly property bool waveformActive: hasMedia && mediaIdentity.visible && mediaWaveform.visible
        && !reduceMotion && !efficiencyPresentation
    screen: targetScreen
    color: "transparent"
    visible: targetScreen !== null
    readonly property real topGap: 6
    readonly property real idleHeight: IslandState.targetDimensions(IslandState.State.IDLE).height
    readonly property real trackingHeight: IslandState.targetDimensions(IslandState.State.EXPANDED).height
    readonly property real extraTopGap: Math.max(0, Math.min(12,
        (targetScreen?.height ?? 0) - Math.max(trackingHeight, dashboardDimensions.height) - topGap - 8))
    readonly property real targetTopGap: topGapForHeight(currentDims.height)

    function topGapForHeight(height: real): real {
        const heightProgress = Math.max(0, Math.min(1,
            (height - idleHeight) / Math.max(1, trackingHeight - idleHeight)));
        return topGap + extraTopGap * heightProgress * heightProgress * (3 - 2 * heightProgress);
    }
    readonly property int dashboardLayerHeight: Math.min(targetScreen?.height ?? 1,
        Math.ceil(dashboardDimensions.height + topGap + extraTopGap + 32))
    readonly property int screenWidth: targetScreen?.width ?? 1
    readonly property int layerPadding: 18
    readonly property int sideDrawerTravel: dashboardDimensions.sideBySide
        ? dashboardDimensions.drawerWidth + 12 : 0
    // Reserve the Dashboard's left extent and keep the capsule's horizontal center fixed.
    readonly property int layerLeftMargin: Math.max(0, Math.floor((screenWidth - dashboardDimensions.width) / 2
        - dashboard.drawerOffsetDistance - (dashboardDimensions.sideBySide ? 2 * layerPadding : layerPadding)))
    readonly property real capsuleCenterX: screenWidth / 2 - layerLeftMargin
    readonly property int layerWidthLimit: screenWidth - layerLeftMargin
    readonly property int dashboardLayerWidth: Math.min(layerWidthLimit,
        Math.ceil(capsuleCenterX + dashboardDimensions.width / 2 + sideDrawerTravel + layerPadding))
    readonly property int requestedLayerHeight: {
        if (dashboardShowing) return dashboardLayerHeight;
        // Include the overshoot from the spring and the full top inset.
        const height = expandedCard || trayOpen || activeMode === IslandState.State.POWER_MENU
            ? currentDims.height + topGap + extraTopGap + 20
            : hasMedia ? trackingHeight + topGap + extraTopGap + 20
            : currentDims.height + targetTopGap + (activeMode === IslandState.State.OSD ? 10 : 8);
        return Math.min(targetScreen?.height ?? 1, Math.ceil(height));
    }
    property int retainedLayerHeight: 0
    onRequestedLayerHeightChanged: Qt.callLater(retainLayerHeight)
    function retainLayerHeight(): void {
        retainedLayerHeight = Math.max(retainedLayerHeight, requestedLayerHeight);
    }
    Timer {
        interval: 1000
        running: islandWindow.retainedLayerHeight > islandWindow.requestedLayerHeight && !islandShape.morphing
        onTriggered: islandWindow.retainedLayerHeight = islandWindow.requestedLayerHeight
    }
    // Keep the horizontal buffer span stable while Wayland negotiates height.
    // Resizing both axes can briefly stretch the previous frame off center.
    implicitWidth: dashboardLayerWidth
    implicitHeight: Math.min(targetScreen?.height ?? 1, Math.max(retainedLayerHeight, requestedLayerHeight))

    onDashboardShowingChanged: { if (!dashboardShowing) Qt.callLater(armHoverMenu); }

    anchors.top: true
    anchors.left: true
    margins.left: layerLeftMargin

    exclusionMode: ExclusionMode.Ignore
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.namespace: "rice-island"
    // OnDemand does not focus an already-hovered layer until the pointer moves again.
    WlrLayershell.keyboardFocus: yieldInput ? WlrKeyboardFocus.None
        : (dashboard.expanded || sessionMenu.opened || trayOpen || hoverTabEnabled || seekingPreview) ? WlrKeyboardFocus.Exclusive
        : (isPinned || activityExpanded ? WlrKeyboardFocus.OnDemand : WlrKeyboardFocus.None)

    // During dashboard dismissal only the returning capsule accepts input.
    mask: Region {
        readonly property bool modal: islandWindow.modalOpen
        readonly property bool closingDashboard: dashboard.closing && !dashboard.expanded
        readonly property bool closing: closingDashboard || (islandWindow.releasingActivity && islandShape.morphing)
        readonly property real pillTop: modal ? 0 : closing ? islandWindow.targetTopGap : islandContainer.y
        readonly property real pillHeight: modal ? 0 : closing ? islandWindow.currentDims.height : islandShape.pillHeight
        readonly property real pillRadius: islandWindow.handleOnly ? idleHandle.height / 2 : modal ? 0 : closing
            ? Math.min(islandWindow.currentDims.radius, width / 2, pillHeight / 2) : islandShape.r
        item: modal && !islandWindow.yieldInput ? scrim : null
        x: islandWindow.handleOnly ? idleHandle.x : modal ? 0 : closing ? islandWindow.capsuleCenterX - width / 2 : islandContainer.x + islandShape.a
        y: islandWindow.handleOnly ? idleHandle.y : modal ? 0 : Math.min(islandWindow.topGap, pillTop)
        width: islandWindow.yieldInput ? 0 : islandWindow.handleOnly ? idleHandle.width : modal ? 0 : closing ? islandWindow.currentDims.width : islandShape.pillWidth
        height: islandWindow.yieldInput ? 0 : islandWindow.handleOnly ? idleHandle.height : modal ? 0 : pillHeight + Math.max(0, pillTop - islandWindow.topGap)
        topLeftRadius: pillRadius
        topRightRadius: pillRadius
        bottomLeftRadius: pillRadius
        bottomRightRadius: pillRadius
        Region {
            item: satellite.enabled && !islandWindow.yieldInput ? satellite : null
            radius: 16
        }
    }

    signal requestDashboard(string tab)
    signal requestSettings()
    signal requestPowerMenu()

    // Keep the underlying activity current while Control Center owns the surface.
    readonly property string islandMode: sessionMenu.opened ? IslandState.State.POWER_MENU
        : trayOpen ? IslandState.State.TRAY
        : IslandState.resolveState(osdAlert, hasMedia, hoverPreview, isPinned, false, !!primaryActivity, activityExpanded)
    readonly property string activeMode: dashboard.expanded ? IslandState.State.DASHBOARD : islandMode
    property bool tucked: false
    onActiveChoicesChanged: if (!activeChoices.length) tucked = false
    readonly property bool compact: activeMode === IslandState.State.ACTIVITY || activeMode === IslandState.State.MEDIA
    readonly property string presentation: !compact ? (activeMode === IslandState.State.IDLE ? "idle" : "expanded")
        : tucked ? "minimal" : activeChoices.length > 1 && capsuleWidthLimit >= 256 ? "split" : "compact"
    readonly property bool minimal: presentation === "minimal"
    property bool releasingActivity: false
    function clearActivityRelease(): void {
        if (!islandShape.morphing) releasingActivity = false;
    }
    property string previousMode: IslandState.State.IDLE
    property bool mediaBounce: false
    onActiveModeChanged: {
        if (activeMode === IslandState.State.ACTIVITY_EXPANDED || activeMode === IslandState.State.EXPANDED
                || activeMode === IslandState.State.POWER_MENU)
            releasingActivity = false;
        else if (previousMode === IslandState.State.ACTIVITY_EXPANDED || previousMode === IslandState.State.POWER_MENU) {
            releasingActivity = true;
            Qt.callLater(clearActivityRelease);
        }
        mediaBounce = (previousMode === IslandState.State.MEDIA && activeMode === IslandState.State.EXPANDED)
            || (previousMode === IslandState.State.EXPANDED && activeMode === IslandState.State.MEDIA);
        previousMode = activeMode;
        if (activeMode !== IslandState.State.EXPANDED && activeMode !== IslandState.State.ACTIVITY_EXPANDED)
            inlineOsdTimer?.stop();
    }
    property var osdAlert: null
    readonly property var activeAlert: notificationBanners.latest ?? osdAlert
    property bool hoverPreview: false
    property bool isPinned: false
    property bool pinnedFocusPending: false
    readonly property var expandedPlayer: expandedMediaContent.item
    readonly property bool pinnedFocusReady: pinnedFocusPending && isPinned && contentViewport.enabled
        && motion.mode === IslandState.State.EXPANDED && expandedMediaContent.status === Loader.Ready
    onPinnedFocusReadyChanged: if (pinnedFocusReady) Qt.callLater(() => {
        if (islandWindow.pinnedFocusReady) {
            islandWindow.pinnedFocusPending = false;
            islandWindow.expandedPlayer.focusPrimaryControl();
        }
    })
    readonly property bool dashboardShowing: dashboard.expanded || dashboard.closing
    readonly property bool dashboardExpanded: dashboard.expanded
    readonly property string dashboardCurrentTab: dashboard.currentTab
    // Release fullscreen input when Dashboard starts closing; keep its geometry until the morph ends.
    readonly property bool pinnedModalOpen: isPinned || activityExpanded || trayOpen || sessionMenu.opened
    readonly property bool modalOpen: pinnedModalOpen || dashboard.expanded
    function toggleDashboard(tab: string): void {
        if (!dashboardShowing)
            islandContainer.origin = Qt.size(islandShape.pillWidth, islandShape.pillHeight);
        dashboard.toggle(tab);
    }

    function dismissDashboard(): void { dashboard.dismiss(); }

    function dismissModal(): void {
        if (dashboard.expanded) dashboard.dismiss();
        else collapse();
    }

    function toggleSideDrawer(type: string): void {
        var drawer = IslandState.normalizeSideDrawer(type);
        if (!drawer) return;
        if (!dashboard.expanded || dashboard.currentTab !== "Home")
            toggleDashboard("Home");
        dashboard.toggleSideDrawer(drawer);
    }

    readonly property bool dashboardCloseReady: dashboard.closing && !dashboard.expanded
        && activeMode !== IslandState.State.DASHBOARD && !islandShape.morphing
        && dashboard.revealProgress === 0
        && islandShape.pillWidth === currentDims.width && islandShape.pillHeight === currentDims.height
    onDashboardCloseReadyChanged: {
        if (dashboardCloseReady) Qt.callLater(() => {
            if (islandWindow.dashboardCloseReady) dashboard.closing = false;
        });
    }

    // Media bindings from native Mpris service
    property bool showMediaPreview: true
    readonly property bool hasMedia: showMediaPreview && Media.hasPlayer
    readonly property real capsuleWidthLimit: Math.max(1, (targetScreen?.width || 1920) - 16)
    readonly property real expandedInset: Math.min(20, capsuleWidth(IslandState.State.EXPANDED) / 18)

    // OSD parameters
    property real osdProgress: IslandState.normalizeOsdProgress(Audio.volume, "volume")
    property string osdKind: "volume"
    property bool osdMuted: false
    readonly property real osdFill: IslandState.osdFill(osdProgress)
    property string osdIcon: Audio.muted ? "󰝟" : "󰕾"
    readonly property string osdTitle: osdKind === "brightness" ? qsTr("Brightness")
        : osdKind === "microphone" ? qsTr("Microphone")
        : osdProgress > 1 ? qsTr("Volume · Boost") : qsTr("Volume")
    readonly property string osdReadout: osdKind === "microphone"
        ? (osdProgress === 0 ? qsTr("Muted") : qsTr("On"))
        : osdMuted ? qsTr("Muted")
        : Math.round(osdProgress * 100) + "%"

    // Synchronize dimensions based on active mode
    readonly property var dashboardDimensions: IslandState.dashboardGeometry(
        targetScreen?.width, targetScreen?.height, 7)
    function dimensionsFor(mode: string, forContent: bool): var {
        if (mode === IslandState.State.DASHBOARD) return dashboardDimensions;
        if (mode === IslandState.State.POWER_MENU)
            return {width: sessionMenu.width, height: sessionMenu.height, radius: 26};
        if (mode === IslandState.State.TRAY)
            return {width: shelfSize.tray, height: looking ? shelfSize.look : Math.min(222, shelfSize.look), radius: 38};
        const d = IslandState.targetDimensions(mode, null, shelfEnabled);
        if (shelfEnabled && (mode === IslandState.State.ACTIVITY_EXPANDED || mode === IslandState.State.EXPANDED)) {
            d.width = shelfSize.main;
            d.radius = 28;
        }
        if (mode === IslandState.State.ACTIVITY || mode === IslandState.State.MEDIA) {
            if (tucked && !forContent) d.width = 42;
            else if (presentation === "split") d.width -= 38;
        }
        d.width = Math.min(d.width, capsuleWidthLimit);
        if (mode === IslandState.State.ACTIVITY_EXPANDED) {
            const height = primaryActivity?.kind === "focus" ? 192 : hoverPreview ? trackingHeight : d.height;
            d.height = Math.min(height, Math.max(1, (targetScreen?.height ?? 1080) - 20));
        }
        if (shelfEnabled && (mode === IslandState.State.EXPANDED || mode === IslandState.State.ACTIVITY_EXPANDED))
            d.height = Math.min(d.height, shelfSize.look);
        return d;
    }
    readonly property var currentDims: dimensionsFor(activeMode, false)
    IslandContentMotion {
        id: motion
        shape: islandShape
        reduceMotion: islandWindow.reduceMotion || dashboard.islandOpacity === 0
        target: islandWindow.islandMode
        presentingHeader: islandWindow.dashboardShowing
        payload: target === IslandState.State.ACTIVITY || target === IslandState.State.ACTIVITY_EXPANDED
            ? islandWindow.primaryActivity : null
        targetIdentity: Activities.identity(payload)
        dimensions: islandWindow.dimensionsFor(mode, true)
    }
    readonly property bool quietPill: shelfEnabled && (motion.mode === IslandState.State.IDLE
        || (Tokens.dark && (motion.showingMedia || showingShelf)))
    readonly property color islandColor: showingShelf && Tokens.dark ? Qt.alpha(Tokens.panelFill, 0.97)
        : quietPill ? "black"
        : motion.mode === IslandState.State.IDLE ? Qt.alpha(DashboardMaterial.Tokens.glassTint, 0.94)
        : Qt.alpha(Tokens.panelFill, Tokens.panelOpacity)

    function capsuleWidth(mode: string): real {
        return Math.min(capsuleWidthLimit, IslandState.targetDimensions(mode).width);
    }

    function collapse(): void {
        sessionMenu.dismissMenu();
        trayOpen = false;
        hoverDwell.stop();
        hoverGrace.stop();
        hoverPreview = false;
        hoverActivityKey = "";
        isPinned = false;
        pinnedActivityKey = "";
    }
    function dismissCard(): void {
        if (hoverPreview) hoverTabDismissed = true;
        collapse();
    }
    onHasMediaChanged: if (!hasMedia) isPinned = false
    onIsPinnedChanged: {
        pinnedFocusPending = isPinned;
        if (isPinned) {
            hoverActivityKey = "";
            if (!hasMedia) {
                isPinned = false;
                requestDashboard("");
                return;
            }
            hoverDwell.stop();
            hoverGrace.stop();
            hoverPreview = false;
            dismissTimer.stop();
            osdAlert = null;
            notificationBanners.dismissAll();
        }
    }
    onActiveAlertChanged: {
        if (activeAlert) {
            hoverDwell.stop();
            hoverGrace.stop();
            hoverPreview = false;
            hoverActivityKey = "";
        } else armHoverMenu();
    }

    function armHoverMenu(): void {
        if (hoverHandler.hovered && hoverMenuAvailable && !hoverPreview && !activeAlert) hoverDwell.restart();
    }

    Timer {
        id: hoverDwell
        interval: 100
        onTriggered: {
            // Do not replace the target underneath a slow press or drag.
            if (fileDrop.containsDrag || rightPress.pressed || idleAction.pressed || gesture.active || minimalControl.pressed || trackControl.pressed || activityContent.item?.summaryPressed) return;
            if (hoverHandler.hovered && islandWindow.hoverMenuAvailable && !islandWindow.activeAlert)
                islandWindow.hoverPreview = true;
        }
    }
    Timer {
        id: hoverGrace
        interval: 220
        onTriggered: {
            if (islandWindow.interactionHeld || hoverHandler.hovered) return;
            islandWindow.hoverPreview = false;
            islandWindow.hoverActivityKey = "";
        }
    }

    Timer {
        id: inlineOsdTimer
        repeat: false
    }

    function triggerOsd(icon: string, progress: real, kind): void {
        if (dashboardShowing || trayOpen || sessionMenu.opened) return;
        osdIcon = icon;
        osdKind = kind === "brightness" || kind === "microphone" ? kind : "volume";
        osdProgress = IslandState.normalizeOsdProgress(progress, osdKind);
        osdMuted = osdKind === "volume" && osdProgress === 0 && Audio.muted;
        const duration = osdKind === "microphone" ? 1400 : 2200;
        if (activeMode === IslandState.State.EXPANDED || activeMode === IslandState.State.ACTIVITY_EXPANDED) {
            inlineOsdTimer.interval = duration;
            inlineOsdTimer.restart();
            return;
        }
        if (!osdAlert) osdAlert = { type: IslandState.State.OSD };
        dismissTimer.interval = duration;
        dismissTimer.restart();
    }

    function triggerNotification(summary: string, body: string, appName: string, appIcon: string,
                                 notificationId: int, actions): void {
        if (modalOpen || dashboardShowing || suppressBanners) return;
        notificationBanners.publish({
            type: IslandState.State.NOTIFICATION,
            notificationId: notificationId,
            summary: summary.slice(0, 512),
            body: body.slice(0, 4096),
            appName: (appName || "").slice(0, 256),
            appIcon: (appIcon || "").slice(0, 1024),
            actions: Array.isArray(actions)
                ? actions.slice(0, 16).filter(action => typeof action?.id === "string" && action.id.length <= 256
                    && typeof action?.text === "string" && action.text.length <= 256)
                : []
        });
    }

    function hasNotification(notificationId: int): bool {
        return !!notificationBanners.findCard(notificationId);
    }

    function retireNotification(notificationId: int): void {
        notificationBanners.dismiss(notificationBanners.findCard(notificationId));
    }

    NotificationBanners {
        id: notificationBanners
        targetScreen: islandWindow.targetScreen
        reduceMotion: islandWindow.reduceMotion
    }

    Timer {
        id: dismissTimer
        interval: 2200
        repeat: false
        onTriggered: islandWindow.osdAlert = null
    }

    Shortcut {
        sequence: "Escape"
        autoRepeat: false
        enabled: !dashboard.expanded && !islandWindow.yieldInput && (islandWindow.pinnedModalOpen
            || islandWindow.hoverTabEnabled || islandWindow.seekingPreview)
        context: Qt.WindowShortcut
        onActivated: {
            if (sessionMenu.opened) {
                sessionMenu.handleEscape();
                return;
            }
            if (islandWindow.looking) {
                shelfTray.item.closePreview();
                return;
            }
            if (islandWindow.hoverTabEnabled || islandWindow.seekingPreview || islandWindow.trayOpen)
                islandWindow.hoverTabDismissed = true;
            islandWindow.collapse();
        }
    }
    Shortcut {
        sequence: "Tab"
        enabled: islandWindow.hoverTabEnabled
        autoRepeat: false
        onActivated: islandWindow.cycleHoveredActivity(1)
    }
    Shortcut {
        sequence: "Shift+Tab"
        enabled: islandWindow.hoverTabEnabled
        autoRepeat: false
        onActivated: islandWindow.cycleHoveredActivity(-1)
    }

    // A focus grab spans all outputs. Keep the per-screen layer on multi-monitor setups.
    HyprlandFocusGrab {
        id: dashboardGrab
        readonly property bool singleScreen: Quickshell.screens.length === 1
        windows: [islandWindow]
        // Hyprland clears a grab requested before the layer receives keyboard focus.
        active: singleScreen && dashboard.expanded && !islandWindow.yieldInput && scrim.Window.active
        onCleared: if (singleScreen && dashboard.expanded && !islandWindow.yieldInput) dashboard.dismiss()
    }

    // Catch outside clicks without adding the rest of the output to the blur surface.
    PanelWindow {
        screen: islandWindow.targetScreen
        visible: !islandWindow.yieldInput && (islandWindow.pinnedModalOpen
            || (!dashboardGrab.singleScreen && dashboard.expanded))
        anchors { top: true; bottom: true; left: true; right: true }
        exclusionMode: ExclusionMode.Ignore
        color: "transparent"
        WlrLayershell.layer: WlrLayer.Top
        WlrLayershell.namespace: "rice-island-dismiss"
        TapHandler { onTapped: islandWindow.dismissModal() }
    }

    // Input surface for outside clicks within the island layer.
    Item {
        id: scrim
        anchors.fill: parent
        opacity: dashboard.childWindowOpen ? 0 : 1

        TapHandler {
            enabled: islandWindow.modalOpen
            onTapped: (eventPoint) => {
                var p = eventPoint.position;
                var minX = islandContainer.x;
                var maxX = islandContainer.x + islandContainer.width;
                var minY = islandContainer.y;
                var maxY = islandContainer.y + islandShape.pillHeight;
                if ((p.x < minX || p.x > maxX || p.y < minY || p.y > maxY)
                    && !dashboard.containsDrawer(p.x, p.y))
                    islandWindow.dismissModal();
            }
        }

        // The capsule morphs between media, OSD and Control Center.
        Rectangle {
            id: idleHandle
            width: Math.min(56, islandWindow.screenWidth)
            height: 6
            radius: 3
            x: islandWindow.capsuleCenterX - width / 2
            y: islandWindow.topGap
            color: Tokens.text_secondary
            visible: islandWindow.handleOnly
            Accessible.ignored: true
        }
        Item {
            id: islandContainer
            opacity: islandWindow.handleOnly ? 0 : 1
            anchors.top: parent.top
            anchors.topMargin: islandWindow.topGapForHeight(islandShape.pillHeight)
            x: islandWindow.capsuleCenterX - width / 2 - dashboard.drawerOffset
                - satellite.travel / 2 + pull.position.x
            width: islandShape.width
            height: islandShape.height

            // A hover preview can be partway open when the user clicks.
            property size origin: Qt.size(0, 0)
            readonly property real stripWidth: islandWindow.dashboardShowing
                ? Math.min(islandShape.pillWidth, origin.width) : islandShape.pillWidth
            readonly property real stripHeight: islandWindow.dashboardShowing
                ? Math.min(islandShape.pillHeight, origin.height) : islandShape.pillHeight
            readonly property real stripOpacity: dashboard.islandOpacity * (1 - minimalControl.opacity)

            IslandShape {
                id: islandShape
                onMorphingChanged: if (!morphing) islandWindow.clearActivityRelease()
                anchors.centerIn: parent
                targetGeometry: Qt.vector3d(islandWindow.currentDims.width,
                    islandWindow.currentDims.height, islandWindow.currentDims.radius)
                mediaBounce: islandWindow.mediaBounce
                expandingDashboard: islandWindow.dashboardExpanded
                dashboardShowing: islandWindow.dashboardShowing
                expandingPreview: islandWindow.expandedCard || sessionMenu.opened
                reduceMotion: islandWindow.reduceMotion
                fillColor: islandWindow.islandColor
                borderColor: fileDrop.containsDrag ? Tokens.accent : islandWindow.quietPill
                    ? Qt.alpha("white", hoverHandler.hovered ? 0.21 : 0.08)
                    : hoverHandler.hovered && !islandWindow.dashboardShowing
                        ? Qt.tint(Tokens.panelLine, Qt.alpha(Tokens.text_primary, 0.12)) : Tokens.panelLine
                wallpaperScreen: islandWindow.targetScreen
                wallpaperStrength: 0
                wallpaperOrigin: panelWeight > 0
                    ? Qt.point(islandWindow.layerLeftMargin + islandContainer.x, islandContainer.y) : Qt.point(0, 0)
                panelWeight: dashboard.revealProgress
                panelTint: DashboardMaterial.Tokens.glassTint
                panelOpacity: DashboardMaterial.Tokens.panelOpacity
                panelRefraction: DashboardMaterial.Tokens.glassRimAccentWeight
                showAntiCorners: false
            }

            Rectangle {
                // Keep text contrast independent of the windows behind the shelf.
                anchors.fill: parent
                radius: islandShape.r
                visible: islandWindow.showingShelf && (Tokens.dark || coverTint.colored)
                opacity: Math.max(0, Math.min(1, (height - 48) / 100))
                gradient: Gradient {
                    orientation: coverTint.colored ? Gradient.Horizontal : Gradient.Vertical
                    GradientStop { position: 0; color: coverTint.colored ? Qt.alpha(coverTint.ink, Tokens.dark ? 0.20 : 0.13) : "transparent" }
                    GradientStop { position: 1; color: coverTint.colored ? "transparent" : Qt.alpha(Tokens.accent, 0.11) }
                }
            }

            IslandSpring {
                id: pull
                target: Qt.vector3d(gesture.active ? 20 * Math.tanh(gesture.activeTranslation.x / 60) : 0, 0, 0)
                openingFrequency: 48
                epsilon: 0.08
                reduceMotion: islandWindow.reduceMotion
            }
            DragHandler {
                id: gesture
                target: null
                enabled: islandWindow.compact && !islandWindow.activeAlert && !fileDrop.containsDrag
                property real distance: 0
                onActiveTranslationChanged: if (active) distance = activeTranslation.x
                onCanceled: distance = 0
                onActiveChanged: {
                    if (active) {
                        distance = activeTranslation.x;
                        hoverDwell.stop();
                    } else if (Math.abs(distance) > 36) {
                        islandWindow.tucked = !islandWindow.tucked;
                        islandWindow.hoverTabDismissed = true;
                    } else islandWindow.armHoverMenu();
                }
            }
            MouseArea {
                z: 1
                anchors.fill: parent
                acceptedButtons: Qt.NoButton
                enabled: islandWindow.hoverTabEnabled && !activityContent.item?.focusRulerHovered
                property real delta: 0
                onEnabledChanged: if (!enabled) delta = 0
                onWheel: event => {
                    if (event.phase === Qt.ScrollBegin || event.phase === Qt.ScrollEnd) delta = 0;
                    delta += IslandState.wheelSteps(event.angleDelta.y, event.pixelDelta.y,
                        event.phase === Qt.NoScrollPhase, height);
                    if (Math.abs(delta) >= 1) {
                        islandWindow.cycleHoveredActivity(delta < 0 ? 1 : -1);
                        delta %= 1;
                    }
                }
            }
            HoverHandler {
                id: hoverHandler
                margin: Math.max(0, islandContainer.y - islandWindow.topGap)
                onHoveredChanged: {
                    if (hovered) {
                        hoverGrace.stop();
                        islandWindow.armHoverMenu();
                    } else {
                        islandWindow.hoverTabDismissed = false;
                        hoverDwell.stop();
                        if (!islandWindow.interactionHeld && (islandWindow.hoverPreview || islandWindow.hoverActivityKey))
                            hoverGrace.restart();
                    }
                }
            }

            MouseArea {
                anchors.fill: parent
                id: idleAction
                cursorShape: Qt.PointingHandCursor
                enabled: !islandWindow.dashboardExpanded && (islandWindow.activeMode === IslandState.State.IDLE
                    || islandWindow.activeMode === IslandState.State.OSD)
                onClicked: islandWindow.requestDashboard("")
                Accessible.role: Accessible.Button
                Accessible.ignored: !enabled
                Accessible.name: qsTr("Open Control Center")
                Accessible.onPressAction: islandWindow.requestDashboard("")
            }

            TapHandler {
                id: rightPress
                enabled: !islandWindow.dashboardShowing && !sessionMenu.opened && FileTray.islandShortcut && !islandWindow.trayOpen
                acceptedButtons: Qt.RightButton
                onTapped: islandWindow.showTray()
            }

            DropArea {
                id: fileDrop
                anchors.fill: parent
                enabled: islandWindow.shelfEnabled && islandWindow.dragEnabled && FileTray.islandShortcut
                    && !islandWindow.dashboardShowing && !sessionMenu.opened && !islandWindow.yieldInput
                    && !islandWindow.looking && !islandWindow.dragSession?.busy
                    && (!islandWindow.suppressBanners || islandWindow.modalOpen)
                onEntered: drag => {
                    drag.accepted = drag.hasUrls && !!(drag.supportedActions & Qt.CopyAction);
                    if (drag.accepted) hoverDwell.stop();
                }
                onDropped: drop => {
                    if (!drop.hasUrls || !(drop.supportedActions & Qt.CopyAction)) return;
                    const urls = Array.from(drop.urls);
                    if (!urls.length || urls.some(url => !/^file:\/\/(?:localhost)?\//i.test(String(url)))) return;
                    islandWindow.showTray();
                    if (!islandWindow.trayOpen) return;
                    FileTray.addUrls(urls);
                    drop.accept(Qt.CopyAction);
                }
            }

            // Fixed target-size content is clipped by the animated body, not squeezed.
            Item {
                id: contentViewport
                readonly property bool expanding: motion.mode === IslandState.State.EXPANDED
                    || motion.mode === IslandState.State.POWER_MENU
                enabled: !islandWindow.dashboardShowing && !islandWindow.minimal && motion.current
                    && opacity > (expanding ? 0.5 : 0.9)
                // The compact player is entirely in mediaIdentity.
                opacity: motion.mode === IslandState.State.MEDIA ? 0 : islandContainer.stripOpacity * motion.opacity
                visible: opacity > 0
                scale: expanding
                    ? 1 - Math.min(0.025, 6 / Math.max(1, motion.dimensions.width)) * (1 - opacity) : 1
                transform: Translate {
                    y: contentViewport.expanding ? -8 * (1 - contentViewport.opacity) : 0
                }
                anchors.horizontalCenter: parent.horizontalCenter
                width: visible ? islandContainer.stripWidth : 0
                height: visible ? islandContainer.stripHeight : 0
                clip: true

                PowerMenu {
                    id: sessionMenu
                    Component.onCompleted: if (islandWindow.desktopBackend)
                        sessionMenu.desktopBackend = islandWindow.desktopBackend
                    anchors.horizontalCenter: parent.horizontalCenter
                    width: Math.min(implicitWidth, islandWindow.capsuleWidthLimit)
                    height: Math.min(implicitHeight, Math.max(1, (islandWindow.targetScreen?.height ?? 1080) - 20))
                    visible: motion.mode === IslandState.State.POWER_MENU
                    enabled: opened && !islandWindow.yieldInput
                    reduceMotion: islandWindow.reduceMotion
                    onOpenedChanged: if (opened) {
                        // The menu replaces the outgoing dashboard instead of becoming its header.
                        dashboard.closing = false;
                        dismissTimer.stop();
                        islandWindow.osdAlert = null;
                        notificationBanners.dismissAll();
                    }
                }

                RowLayout {
                    id: idleContent
                    visible: motion.mode === IslandState.State.IDLE && !islandWindow.shelfEnabled
                    anchors.centerIn: parent
                    spacing: Tokens.spaceSm
                    Text {
                        text: "󰍹"
                        font.family: Tokens.iconFamily
                        font.pixelSize: Tokens.textSection
                        color: islandShape.mutedForeground
                        Accessible.ignored: true
                    }
                    Text {
                        text: qsTr("Control Center")
                        font.family: Tokens.fontFamily
                        font.pixelSize: Tokens.textSmall
                        font.weight: Font.DemiBold
                        color: islandShape.foreground
                    }
                }

                RowLayout {
                    id: osdContent
                    visible: motion.mode === IslandState.State.OSD
                    anchors.centerIn: parent
                    width: Math.max(1, islandWindow.capsuleWidth(IslandState.State.OSD) - 28)
                    height: 34
                    spacing: 10
                    readonly property bool microphone: islandWindow.osdKind === "microphone"
                    readonly property color ink: microphone && islandWindow.osdProgress === 0
                        ? Tokens.danger : Tokens.accent

                    Rectangle {
                        Layout.preferredWidth: 32
                        Layout.preferredHeight: 32
                        radius: 16
                        color: Qt.rgba(osdContent.ink.r, osdContent.ink.g, osdContent.ink.b, 0.12)
                        Shape {
                            id: osdRing
                            objectName: "feedbackOsdRing"
                            anchors.fill: parent
                            visible: !osdContent.microphone
                            preferredRendererType: Shape.CurveRenderer
                            property real displayedProgress: islandWindow.osdFill
                            Behavior on displayedProgress {
                                enabled: !islandWindow.reduceMotion && osdContent.visible && !osdContent.microphone
                                onEnabledChanged: if (!enabled && animation?.running)
                                    osdRing.displayedProgress = Qt.binding(() => islandWindow.osdFill)
                                NumberAnimation { duration: Tokens.fastMotion; easing.type: Easing.OutCubic }
                            }
                            ShapePath {
                                fillColor: "transparent"
                                strokeColor: osdContent.ink
                                strokeWidth: 2
                                capStyle: ShapePath.RoundCap
                                PathAngleArc {
                                    centerX: 16; centerY: 16
                                    radiusX: 14; radiusY: 14
                                    startAngle: -90
                                    sweepAngle: 360 * (islandWindow.reduceMotion
                                        ? islandWindow.osdFill : osdRing.displayedProgress)
                                }
                            }
                        }
                        Text {
                            anchors.centerIn: parent
                            text: islandWindow.osdIcon
                            font.family: Tokens.iconFamily
                            font.pixelSize: 15
                            color: osdContent.ink
                        }
                    }

                    Text {
                        Layout.fillWidth: true
                        text: islandWindow.osdTitle
                        font.family: Tokens.fontFamily
                        font.pixelSize: Tokens.textBody
                        font.weight: Font.Medium
                        color: Tokens.text_secondary
                        elide: Text.ElideRight
                    }
                    Text {
                        objectName: "feedbackOsdReadout"
                        text: islandWindow.osdReadout
                        font.family: Tokens.fontFamily
                        font.pixelSize: 17
                        font.weight: Font.DemiBold
                        font.features: { "tnum": 1 }
                        color: Tokens.text_primary
                    }
                }

                Loader {
                    id: activityContent
                    active: motion.shownPayload !== null
                    asynchronous: islandWindow.hoverPreview && !islandWindow.reduceMotion
                    visible: status === Loader.Ready
                    anchors.centerIn: parent
                    width: motion.dimensions.width
                    height: motion.dimensions.height
                    // Keep the full text layout inside the moving rim, including on reversal.
                    scale: islandWindow.reduceMotion ? 1 : Math.min(1,
                        parent.width / Math.max(1, width), parent.height / Math.max(1, height))
                    focus: islandWindow.activityExpanded
                    source: "ActivityContent.qml"
                    onLoaded: {
                        item.activity = Qt.binding(() => motion.shownPayload);
                        item.identity = Qt.binding(() => motion.shownIdentity);
                        item.focusDraft = Qt.binding(() => islandWindow.focusDraft);
                        item.expanded = Qt.binding(() => motion.mode === IslandState.State.ACTIVITY_EXPANDED);
                        item.otherCount = Qt.binding(() => Math.max(0, islandWindow.activeChoices.length
                            - (islandWindow.presentation === "split" ? 1 : 0)
                            - (motion.shownPayload?.status === "ready" ? 0 : 1)));
                        item.nextTitle = Qt.binding(() => islandWindow.nextActivity?.title ?? "");
                        item.inlineFeedback = Qt.binding(() => inlineOsdTimer.running
                            ? qsTr("%1 · %2").arg(islandWindow.osdTitle).arg(islandWindow.osdReadout)
                            : islandWindow.focusStartError);
                        item.foreground = Qt.binding(() => islandShape.foreground);
                    }
                }
                Connections {
                    target: activityContent.item
                    function onOpened(): void { islandWindow.pinActivity(motion.shownIdentity); }
                    function onDismissed(): void { islandWindow.dismissCard(); }
                    function onNextRequested(): void { islandWindow.selectNextActivity(); }
                    function onFocusDraftEdited(value: var): void {
                        if (motion.current) islandWindow.focusDraft = value;
                    }
                    function onFocusStartRequested(minutes: int, isBreak: bool): void {
                        if (motion.current && islandWindow.primaryActivity?.status === "ready"
                            && islandWindow.primaryActivity.kind === "focus")
                            islandWindow.focusStartRequested(minutes, isBreak);
                    }
                    function onControlRequested(action: string): void {
                        if (action === "start-stopwatch") {
                            if (motion.current && islandWindow.primaryActivity?.id === "stopwatch-ready")
                                islandWindow.stopwatchStartRequested();
                        } else if (action === "browse-media") {
                            if (motion.current && islandWindow.primaryActivity?.id === "media-ready") {
                                islandWindow.collapse();
                                islandWindow.browseMediaRequested();
                            }
                        } else if (motion.current || motion.shownPayload?.kind !== "focus") {
                            const resetFocus = action === "reset" && motion.shownPayload?.kind === "focus";
                            const pinned = islandWindow.activityExpanded;
                            islandWindow.activityControl(motion.shownIdentity, action);
                            if (resetFocus && islandWindow.activityChoices.some(choice => choice.key === islandWindow.focusReadyKey)) {
                                if (pinned) islandWindow.pinnedActivityKey = islandWindow.focusReadyKey;
                                else if (islandWindow.hoverPreview) islandWindow.hoverActivityKey = islandWindow.focusReadyKey;
                            }
                        }
                    }
                }

                Loader {
                    id: expandedMediaContent
                    active: islandWindow.hasMedia || motion.mode === IslandState.State.EXPANDED
                    asynchronous: true
                    focus: islandWindow.isPinned
                    visible: motion.mode === IslandState.State.EXPANDED
                    anchors.horizontalCenter: parent.horizontalCenter
                    y: islandWindow.expandedInset
                    width: Math.max(1, islandWindow.capsuleWidth(IslandState.State.EXPANDED) - 2 * islandWindow.expandedInset)
                    height: islandWindow.trackingHeight - 2 * islandWindow.expandedInset
                    // Follow the opening rim without laying out the timeline on every frame.
                    transformOrigin: Item.Top
                    scale: islandWindow.reduceMotion ? 1 : Math.max(0, Math.min(1,
                        (parent.width - 2 * islandWindow.expandedInset) / width,
                        (parent.height - 2 * islandWindow.expandedInset) / height))
                    opacity: Math.max(0, Math.min(1, (scale - 0.5) * 3))

                    readonly property bool seekAvailable: Media.activePlayer !== null
                        && Media.activePlayer.canSeek && Media.length > 0
                    readonly property bool shuffleAvailable: Media.activePlayer !== null
                        && Media.activePlayer.canControl && Media.activePlayer.shuffleSupported
                    readonly property bool loopAvailable: Media.activePlayer !== null
                        && Media.activePlayer.canControl && Media.activePlayer.loopSupported

                    sourceComponent: ColumnLayout {
                        id: playerControls
                        spacing: 4
                        readonly property bool narrow: expandedMediaContent.width < 244
                        readonly property bool seeking: progressBarTrack.pressed
                        readonly property string actionHint: [shuffle, previous, primaryPlay, nextTrack, repeatMode]
                            .find(button => button.enabled && button.hovered)?.text ?? ""

                        // MPRIS reports position on demand between player events.
                        Timer {
                            interval: 1000
                            repeat: true
                            running: islandWindow.activeMode === IslandState.State.EXPANDED && Media.isPlaying && Media.length > 0
                                && Media.activePlayer?.positionSupported && !progressBarTrack.pressed
                            onTriggered: Media.activePlayer?.positionChanged()
                        }

                        function focusPrimaryControl(): void {
                            const control = primaryPlay.enabled ? primaryPlay : playerControls;
                            control.forceActiveFocus(Qt.TabFocusReason);
                        }

                        Item { Layout.fillHeight: true }

                        RowLayout {
                            Layout.fillWidth: true
                            visible: Media.length > 0
                            spacing: 6
                            Text {
                                text: Media.formatTime(Media.position)
                                font.family: Tokens.fontFamily
                                font.pixelSize: Tokens.textSmall
                                font.features: { "tnum": 1 }
                                color: Tokens.text_secondary
                            }
                            T.Slider {
                                id: progressBarTrack
                                objectName: "mediaSeekTimeline"
                                Layout.fillWidth: true
                                implicitHeight: 20
                                horizontalPadding: 0
                                enabled: expandedMediaContent.seekAvailable
                                hoverEnabled: true
                                live: false
                                to: Media.length || 1
                                value: Media.position
                                stepSize: 1
                                Accessible.name: qsTr("Playback position")
                                readonly property real travel: Math.max(1, availableWidth - handle.width)
                                readonly property real pointerFraction: Math.max(0, Math.min(1,
                                    (seekHover.point.position.x - leftPadding - handle.width / 2) / travel))
                                readonly property real previewPosition: pressed ? position
                                    : mirrored ? 1 - pointerFraction : pointerFraction
                                readonly property real previewX: leftPadding + handle.width / 2
                                    + travel * (mirrored ? 1 - previewPosition : previewPosition)
                                HoverHandler {
                                    id: seekHover
                                    enabled: progressBarTrack.enabled
                                    cursorShape: Qt.PointingHandCursor
                                }
                                Text {
                                    id: seekHint
                                    objectName: "mediaSeekPreview"
                                    visible: progressBarTrack.enabled && (progressBarTrack.pressed
                                        ? progressBarTrack.seekingPlayer === Media.activePlayer : seekHover.hovered)
                                    Accessible.ignored: true
                                    x: Math.min(parent.width - width, Math.max(mediaIdentity.artSize + Tokens.spaceSm
                                        - parent.x, progressBarTrack.previewX - width / 2))
                                    y: -14
                                    height: 18
                                    leftPadding: 6
                                    rightPadding: 6
                                    verticalAlignment: Text.AlignVCenter
                                    text: visible ? Media.formatTime(progressBarTrack.valueAt(progressBarTrack.previewPosition)) : ""
                                    font.family: Tokens.fontFamily
                                    font.pixelSize: Tokens.textSmall
                                    font.weight: Font.DemiBold
                                    font.features: { "tnum": 1 }
                                    color: Tokens.on_accent
                                    Rectangle {
                                        z: -1
                                        anchors.fill: parent
                                        radius: height / 2
                                        color: coverTint.ink
                                    }
                                }
                                property var seekingPlayer: null
                                onEnabledChanged: if (!enabled) seekingPlayer = null
                                Connections {
                                    target: Media
                                    function onActivePlayerChanged(): void { progressBarTrack.seekingPlayer = null; }
                                }
                                Connections {
                                    target: progressBarTrack.seekingPlayer
                                    function onTrackChanged(): void { progressBarTrack.seekingPlayer = null; }
                                }
                                onPressedChanged: {
                                    if (pressed) {
                                        seekingPlayer = Media.activePlayer;
                                        return;
                                    }
                                    const sameTrack = seekingPlayer && seekingPlayer === Media.activePlayer;
                                    seekingPlayer = null;
                                    if (sameTrack && enabled && islandWindow.activeMode === IslandState.State.EXPANDED) {
                                        Media.setPosition(valueAt(position));
                                    } else {
                                        // Slider applies the drag locally on release even when the seek was cancelled.
                                        value = Qt.binding(() => Media.position);
                                    }
                                }
                                onMoved: if (!pressed && islandWindow.activeMode === IslandState.State.EXPANDED)
                                    Media.setPosition(value)
                                background: Rectangle {
                                    x: progressBarTrack.leftPadding + progressBarTrack.handle.width / 2
                                    y: (progressBarTrack.height - height) / 2
                                    width: progressBarTrack.travel
                                    height: progressBarTrack.pressed ? 6 : 4
                                    radius: height / 2
                                    color: Qt.alpha(islandShape.foreground, 0.14)
                                    Rectangle {
                                        width: parent.width * progressBarTrack.position
                                        x: progressBarTrack.mirrored ? parent.width - width : 0
                                        height: parent.height
                                        radius: parent.radius
                                        color: coverTint.ink
                                    }
                                    Rectangle {
                                        visible: seekHint.visible && !progressBarTrack.pressed
                                        anchors.verticalCenter: parent.verticalCenter
                                        x: progressBarTrack.previewX - parent.x - width / 2
                                        width: 2
                                        height: 10
                                        radius: 1
                                        color: islandShape.foreground
                                    }
                                }
                                handle: Rectangle {
                                    width: 8; height: 8; radius: 4
                                    x: progressBarTrack.leftPadding + progressBarTrack.visualPosition
                                        * progressBarTrack.travel
                                    y: (progressBarTrack.height - height) / 2
                                    color: coverTint.ink
                                    opacity: progressBarTrack.enabled && (progressBarTrack.hovered
                                        || progressBarTrack.pressed || progressBarTrack.visualFocus) ? 1 : 0
                                    scale: 0.75 + 0.25 * opacity
                                    Behavior on opacity {
                                        enabled: !islandWindow.reduceMotion
                                        NumberAnimation { duration: 100; easing.type: Easing.OutQuad }
                                    }
                                }
                            }
                            Text {
                                text: Media.formatTime(Media.length)
                                font.family: Tokens.fontFamily
                                font.pixelSize: Tokens.textSmall
                                font.features: { "tnum": 1 }
                                color: Tokens.text_secondary
                            }
                        }

                        RowLayout {
                            Layout.fillWidth: true
                            spacing: playerControls.narrow ? 2 : 6
                            IslandButton {
                                id: shuffle
                                objectName: "mediaShuffleButton"
                                accent: coverTint.ink
                                text: qsTr("Shuffle")
                                glyph: "󰒟"
                                enabled: expandedMediaContent.shuffleAvailable
                                highlighted: Media.activePlayer?.shuffle ?? false
                                Accessible.checkable: true
                                Accessible.checked: highlighted
                                onClicked: Media.activePlayer.shuffle = !Media.activePlayer.shuffle
                            }
                            Item { Layout.fillWidth: true }
                            IslandButton {
                                id: previous
                                objectName: "mediaPreviousButton"
                                horizontalPadding: playerControls.narrow ? 2 : 6
                                accent: coverTint.ink
                                glyphObjectName: "mediaPreviousActionLabel"
                                text: Media.canPrev ? qsTr("Previous track") : qsTr("Back 10 seconds")
                                glyph: !Media.canPrev && expandedMediaContent.seekAvailable ? "−10s" : "󰒮"
                                font.pixelSize: !Media.canPrev && expandedMediaContent.seekAvailable ? 12 : 20
                                enabled: islandWindow.hasMedia && (Media.canPrev || expandedMediaContent.seekAvailable)
                                onClicked: {
                                    if (Media.canPrev) Media.previous();
                                    else Media.setPosition(Media.position - 10);
                                }
                            }
                            IslandButton {
                                id: primaryPlay
                                objectName: "mediaPlayButton"
                                accent: coverTint.ink
                                Layout.preferredWidth: playerControls.narrow ? 46 : 58
                                Layout.preferredHeight: 36
                                leftInset: playerControls.narrow ? 4 : 8
                                rightInset: leftInset
                                topInset: 4
                                bottomInset: 4
                                prominent: true
                                enabled: islandWindow.hasMedia && Media.canToggle
                                text: Media.isPlaying ? qsTr("Pause") : qsTr("Play")
                                glyph: Media.isPlaying ? "󰏤" : "󰐊"
                                font.pixelSize: 22
                                onClicked: Media.togglePlaying()
                            }
                            IslandButton {
                                id: nextTrack
                                objectName: "mediaNextButton"
                                horizontalPadding: playerControls.narrow ? 2 : 6
                                accent: coverTint.ink
                                glyphObjectName: "mediaNextActionLabel"
                                text: Media.canNext ? qsTr("Next track") : qsTr("Forward 10 seconds")
                                glyph: !Media.canNext && expandedMediaContent.seekAvailable ? "+10s" : "󰒭"
                                font.pixelSize: !Media.canNext && expandedMediaContent.seekAvailable ? 12 : 20
                                enabled: islandWindow.hasMedia && (Media.canNext || expandedMediaContent.seekAvailable)
                                onClicked: {
                                    if (Media.canNext) Media.next();
                                    else Media.setPosition(Media.position + 10);
                                }
                            }
                            Item { Layout.fillWidth: true }
                            IslandButton {
                                id: repeatMode
                                objectName: "mediaLoopButton"
                                accent: coverTint.ink
                                text: Media.activePlayer?.loopState === Media.loopTrack ? qsTr("Repeat track")
                                    : highlighted ? qsTr("Repeat playlist") : qsTr("Repeat off")
                                glyph: Media.activePlayer?.loopState === Media.loopTrack ? "󰑗" : "󰑖"
                                enabled: expandedMediaContent.loopAvailable
                                highlighted: (Media.activePlayer?.loopState ?? Media.loopNone) !== Media.loopNone
                                onClicked: Media.cycleLoop()
                            }
                        }
                    }
                }
            }

            Item {
                id: mediaIdentity
                objectName: "islandMediaIdentity"
                enabled: !islandWindow.dashboardShowing
                anchors.horizontalCenter: parent.horizontalCenter
                width: visible ? islandContainer.stripWidth : 0
                height: visible ? islandContainer.stripHeight : 0
                clip: true
                opacity: islandContainer.stripOpacity * motion.mediaOpacity
                visible: opacity > 0
                readonly property real expansion: Math.max(0, Math.min(1,
                    (height - islandWindow.idleHeight) / (islandWindow.trackingHeight - islandWindow.idleHeight)))
                readonly property real artSize: 24 + 30 * expansion
                readonly property bool browser: islandWindow.shelfEnabled
                    && IslandState.isBrowserPlayer(Media.activePlayer?.desktopEntry || Media.activePlayer?.identity)
                property string failedCover: ""
                readonly property bool useIcon: islandWindow.shelfEnabled && !!islandWindow.playerIcon
                    && (!shownTrack.art || shownTrack.art === failedCover || (browser && expansion < 0.5))
                readonly property real clockOpacity: islandWindow.shelfEnabled ? Math.max(0, 1 - 5 * expansion) : 0

                IslandArtworkTint {
                    id: coverTint
                    artwork: expandedArtwork
                    enabled: islandWindow.shelfEnabled && !mediaIdentity.useIcon && !islandWindow.efficiencyPresentation
                    reduceMotion: islandWindow.reduceMotion
                }

                readonly property var track: ({
                    title: Media.trackTitle,
                    detail: Media.trackArtist || Media.trackAlbum || Media.activePlayer?.identity || "",
                    art: Media.trackArtUrl
                })
                property var shownTrack: ({ title: "", detail: "", art: "" })
                property real trackTravel: 0
                readonly property real trackOpacity: islandWindow.reduceMotion ? 1 : 1 - Math.abs(trackTravel)
                readonly property real trackOffset: islandWindow.reduceMotion ? 0 : 7 * trackTravel
                onTrackChanged: Qt.callLater(syncTrack)
                onVisibleChanged: Qt.callLater(syncTrack)
                Component.onCompleted: shownTrack = track
                Connections {
                    target: islandWindow
                    function onReduceMotionChanged(): void { mediaIdentity.syncTrack(); }
                }
                function syncTrack(): void {
                    if (!visible || islandWindow.reduceMotion) {
                        trackTransition.stop();
                        trackTravel = 0;
                        shownTrack = track;
                    } else if (!trackTransition.running && shownTrack !== track) {
                        trackTransition.start();
                    }
                }
                SequentialAnimation {
                    id: trackTransition
                    onFinished: mediaIdentity.syncTrack()
                    NumberAnimation {
                        target: mediaIdentity
                        property: "trackTravel"
                        to: -1
                        duration: 100
                        easing.type: Easing.InQuad
                    }
                    ScriptAction { script: mediaIdentity.shownTrack = mediaIdentity.track }
                    NumberAnimation {
                        target: mediaIdentity
                        property: "trackTravel"
                        from: 1
                        to: 0
                        duration: Tokens.popupEnterMotion
                        easing.type: Easing.OutQuad
                    }
                }

                Row {
                    id: mediaWaveform
                    objectName: "islandMediaWaveform"
                    anchors.right: parent.right
                    anchors.rightMargin: trackControl.x + 2
                    y: trackControl.y + (trackControl.height - height) / 2
                    height: 16 + 6 * mediaIdentity.expansion
                    spacing: 2
                    visible: opacity > 0
                    opacity: 1 - mediaIdentity.expansion
                    readonly property bool paused: islandWindow.shelfEnabled && !Media.isPlaying
                    readonly property real amplitude: !mediaIdentity.visible || islandWindow.reduceMotion ? 0 :
                        Math.sqrt(Math.max(0, Math.min(1, islandWindow.audioPeak)))
                    Accessible.role: Accessible.StaticText
                    Accessible.name: Media.isPlaying ? qsTr("Playing") : qsTr("Paused")
                    Repeater {
                        id: waveBars
                        model: [0.45, 0.72, 1, 0.80, 0.55]
                        Rectangle {
                            required property int index
                            required property real modelData
                            width: 3
                            opacity: !mediaWaveform.paused || index === 1 || index === 3 ? 1 : 0
                            height: mediaWaveform.paused ? 12 : 3 + (Media.isPlaying ? (6 + 15 * mediaWaveform.amplitude) * modelData : 0)
                                * (0.75 + 0.25 * mediaIdentity.expansion)
                            anchors.verticalCenter: parent.verticalCenter
                            radius: width / 2
                            color: islandWindow.shelfEnabled ? coverTint.ink
                                : Media.isPlaying ? islandShape.foreground : islandShape.mutedForeground
                            Behavior on height {
                                enabled: islandWindow.waveformActive
                                NumberAnimation { duration: 75 + index * 11; easing.type: Easing.OutQuad }
                            }
                        }
                    }
                }

                Text {
                    objectName: "islandMediaClock"
                    anchors.horizontalCenter: parent.horizontalCenter
                    y: trackControl.y + (trackControl.height - height) / 2
                    visible: opacity > 0
                    opacity: mediaIdentity.clockOpacity
                    text: visible ? Qt.formatTime(islandWindow.islandDate, "hh:mm") : ""
                    font.family: Tokens.fontFamily
                    font.features: { "tnum": 1 }
                    font.pixelSize: Tokens.textBody
                    font.weight: Font.DemiBold
                    color: islandShape.foreground
                    Accessible.role: Accessible.StaticText
                }

                RowLayout {
                    id: mediaActions
                    visible: motion.mode === IslandState.State.EXPANDED && motion.targetingMedia && opacity > 0
                    enabled: visible && contentViewport.enabled && opacity > 0.9
                    opacity: Math.max(0, 2 * mediaIdentity.expansion - 1)
                    anchors.right: parent.right
                    anchors.rightMargin: islandWindow.expandedInset
                    y: islandWindow.expandedInset
                    spacing: Tokens.spaceXs
                    IslandButton {
                        visible: !!islandWindow.nextActivity
                        Layout.maximumWidth: 116
                        glyph: mediaIdentity.width >= 340 ? islandWindow.nextActivity?.title ?? "" : qsTr("Next")
                        text: qsTr("Next activity: %1").arg(islandWindow.nextActivity?.title ?? "")
                        font.family: Tokens.fontFamily
                        font.pixelSize: Tokens.textSmall
                        horizontalPadding: 10
                        restingFill: Qt.alpha(islandShape.foreground, 0.08)
                        onClicked: islandWindow.selectNextActivity()
                    }
                    IslandButton {
                        glyph: "󰅖"
                        text: qsTr("Dismiss media")
                        restingFill: Qt.alpha(islandShape.foreground, 0.08)
                        onClicked: islandWindow.dismissCard()
                    }
                }

                T.AbstractButton {
                    id: trackControl
                    objectName: "islandMediaTrack"
                    x: Tokens.spaceSm + (islandWindow.expandedInset - Tokens.spaceSm) * mediaIdentity.expansion
                    y: Tokens.spaceXs + (islandWindow.expandedInset - Tokens.spaceXs) * mediaIdentity.expansion
                    width: Math.max(0, mediaIdentity.width - 2 * x
                        - (mediaActions.visible ? mediaActions.width + Tokens.spaceSm : Tokens.rowHeight))
                    height: mediaIdentity.artSize
                    readonly property bool canRaise: islandWindow.isPinned && Media.activePlayer?.canRaise === true
                    enabled: motion.targetingMedia && (!islandWindow.isPinned || canRaise) && mediaIdentity.opacity > 0.5
                    focusPolicy: Qt.NoFocus
                    hoverEnabled: true
                    text: mediaIdentity.shownTrack.title
                    Accessible.name: qsTr("Open player: %1").arg(text)
                    onClicked: {
                        if (canRaise) {
                            Media.activePlayer.raise();
                            islandWindow.collapse();
                        } else islandWindow.pinActivity("media");
                    }
                    HoverHandler { enabled: trackControl.enabled; cursorShape: Qt.PointingHandCursor }
                    contentItem: Item {
                        Item {
                            id: artwork
                            width: 54
                            height: width
                            scale: mediaIdentity.artSize / width
                            opacity: mediaIdentity.trackOpacity
                            transformOrigin: Item.TopLeft
                            Rectangle {
                                id: sleeve
                                anchors.fill: parent
                                radius: islandWindow.shelfEnabled
                                    ? 27 + (Tokens.cardRadius - 27) * mediaIdentity.expansion : Tokens.cardRadius
                                color: Tokens.cardFill

                                RotationAnimator on rotation {
                                    running: islandWindow.shelfEnabled && mediaIdentity.visible && !mediaIdentity.useIcon
                                        && !mediaIdentity.browser && expandedArtwork.status === Image.Ready
                                        && islandWindow.activeMode === IslandState.State.MEDIA && !islandWindow.minimal
                                        && mediaIdentity.expansion === 0 && !islandWindow.reduceMotion
                                        && !islandWindow.efficiencyPresentation && Media.isPlaying
                                    from: 0
                                    to: 360
                                    duration: 14000
                                    loops: Animation.Infinite
                                    onStopped: sleeve.rotation = 0
                                }

                                Image {
                                    id: expandedArtwork
                                    anchors.fill: parent
                                    source: !motion.showingMedia || !islandWindow.hasMedia ? ""
                                        : mediaIdentity.useIcon ? islandWindow.playerIcon : mediaIdentity.shownTrack.art
                                    onStatusChanged: {
                                        if (!mediaIdentity.useIcon && status === Image.Error)
                                            mediaIdentity.failedCover = mediaIdentity.shownTrack.art;
                                        else if (!mediaIdentity.useIcon && status === Image.Ready)
                                            mediaIdentity.failedCover = "";
                                    }
                                    sourceSize: Qt.size(Math.ceil(54 * Screen.devicePixelRatio),
                                                        Math.ceil(54 * Screen.devicePixelRatio))
                                    fillMode: Image.PreserveAspectCrop
                                    asynchronous: true
                                    opacity: status === Image.Ready ? 1 : 0
                                    visible: opacity > 0
                                    Behavior on opacity {
                                        enabled: !islandWindow.reduceMotion
                                        NumberAnimation { duration: Tokens.fastMotion }
                                    }
                                    layer.enabled: visible
                                    layer.effect: MultiEffect {
                                        maskEnabled: true
                                        maskSource: artworkMask
                                    }
                                }

                                Rectangle {
                                    id: artworkMask
                                    anchors.fill: parent
                                    radius: parent.radius
                                    layer.enabled: expandedArtwork.layer.enabled
                                    visible: false
                                }

                                Text {
                                    objectName: "expandedArtworkFallback"
                                    anchors.centerIn: parent
                                    visible: !expandedArtwork.visible
                                    text: "󰎆"
                                    font.family: Tokens.iconFamily
                                    font.pixelSize: 25
                                    color: Tokens.accent
                                    Accessible.ignored: true
                                }
                            }
                        }

                        Item {
                            id: trackMetadata
                            objectName: "islandMediaMetadata"
                            x: mediaIdentity.artSize + Tokens.spaceSm + Tokens.spaceXs * mediaIdentity.expansion
                            anchors.verticalCenter: parent.verticalCenter
                            anchors.alignWhenCentered: false
                            width: Math.max(0, parent.width - x)
                            height: trackTitle.implicitHeight
                                + (trackDetail.implicitHeight + Tokens.spaceXs) * mediaIdentity.expansion
                            visible: opacity > 0
                            opacity: mediaIdentity.trackOpacity * (islandWindow.shelfEnabled
                                ? Math.max(0, Math.min(1, (mediaIdentity.expansion - 0.2) * 2.5)) : 1)
                            transform: Translate { y: mediaIdentity.trackOffset }
                            layer.enabled: !islandWindow.efficiencyPresentation && !islandWindow.reduceMotion
                                && mediaIdentity.visible && trackTransition.running
                            layer.effect: MultiEffect {
                                blurEnabled: true
                                blurMax: 4
                                blur: Math.abs(mediaIdentity.trackTravel)
                            }

                            Text {
                                id: trackTitle
                                width: parent.width
                                text: trackControl.text
                                textFormat: Text.PlainText
                                font.family: Tokens.fontFamily
                                font.pixelSize: Tokens.textSection
                                font.weight: Font.DemiBold
                                color: trackControl.enabled && trackControl.hovered && islandShape.wallpaperStrength === 0
                                    ? Tokens.accent : islandShape.foreground
                                elide: Text.ElideRight
                                Accessible.ignored: trackControl.enabled
                            }

                            Text {
                                id: trackDetail
                                y: trackTitle.implicitHeight + Tokens.spaceXs
                                width: parent.width
                                readonly property string hint: mediaActions.enabled && width >= 90
                                    ? islandWindow.expandedPlayer?.actionHint ?? "" : ""
                                text: inlineOsdTimer.running
                                    ? qsTr("%1 · %2").arg(islandWindow.osdTitle).arg(islandWindow.osdReadout)
                                    : hint || mediaIdentity.shownTrack.detail
                                textFormat: Text.PlainText
                                font.family: Tokens.fontFamily
                                font.pixelSize: Tokens.textSmall
                                color: !inlineOsdTimer.running ? (hint ? coverTint.ink : Tokens.text_secondary)
                                    : islandWindow.osdKind === "microphone" && islandWindow.osdProgress === 0
                                        ? Tokens.danger : Tokens.accent
                                elide: Text.ElideRight
                                opacity: mediaIdentity.expansion
                                visible: opacity > 0 && text.length > 0
                            }
                        }
                    }
                }
            }

            Loader {
                id: shelfTray
                active: islandWindow.trayOpen
                focus: active
                anchors.centerIn: parent
                width: islandWindow.shelfSize.tray
                height: islandWindow.currentDims.height
                enabled: active && opacity > 0.95 && !islandWindow.yieldInput
                scale: active ? Math.min(1, islandShape.pillWidth / width, islandShape.pillHeight / height) : 1
                opacity: active ? Math.max(0, (scale - 0.78) / 0.22) : 0
                source: active ? "IslandTray.qml" : ""
                onLoaded: {
                    item.dragSession = Qt.binding(() => islandWindow.dragSession);
                    item.dragEnabled = Qt.binding(() => islandWindow.dragEnabled);
                    item.manageRequested.connect(islandWindow.requestFileTray);
                    item.capturesRequested.connect(islandWindow.requestCaptures);
                    item.dismissed.connect(islandWindow.collapse);
                }
                onEnabledChanged: if (enabled && item) item.initialFocus()
            }

            Rectangle {
                anchors.fill: parent
                radius: islandShape.r
                visible: fileDrop.containsDrag
                color: Qt.alpha(Tokens.accent, 0.22)
                border.color: Tokens.accent
                border.width: 2
            }

            IslandSatellite {
                id: satellite
                opacity: dashboard.islandOpacity
                choice: islandWindow.presentation === "split" ? islandWindow.activeChoices[1] : null
                fill: islandWindow.islandColor
                reduceMotion: islandWindow.reduceMotion
                onSelected: key => islandWindow.pinActivity(key)
            }
            T.AbstractButton {
                id: minimalControl
                anchors.fill: parent
                // Use the moving rim as the clock, including a reversal during the drag.
                opacity: !islandWindow.activeChoices.length ? 0
                    : islandWindow.reduceMotion ? (islandWindow.minimal ? 1 : 0)
                    : Math.max(0, Math.min(1, (138 - islandShape.pillWidth) / 96))
                visible: opacity > 0
                enabled: islandWindow.minimal && opacity > 0.8
                text: islandWindow.activeChoices[0]?.title ?? ""
                Accessible.name: qsTr("Expand %1").arg(text)
                onClicked: islandWindow.pinActivity(islandWindow.activeChoices[0]?.key ?? "")
                contentItem: Text {
                    font.family: Tokens.iconFamily
                    font.pixelSize: 16
                    color: islandShape.foreground
                    text: islandWindow.primaryActivity?.glyph || IslandState.activityGlyph(islandWindow.primaryActivity?.kind)
                    horizontalAlignment: Text.AlignHCenter
                    verticalAlignment: Text.AlignVCenter
                }
            }
        }

        Dashboard {
            id: dashboard
            anchors.fill: parent
            shellPresentation: islandWindow.shellPresentation
            dragSession: islandWindow.dragSession
            dragEnabled: islandWindow.dragEnabled
            notificationController: islandWindow.notificationController
            surface: islandContainer
            shape: islandShape
            reduceMotion: islandWindow.reduceMotion
            cardDimensions: islandWindow.dashboardDimensions
            revealProgress: {
                if (!islandWindow.dashboardShowing) return 0;
                if (reduceMotion) return expanded ? 1 : 0;
                const startHeight = Math.min(islandContainer.origin.height, cardDimensions.height - 1);
                const h = (shape.pillHeight - startHeight) / (cardDimensions.height - startHeight);
                return Math.max(0, Math.min(1, h));
            }
            onRequestSettings: islandWindow.requestSettings()
            onRequestRecording: islandWindow.requestRecording()
            onRequestPowerMenu: islandWindow.requestPowerMenu()
            onExpandedChanged: {
                if (expanded) {
                    islandWindow.collapse();
                    dismissTimer.stop();
                    islandWindow.osdAlert = null;
                    notificationBanners.dismissAll();
                } else if (revealProgress === 1) {
                    // A preview may have closed or the active player changed while hidden.
                    const dims = islandWindow.dimensionsFor(islandWindow.islandMode, false);
                    islandContainer.origin = Qt.size(dims.width, dims.height);
                }
            }
        }
    }
}
