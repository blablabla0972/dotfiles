"""Exercise the production Awake controller on a private bus with a logind test double."""
import os
import select
import shutil
import subprocess
import sys
import tempfile
import time
import unittest
from pathlib import Path

from qml_fixture import copy_component, isolated_qs_env


LOGIND = """
<node><interface name="org.freedesktop.login1.Manager">
  <method name="Inhibit">
    <arg type="s" direction="in"/><arg type="s" direction="in"/>
    <arg type="s" direction="in"/><arg type="s" direction="in"/>
    <arg type="h" direction="out"/>
  </method>
</interface></node>
"""


def run_logind(directory):
    from gi.repository import Gio, GLib
    bus = Gio.bus_get_sync(Gio.BusType.SESSION)
    mode_path = directory / "mode"
    loop = GLib.MainLoop()

    def inhibit(connection, sender, path, interface, method, args, invocation):
        assert args.unpack()[0] == "idle"
        mode = mode_path.read_text()
        if mode == "deny":
            invocation.return_dbus_error("org.freedesktop.DBus.Error.AccessDenied", "fixture denied")
            return
        if mode == "stall":
            return
        reader, writer = os.pipe()
        fds = Gio.UnixFDList.new()
        descriptor = fds.append(writer)
        os.close(writer)
        invocation.return_value_with_unix_fd_list(GLib.Variant("(h)", (descriptor,)), fds)
        print("ACQUIRE", flush=True)

        def released(fd, flags):
            os.close(fd)
            print("RELEASE", flush=True)
            return False

        GLib.io_add_watch(reader, GLib.PRIORITY_DEFAULT, GLib.IO_HUP, released)

    interface = Gio.DBusNodeInfo.new_for_xml(LOGIND).interfaces[0]
    bus.register_object("/org/freedesktop/login1", interface, inhibit)
    Gio.bus_own_name_on_connection(bus, "org.freedesktop.login1", Gio.BusNameOwnerFlags.NONE,
                                  lambda *_: print("BUS READY", flush=True), None)
    loop.run()


MAIN = """import QtQuick
import Quickshell
import Quickshell.Io
import "./services"

ShellRoot {
    PersistentProperties {
        id: riceAwake
        reloadableId: "riceAwake"
        property string boot: ""
        property double deadline: -1
        onReloaded: DesktopControls.restoreCaffeine(boot, deadline)
    }
    Connections {
        target: DesktopControls
        function onCaffeineDeadlineChanged() {
            riceAwake.boot = DesktopControls.caffeineBoot;
            riceAwake.deadline = DesktopControls.caffeineDeadline;
        }
    }

    IpcHandler {
        target: "awake_probe"
        function start(minutes: int): void { DesktopControls.setCaffeineFor(minutes); }
        function enable(): void { DesktopControls.enableCaffeine(); }
        function stop(): void { DesktopControls.cancelCaffeine(); }
        function killAttempt(): void { DesktopControls.caffeineAttempt.signal(15); }
        function duplicateReady(): void {
            DesktopControls.confirmCaffeine(DesktopControls.caffeineAttempt, "RICE_AWAKE_READY");
        }
        function staleReady(): void {
            const old = DesktopControls.caffeineAttempt;
            DesktopControls.cancelCaffeine();
            DesktopControls.enableCaffeine();
            DesktopControls.confirmCaffeine(old, "RICE_AWAKE_READY");
        }
        function reload(): void { Quickshell.reload(false); }
        function nearExpiry(): void { DesktopControls.caffeineDeadline = DesktopControls.dndNow() + 4500; }
        function wrongBoot(): void {
            DesktopControls.restoreCaffeine("other-boot", 0);
        }
        function state(): string {
            const awake = DesktopControls;
            return JSON.stringify({ requested: awake.caffeineRequested, active: awake.caffeineActive,
                remaining: awake.caffeineRemainingSeconds, deadline: awake.caffeineDeadline, error: awake.caffeineError });
        }
    }
}
"""


@unittest.skipUnless(shutil.which("systemd-inhibit") and shutil.which("quickshell"), "Awake runtime required")
class AwakeTimingTest(unittest.TestCase):
    def test_acquisition_timeout_and_reload_deadline(self):
        self.exercise_awake(timed=True)

    def test_recovery_preserves_indefinite_toggle_without_scheduling(self):
        self.exercise_awake(timed=False)

    def exercise_awake(self, timed):
        import json
        with tempfile.TemporaryDirectory(prefix="rice-awake-") as tmp:
            base = Path(tmp)
            for name in ("DesktopControls.qml", "DesktopControlTiming.js", "ActivityState.js", "NotificationPolicy.js"):
                copy_component(base, "services/" + name)
            (base / "services/qmldir").write_text("singleton DesktopControls 1.0 DesktopControls.qml\n")
            shell_path = base / "shell.qml"
            shell_path.write_text(MAIN)
            address = os.environ["DBUS_SESSION_BUS_ADDRESS"]
            env = isolated_qs_env(base)
            env.update(DBUS_SESSION_BUS_ADDRESS=address, DBUS_SYSTEM_BUS_ADDRESS=address, QS_NO_RELOAD_POPUP="1")
            env["RICE_TIMED_AWAKE"] = "1" if timed else "0"
            mode = base / "mode"
            mode.write_text("normal")
            bus = subprocess.Popen([sys.executable, __file__, "--logind", str(base)], env=env,
                                   stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
            self.addCleanup(bus.stdout.close)
            self.addCleanup(self.stop_process, bus)
            self.assertEqual(self.read_line(bus), "BUS READY")
            shell = subprocess.Popen(["quickshell", "--path", str(shell_path), "--no-color"], env=env,
                                     stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
            self.addCleanup(shell.stdout.close)
            self.addCleanup(self.stop_process, shell)

            def ipc(method, *args, required=True):
                result = subprocess.run(["quickshell", "ipc", "--pid", str(shell.pid), "call",
                                         "awake_probe", method, *map(str, args)], env=env,
                                        capture_output=True, text=True, timeout=3)
                if required:
                    self.assertEqual(result.returncode, 0, result.stderr)
                return result

            def wait_for(predicate, timeout=4):
                until = time.monotonic() + timeout
                last = None
                while time.monotonic() < until:
                    result = ipc("state", required=False)
                    if result.returncode == 0:
                        last = json.loads(result.stdout)
                        if predicate(last):
                            return last
                    self.assertIsNone(shell.poll(), shell.stdout.read() if shell.poll() is not None else "")
                    time.sleep(.05)
                self.fail(f"Awake state did not converge: {last}")

            wait_for(lambda state: not state["requested"])
            ipc("wrongBoot")
            self.assertFalse(wait_for(lambda _: True)["requested"])

            if not timed:
                ipc("start", 15)
                self.assertFalse(wait_for(lambda _: True)["requested"])
                ipc("enable")
                self.assertEqual(self.read_line(bus), "ACQUIRE")
                self.assertEqual(wait_for(lambda state: state["active"])["remaining"], -1)
                ipc("stop")
                self.assertEqual(self.read_line(bus), "RELEASE")
                return

            mode.write_text("deny")
            ipc("start", 15)
            wait_for(lambda state: state["error"] and not state["requested"] and not state["active"])

            mode.write_text("stall")
            ipc("start", 15)
            pending = wait_for(lambda state: state["requested"])
            self.assertFalse(pending["active"])
            self.assertEqual(pending["deadline"], -1)
            wait_for(lambda state: state["error"] and not state["requested"] and not state["active"])

            mode.write_text("normal")
            ipc("start", 15)
            self.assertEqual(self.read_line(bus), "ACQUIRE")
            active = wait_for(lambda state: state["active"])
            self.assertGreaterEqual(active["remaining"], 899)
            ipc("enable")
            ipc("duplicateReady")
            self.assertEqual(wait_for(lambda _: True)["deadline"], active["deadline"])

            ipc("nearExpiry")
            original = wait_for(lambda _: True)["deadline"]
            ipc("reload")
            self.assertEqual(self.read_line(bus), "RELEASE")
            self.assertEqual(self.read_line(bus), "ACQUIRE")
            reacquired = wait_for(lambda state: state["active"])
            self.assertEqual(reacquired["deadline"], original)
            wait_for(lambda state: not state["requested"], timeout=7)
            self.assertEqual(self.read_line(bus), "RELEASE")

            ipc("enable")
            self.assertEqual(self.read_line(bus), "ACQUIRE")
            self.assertEqual(wait_for(lambda state: state["active"])["remaining"], -1)
            ipc("stop")
            self.assertEqual(self.read_line(bus), "RELEASE")
            self.assertFalse(wait_for(lambda _: True)["active"])

            ipc("enable")
            self.assertEqual(self.read_line(bus), "ACQUIRE")
            wait_for(lambda state: state["active"])
            mode.write_text("stall")
            ipc("staleReady")
            stale = wait_for(lambda state: state["requested"])
            self.assertFalse(stale["active"])
            self.assertEqual(self.read_line(bus), "RELEASE")
            wait_for(lambda state: state["error"] and not state["requested"])

            mode.write_text("normal")
            ipc("enable")
            self.assertEqual(self.read_line(bus), "ACQUIRE")
            wait_for(lambda state: state["active"])
            ipc("killAttempt")
            wait_for(lambda state: state["error"] and not state["active"] and not state["requested"])
            self.assertEqual(self.read_line(bus), "RELEASE")

    def read_line(self, proc):
        ready, _, _ = select.select([proc.stdout], [], [], 5)
        self.assertTrue(ready, "Timed out waiting for private logind fixture")
        return proc.stdout.readline().strip()

    @staticmethod
    def stop_process(proc):
        if proc.poll() is None:
            proc.terminate()
            try:
                proc.wait(timeout=2)
            except subprocess.TimeoutExpired:
                proc.kill()
                proc.wait(timeout=2)


if __name__ == "__main__":
    if sys.argv[1:2] == ["--logind"]:
        run_logind(Path(sys.argv[2]))
    else:
        unittest.main()
