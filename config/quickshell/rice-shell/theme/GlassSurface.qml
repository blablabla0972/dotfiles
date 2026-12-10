pragma ComponentBehavior: Bound

import QtQuick
import Quickshell

Rectangle {
    id: root

    property color tint: Tokens.panelFill
    property real tintOpacity: Tokens.panelOpacity
    property bool reduceMotion: false
    property ShellScreen wallpaperScreen: null
    property point wallpaperOrigin: Qt.point(0, 0)
    property real wallpaperStrength: 1
    property real panelWeight: 0
    property color panelTint: tint
    property real panelOpacity: tintOpacity
    property real panelRefraction: 0
    readonly property real shadowMargin: panelWeight > 0 ? 17 : glassWeight > 0 ? 10 : 0
    readonly property real glassWeight: wallpaperScreen ? wallpaperStrength : 0
    readonly property real wallpaperWeight: wallpaperImage.status === Image.Ready ? glassWeight : 0
    readonly property color glassTint: "#23262b"
    readonly property color glassMuted: "#dce3ec"
    readonly property color foreground: Qt.tint(Tokens.text_primary, Qt.alpha("#f3f5f7", glassWeight))
    readonly property color mutedForeground: Qt.tint(Tokens.text_secondary, Qt.alpha(glassMuted, glassWeight))
    readonly property color inverseForeground: Qt.tint(Tokens.on_accent, Qt.alpha("#20242a", glassWeight))

    readonly property color capsuleTint: Qt.tint(tint, Qt.alpha(glassTint, glassWeight))
    color: Qt.alpha(Qt.tint(capsuleTint, Qt.alpha(panelTint, panelWeight)),
        (tintOpacity + (panelOpacity - tintOpacity) * panelWeight) * (1 - wallpaperWeight))
    border.color: Qt.alpha(Qt.tint(Tokens.panelLine, Qt.alpha(glassTint, glassWeight)), (1 - wallpaperWeight) * (1 - panelWeight))
    border.width: 1
    antialiasing: true

    Image {
        id: wallpaperImage
        visible: root.wallpaperScreen !== null && root.wallpaperStrength > 0
        width: root.wallpaperScreen?.width ?? 1
        height: root.wallpaperScreen?.height ?? 1
        fillMode: Image.PreserveAspectCrop
        clip: true
        asynchronous: true
        sourceSize: root.panelRefraction > 0 && root.wallpaperStrength === 0
            ? Qt.size(640, 640) : Qt.size(1024, 1024)
        source: {
            const revision = Tokens.parsedData.wallpaper_sha256;
            if (!root.wallpaperScreen || !revision) return "";
            const configHome = Quickshell.env("XDG_CONFIG_HOME") || (Quickshell.env("HOME") + "/.config");
            const path = configHome.split("/").map(encodeURIComponent).join("/");
            return "file://" + path + "/hypr/current_wallpaper?v=" + revision;
        }
    }

    ShaderEffectSource {
        id: wallpaperStrip
        visible: false
        sourceItem: wallpaperImage.visible ? wallpaperImage : null
        hideSource: true
        sourceRect: sourceItem
            ? Qt.rect(root.wallpaperOrigin.x - root.shadowMargin, root.wallpaperOrigin.y - root.shadowMargin,
                root.width + 2 * root.shadowMargin, root.height + 2 * root.shadowMargin)
            : Qt.rect(0, 0, 0, 0)
    }

    HoverHandler {
        id: rimHover
        enabled: root.wallpaperScreen !== null && root.wallpaperStrength > 0 && !root.reduceMotion
        blocking: false
    }

    ShaderEffect {
        anchors.fill: parent
        anchors.margins: -root.shadowMargin
        // The refraction-only Island shader paints the rim and top reflection.
        // Keep one mesh through the morph, including when its cutout collapses.
        readonly property bool rimMesh: root.wallpaperScreen !== null && root.wallpaperStrength === 0
        mesh: rimMesh ? Qt.size(4, 1) : Qt.size(1, 1)
        vertexShader: rimMesh ? Qt.resolvedUrl("glass-rim.vert.qsb") : ""
        fragmentShader: Qt.resolvedUrl("glass-rim.frag.qsb?v=9")
        readonly property real panelWeight: root.panelWeight
        readonly property real refractionWeight: root.panelWeight * root.panelRefraction
            * (wallpaperImage.status === Image.Ready ? 1 : 0)
        property var wallpaperScene: wallpaperImage
        readonly property vector4d sceneView: {
            if (refractionWeight <= 0) return Qt.vector4d(0, 0, 0, 0);
            const w = Math.max(1, wallpaperImage.paintedWidth);
            const h = Math.max(1, wallpaperImage.paintedHeight);
            return Qt.vector4d((root.wallpaperOrigin.x + (w - wallpaperImage.width) / 2) / w,
                (root.wallpaperOrigin.y + (h - wallpaperImage.height) / 2) / h, 1 / w, 1 / h);
        }
        property var wallpaperTexture: wallpaperStrip
        readonly property vector2d surfaceSize: Qt.vector2d(root.width, root.height)
        readonly property vector2d lightPosition: rimHover.enabled && rimHover.hovered
            ? Qt.vector2d(rimHover.point.position.x, rimHover.point.position.y) : Qt.vector2d(-1, -1)
        readonly property real cornerRadius: root.radius
        readonly property real wallpaperWeight: root.wallpaperWeight
        readonly property real shadowMargin: root.shadowMargin
        readonly property color frostTone: root.glassTint
    }
}
