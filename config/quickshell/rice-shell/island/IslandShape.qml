pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Shapes
import Quickshell
import "../theme"

Item {
    id: root

    property vector3d targetGeometry: Qt.vector3d(140, 28, 14)
    readonly property real pillWidth: Math.max(1, spring.position.x)
    readonly property real pillHeight: Math.max(1, spring.position.y)
    property real antiCornerRadius: 12
    readonly property real bottomRadius: spring.position.z + 12 * panelStretch
    readonly property real panelStretch: Math.max(0, 4 * panelWeight * (1 - panelWeight))
    property color fillColor: Tokens.panelFill
    property color borderColor: Tokens.panelLine
    property color animatedBorderColor: borderColor
    Behavior on animatedBorderColor {
        enabled: !root.reduceMotion
        ColorAnimation { duration: Tokens.fastMotion }
    }
    property ShellScreen wallpaperScreen: null
    property point wallpaperOrigin: Qt.point(0, 0)
    property real wallpaperStrength: 1
    property real panelWeight: 0
    property color panelTint: fillColor
    property real panelOpacity: fillColor.a
    property real panelRefraction: 0
    readonly property color foreground: roundedRect.foreground
    readonly property color mutedForeground: roundedRect.mutedForeground
    property bool showAntiCorners: true

    property bool contracting: false
    onTargetGeometryChanged: contracting = targetGeometry.y < pillHeight
        || (targetGeometry.y === pillHeight && targetGeometry.x < pillWidth)
    property bool mediaBounce: false
    property bool expandingDashboard: false
    property bool dashboardShowing: false
    property bool expandingPreview: false
    property bool reduceMotion: false
    readonly property bool morphing: spring.running

    IslandSpring {
        id: spring
        renderWindow: root.Window.window
        syncClock: ElapsedTimer {}
        presentationLeadMs: Math.min(7, 1000 / Math.max(1, root.Screen.refreshRate))
        target: root.targetGeometry
        contracting: root.contracting
        mediaBounce: root.mediaBounce
        reduceMotion: root.reduceMotion
        dampingRatio: contracting ? defaultDamping : root.expandingDashboard ? 0.86
            : root.expandingPreview ? 0.735 : defaultDamping
        epsilon: 0.5
        // Short hops arrive sooner while reversals retain spring velocity.
        openingFrequency: root.expandingDashboard ? 23.5 : root.expandingPreview ? 24.5
            : 27 + 7 * Math.max(0, 1 - travelWeight / 0.7)
        // Give the header space before the body descends. Keep the existing velocity on retarget.
        widthFrequency: !root.dashboardShowing ? frequency : contracting ? frequency * 0.82 : 41
    }

    // Budgeted radii to prevent self-intersecting arcs
    readonly property real r: Math.max(0, Math.min(root.bottomRadius, root.pillHeight / 2, root.pillWidth / 2))
    readonly property real a: root.showAntiCorners ? Math.max(0, Math.min(root.antiCornerRadius, root.pillHeight - r)) : 0
    readonly property real w: root.pillWidth
    readonly property real h: root.pillHeight

    width: pillWidth + 2 * a
    height: pillHeight

    GlassSurface {
        id: roundedRect
        anchors.fill: parent
        visible: !root.showAntiCorners
        radius: root.r
        tint: root.fillColor
        tintOpacity: root.fillColor.a
        reduceMotion: root.reduceMotion
        wallpaperScreen: root.wallpaperScreen
        wallpaperOrigin: root.wallpaperOrigin
        wallpaperStrength: root.wallpaperStrength
        panelWeight: root.panelWeight
        panelTint: root.panelTint
        panelOpacity: root.panelOpacity
        panelRefraction: root.panelRefraction
        border.color: Qt.alpha(root.animatedBorderColor, root.animatedBorderColor.a * (1 - root.panelWeight))
    }

    Loader {
        anchors.fill: parent
        active: root.showAntiCorners
        sourceComponent: Shape {
            preferredRendererType: Shape.CurveRenderer
            antialiasing: true

            // Fill closes the open path implicitly; the top bezel gets no stroke.
            ShapePath {
                fillColor: root.fillColor
                strokeColor: root.borderColor
                strokeWidth: 1
                capStyle: ShapePath.RoundCap
                joinStyle: ShapePath.RoundJoin
                startX: 0
                startY: 0

                PathCubic {
                    x: root.a
                    y: root.a
                    control1X: root.a * 0.45
                    control1Y: 0
                    control2X: root.a
                    control2Y: root.a * 0.55
                }

                PathLine { x: root.a; y: root.h - root.r }

                PathArc {
                    x: root.a + root.r
                    y: root.h
                    radiusX: root.r
                    radiusY: root.r
                    direction: PathArc.Counterclockwise
                }

                PathLine { x: root.a + root.w - root.r; y: root.h }

                PathArc {
                    x: root.a + root.w
                    y: root.h - root.r
                    radiusX: root.r
                    radiusY: root.r
                    direction: PathArc.Counterclockwise
                }

                PathLine { x: root.a + root.w; y: root.a }

                PathCubic {
                    x: root.a * 2 + root.w
                    y: 0
                    control1X: root.a + root.w
                    control1Y: root.a * 0.55
                    control2X: root.a * 1.55 + root.w
                    control2Y: 0
                }
            }
        }
    }
}
