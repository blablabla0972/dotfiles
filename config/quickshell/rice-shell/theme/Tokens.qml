pragma Singleton
pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import Quickshell.Io

QtObject {
    id: root
    property var desktopBackend: null

    readonly property string stateHome: Quickshell.env("XDG_STATE_HOME") || (Quickshell.env("HOME") + "/.local/state")
    readonly property string configHome: Quickshell.env("XDG_CONFIG_HOME") || (Quickshell.env("HOME") + "/.config")
    property var parsedData: ({})
    property var baseSchemes: ({})
    readonly property bool isValid: isValidCandidate(parsedData)
    readonly property bool hasWallpaperAccent: isValid && parsedData.colors.accent_focus !== undefined

    function isObject(value): bool {
        return !!value && typeof value === "object" && !Array.isArray(value);
    }

    function isValidBase(data): bool {
        if (!isObject(data)) return false;
        const roles = {
            neutral: ["background", "surface_low", "surface", "surface_high", "text_primary", "text_secondary",
                "outline", "outline_strong", "accent", "on_accent", "shadow"],
            semantic: ["danger", "on_danger", "warning", "success", "info"],
            terminal: ["terminal_background", "ansi_black", "ansi_bright_black", "ansi_blue", "ansi_cyan", "ansi_magenta"]
        };
        const hex = /^#[0-9a-fA-F]{6}$/;
        const opacity = value => typeof value === "number" && isFinite(value) && value >= 0 && value <= 1;
        return ["dark", "light"].every(mode => {
            const scheme = data[mode];
            return isObject(scheme) && Object.keys(roles).every(group => isObject(scheme[group])
                && roles[group].every(role => typeof scheme[group][role] === "string" && hex.test(scheme[group][role]))
                && Object.values(scheme[group]).every(color => typeof color === "string" && hex.test(color)))
                && isObject(scheme.materials) && ["bar", "panel", "notification"].every(name => opacity(scheme.materials[name]))
                && ["shell", "dashboard"].every(name => {
                    const variant = scheme[name];
                    return variant === undefined || (isObject(variant)
                        && (variant.colors === undefined || (isObject(variant.colors) && Object.values(variant.colors)
                            .every(color => typeof color === "string" && /^#[0-9a-fA-F]{6}(?:[0-9a-fA-F]{2})?$/.test(color))))
                        && (variant.materials === undefined || (isObject(variant.materials)
                            && Object.values(variant.materials).every(opacity))));
                });
        });
    }

    readonly property var shellColors: baseSchemes[mode]?.shell?.colors ?? ({})
    readonly property var dashboardColors: baseSchemes[mode]?.dashboard?.colors ?? ({})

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
    readonly property color background: shellColors.background ?? (dark && !baseSchemes.dark ? "#000000" : colors.background ?? "#121318")
    readonly property color surface_low: shellColors.surface_low ?? (dark && !baseSchemes.dark ? "#080808" : colors.surface_low ?? background)
    readonly property color surface: shellColors.surface ?? (dark && !baseSchemes.dark ? "#0c0c0c" : colors.surface ?? background)
    readonly property color surface_high: shellColors.surface_high ?? (dark && !baseSchemes.dark ? "#141414" : colors.surface_high ?? surface)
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
    readonly property real panelOpacity: materialOpacity("panel")
    readonly property real notificationOpacity: materialOpacity("notification")
    readonly property real dashboardOpacity: baseSchemes[mode]?.dashboard?.materials?.panel ?? panelOpacity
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
        return baseSchemes[mode]?.shell?.materials?.[name]
            ?? (dark && !baseSchemes.dark && name !== "bar" ? 0.94 : undefined)
            ?? (hasWallpaperAccent ? parsedData.materials?.[name]?.opacity : undefined)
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

    function loadBase(): void {
        const raw = baseFile.text();
        if (raw) {
            try {
                const candidate = JSON.parse(raw);
                if (isValidBase(candidate)) baseSchemes = candidate;
                else console.warn("Ignoring invalid Rice Dark/Light tokens");
            } catch (error) { console.warn("Ignoring malformed Rice Dark/Light tokens"); }
        }
    }

    Component.onCompleted: {
        loadBase();
        loadTheme();
    }

    property Connections themeEvents: Connections {
        target: root.desktopBackend
        ignoreUnknownSignals: true
        function onThemeFilesChanged(): void { baseFile.reload(); themeFile.reload(); }
        function onWatchesThemeChanged(): void { baseFile.reload(); themeFile.reload(); }
    }

    property FileView _baseReader: FileView {
        id: baseFile
        path: root.configHome + "/rice/theme/neutral.json"
        blockLoading: true
        watchChanges: !root.desktopBackend?.watchesTheme
        printErrors: false
        onLoaded: root.loadBase()
        onFileChanged: reload()
    }

    property FileView _themeWatcher: FileView {
        id: themeFile
        path: root.stateHome + "/desktop-wallpaper/adaptive-theme.json"
        blockLoading: true
        watchChanges: !root.desktopBackend?.watchesTheme
        printErrors: false
        onLoaded: root.loadTheme()
        onFileChanged: reload()
    }
}
