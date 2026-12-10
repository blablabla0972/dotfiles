"""Shared scratch QML dependency setup; no reads of the user's theme state."""
import json
import shutil
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
SHELL = ROOT / "config/quickshell/rice-shell"


def copy_component(base, relative):
    target = base / relative
    target.parent.mkdir(parents=True, exist_ok=True)
    shutil.copyfile(SHELL / relative, target)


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
    for name in ("DISPLAY", "WAYLAND_DISPLAY", "HYPRLAND_INSTANCE_SIGNATURE",
                 "DBUS_SESSION_BUS_ADDRESS", "QT_WAYLAND_DISPLAY", "XDG_PICTURES_DIR"):
        env.pop(name, None)
    (base / "runtime").mkdir(mode=0o700, exist_ok=True)
    return env


def status_dependencies(base):
    """Real status components and service, with only filesystem theme IO isolated."""
    offline_material(base)
    for name in ("dashboard/System.qml", "dashboard/NotificationCenter.qml", "dashboard/AlertButton.qml",
                 "services/SystemTelemetry.qml", "services/DesktopControls.qml", "services/DesktopControlTiming.js"):
        copy_component(base, name)
    (base / "services/qmldir").write_text(
        "singleton SystemTelemetry 1.0 SystemTelemetry.qml\n"
        "singleton DesktopControls 1.0 DesktopControls.qml\n")
