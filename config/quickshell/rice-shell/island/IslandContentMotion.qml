pragma ComponentBehavior: Bound

import QtQuick
import "IslandState.js" as IslandState

QtObject {
    id: motion
    required property IslandShape shape
    required property var target
    required property var dimensions
    property bool reduceMotion: false
    property var retained: IslandState.State.IDLE
    readonly property var shown: reduceMotion ? target : retained
    readonly property string mode: typeof shown === "string" ? shown : IslandState.State.NOTIFICATION
    readonly property bool showingDashboard: mode === IslandState.State.DASHBOARD
    readonly property bool current: shown === target
    property real presence: current ? 1 : 0
    // Replace an outgoing payload only when invisible. Rapid changes coalesce at this boundary.
    onReduceMotionChanged: if (reduceMotion) retained = target
    onTargetChanged: if (reduceMotion || presence === 0) retained = target
    onPresenceChanged: if (presence === 0) retained = target
    Behavior on presence {
        id: fade
        enabled: !motion.reduceMotion
        NumberAnimation {
            duration: motion.showingDashboard ? 145 : fade.targetValue === 0 ? 45 : 160
            easing.type: fade.targetValue === 0
                ? (motion.showingDashboard ? Easing.InOutSine : Easing.OutQuad)
                : (motion.showingDashboard ? Easing.OutCubic : Easing.OutQuint)
        }
    }
    // Track identity stays visible while media changes between summary and controls.
    readonly property bool showingMedia: mode === IslandState.State.MEDIA || mode === IslandState.State.EXPANDED
    readonly property bool targetingMedia: target === IslandState.State.MEDIA || target === IslandState.State.EXPANDED
    property real mediaPresence: showingMedia && targetingMedia ? 1 : 0
    Behavior on mediaPresence {
        enabled: !motion.reduceMotion
        SmoothedAnimation { velocity: 10; maximumEasingTime: 28 }
    }
    readonly property real mediaOpacity: showingMedia
        ? (reduceMotion ? 1 : Math.min(mediaPresence, targetingMedia ? 1 : presence)) : 0
    readonly property real opacity: {
        if (reduceMotion) return 1;
        if (presence <= 0) return 0;
        const w = shape.pillWidth / Math.max(1, dimensions.width);
        const h = shape.pillHeight / Math.max(1, dimensions.height);
        const start = showingDashboard ? 0.18 : 0.40;
        const t = Math.max(0, Math.min(1, (Math.min(w, h, 1.7 / w, 3 / h) - start) / (0.98 - start)));
        return presence * t * t * (3 - 2 * t);
    }
}
