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
    readonly property bool running: driver.running
    property vector3d position
    property vector3d velocity
    property bool initialized: false
    property real travelWeight: 0
    readonly property real frequency: Math.max(1,
        contracting ? 31 - 8 * travelWeight : openingFrequency - 3 * travelWeight)
    readonly property real dampingRatio: mediaBounce ? (contracting ? 0.71 : 0.64)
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

    readonly property FrameAnimation driver: FrameAnimation {
        onTriggered: spring.advance(frameTime)
    }

    function advance(seconds: real): void {
        if (seconds <= 0) return;
        // One exact spring step keeps width, height and radius in sync.
        const rate = frequency;
        const damping = dampingRatio;
        const decay = rate * damping;
        const oscillation = rate * Math.sqrt(1 - damping * damping);
        const attenuation = Math.exp(-decay * seconds);
        const cosine = attenuation * Math.cos(oscillation * seconds);
        const sine = attenuation * Math.sin(oscillation * seconds) / oscillation;
        const offset = position.minus(target);
        const nextOffset = offset.times(cosine + decay * sine).plus(velocity.times(sine));
        const nextVelocity = velocity.times(cosine - decay * sine).minus(offset.times(rate * rate * sine));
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
