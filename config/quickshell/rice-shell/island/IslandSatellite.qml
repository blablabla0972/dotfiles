pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Shapes
import QtQuick.Templates as T
import "../theme"
import "IslandState.js" as IslandState

T.AbstractButton {
    id: bubble
    required property var choice
    required property bool reduceMotion
    required property color fill
    property var retained: null
    readonly property real separation: Math.max(0, spring.position.x)
    readonly property real travel: 38 * separation
    readonly property var row: retained?.activity
    readonly property real fraction: row?.progress ?? -1
    readonly property real reveal: Math.min(1, Math.max(0, (separation - 0.28) / 0.72))
    signal selected(string key)
    objectName: "islandSecondary"
    width: 32
    height: 32
    x: parent.width - width + travel
    y: (parent.height - height) / 2
    visible: reveal > 0
    enabled: !!choice && choice.key === retained?.key && separation > 0.8
    hoverEnabled: true
    text: retained?.title ?? ""
    Accessible.name: qsTr("Open %1").arg(text)
    property string pressedKey: ""
    onPressed: pressedKey = retained.key
    onClicked: if (pressedKey && pressedKey === choice?.key) selected(pressedKey)
    onChoiceChanged: if (choice && (!retained || retained.key === choice.key || separation <= 0.28)) retained = choice
    onSeparationChanged: if (separation <= 0.28 && choice !== retained) Qt.callLater(swapHidden)
    function swapHidden(): void {
        if (separation <= 0.28) retained = choice;
    }
    Component.onCompleted: retained = choice
    IslandSpring {
        id: spring
        target: Qt.vector3d(bubble.choice && bubble.choice.key === bubble.retained?.key ? 1 : 0, 0, 0)
        reduceMotion: bubble.reduceMotion
        contracting: target.x === 0
        openingFrequency: 24
        epsilon: 0.002
    }
    // Two tangent curves pinch shut just before the two rims separate.
    Loader {
        active: bubble.visible && bubble.separation < 0.98 && !bubble.reduceMotion
        x: -bubble.travel
        y: 0
        width: bubble.travel
        height: 32
        sourceComponent: Shape {
            id: bridge
            preferredRendererType: Shape.CurveRenderer
            readonly property real inset: 16 * Math.pow(bubble.separation, 3)
            ShapePath {
                strokeWidth: -1
                fillColor: bubble.fill
                startX: 12; startY: 1
                PathCubic {
                    x: bridge.width + 16; y: 1
                    control1X: 18; control1Y: 1 + bridge.inset * 1.36
                    control2X: bridge.width + 10; control2Y: 1 + bridge.inset * 1.36
                }
                PathLine { x: bridge.width + 16; y: 31 }
                PathCubic {
                    x: 12; y: 31
                    control1X: bridge.width + 10; control1Y: 31 - bridge.inset * 1.36
                    control2X: 18; control2Y: 31 - bridge.inset * 1.36
                }
            }
        }
    }
    background: Rectangle {
        radius: 16
        color: bubble.fill
        border.color: bubble.visualFocus || bubble.hovered ? Tokens.focus_ring : Tokens.panelLine
        opacity: bubble.reveal
    }
    contentItem: Item {
        opacity: bubble.reveal
        scale: bubble.down && !bubble.reduceMotion ? 0.9 : 0.7 + 0.3 * bubble.separation
        Text {
            anchors.centerIn: parent
            font.family: Tokens.iconFamily
            font.pixelSize: 15
            color: Tokens.text_primary
            text: bubble.row?.glyph || IslandState.activityGlyph(bubble.row?.kind)
        }
        Shape {
            anchors.fill: parent
            visible: bubble.fraction >= 0
            preferredRendererType: Shape.CurveRenderer
            ShapePath {
                strokeColor: Tokens.accent
                strokeWidth: 2
                fillColor: "transparent"
                capStyle: ShapePath.RoundCap
                PathAngleArc {
                    centerX: 16; centerY: 16
                    radiusX: 13; radiusY: 13
                    startAngle: -90
                    sweepAngle: Math.max(0, bubble.fraction) * 360
                }
            }
        }
    }
    HoverHandler { cursorShape: Qt.PointingHandCursor }
}
