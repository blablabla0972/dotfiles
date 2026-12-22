"""Shared scratch QML dependency setup; no reads of the user's theme state."""
import json
import os
import select
import subprocess
import time
import shutil
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
SHELL = ROOT / "config/quickshell/rice-shell"
requires_quickshell = unittest.skipUnless(shutil.which("quickshell"), "Quickshell native runtime required")


def copy_component(base, relative):
    target = base / relative
    target.parent.mkdir(parents=True, exist_ok=True)
    shutil.copyfile(SHELL / relative, target)
    # Keep isolated copies of the same data-only imports as each production component.
    if relative == "settings/SettingsPreferences.qml":
        for name in ("dashboard/ControlRegistry.js", "dashboard/WidgetRegistry.js", "widgets/WidgetPlacement.js"):
            copy_component(base, name)
    elif relative == "services/DesktopControls.qml":
        copy_component(base, "services/NotificationPolicy.js")


def offline_material(base):
    """Actual theme bindings and material module, with file IO replaced by fixed fixture data."""
    theme = base / "theme"
    theme.mkdir(exist_ok=True)
    source = (SHELL / "theme/Tokens.qml").read_text()
    source = source.replace("import Quickshell\n", "").replace("import Quickshell.Io\n", "")
    source = "\n".join(line for line in source.splitlines()
                       if not any(x in line for x in ("readonly property string stateHome:", "readonly property string configHome:")))
    data = json.loads((ROOT / "config/rice/theme/neutral.json").read_text())
    source = source.replace("property var baseSchemes: ({})",
                            "property var baseSchemes: (" + json.dumps(data) + ")")
    source = source[:source.index("    function reloadTheme()")] + "    function reloadTheme(): void {}\n}\n"
    (theme / "Tokens.qml").write_text(source)
    (theme / "qmldir").write_text("singleton Tokens 1.0 Tokens.qml\n")
    shutil.copytree(SHELL / "dashboard/material", base / "dashboard/material", dirs_exist_ok=True)
    copy_component(base, "island/IslandButton.qml")
    copy_component(base, "dashboard/QuickSettingAction.qml")


def isolated_qs_env(base):
    """Native plugins, but no compositor socket or real XDG state."""
    import os
    env = dict(os.environ, HOME=str(base), XDG_CONFIG_HOME=str(base / "config"),
               XDG_CACHE_HOME=str(base / "cache"), XDG_STATE_HOME=str(base / "state"),
               XDG_DATA_HOME=str(base / "data"), XDG_RUNTIME_DIR=str(base / "runtime"),
               QT_QPA_PLATFORM="offscreen", QT_QUICK_BACKEND="software",
               QML_DISABLE_DISK_CACHE="1", NO_AT_BRIDGE="1")
    for name in ("DISPLAY", "WAYLAND_DISPLAY", "WAYLAND_SOCKET", "HYPRLAND_INSTANCE_SIGNATURE",
                 "DBUS_SESSION_BUS_ADDRESS", "QT_WAYLAND_DISPLAY", "XDG_PICTURES_DIR"):
        env.pop(name, None)
    (base / "runtime").mkdir(mode=0o700, exist_ok=True)
    return env


def status_dependencies(base):
    """Real status components and service, with only filesystem theme IO isolated."""
    offline_material(base)
    for name in ("dashboard/System.qml", "dashboard/NotificationCenter.qml", "dashboard/AlertButton.qml",
                 "services/SystemTelemetry.qml", "services/DesktopControls.qml", "services/DesktopControlTiming.js",
                 "services/NotificationPolicy.js",
                 "services/ActivityState.js", "settings/Registry.js", "launcher/LauncherSearch.js"):
        copy_component(base, name)
    (base / "services/qmldir").write_text(
        "singleton SystemTelemetry 1.0 SystemTelemetry.qml\n"
        "singleton DesktopControls 1.0 DesktopControls.qml\n")


def run_until_markers(base, main, *markers, timeout=5):
    runtime_dir = base / "runtime"
    runtime_dir.mkdir(mode=0o700, exist_ok=True)
    config_home = base / "config"
    config_home.mkdir(exist_ok=True)
    state_home = base / "state"
    (state_home / "desktop-wallpaper").mkdir(parents=True, exist_ok=True)
    env = dict(os.environ, HOME=str(base), XDG_CONFIG_HOME=str(config_home),
               XDG_STATE_HOME=str(state_home), XDG_RUNTIME_DIR=str(runtime_dir),
               QT_QPA_PLATFORM="offscreen", QT_QUICK_BACKEND="software", NO_AT_BRIDGE="1")
    for name in ("WAYLAND_DISPLAY", "DISPLAY", "HYPRLAND_INSTANCE_SIGNATURE"):
        env.pop(name, None)
    process = subprocess.Popen(["quickshell", "--path", str(main), "--no-color"],
                               env=env, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                               text=True, bufsize=1)
    output = ""
    deadline = time.monotonic() + timeout
    try:
        while time.monotonic() < deadline:
            ready, _, _ = select.select([process.stdout], [], [], 0.1)
            if not ready:
                if process.poll() is not None:
                    break
                continue
            line = process.stdout.readline()
            output += line
            if any(mark in line for mark in markers):
                break
    finally:
        process.terminate()
        process.wait(timeout=2)
        process.stdout.close()
    return output
