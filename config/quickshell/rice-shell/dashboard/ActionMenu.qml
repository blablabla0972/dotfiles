import QtQuick
import QtQuick.Controls.Basic as Basic
import "material"

Basic.Menu {
    id: control
    popupType: Basic.Popup.Item
    transformOrigin: Basic.Popup.TopRight
    property bool reduceMotion: Tokens.reduceMotion
    property bool reopenRequested: false
    property bool exitPending: false
    property bool instantPose: reduceMotion
    property real animatedOpacity: 1
    property real animatedScale: 1
    readonly property real exitScale: 0.94

    opacity: instantPose ? (exitPending ? 0 : 1) : animatedOpacity
    scale: instantPose ? (exitPending ? exitScale : 1) : animatedScale
    enabled: !exitPending
    onReduceMotionChanged: if (reduceMotion) instantPose = true

    function requestOpen(): void {
        if (exitPending) reopenRequested = true;
        else open();
    }

    onAboutToShow: instantPose = reduceMotion
    onAboutToHide: {
        if (instantPose) {
            animatedOpacity = 1;
            animatedScale = 1;
        }
        exitPending = true;
        instantPose = reduceMotion;
    }
    onClosed: {
        animatedOpacity = 1;
        animatedScale = 1;
        exitPending = false;
        if (reopenRequested) {
            reopenRequested = false;
            Qt.callLater(control.open);
        }
    }
    implicitWidth: Math.max(220, contentItem.implicitWidth + leftPadding + rightPadding)
    padding: 6
    overlap: 0
    background: Rectangle {
        radius: 18
        color: Tokens.surface
        border.width: 1
        border.color: Qt.rgba(Tokens.outline.r, Tokens.outline.g, Tokens.outline.b, 0.4)
    }
    // Qt keeps a running popup transition through closed/opened. The visible pose can settle sooner.
    enter: reduceMotion ? null : openingTransition
    exit: reduceMotion ? null : closingTransition

    readonly property Transition openingTransition: Transition {
        NumberAnimation { target: control; property: "animatedOpacity"; from: 0; to: 1; duration: Tokens.fastMotion }
        SpringAnimation {
            target: control
            property: "animatedScale"
            from: 0.9; to: 1
            spring: 4.0; damping: 0.34; epsilon: 0.001
        }
    }
    readonly property Transition closingTransition: Transition {
        NumberAnimation { target: control; property: "animatedOpacity"; to: 0; duration: 90 }
        NumberAnimation {
            target: control
            property: "animatedScale"
            to: control.exitScale; duration: Tokens.fastMotion
            easing.type: Easing.InOutCubic
        }
    }
}
