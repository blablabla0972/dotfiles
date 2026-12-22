"""Exercise native URI drags between two independent Wayland clients."""
import json
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import time
import unittest
from urllib.parse import unquote

SERVICES = Path(__file__).resolve().parents[1] / "config/quickshell/rice-shell/services"
PRIVATE_HYPRLAND = os.getenv("RICE_PRIVATE_HYPRLAND_DRAG") == "1"
VIRTUAL_POINTER = """
#include <linux/input-event-codes.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include <time.h>
#include <wayland-client.h>

static const struct wl_message pointer_requests[] = {
    {"motion", "uff", NULL}, {"motion_absolute", "uuuuu", NULL},
    {"button", "uuu", NULL}, {"axis", "uuf", NULL}, {"frame", "", NULL},
    {"axis_source", "u", NULL}, {"axis_stop", "uu", NULL},
    {"axis_discrete", "uufi", NULL}, {"destroy", "", NULL},
};
static const struct wl_interface pointer_interface = {
    "zwlr_virtual_pointer_v1", 1, 9, pointer_requests, 0, NULL,
};
static const struct wl_interface *create_types[] = {&wl_seat_interface, &pointer_interface};
static const struct wl_message manager_requests[] = {{"create_virtual_pointer", "?on", create_types}};
static const struct wl_interface manager_interface = {
    "zwlr_virtual_pointer_manager_v1", 1, 1, manager_requests, 0, NULL,
};
static struct wl_proxy *manager;

static void global(void *data, struct wl_registry *registry, uint32_t name,
                   const char *interface, uint32_t version) {
    if (!strcmp(interface, manager_interface.name))
        manager = wl_registry_bind(registry, name, &manager_interface, 1);
}
static void removed(void *data, struct wl_registry *registry, uint32_t name) {}
static const struct wl_registry_listener listener = {global, removed};

int main(void) {
    struct wl_display *display = wl_display_connect(NULL);
    if (!display) return 1;
    struct wl_registry *registry = wl_display_get_registry(display);
    wl_registry_add_listener(registry, &listener, NULL);
    if (wl_display_roundtrip(display) < 0 || !manager) return 2;
    struct wl_proxy *pointer = wl_proxy_marshal_constructor(manager, 0, &pointer_interface, NULL, NULL);
    if (wl_display_roundtrip(display) < 0) return 3;
    puts("ready");
    fflush(stdout);
    char line[100];
    while (fgets(line, sizeof line, stdin)) {
        struct timespec now;
        clock_gettime(CLOCK_MONOTONIC, &now);
        uint32_t time = (uint32_t)(now.tv_sec * 1000 + now.tv_nsec / 1000000);
        unsigned x, y, width, height;
        if (sscanf(line, "%u %u %u %u", &x, &y, &width, &height) == 4)
            wl_proxy_marshal(pointer, 1, time, x, y, width, height);
        else
            wl_proxy_marshal(pointer, 2, time, BTN_LEFT, line[0] == 'p' ? 1 : 0);
        wl_proxy_marshal(pointer, 4);
        if (wl_display_roundtrip(display) < 0) return 4;
        puts("ok");
        fflush(stdout);
    }
    wl_display_disconnect(display);
    return 0;
}
"""

SOURCE = """
import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import "./services" as Services
ShellRoot {
    id: shell
    property string result: ""
    property bool reloadPending: false
    property bool rejectConcurrent: false
    PersistentProperties {
        id: retained
        reloadableId: "drag-fixture"
        property int loads: 0
        onLoaded: loads++
    }
    Services.ShellPresentation { id: presentation }
    Services.FileDragSession {
        id: session
        presentationState: presentation
        onStarted: ticket => {
            shell.rejectConcurrent = begin({"text/uri-list": "@URI@"}, "", "second") === 0;
        }
        onFinished: (ticket, action) => {
            shell.result = String(action);
        }
        onBusyChanged: if (!busy && shell.reloadPending) Qt.callLater(Quickshell.reload, false)
    }
    PanelWindow {
        id: source
        screen: Quickshell.screens[0]
        implicitWidth: 410
        implicitHeight: 280
        anchors { left: true; top: true }
        margins { left: 80; top: 80 }
        exclusionMode: ExclusionMode.Ignore
        WlrLayershell.keyboardFocus: WlrKeyboardFocus.Exclusive
        Loader {
            id: drawer
            anchors.fill: parent
            sourceComponent: Item {
                id: panel
                property bool rowVisible: true
                Loader {
                    active: panel.rowVisible
                    anchors.fill: parent
                    sourceComponent: Rectangle {
                        color: "steelblue"
                        HoverHandler {}
                        TapHandler {}
                        DragHandler {
                            target: null
                            onActiveChanged: {
                                if (active) session.begin({"text/uri-list": "@URI@"}, "", "fixture");
                            }
                        }
                    }
                }
            }
        }
    }
    IpcHandler {
        target: "dragFixture"
        function state(): string {
            return JSON.stringify({busy: session.busy, held: presentation.hasHold("fileDrag"),
                result: shell.result, loads: retained.loads, concurrent: shell.rejectConcurrent,
                screen: source.screen?.name, exposed: source.width === 410 && source.height === 280});
        }
        function removeRow(): void { drawer.item.rowVisible = false; }
        function closeDrawer(): void { drawer.active = false; }
        function requestReload(): void {
            if (session.busy) shell.reloadPending = true;
            else Quickshell.reload(false);
        }
        function staleCompletion(): bool {
            const first = session.begin({"text/uri-list": "@URI@"}, "", "first");
            session.cancel();
            const other = session.begin({"text/uri-list": "@URI@"}, "", "other");
            session.complete(first, Qt.IgnoreAction);
            const live = other !== first && session.ticket === other && presentation.hasHold("fileDrag");
            session.cancel();
            return live;
        }
        function cancelPending(): void {
            session.begin({"text/uri-list": "@URI@"}, "", "pending");
            session.cancel();
        }
        function output(name: string): void {
            source.screen = Quickshell.screens.find(screen => screen.name === name);
        }
    }
}
"""

TARGET = """
import QtQuick
import Quickshell
import Quickshell.Io
ShellRoot {
    id: shell
    property var received: []
    property bool entered: false
    PanelWindow {
        id: target
        screen: Quickshell.screens[0]
        implicitWidth: 410
        implicitHeight: 280
        anchors { left: true; top: true }
        margins { left: 680; top: 80 }
        exclusionMode: ExclusionMode.Ignore
        Rectangle {
            anchors.fill: parent
            color: "darkseagreen"
            DropArea {
                anchors.fill: parent
                onEntered: drag => {
                    shell.entered = drag.hasUrls && !!(drag.supportedActions & Qt.CopyAction);
                    drag.accepted = shell.entered;
                }
                onExited: shell.entered = false
                onDropped: drop => {
                    if (!drop.hasUrls || !(drop.supportedActions & Qt.CopyAction)) return;
                    shell.received = Array.from(drop.urls, url => String(url));
                    drop.accept(Qt.CopyAction);
                }
            }
        }
    }
    IpcHandler {
        target: "dragFixture"
        function state(): string {
            return JSON.stringify({entered: shell.entered, received: shell.received,
                exposed: target.width === 410 && target.height === 280});
        }
    }
}
"""


@unittest.skipUnless(os.getenv("RICE_PRIVATE_OUTPUT_TEST") == "1" and os.getenv("SWAYSOCK"),
                     "requires the private Sway lab")
class FileTrayDragTest(unittest.TestCase):
    def setUp(self):
        if PRIVATE_HYPRLAND:
            runtime = Path(os.environ["XDG_RUNTIME_DIR"])
            self.assertTrue(runtime.is_relative_to("/tmp") and Path.home().is_relative_to(runtime))
            self.assertTrue((runtime / "hypr" / os.environ["HYPRLAND_INSTANCE_SIGNATURE"] / ".socket.sock").is_socket())
            outputs = json.loads(subprocess.check_output(["hyprctl", "-j", "monitors"], timeout=3))
            self.assertEqual(len(outputs), 1)
            self.output = outputs[0]
            self.assertEqual(self.output["scale"], 1)
            self.assertTrue(self.output["name"].startswith("WAYLAND-"))
        self.scratch = tempfile.TemporaryDirectory(prefix="rice-native-drag-")
        self.addCleanup(self.scratch.cleanup)
        self.base = Path(self.scratch.name)
        self.backend = os.environ.get("RICE_TEST_QUICKSHELL") or shutil.which("quickshell")
        self.file = Path.home() / "Báo cáo #1.txt"
        self.file.write_bytes(b"original")
        self.addCleanup(self.file.unlink, missing_ok=True)
        helper = self.base / "pointer"
        build = subprocess.run(["cc", "-x", "c", "-", "-lwayland-client", "-o", str(helper)],
                               input=VIRTUAL_POINTER, text=True, capture_output=True, timeout=10)
        self.assertEqual(build.returncode, 0, build.stderr)
        self.input = subprocess.Popen([helper], stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True)
        self.addCleanup(self.stop_input)
        self.assertEqual(self.input.stdout.readline().strip(), "ready")
        (self.base / "services").mkdir()
        for name in ("ShellPresentation.qml", "FileDragSession.qml"):
            (self.base / "services" / name).symlink_to(SERVICES / name)
        self.source = self.launch("source", SOURCE.replace("@URI@", self.file.as_uri()))
        self.target = self.launch("target", TARGET)
        self.wait_for(lambda: (self.ipc(self.source) or {}).get("exposed")
                      and (self.ipc(self.target) or {}).get("exposed"))
        time.sleep(0.3)

    def launch(self, name, qml):
        path = self.base / f"{name}.qml"
        path.write_text(qml)
        output = self.base / f"{name}.log"
        with output.open("w") as stream:
            process = subprocess.Popen([self.backend, "--path", str(path), "--no-color"],
                                       env=dict(os.environ, WAYLAND_DEBUG="client") if PRIVATE_HYPRLAND else None,
                                       stdout=stream, stderr=subprocess.STDOUT)
        self.addCleanup(self.stop, process)
        return process.pid

    def stop(self, process):
        if process.poll() is None:
            process.terminate()
        try:
            process.wait(timeout=2)
        except subprocess.TimeoutExpired:
            process.kill()
            process.wait(timeout=2)

    def wait_for(self, condition):
        deadline = time.monotonic() + 7
        while time.monotonic() < deadline:
            if result := condition():
                return result
            time.sleep(0.05)
        self.fail("Timed out waiting for native drag\n" + "\n".join(
            (self.base / f"{name}.log").read_text()[-1800:] for name in ("source", "target")))

    def sway(self, *args):
        result = subprocess.run(["swaymsg", "-r", *args], capture_output=True, text=True, timeout=4)
        self.assertEqual(result.returncode, 0, result.stderr + result.stdout)
        return json.loads(result.stdout)

    def stop_input(self):
        self.input.stdin.close()
        self.stop(self.input)
        self.input.stdout.close()

    def pointer(self, command):
        if command.startswith("set "):
            rect = self.output if PRIVATE_HYPRLAND else self.sway("-t", "get_tree")["rect"]
            command = f'{command[4:]} {rect["width"]} {rect["height"]}'
        self.input.stdin.write(command + "\n")
        self.input.stdin.flush()
        self.assertEqual(self.input.stdout.readline().strip(), "ok")

    def point(self, name, offset=0):
        if name == "Source":
            screen = self.ipc(self.source)["screen"]
            rect = self.output if PRIVATE_HYPRLAND else next(
                output["rect"] for output in self.sway("-t", "get_outputs") if output["name"] == screen)
            self.pointer(f'set {rect["x"] + 285 + offset} {rect["y"] + 220}')
        else:
            self.pointer("set 885 220")

    def ipc(self, pid, method="state", *args):
        command = [self.backend, "ipc", "--pid", str(pid), "call", "dragFixture", method, *args]
        result = subprocess.run(command, capture_output=True, text=True, timeout=4)
        if result.returncode and method == "state":
            return None
        self.assertEqual(result.returncode, 0, result.stderr + result.stdout)
        if method == "staleCompletion":
            return result.stdout.strip() == "true"
        return json.loads(result.stdout) if method == "state" and result.stdout.startswith("{") else None

    def begin(self):
        self.point("Source")
        time.sleep(0.12)
        self.pointer("press button1")
        time.sleep(0.12)
        self.point("Source", 35)
        time.sleep(0.08)
        self.point("Source", 70)
        state = self.wait_for(lambda: (state := self.ipc(self.source)) and state["busy"] and state)
        self.assertTrue(state["held"])
        self.assertTrue(state["concurrent"])

    def finish(self, expected_action):
        self.pointer("release button1")
        state = self.wait_for(lambda: (state := self.ipc(self.source)) and not state["busy"] and state)
        self.assertFalse(state["held"])
        if PRIVATE_HYPRLAND and expected_action == 1:
            # Hyprland 0.57.2 may send dnd_finished without wl_data_source.action.
            # Qt then reports Ignore. Require both the native finish and the actual URI.
            trace = (self.base / "source.log").read_text(errors="replace")
            self.assertIn(".dnd_drop_performed()", trace)
            self.assertIn(".dnd_finished()", trace)
            self.assertIn(state["result"], ("0", "1"))
            self.assertEqual(list(map(unquote, self.wait_for(lambda: self.ipc(self.target)["received"]))),
                             [unquote(self.file.as_uri())])
        else:
            self.assertEqual(state["result"], str(expected_action))
        self.assertEqual(self.file.read_bytes(), b"original")

    def test_drop_survives_delegate_removal_and_drawer_close(self):
        self.begin()
        self.ipc(self.source, "removeRow")
        self.ipc(self.source, "closeDrawer")
        self.assertTrue(self.ipc(self.source)["busy"])
        self.point("Target")
        self.wait_for(lambda: self.ipc(self.target)["entered"])
        self.finish(1)
        received = self.wait_for(lambda: self.ipc(self.target)["received"])
        self.assertEqual(list(map(unquote, received)), [unquote(self.file.as_uri())])

    def test_failed_target_cleans_up_and_allows_another_drag(self):
        self.begin()
        self.pointer("set 1260 310")
        self.finish(0)
        self.assertEqual(self.ipc(self.target)["received"], [])
        self.begin()
        self.point("Target")
        self.wait_for(lambda: self.ipc(self.target)["entered"])
        self.finish(1)

    def test_pending_cancel_cleans_up(self):
        self.assertTrue(self.ipc(self.source, "staleCompletion"))
        self.ipc(self.source, "cancelPending")
        state = self.ipc(self.source)
        self.assertFalse(state["busy"])
        self.assertFalse(state["held"])
        self.assertEqual(state["result"], "0")
        self.begin()
        self.pointer("set 1260 310")
        self.finish(0)

    @unittest.skipUnless(PRIVATE_HYPRLAND, "Sway's active drag grab consumes Escape before the Qt source receives it")
    def test_native_escape_cleans_up(self):
        keyboard = subprocess.Popen(["wtype", "-s", "2200", "-k", "Escape", "-s", "400"],
                                    stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        self.addCleanup(self.stop, keyboard)
        self.wait_for(lambda: json.loads(subprocess.check_output(
            ["hyprctl", "-j", "devices"], timeout=3))["keyboards"])
        self.begin()
        self.point("Target")
        self.wait_for(lambda: self.ipc(self.target)["entered"])
        self.wait_for(lambda: not self.ipc(self.source)["busy"])
        self.finish(0)
        self.assertEqual(self.ipc(self.target)["received"], [])

    def test_reload_waits_for_native_drag(self):
        self.begin()
        self.ipc(self.source, "requestReload")
        self.assertEqual(self.ipc(self.source)["loads"], 1)
        self.point("Target")
        self.wait_for(lambda: self.ipc(self.target)["entered"])
        self.pointer("release button1")
        received = self.wait_for(lambda: self.ipc(self.target)["received"])
        self.assertEqual(list(map(unquote, received)), [unquote(self.file.as_uri())])
        self.wait_for(lambda: (state := self.ipc(self.source)) and state["loads"] == 2 and not state["held"])
        self.assertEqual(self.file.read_bytes(), b"original")

    @unittest.skipIf(PRIVATE_HYPRLAND, "output hotplug uses the private Sway control socket")
    def test_output_disable_releases_session(self):
        known = {output["name"] for output in self.sway("-t", "get_outputs")}
        self.sway("create_output")
        output = next(out["name"] for out in self.sway("-t", "get_outputs") if out["name"] not in known)
        self.ipc(self.source, "output", output)
        self.wait_for(lambda: self.ipc(self.source)["screen"] == output)
        self.begin()
        self.sway(f"output {output} disable")
        self.pointer("set 1260 310")
        self.finish(0)
