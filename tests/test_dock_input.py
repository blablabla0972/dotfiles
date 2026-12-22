"""Exercise the real Dock layer surface with native input in private Sway."""
import json
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import time
import unittest

import test_file_tray_drag as drag


RICE = Path(__file__).resolve().parents[1] / "config/quickshell/rice-shell"
WINDOWS = """
import QtQuick
import Quickshell
import Quickshell.Io

ShellRoot {
    id: root
    property int clicks: 0
    FloatingWindow {
        id: a
        title: "dock-target-A"
        visible: true
        MouseArea { anchors.fill: parent; onClicked: root.clicks++ }
    }
    FloatingWindow {
        id: b
        title: "dock-target-B"
        visible: true
        MouseArea { anchors.fill: parent; onClicked: root.clicks++ }
    }
    IpcHandler {
        target: "dockFixture"
        function state(): string { return JSON.stringify({clicks: root.clicks}); }
        function closeWindows(): void { a.visible = b.visible = false; }
    }
}
"""
DOCK = """
import QtQuick
import Quickshell
import Quickshell.Io
import "./rice/dock" as Rice

ShellRoot {
    id: root
    property bool blocked: false
    property bool reduced: false
    QtObject {
        id: launcherState
        property var favorites: ["dock-running", "dock-launch", "dock-broken"]
        property var launches: []
        function toggleFavorite(id): void {
            favorites = favorites.includes(id) ? favorites.filter(value => value !== id) : favorites.concat(id);
        }
        function recordLaunch(id): void { launches = launches.concat(id); }
    }
    Rice.Dock {
        id: dock
        targetScreen: Quickshell.screens.find(screen => screen.name === "HEADLESS-1") ?? null
        store: launcherState
        obstructed: root.blocked
        reduceMotion: root.reduced
    }
    IpcHandler {
        target: "dockFixture"
        function state(): string {
            return JSON.stringify({
                visible: dock.shown, rect: dock.restingRect, width: dock.width,
                focus: dock.keyboardActive, activeWindow: dock.contentItem.Window.active, selected: dock.selectedKey, error: dock.launchError,
                tiles: dock.tiles.map(tile => ({id: tile.entry?.id ?? "", windows: tile.windows.length})),
                fullscreen: dock.windows.filter(window => window.fullscreen).map(window => window.title),
                outputB: Array.from(dock.windows.find(w => w.title === "dock-target-B")?.screens ?? [],
                    screen => screen.name),
                favorites: launcherState.favorites, launches: launcherState.launches
            });
        }
        function block(enabled: bool): void { root.blocked = enabled; }
        function reduce(): void { root.reduced = true; }
        function focus(): bool { return dock.focusDock(); }
    }
}
"""


@unittest.skipUnless(os.getenv("RICE_PRIVATE_OUTPUT_TEST") == "1" and os.getenv("SWAYSOCK"),
                     "requires the private Sway lab")
class DockInputTest(unittest.TestCase):
    pointer = drag.FileTrayDragTest.pointer
    sway = drag.FileTrayDragTest.sway
    stop = drag.FileTrayDragTest.stop
    stop_input = drag.FileTrayDragTest.stop_input

    def setUp(self):
        scratch = tempfile.TemporaryDirectory(prefix="rice-native-dock-")
        self.addCleanup(scratch.cleanup)
        self.base = Path(scratch.name)
        self.backend = os.environ["RICE_TEST_QUICKSHELL"]
        self.apps = self.base / "apps"
        (self.apps / "applications").mkdir(parents=True)
        (self.base / "rice").symlink_to(RICE)
        # Keep a keyboard seat present across output changes, independently
        # of the short-lived wtype processes that inject individual keys.
        self.keyboard = subprocess.Popen(["wtype", "-s", "30000"], stdout=subprocess.DEVNULL,
                                         stderr=subprocess.DEVNULL)
        self.addCleanup(self.keyboard.wait, timeout=3)
        self.addCleanup(self.keyboard.terminate)
        self.windows = self.launch("windows", WINDOWS)
        node = self.wait_for(lambda: self.window("dock-target-B"))
        self.app_id = node["app_id"]
        self.wait_for(lambda: self.window("dock-target-A"))

        self.marker = self.base / "launched"
        self.desktop("dock-running", "/usr/bin/true", self.app_id)
        self.desktop("dock-launch", f"/usr/bin/touch {self.marker}")
        self.desktop("dock-broken", "/rice-test-missing-executable")
        self.dock = self.launch("dock", DOCK)
        self.wait_for(lambda: (state := self.ipc(self.dock)) and state["visible"]
                      and state["tiles"][0] == {"id": "dock-running", "windows": 2})

        helper = self.base / "pointer"
        build = subprocess.run(["cc", "-x", "c", "-", "-lwayland-client", "-o", str(helper)],
                               input=drag.VIRTUAL_POINTER, text=True, capture_output=True, timeout=10)
        self.assertEqual(build.returncode, 0, build.stderr)
        self.input = subprocess.Popen([helper], stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True)
        self.addCleanup(self.stop_input)
        self.assertEqual(self.input.stdout.readline().strip(), "ready")

    def desktop(self, id, command, startup_class=""):
        (self.apps / "applications" / f"{id}.desktop").write_text(
            f"[Desktop Entry]\nType=Application\nName={id}\nExec={command}\nStartupWMClass={startup_class}\n"
        )

    def launch(self, name, qml):
        fixture = self.base / f"{name}.qml"
        fixture.write_text(qml)
        with (self.base / f"{name}.log").open("w") as output:
            process = subprocess.Popen([self.backend, "--path", str(fixture), "--no-color"],
                                       env=dict(os.environ, XDG_DATA_HOME=str(self.apps),
                                                XDG_DATA_DIRS=str(self.apps)),
                                       stdout=output, stderr=subprocess.STDOUT)
        self.addCleanup(self.stop, process)
        return process

    def ipc(self, process, method="state", *args):
        result = subprocess.run([self.backend, "ipc", "--pid", str(process.pid), "call",
                                 "dockFixture", method, *args], text=True, capture_output=True, timeout=4)
        if method == "state" and (result.returncode or not result.stdout.startswith("{")):
            return None
        self.assertEqual(result.returncode, 0, result.stderr + result.stdout)
        return json.loads(result.stdout) if method == "state" else result.stdout.strip()

    def wait_for(self, condition):
        deadline = time.monotonic() + 6
        while time.monotonic() < deadline:
            if result := condition():
                return result
            time.sleep(0.04)
        messages = [path.read_text()[-1800:] for name in ("windows", "dock")
                    if (path := self.base / f"{name}.log").exists()]
        state = self.ipc(self.dock) if hasattr(self, "dock") else None
        self.fail(f"Timed out waiting for Dock behavior, state={state}\n" + "\n".join(messages))

    def window(self, name):
        def find(node):
            if node.get("name") == name:
                return node
            for child in node.get("nodes", []) + node.get("floating_nodes", []):
                if match := find(child):
                    return match
            return None
        return find(self.sway("-t", "get_tree"))

    def click(self, x, y):
        self.pointer(f"set {x} {y}")
        self.pointer("press button1")
        self.pointer("release button1")

    def tile_point(self, index):
        rect = self.ipc(self.dock)["rect"]
        return rect["x"] + 6 + 48 * index + 24, rect["y"] + rect["height"] // 2

    def keys(self, *args):
        self.assertIsNotNone(shutil.which("wtype"))
        result = subprocess.run(["wtype", "-s", "150", *args, "-s", "50"],
                                text=True, capture_output=True, timeout=4)
        self.assertEqual(result.returncode, 0, result.stderr)

    def test_pointer_has_no_invisible_region_when_obstructed_or_fullscreen(self):
        x, y = self.tile_point(0)
        before = self.ipc(self.dock)["rect"]
        self.pointer(f"set {x} {y}")
        self.assertEqual(self.ipc(self.dock)["rect"], before)
        self.click(x, before["y"] - 2)
        self.wait_for(lambda: self.ipc(self.windows)["clicks"] == 1)

        self.ipc(self.dock, "block", "true")
        self.wait_for(lambda: not self.ipc(self.dock)["visible"])
        self.assertEqual(self.ipc(self.dock, "focus"), "false")
        self.click(x, y)
        self.wait_for(lambda: self.ipc(self.windows)["clicks"] == 2)
        self.ipc(self.dock, "block", "false")
        self.wait_for(lambda: self.ipc(self.dock)["visible"])

        self.sway('[title="dock-target-A"]', "fullscreen", "enable")
        self.wait_for(lambda: not self.ipc(self.dock)["visible"])
        self.click(x, y)
        self.wait_for(lambda: self.ipc(self.windows)["clicks"] == 3)
        self.sway('[title="dock-target-A"]', "fullscreen", "disable")
        self.wait_for(lambda: self.ipc(self.dock)["visible"])

    def test_click_cycles_running_windows_and_keyboard_launches_or_reports_failure(self):
        self.sway('[title="dock-target-B"]', "focus")
        self.wait_for(lambda: self.window("dock-target-B")["focused"])
        self.click(*self.tile_point(0))
        self.wait_for(lambda: self.window("dock-target-A")["focused"])
        self.assertEqual(self.ipc(self.dock)["launches"], [])
        self.click(*self.tile_point(0))
        self.wait_for(lambda: self.window("dock-target-B")["focused"])

        self.assertEqual(self.ipc(self.dock, "focus"), "true")
        self.keys("-k", "Escape")
        self.wait_for(lambda: not self.ipc(self.dock)["focus"])
        self.ipc(self.dock, "focus")
        self.keys("-M", "shift", "-k", "Return", "-m", "shift")
        self.wait_for(lambda: self.ipc(self.dock)["launches"] == ["dock-running"])
        self.ipc(self.dock, "focus")
        self.keys("-k", "Right", "-k", "Return")
        self.wait_for(lambda: self.ipc(self.dock)["launches"] == ["dock-running", "dock-launch"])
        self.assertTrue(self.marker.exists())
        self.assertFalse(self.ipc(self.dock)["focus"])

        self.ipc(self.dock, "focus")
        self.keys("-k", "End", "-k", "Return")
        self.wait_for(lambda: bool(self.ipc(self.dock)["error"]))
        self.assertEqual(self.ipc(self.dock)["launches"], ["dock-running", "dock-launch"])

        self.ipc(self.dock, "focus")
        self.keys("-k", "Home", "-k", "Menu", "-k", "Escape")
        self.wait_for(lambda: "dock-running" not in self.ipc(self.dock)["favorites"])
        self.assertTrue(any(tile["id"] == "dock-running" for tile in self.ipc(self.dock)["tiles"]))
        self.ipc(self.windows, "closeWindows")
        self.wait_for(lambda: [tile["id"] for tile in self.ipc(self.dock)["tiles"]]
                      == ["dock-launch", "dock-broken"])

    def test_fractional_scale_recomputes_logical_resting_geometry(self):
        before = self.ipc(self.dock)["rect"]
        self.sway("output", "HEADLESS-1", "scale", "1.25")
        self.addCleanup(self.sway, "output", "HEADLESS-1", "scale", "1")
        after = self.wait_for(lambda: (state := self.ipc(self.dock))["rect"] != before and state)
        screen = next(output["rect"] for output in self.sway("-t", "get_outputs")
                      if output["name"] == "HEADLESS-1")
        rect = after["rect"]
        self.assertEqual(rect["y"] + rect["height"], screen["y"] + screen["height"] - 8)
        self.assertEqual(rect["x"], screen["x"] + (screen["width"] - rect["width"]) // 2)
        self.assertEqual(rect["width"], after["width"])
        self.ipc(self.dock, "reduce")
        self.assertEqual(self.ipc(self.dock)["rect"], rect)
        self.click(*self.tile_point(1))
        self.wait_for(lambda: self.marker.exists())

    def test_second_output_fullscreen_does_not_hide_the_first_dock(self):
        self.sway("create_output")
        self.addCleanup(self.sway, "output", "HEADLESS-2", "disable")
        self.sway("output", "HEADLESS-2", "position", "0", "0")
        self.sway("output", "HEADLESS-1", "position", "1920", "0")
        self.addCleanup(self.sway, "output", "HEADLESS-1", "position", "0", "0")
        self.wait_for(lambda: self.ipc(self.dock)["rect"]["x"] > 1920)
        self.sway('[title="dock-target-B"]', "move", "container", "to", "output", "HEADLESS-2")
        # The foreign-toplevel output change is asynchronous. Check the actual
        # assignment before asking for fullscreen on the second monitor.
        self.wait_for(lambda: self.ipc(self.dock)["outputB"] == ["HEADLESS-2"])
        self.sway('[title="dock-target-B"]', "fullscreen", "enable")
        state = self.wait_for(lambda: (state := self.ipc(self.dock))["fullscreen"] == ["dock-target-B"] and state)
        self.assertTrue(state["visible"])
        self.sway('[title="dock-target-B"]', "fullscreen", "disable")
        self.wait_for(lambda: not self.ipc(self.dock)["fullscreen"])
        # Restore distinct positions before disabling the second output so
        # Sway cannot transfer keyboard focus to a disappearing workspace.
        self.sway("output", "HEADLESS-2", "position", "3840", "0")
        self.sway("output", "HEADLESS-1", "position", "0", "0")
        self.wait_for(lambda: self.ipc(self.dock)["rect"]["x"] < 1920)
        self.sway("output", "HEADLESS-2", "disable")
        self.wait_for(lambda: (state := self.ipc(self.dock))["outputB"] == [] and state["visible"])
        self.sway('[title="dock-target-A"]', "focus")
        self.wait_for(lambda: self.window("dock-target-A")["focused"])
        self.assertEqual(self.ipc(self.dock, "focus"), "true")
        self.wait_for(lambda: self.ipc(self.dock)["activeWindow"])
        self.keys("-k", "Home", "-k", "Right", "-k", "Return")
        self.wait_for(lambda: self.marker.exists())


if __name__ == "__main__":
    unittest.main()
