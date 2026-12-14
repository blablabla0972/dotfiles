"""Use the installed Quickshell IPC transport and a fake recorder."""
import json
from pathlib import Path
import shutil
import subprocess
from tempfile import TemporaryDirectory
import time
import unittest

from qml_fixture import copy_component, isolated_qs_env
from test_island_monitor_dispatch import extract_qml_block


class LiveActivityQmlTest(unittest.TestCase):
    def test_ipc_and_reload_with_recording_fixture(self):
        with TemporaryDirectory(prefix="rice-activities-") as tmp:
            base = Path(tmp)
            source = Path(__file__).resolve().parents[1] / "config/quickshell/rice-shell/shell.qml"
            text = source.read_text()
            methods = [line for line in text.splitlines()
                       if line.lstrip().startswith(("function activityStart(", "function activityUpdate(",
                                                    "function activityEnd(", "function activityList("))]
            self.assertEqual(len(methods), 4, "Activity methods must be registered on rice IPC")
            for name in ("ActivityState.js", "LiveActivities.qml"):
                copy_component(base, "services/" + name)
            clock = base / "uptime"
            clock.write_text("10.00 0.00\n")
            script = base / "shell.qml"
            script.write_text("""
import QtQuick
import Quickshell
import Quickshell.Io
import "services"
ShellRoot {
    reloadableId: "riceShellRoot"
""" + extract_qml_block(text, "    PersistentProperties {\n        id: retainedActivities") + """
    LiveActivities {
        storage: retainedActivities
        id: activities
        outputs: ["DP-1"]
        focusedOutput: "DP-1"
        Component.onCompleted: bootClock.path = Quickshell.shellDir + "/uptime"
        recorder: QtObject {
            property var activity: ({ id: "recording", kind: "recording", generation: 42,
                status: "recording", startedBootMs: 1, monitor: "DP-1", output: "DP-1" })
        }
    }
    IpcHandler {
        target: "rice"
""" + "\n".join(methods).replace("liveActivityRegistry.", "activities.") + """
        function focus(): bool { return activities.startFocus(25, "DP-1") === ""; }
        function reloadFixture(): void { Qt.callLater(() => Quickshell.reload(false)); }
        function unplugFixture(): void {
            activities.focusedOutput = "DP-2";
            activities.outputs = ["DP-2"];
        }
    }
}
""")
            env = dict(isolated_qs_env(base), QS_NO_RELOAD_POPUP="1")
            binary = shutil.which("quickshell")
            with (base / "log").open("w+") as log:
                process = subprocess.Popen([binary, "-p", str(script), "--no-color"], env=env, stdout=log, stderr=log)

                def ipc(name, *arguments):
                    for _ in range(50):
                        result = subprocess.run(
                            [binary, "ipc", "--pid", str(process.pid), "call", "rice", name, *arguments],
                            env=env, capture_output=True, text=True, timeout=4)
                        if "Not ready to accept queries yet." not in result.stdout:
                            break
                        time.sleep(.04)
                    self.assertEqual(result.returncode, 0, result.stderr)
                    try:
                        return json.loads(result.stdout)
                    except json.JSONDecodeError:
                        log.seek(0)
                        self.fail(f"{name}: {result.stdout!r} {result.stderr!r}\n{log.read()[-3500:]}")

                try:
                    for _ in range(50):
                        probe = subprocess.run([binary, "ipc", "--pid", str(process.pid), "show"],
                                               env=env, capture_output=True, text=True, timeout=4)
                        if "activityStart(payload: string): string" in probe.stdout:
                            break
                        if process.poll() is not None:
                            break
                        time.sleep(.04)
                    log.seek(0)
                    self.assertIn("activityStart(payload: string): string", probe.stdout, log.read()[-3200:])
                    self.assertIn("activityList(): string", probe.stdout)
                    self.assertTrue(ipc("focus"))
                    data = {"id": "build", "generation": time.time_ns() // 1000000,
                            "kind": "build", "title": "Fixture build"}
                    self.assertTrue(ipc("activityStart", json.dumps(data))["ok"])
                    self.assertEqual(ipc("activityUpdate", "{")["error"], "invalid-json")
                    for _ in range(50):
                        rows = ipc("activityList")["activities"]
                        if len(rows) == 3:
                            break
                        time.sleep(.04)
                    self.assertEqual({row["id"] for row in rows}, {"focus", "build", "recording"})
                    self.assertGreater(next(row["elapsedMs"] for row in rows if row["id"] == "recording"), 0)
                    subprocess.run([binary, "ipc", "--pid", str(process.pid), "call", "rice", "reloadFixture"],
                                   env=env, capture_output=True, text=True, timeout=4, check=True)
                    time.sleep(.25)
                    rows = ipc("activityList")["activities"]
                    self.assertEqual({row["id"] for row in rows}, {"focus", "build", "recording"})
                    self.assertEqual(ipc("activityStart", json.dumps(data))["error"], "duplicate")
                    subprocess.run([binary, "ipc", "--pid", str(process.pid), "call", "rice", "unplugFixture"],
                                   env=env, capture_output=True, text=True, timeout=4, check=True)
                    clock.write_text("1520.00 0.00\n")
                    deadline = time.monotonic() + 3
                    while time.monotonic() < deadline:
                        rows = ipc("activityList")["activities"]
                        focus = next(row for row in rows if row["id"] == "focus")
                        if focus["status"] == "completed":
                            break
                        time.sleep(.04)
                    self.assertEqual(focus["status"], "completed")
                    self.assertTrue(all(row["monitor"] == "DP-2" for row in rows))
                finally:
                    process.terminate()
                    process.wait(timeout=5)

    def test_recorder_reads_confirmed_process_metadata_and_guards_stop(self):
        import os
        import signal

        with TemporaryDirectory(prefix="rice-recorder-fixture-") as tmp:
            base = Path(tmp)
            for name in ("ActivityState.js", "ScreenRecorder.qml"):
                copy_component(base, "services/" + name)
            (base / "services/qmldir").write_text("singleton ScreenRecorder 1.0 ScreenRecorder.qml\n")
            fake = base / "bin"
            fake.mkdir()
            status = base / "status"
            stop_log = base / "stopped"
            systemctl = fake / "systemctl"
            systemctl.write_text("""#!/bin/sh
set -eu
case "$2" in
    show)
        if [ "$3" = "-p" ]; then
            sed -n 's/^InvocationID=//p' "$RECORDER_STATUS"
        else
            cat "$RECORDER_STATUS"
            [ ! -e "$HOME/query-failure" ] || exit 1
        fi
        ;;
    stop)
        printf 'ActiveState=inactive\\nMainPID=0\\nResult=success\\n' > "$RECORDER_STATUS"
        printf '%s\\n' "$3" >> "$RECORDER_STOP"
        ;;
    *) exit 73 ;;
esac
""")
            systemctl.chmod(0o700)
            (fake / "systemd-run").write_text("#!/bin/sh\nexit 74\n")
            (fake / "systemd-run").chmod(0o700)
            recorder = subprocess.Popen(
                ["bash", "-c", """exec -a wf-recorder bash -c 'while sleep 1; do :; done' -o DP-3 -f "/tmp/Fixture clip.mkv" """],
                start_new_session=True,
            )
            try:
                invocation = "a" * 32
                status.write_text(f"ActiveState=active\nMainPID={recorder.pid}\nInvocationID={invocation}\n"
                                  f"ExecMainStartTimestamp=@{int(time.time())}\nResult=success\n")
                script = base / "shell.qml"
                script.write_text('''import QtQuick
import Quickshell
import Quickshell.Io
import "services"
ShellRoot {
    id: fixture
    property int step: 0
    Process {
        id: marker
        onExited: {
            if (fixture.step === 1) ScreenRecorder.requestStatus();
            else ScreenRecorder.toggle();
        }
    }
    Timer {
        repeat: true; running: true; interval: 45
        onTriggered: {
            const row = ScreenRecorder.activity;
            if (fixture.step === 0 && row?.status === "recording") {
                if (row.output !== "DP-3" || row.file !== "/tmp/Fixture clip.mkv" || row.startedBootMs <= 0)
                    return Qt.exit(21);
                marker.exec(["touch", Quickshell.shellDir + "/query-failure"]);
                fixture.step = 1;
            } else if (fixture.step === 1 && ScreenRecorder.statusUnavailable) {
                if (!ScreenRecorder.pending || row?.canStop || !ScreenRecorder.recording) return Qt.exit(26);
                ScreenRecorder.stop(row.generation);
                marker.exec(["rm", Quickshell.shellDir + "/query-failure"]);
                fixture.step = 2;
            } else if (fixture.step === 2 && row?.canStop && !ScreenRecorder.pending) {
                ScreenRecorder.stop("stale");
                if (ScreenRecorder.pending) return Qt.exit(22);
                ScreenRecorder.stop(row.generation);
                if (!ScreenRecorder.pending) return Qt.exit(23);
                ScreenRecorder.stop(row.generation);
                fixture.step = 3;
            } else if (fixture.step === 3 && row?.status === "completed") {
                if (ScreenRecorder.recording || row.canStop || row.output !== "DP-3") return Qt.exit(24);
                Qt.quit();
            }
        }
    }
    Timer { running: true; interval: 5000; onTriggered: Qt.exit(25) }
}
''')
                env = dict(isolated_qs_env(base), PATH=str(fake) + os.pathsep + os.environ["PATH"],
                           RECORDER_STATUS=str(status), RECORDER_STOP=str(stop_log))
                result = subprocess.run(["quickshell", "-p", str(script), "--no-color"], env=env,
                                        capture_output=True, text=True, timeout=8)
                self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
                self.assertEqual(stop_log.read_text().splitlines(), ["rice-screen-recording.service"])
                self.assertNotRegex(result.stdout + result.stderr, r"ReferenceError|TypeError|Binding loop")
            finally:
                os.killpg(recorder.pid, signal.SIGTERM)
                recorder.wait(timeout=3)
