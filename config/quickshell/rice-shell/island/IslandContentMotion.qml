pragma ComponentBehavior: Bound

import QtQuick
import "IslandState.js" as IslandState
import "../services/ActivityState.js" as Activities

QtObject {
    id: motion
    required property IslandShape shape
    required property var target
    required property var dimensions
    property string targetIdentity: ""
    property var payload: null
    property bool reduceMotion: false
    property bool presentingHeader: false
    property var retained: IslandState.State.IDLE
    property string retainedIdentity: ""
    property var retainedPayload: null
    readonly property string shownIdentity: reduceMotion ? targetIdentity : retainedIdentity
    readonly property var shownPayload: reduceMotion ? payload : retainedPayload
    readonly property var shown: reduceMotion ? target : retained
    readonly property string mode: typeof shown === "string" ? shown : IslandState.State.NOTIFICATION
    readonly property bool current: shown === target && shownIdentity === targetIdentity
    property real presence: current ? 1 : 0
    // Replace an outgoing payload only when invisible. Rapid changes coalesce at this boundary.
    function retainTarget(): void {
        retainedPayload = payload;
        retainedIdentity = targetIdentity;
        retained = target;
    }
    onReduceMotionChanged: if (reduceMotion) retainTarget()
    onTargetChanged: if (reduceMotion || presence === 0) Qt.callLater(retainIfHidden)
    onTargetIdentityChanged: if (reduceMotion || presence === 0) Qt.callLater(retainIfHidden)
    onPayloadChanged: if (retained === target && retainedIdentity === Activities.identity(payload))
        retainedPayload = payload
    onPresenceChanged: if (presence === 0) retainTarget()

    function retainIfHidden(): void {
        if (reduceMotion || presence === 0) retainTarget();
    }
    Behavior on presence {
        id: fade
        enabled: !motion.reduceMotion
        onEnabledChanged: if (!enabled && presenceFade?.running)
            motion.presence = Qt.binding(() => motion.current ? 1 : 0)
        NumberAnimation {
            id: presenceFade
            duration: fade.targetValue === 0
                ? (motion.mode === IslandState.State.ACTIVITY_EXPANDED ? 58 : 45) : 130
            easing.type: fade.targetValue === 0 ? Easing.OutQuad : Easing.OutQuint
        }
    }
    // Track identity stays visible while media changes between summary and controls.
    readonly property bool showingMedia: mode === IslandState.State.MEDIA || mode === IslandState.State.EXPANDED
    readonly property bool targetingMedia: target === IslandState.State.MEDIA || target === IslandState.State.EXPANDED
    property real mediaPresence: showingMedia && targetingMedia ? 1 : 0
    Behavior on mediaPresence {
        enabled: !motion.reduceMotion
        onEnabledChanged: if (!enabled && mediaFade?.running)
            motion.mediaPresence = Qt.binding(() => motion.showingMedia && motion.targetingMedia ? 1 : 0)
        SmoothedAnimation { id: mediaFade; velocity: 10; maximumEasingTime: 28 }
    }
    readonly property real mediaOpacity: showingMedia
        ? (reduceMotion ? 1 : Math.min(mediaPresence, targetingMedia ? 1 : presence)) : 0
    readonly property real opacity: {
        if (reduceMotion) return 1;
        if (presence <= 0) return 0;
        if (presentingHeader) return presence;
        const w = shape.pillWidth / Math.max(1, dimensions.width);
        const h = shape.pillHeight / Math.max(1, dimensions.height);
        const fit = mode === IslandState.State.IDLE ? Math.min(w, h, 2.5 / w, 4.5 / h) : Math.min(w, h, 1.7 / w, 3 / h);
        const t = Math.max(0, Math.min(1, (fit - 0.40) / 0.58));
        return presence * t * t * (3 - 2 * t);
    }
}
