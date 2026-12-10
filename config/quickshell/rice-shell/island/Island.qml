pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import QtQuick.Shapes
import QtQuick.Effects
import QtQuick.Templates as T
import Quickshell
import Quickshell.Wayland
import "../theme"
import "../services"
import "../dashboard"
import "../dashboard/material" as DashboardMaterial
import "IslandState.js" as IslandState

PanelWindow {
    id: islandWindow

    required property ShellScreen targetScreen
    property bool reduceMotion: false
    property real audioPeak: 0
    readonly property bool waveformActive: hasMedia && mediaIdentity.visible && !reduceMotion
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
        // Include the overshoot from the media spring and the full top inset.
        const height = hasMedia ? trackingHeight + topGap + extraTopGap + 20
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
    // Keep the horizontal projection stable while Wayland negotiates a new buffer height.
    implicitWidth: dashboardLayerWidth
    implicitHeight: Math.min(targetScreen?.height ?? 1, Math.max(retainedLayerHeight, requestedLayerHeight))

    onDashboardShowingChanged: {
        if (!dashboardShowing && hoverHandler.hovered && hasMedia && !activeAlert && !modalOpen)
            hoverDwell.restart();
    }

    anchors.top: true
    anchors.left: true
    margins.left: layerLeftMargin

    exclusionMode: ExclusionMode.Ignore
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.namespace: "rice-island"
    WlrLayershell.keyboardFocus: dashboard.expanded ? WlrKeyboardFocus.Exclusive
        : (isPinned ? WlrKeyboardFocus.OnDemand : WlrKeyboardFocus.None)

    // During dashboard dismissal only the returning capsule accepts input.
    mask: Region {
        readonly property bool modal: islandWindow.modalOpen
        readonly property bool closingDashboard: dashboard.closing && !dashboard.expanded
        readonly property real pillTop: closingDashboard ? islandWindow.targetTopGap : islandContainer.y
        readonly property real pillHeight: closingDashboard ? islandWindow.currentDims.height : islandShape.pillHeight
        readonly property real pillRadius: modal ? 0 : closingDashboard
            ? Math.min(islandWindow.currentDims.radius, width / 2, pillHeight / 2) : islandShape.r
        item: modal ? scrim : null
        x: modal ? 0 : closingDashboard ? islandWindow.capsuleCenterX - width / 2 : islandContainer.x + islandShape.a
        y: modal ? 0 : Math.min(islandWindow.topGap, pillTop)
        width: modal ? 0 : closingDashboard ? islandWindow.currentDims.width : islandShape.pillWidth
        height: modal ? 0 : pillHeight + Math.max(0, pillTop - islandWindow.topGap)
        topLeftRadius: pillRadius
        topRightRadius: pillRadius
        bottomLeftRadius: pillRadius
        bottomRightRadius: pillRadius
    }

    signal requestDashboard(string tab)
    signal requestSettings()

    // State properties
    readonly property string activeMode: IslandState.resolveState(osdAlert, hasMedia, hoverPreview, isPinned, dashboard.expanded)
    property string previousMode: IslandState.State.IDLE
    property bool mediaBounce: false
    onActiveModeChanged: {
        mediaBounce = (previousMode === IslandState.State.MEDIA && activeMode === IslandState.State.EXPANDED)
            || (previousMode === IslandState.State.EXPANDED && activeMode === IslandState.State.MEDIA);
        previousMode = activeMode;
        if (activeMode !== IslandState.State.EXPANDED) inlineOsdTimer?.stop();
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
    readonly property bool modalOpen: isPinned || dashboard.expanded
    function toggleDashboard(tab: string): void {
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

    // OSD parameters
    property real osdProgress: IslandState.normalizeOsdProgress(Audio.volume, "volume")
    property string osdKind: "volume"
    readonly property real osdFill: IslandState.osdFill(osdProgress)
    property string osdIcon: Audio.muted ? "󰝟" : "󰕾"
    readonly property string osdTitle: osdKind === "brightness" ? qsTr("Brightness")
        : osdKind === "microphone" ? qsTr("Microphone")
        : osdProgress > 1 ? qsTr("Volume · Boost") : qsTr("Volume")
    readonly property string osdReadout: osdKind === "microphone"
        ? (osdProgress === 0 ? qsTr("Muted") : qsTr("On"))
        : Math.round(osdProgress * 100) + "%"

    // Synchronize dimensions based on active mode
    readonly property var dashboardDimensions: IslandState.dashboardGeometry(
        targetScreen?.width, targetScreen?.height, 7)
    function dimensionsFor(mode: string): var {
        if (mode === IslandState.State.DASHBOARD) return dashboardDimensions;
        const d = IslandState.targetDimensions(mode);
        d.width = Math.min(d.width, capsuleWidthLimit);
        return d;
    }
    readonly property var currentDims: dimensionsFor(activeMode)
    IslandContentMotion {
        id: motion
        shape: islandShape
        reduceMotion: islandWindow.reduceMotion
        target: islandWindow.activeMode
        dimensions: islandWindow.dimensionsFor(mode)
    }
    readonly property color islandColor: motion.mode === IslandState.State.IDLE
        ? Qt.alpha(DashboardMaterial.Tokens.glassTint, 0.94)
        : Qt.alpha(Tokens.panelFill, Tokens.panelOpacity)

    function capsuleWidth(mode: string): real {
        return Math.min(capsuleWidthLimit, IslandState.targetDimensions(mode).width);
    }

    function collapse(): void {
        hoverDwell.stop();
        hoverGrace.stop();
        hoverPreview = false;
        isPinned = false;
    }
    onHasMediaChanged: if (!hasMedia) collapse()
    onIsPinnedChanged: {
        pinnedFocusPending = isPinned;
        if (isPinned) {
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
        }
        if (!activeAlert && hoverHandler.hovered && hasMedia && !hoverPreview
            && !modalOpen && !dashboardShowing)
            hoverDwell.restart();
    }

    Timer {
        id: hoverDwell
        interval: 100
        onTriggered: {
            if (hoverHandler.hovered && islandWindow.hasMedia && !islandWindow.activeAlert
                && !islandWindow.modalOpen && !islandWindow.dashboardShowing)
                islandWindow.hoverPreview = true;
        }
    }
    Timer {
        id: hoverGrace
        interval: 220
        onTriggered: islandWindow.hoverPreview = false
    }

    Timer {
        id: inlineOsdTimer
        repeat: false
    }

    function triggerOsd(icon: string, progress: real, kind): void {
        if (dashboardShowing || activeAlert?.type === IslandState.State.NOTIFICATION) return;
        osdIcon = icon;
        osdKind = kind === "brightness" || kind === "microphone" ? kind : "volume";
        osdProgress = IslandState.normalizeOsdProgress(progress, osdKind);
        const duration = osdKind === "microphone" ? 1400 : 2200;
        if (activeMode === IslandState.State.EXPANDED) {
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
        if (modalOpen || dashboardShowing) return;
        dismissTimer.stop();
        osdAlert = null;
        notificationBanners.publish({
            type: IslandState.State.NOTIFICATION,
            notificationId: notificationId,
            summary: summary,
            body: body,
            appName: appName || "",
            appIcon: appIcon || "",
            actions: Array.isArray(actions)
                ? actions.filter(action => typeof action?.id === "string" && typeof action?.text === "string")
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
        enabled: islandWindow.isPinned && !dashboard.expanded
        context: Qt.WindowShortcut
        onActivated: islandWindow.collapse()
    }

    // Catch outside clicks without adding the rest of the output to the blur surface.
    PanelWindow {
        screen: islandWindow.targetScreen
        visible: islandWindow.modalOpen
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
        Item {
            id: islandContainer
            anchors.top: parent.top
            anchors.topMargin: islandWindow.topGapForHeight(islandShape.pillHeight)
            x: islandWindow.capsuleCenterX - width / 2 - dashboard.drawerOffset
            width: islandShape.width
            height: islandShape.height

            IslandShape {
                id: islandShape
                anchors.centerIn: parent
                targetGeometry: Qt.vector3d(islandWindow.currentDims.width,
                    islandWindow.currentDims.height, islandWindow.currentDims.radius)
                mediaBounce: islandWindow.mediaBounce
                reduceMotion: islandWindow.reduceMotion
                fillColor: islandWindow.islandColor
                borderColor: hoverHandler.hovered && !islandWindow.dashboardShowing
                    ? Qt.tint(Tokens.panelLine, Qt.alpha(Tokens.text_primary, 0.12)) : Tokens.panelLine
                wallpaperScreen: islandWindow.targetScreen
                wallpaperStrength: 0
                wallpaperOrigin: Qt.point(
                    islandWindow.layerLeftMargin + islandContainer.x, islandContainer.y)
                panelWeight: islandWindow.dashboardShowing
                    ? Math.min(1, Math.max(0, (pillHeight - islandWindow.idleHeight) / 84)) : 0
                panelTint: DashboardMaterial.Tokens.glassTint
                panelOpacity: DashboardMaterial.Tokens.panelOpacity
                panelRefraction: DashboardMaterial.Tokens.glassRimAccentWeight
                showAntiCorners: false
            }

            HoverHandler {
                id: hoverHandler
                margin: Math.max(0, islandContainer.y - islandWindow.topGap)
                onHoveredChanged: {
                    if (hovered) {
                        hoverGrace.stop();
                        if (islandWindow.activeMode === IslandState.State.MEDIA) hoverDwell.restart();
                    } else {
                        hoverDwell.stop();
                        if (islandWindow.hoverPreview) hoverGrace.restart();
                    }
                }
            }

            MouseArea {
                anchors.fill: parent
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
                enabled: !islandWindow.dashboardExpanded
                acceptedButtons: Qt.RightButton
                onTapped: {
                    islandWindow.collapse();
                    islandWindow.requestDashboard("");
                }
            }

            // Fixed target-size content is clipped by the animated body, not squeezed.
            Item {
                id: contentViewport
                enabled: !islandWindow.dashboardExpanded && motion.current
                    && opacity > (motion.mode === IslandState.State.EXPANDED ? 0.5 : 0.9)
                opacity: motion.mode === IslandState.State.DASHBOARD ? 0 : motion.opacity
                visible: opacity > 0
                scale: motion.mode === IslandState.State.EXPANDED
                    ? 1 - Math.min(0.025, 6 / Math.max(1, motion.dimensions.width)) * (1 - opacity) : 1
                transform: Translate {
                    y: motion.mode === IslandState.State.EXPANDED ? -8 * (1 - contentViewport.opacity) : 0
                }
                x: islandShape.a
                width: visible ? islandShape.pillWidth : 0
                height: visible ? islandShape.pillHeight : 0
                clip: true

                RowLayout {
                    id: idleContent
                    visible: motion.mode === IslandState.State.IDLE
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
                                NumberAnimation { duration: 180; easing.type: Easing.InOutQuad }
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
                    id: expandedMediaContent
                    active: islandWindow.hasMedia || motion.mode === IslandState.State.EXPANDED
                    asynchronous: true
                    focus: islandWindow.isPinned
                    visible: motion.mode === IslandState.State.EXPANDED
                    anchors.horizontalCenter: parent.horizontalCenter
                    y: Tokens.spaceMd
                    width: Math.max(1, islandWindow.capsuleWidth(IslandState.State.EXPANDED) - 32)
                    height: IslandState.targetDimensions(IslandState.State.EXPANDED).height - 24

                    readonly property bool seekAvailable: Media.activePlayer !== null
                        && Media.activePlayer.canSeek && Media.length > 0
                    readonly property bool shuffleAvailable: Media.activePlayer !== null
                        && Media.activePlayer.canControl && Media.activePlayer.shuffleSupported
                    readonly property bool loopAvailable: Media.activePlayer !== null
                        && Media.activePlayer.canControl && Media.activePlayer.loopSupported

                    sourceComponent: ColumnLayout {
                        id: playerControls
                        spacing: 4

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
                                text: Media.formatTime(progressBarTrack.pressed
                                    ? progressBarTrack.valueAt(progressBarTrack.position) : Media.position)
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
                                horizontalPadding: 4
                                enabled: expandedMediaContent.seekAvailable
                                hoverEnabled: true
                                live: false
                                to: Media.length || 1
                                value: Media.position
                                stepSize: 1
                                Accessible.name: qsTr("Playback position")
                                property var seekingPlayer: null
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
                                    if (sameTrack && enabled && islandWindow.activeMode === IslandState.State.EXPANDED)
                                        Media.setPosition(valueAt(position));
                                }
                                onMoved: if (!pressed) Media.setPosition(value)
                                background: Rectangle {
                                    x: progressBarTrack.leftPadding
                                    y: (progressBarTrack.height - height) / 2
                                    width: progressBarTrack.availableWidth
                                    height: 4
                                    radius: 2
                                    color: Tokens.surface_high
                                    Rectangle {
                                        width: parent.width * progressBarTrack.position
                                        x: progressBarTrack.mirrored ? parent.width - width : 0
                                        height: parent.height
                                        radius: parent.radius
                                        color: Tokens.accent
                                    }
                                }
                                handle: Rectangle {
                                    width: 8; height: 8; radius: 4
                                    x: progressBarTrack.leftPadding + progressBarTrack.visualPosition
                                        * progressBarTrack.availableWidth - width / 2
                                    y: (progressBarTrack.height - height) / 2
                                    color: Tokens.accent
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
                            spacing: 6
                            IslandButton {
                                objectName: "mediaShuffleButton"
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
                                objectName: "mediaPreviousButton"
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
                                Layout.preferredWidth: 58
                                Layout.preferredHeight: 36
                                leftInset: 8
                                rightInset: 8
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
                                objectName: "mediaNextButton"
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
                                objectName: "mediaLoopButton"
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
                x: islandShape.a
                width: visible ? islandShape.pillWidth : 0
                height: visible ? islandShape.pillHeight : 0
                clip: true
                opacity: motion.mediaOpacity
                visible: opacity > 0
                readonly property real expansion: Math.max(0, Math.min(1,
                    (height - islandWindow.idleHeight) / (islandWindow.trackingHeight - islandWindow.idleHeight)))
                readonly property real artSize: 24 + 30 * expansion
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
                        duration: 190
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
                    readonly property real amplitude: islandWindow.reduceMotion ? 0 :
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
                            height: 3 + (Media.isPlaying ? (3 + 18 * mediaWaveform.amplitude) * modelData : 0)
                                * (0.75 + 0.25 * mediaIdentity.expansion)
                            anchors.verticalCenter: parent.verticalCenter
                            radius: width / 2
                            color: Media.isPlaying ? islandShape.foreground : islandShape.mutedForeground
                            Behavior on height {
                                enabled: islandWindow.waveformActive
                                NumberAnimation { duration: 75 + index * 11; easing.type: Easing.OutQuad }
                            }
                        }
                    }
                }

                T.AbstractButton {
                    id: trackControl
                    objectName: "islandMediaTrack"
                    x: Tokens.spaceSm * (1 + mediaIdentity.expansion)
                    y: Tokens.spaceXs + Tokens.spaceMd * mediaIdentity.expansion
                    width: Math.max(0, mediaIdentity.width - 2 * x - Tokens.rowHeight)
                    height: mediaIdentity.artSize
                    enabled: motion.targetingMedia && !islandWindow.isPinned && mediaIdentity.opacity > 0.5
                    focusPolicy: Qt.NoFocus
                    hoverEnabled: true
                    text: mediaIdentity.shownTrack.title
                    Accessible.name: qsTr("Open player: %1").arg(text)
                    onClicked: islandWindow.isPinned = true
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
                                anchors.fill: parent
                                radius: Tokens.cardRadius
                                color: Tokens.cardFill

                                Image {
                                    id: expandedArtwork
                                    anchors.fill: parent
                                    source: motion.showingMedia && islandWindow.hasMedia ? mediaIdentity.shownTrack.art : ""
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
                            opacity: mediaIdentity.trackOpacity
                            transform: Translate { y: mediaIdentity.trackOffset }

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
                                text: inlineOsdTimer.running
                                    ? qsTr("%1 · %2").arg(islandWindow.osdTitle).arg(islandWindow.osdReadout)
                                    : mediaIdentity.shownTrack.detail
                                textFormat: Text.PlainText
                                font.family: Tokens.fontFamily
                                font.pixelSize: Tokens.textSmall
                                color: !inlineOsdTimer.running ? Tokens.text_secondary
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
        }

        Dashboard {
            id: dashboard
            anchors.fill: parent
            surface: islandContainer
            shape: islandShape
            reduceMotion: islandWindow.reduceMotion
            cardDimensions: islandWindow.dashboardDimensions
            revealProgress: motion.mode === IslandState.State.DASHBOARD ? motion.opacity : 0
            onRequestSettings: islandWindow.requestSettings()
            onExpandedChanged: {
                if (expanded) {
                    islandWindow.collapse();
                    dismissTimer.stop();
                    islandWindow.osdAlert = null;
                    notificationBanners.dismissAll();
                }
            }
        }
    }
}
