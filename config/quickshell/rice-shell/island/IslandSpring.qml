pragma ComponentBehavior: Bound

import QtQuick

QtObject {
    id: spring

    required property vector3d target
    property bool contracting: false
    property bool mediaBounce: false
    property bool reduceMotion: false
    property real openingFrequency: 27
    property real epsilon: 0.15
    property var renderWindow: null
    property var syncClock: null
    property real presentationLeadMs: 0
    readonly property bool running: driver.running
    property vector3d position
    property vector3d velocity
    property bool initialized: false
    property real travelWeight: 0
    readonly property real frequency: Math.max(1,
        contracting ? 31 - 8 * travelWeight : openingFrequency - 3 * travelWeight)
    property real widthFrequency: frequency
    property real dampingRatio: defaultDamping
    readonly property real defaultDamping: mediaBounce ? (contracting ? 0.71 : 0.64)
        : (contracting ? 0.96 : 0.77 + 0.11 * travelWeight)

    Component.onCompleted: {
        position = target;
        initialized = true;
    }
    onReduceMotionChanged: if (initialized && reduceMotion) settle()
    onTargetChanged: {
        if (!initialized) return;
        if (reduceMotion) {
            settle();
            return;
        }
        // Measure once per destination so the spring keeps its rhythm through reversals.
        travelWeight = Math.min(1, target.minus(position).length() / 640);
        driver.start();
    }

    // A resize can cause several window syncs between Qt animation ticks.
    // Drive only the visible capsule from those syncs, including on reversals.
    readonly property var frameWindow: running && renderWindow?.visible ? renderWindow : null
    property double lastStep: 0
    onFrameWindowChanged: if (frameWindow) {
        // The first sync can occur in the input event itself. Sample the spring
        // for presentation instead of queuing a duplicate of the resting frame.
        lastStep = syncClock.elapsed() - presentationLeadMs / 1000;
        frameWindow.update();
    }

    readonly property FrameAnimation driver: FrameAnimation {
        onTriggered: {
            if (spring.frameWindow) spring.frameWindow.update();
            else spring.advance(frameTime);
        }
    }

    readonly property Connections frameSync: Connections {
        target: spring.frameWindow
        function onAfterAnimating(): void {
            // A window sync can precede the next FrameAnimation tick.
            // Sample a monotonic clock at the sync, not the last tick time.
            spring.sample(spring.syncClock.elapsed());
        }
    }

    function sample(now: real): void {
        if (now <= lastStep) return;
        const elapsed = now - lastStep;
        lastStep = now;
        advance(elapsed);
    }

    // Coefficients for an exact displacement and velocity step at this frame time.
    function coefficients(rate: real, seconds: real): vector3d {
        const damping = dampingRatio;
        const decay = rate * damping;
        const oscillation = rate * Math.sqrt(1 - damping * damping);
        const attenuation = Math.exp(-decay * seconds);
        const cosine = attenuation * Math.cos(oscillation * seconds);
        const sine = attenuation * Math.sin(oscillation * seconds) / oscillation;
        return Qt.vector3d(cosine + decay * sine, sine, cosine - decay * sine);
    }

    function advance(seconds: real): void {
        if (!Number.isFinite(seconds)) return;
        if (seconds <= 0) return;
        const rate = frequency;
        const step = coefficients(rate, seconds);
        const offset = position.minus(target);
        const nextOffset = offset.times(step.x).plus(velocity.times(step.y));
        const nextVelocity = velocity.times(step.z).minus(offset.times(rate * rate * step.y));
        if (widthFrequency !== rate) {
            const horizontal = coefficients(widthFrequency, seconds);
            nextOffset.x = offset.x * horizontal.x + velocity.x * horizontal.y;
            nextVelocity.x = velocity.x * horizontal.z - offset.x * widthFrequency * widthFrequency * horizontal.y;
        }
        if (nextOffset.length() <= epsilon && nextVelocity.length() <= rate * epsilon) {
            settle();
        } else {
            position = target.plus(nextOffset);
            velocity = nextVelocity;
        }
    }

    function settle(): void {
        position = target;
        velocity = Qt.vector3d(0, 0, 0);
        driver.stop();
    }
}
