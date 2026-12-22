pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import "../services"
import "Registry.js" as Registry

LazyLoader {
    id: host

    property string route: "appearance"
    property var requestedScreen: null
    property var launcherState: null
    property ShellPresentation shellPresentation: null
    property SettingsPreferences preferences: SettingsPreferences {
        watching: true
    }
    property WindowLayoutStore layoutState: WindowLayoutStore {}

    required property var claimFocus
    required property bool canOpen
    required property int ownerGeneration
    property int requestedGeneration: -1
    signal openWallpaper(var screen)

    function open(request: string, screen): bool {
        const next = request || route;
        if (!Registry.validRoute(next) || !claimFocus()) return false;
        requestedGeneration = ownerGeneration;
        route = Registry.canonicalRoute(next);
        requestedScreen = screen;
        if (active) (item as SettingsWindow).open(route, screen);
        else activeAsync = true;
        return true;
    }

    onActiveChanged: {
        if (!active) return;
        // The loader may finish after another surface took the keyboard.
        if (!canOpen || requestedGeneration !== ownerGeneration) { active = false; return; }
        const screen = Quickshell.screens.includes(requestedScreen) ? requestedScreen : null;
        (item as SettingsWindow).open(route, screen);
    }

    SettingsWindow {
        id: window
        launcherState: host.launcherState
        shellPresentation: host.shellPresentation
        preferences: host.preferences
        layoutState: host.layoutState
        onRouteChanged: if (route) host.route = route
        onDismissed: Qt.callLater(() => {
            if (window && !window.visible) host.active = false;
        })
        onOpenWallpaper: host.openWallpaper(window.screen)
    }
}
