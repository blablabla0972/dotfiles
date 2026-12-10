pragma Singleton
pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import Quickshell.Io

QtObject {
    id: root

    readonly property string stateHome: Quickshell.env("XDG_STATE_HOME") || (Quickshell.env("HOME") + "/.local/state")
    readonly property string configHome: Quickshell.env("XDG_CONFIG_HOME") || (Quickshell.env("HOME") + "/.config")
    property var parsedData: ({})
    property var baseSchemes: ({})
    readonly property bool isValid: isValidCandidate(parsedData)
    readonly property bool hasWallpaperAccent: isValid && parsedData.colors.accent_focus !== undefined

    function isValidCandidate(data): bool {
        if (!data || typeof data !== "object" || Array.isArray(data)
            || data.schema_version !== 1 || (data.mode !== "dark" && data.mode !== "light"))
            return false;

        var roles = ["background", "surface_low", "surface", "surface_high", "text_primary",
            "text_secondary", "accent", "on_accent", "outline", "focus_ring", "danger"];
        if (!data.colors || typeof data.colors !== "object" || Array.isArray(data.colors)) return false;
        if (data.colors.accent_focus !== undefined)
            roles.push("accent_focus", "outline_strong", "shadow", "on_danger", "warning", "success", "info");
        for (var i = 0; i < roles.length; i++) {
            var color = data.colors[roles[i]];
            if (typeof color !== "string" || !/^#[0-9a-fA-F]{6}$/.test(color)) return false;
        }

        if (data.materials !== undefined) {
            if (!data.materials || typeof data.materials !== "object" || Array.isArray(data.materials))
                return false;
            var materialNames = ["bar", "panel", "notification"];
            for (var m = 0; m < materialNames.length; m++) {
                var material = data.materials[materialNames[m]];
                if (material === undefined) continue;
                if (!material || typeof material !== "object" || Array.isArray(material)) return false;
                if (material.opacity !== undefined
                    && (typeof material.opacity !== "number" || !isFinite(material.opacity)
                        || material.opacity < 0 || material.opacity > 1)) return false;
            }
        }
        return true;
    }

    readonly property string mode: (isValid && parsedData.mode) ? parsedData.mode : "dark"
    readonly property bool dark: mode !== "light"
    // An older transaction still supplies the selected mode during migration.
    readonly property var colors: hasWallpaperAccent ? parsedData.colors : fixedColors(mode)
    readonly property color background: dark ? "#000000" : colors.background ?? "#121318"
    readonly property color surface_low: dark ? "#080808" : colors.surface_low ?? background
    readonly property color surface: dark ? "#0c0c0c" : colors.surface ?? background
    readonly property color surface_high: dark ? "#141414" : colors.surface_high ?? surface
    readonly property color text_primary: colors.text_primary ?? "#F3F3F4"
    readonly property color text_secondary: colors.text_secondary ?? text_primary
    readonly property color accent: colors.accent ?? text_primary
    readonly property color on_accent: colors.on_accent ?? background
    readonly property color outline: colors.outline ?? "#55575F"
    readonly property color focus_ring: colors.focus_ring ?? accent
    readonly property color accent_focus: colors.accent_focus ?? focus_ring
    readonly property color danger: colors.danger ?? "#F39A9C"
    readonly property color warning: colors.warning ?? "#F3BF78"
    readonly property color success: colors.success ?? "#88D5B0"
    readonly property color info: colors.info ?? "#9DBDEE"
    readonly property color scrim: colors.shadow ?? "#08090B"

    readonly property real barOpacity: materialOpacity("bar")
    readonly property real panelOpacity: dark ? 0.94 : materialOpacity("panel")
    readonly property real notificationOpacity: dark ? panelOpacity : materialOpacity("notification")
    readonly property color menuSurface: surface
    readonly property color menuSurfaceTop: surface_high
    readonly property color menuText: text_primary
    readonly property color menuMuted: text_secondary
    readonly property color menuLine: Qt.tint(surface, Qt.alpha(outline, 0.55))
    readonly property color menuHover: Qt.tint(surface_high, Qt.alpha(text_primary, 0.07))
    readonly property color menuSelected: Qt.tint(surface, Qt.alpha(accent, 0.16))
    readonly property color menuAccent: accent
    readonly property color menuSwitch: accent

    // Shared shell rhythm, type scale, and interaction states.
    readonly property string fontFamily: "Noto Sans"
    readonly property string iconFamily: "JetBrainsMono Nerd Font"
    readonly property int textSmall: 12
    readonly property int textBody: 13
    readonly property int textSection: 14
    readonly property int textTitle: 20
    readonly property int spaceXs: 4
    readonly property int spaceSm: 8
    readonly property int spaceMd: 12
    readonly property int spaceLg: 16
    readonly property int spaceXl: 24
    readonly property int rowHeight: 36
    readonly property int controlRadius: 9
    readonly property int cardRadius: 14
    readonly property int panelRadius: 20
    property bool reduceMotion: false
    readonly property int pressMotion: 70
    readonly property int fastMotion: 120
    readonly property int popupEnterMotion: 165
    readonly property int popupExitMotion: 120
    readonly property int surfaceMotion: 200

    readonly property color panelFill: surface
    readonly property color cardFill: surface_high
    readonly property color dashboardCard: cardFill
    readonly property color panelLine: Qt.tint(surface, Qt.alpha(outline, 0.52))
    readonly property color hoverFill: Qt.tint(surface, Qt.alpha(text_primary, 0.09))
    readonly property color pressedFill: Qt.tint(surface, Qt.alpha(text_primary, 0.15))
    readonly property color selectedFill: Qt.tint(surface, Qt.alpha(accent, 0.19))

    function fixedColors(requestedMode: string): var {
        const scheme = baseSchemes[requestedMode];
        return scheme ? Object.assign({}, scheme.neutral, scheme.semantic) : {};
    }

    function materialOpacity(name: string): real {
        return (hasWallpaperAccent ? parsedData.materials?.[name]?.opacity : undefined)
            ?? baseSchemes[mode]?.materials?.[name] ?? 1.0;
    }

    function reloadTheme(): void { themeFile.reload(); }

    function loadTheme(): void {
        var raw = themeFile.text();
        if (typeof raw !== "string" || raw.trim().length === 0) return;
        try {
            var candidate = JSON.parse(raw);
            if (isValidCandidate(candidate)) {
                root.parsedData = candidate;
            } else {
                console.warn("Ignoring invalid Rice theme");
            }
        } catch (e) {
            console.warn("Ignoring malformed Rice theme");
        }
    }

    Component.onCompleted: {
        const raw = baseFile.text();
        if (raw) {
            try { baseSchemes = JSON.parse(raw); }
            catch (error) { console.warn("Ignoring malformed Rice Dark/Light tokens"); }
        }
        loadTheme();
    }

    property FileView _baseReader: FileView {
        id: baseFile
        path: root.configHome + "/rice/theme/neutral.json"
        blockLoading: true
        printErrors: false
    }

    property FileView _themeWatcher: FileView {
        id: themeFile
        path: root.stateHome + "/desktop-wallpaper/adaptive-theme.json"
        blockLoading: true
        watchChanges: true
        printErrors: false
        onLoaded: root.loadTheme()
        onFileChanged: reload()
    }
}
