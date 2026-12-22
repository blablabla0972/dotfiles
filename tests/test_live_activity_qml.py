"""Use the installed Quickshell IPC transport and a fake recorder."""
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
from tempfile import TemporaryDirectory
import time
import unittest

from qml_fixture import copy_component, isolated_qs_env, requires_quickshell
from test_island_monitor_dispatch import extract_qml_block


class RecorderFinalizationTest(unittest.TestCase):
    @unittest.skipUnless(shutil.which("systemd-run") and shutil.which("systemctl"),
                         "systemd user manager required")
    def test_transient_recorder_runs_its_finalizer_with_the_same_script(self):
        if subprocess.run(["systemctl", "--user", "is-active", "default.target"],
                          capture_output=True, timeout=5).returncode:
            self.skipTest("systemd user manager unavailable")
        source = Path(__file__).resolve().parents[1] / "config/quickshell/rice-shell/services/ScreenRecorder.qml"
        start = re.search(r"const startCommand = (\[.*?\]);", source.read_text(), re.S).group(1)
        with TemporaryDirectory(prefix="rice-record $USER %E ") as directory:
            root = Path(directory)
            unit = f"rice-test-recording-{os.getpid()}-{time.time_ns()}.service"
            # Never record, query a monitor or notify on the host.
            script = root / "hypr/scripts/screen-record.sh"
            script.parent.mkdir(parents=True)
            script.write_text('printf "%s\\n" "${1:-start}" >> "$0.calls"\n')
            script_name = str(script)
            js = """const unit = process.argv[1];
const Quickshell = {env: key => key === "XDG_CONFIG_HOME" ? process.argv[2] : ""};
console.log(JSON.stringify(""" + start + "));"
            cmd = json.loads(subprocess.check_output(["node", "-e", js, unit, directory], text=True))
            self.assertEqual(cmd[:2], ["systemd-run", "--user"])
            self.assertIn("--unit=" + unit, cmd)
            self.assertIn("--setenv=RICE_RECORD_SCRIPT=" + script_name, cmd)
            self.assertEqual(cmd[-2:], ["/bin/bash", "${RICE_RECORD_SCRIPT}"])
            self.assertEqual([arg for arg in cmd if arg.startswith("--property=ExecStopPost=")],
                             ["--property=ExecStopPost=/bin/bash ${RICE_RECORD_SCRIPT} finished"])
            result = subprocess.run(["systemd-run", "--collect", "--wait", "--pipe", *cmd[1:]],
                                    capture_output=True, text=True, timeout=10)
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertEqual(Path(script_name + ".calls").read_text().splitlines(), ["start", "finished"])

    def test_replacement_cannot_start_between_recording_id_check_and_stop(self):
        service = Path(__file__).resolve().parents[1] / "config/quickshell/rice-shell/services/ScreenRecorder.qml"
        source = service.read_text()
        methods = "".join(extract_qml_block(source, f"    function {name}(").replace("): void", ")")
                          for name in ("toggle", "stopInvocation", "runOperation"))
        js = """
const unit = "fixture.service", operation = {}, feedback = {stop(){}};
const Quickshell = {env: k => process.env[k]}, qsTr = s => s;
const pending = false, recording = false, canCancelStartup = false, statusUnavailable = false, state = "inactive";
let activity, starting, stopping;
""" + methods + """
toggle();
const start = operation.command;
stopInvocation("old");
console.log(JSON.stringify([start, operation.command]));
"""
        with TemporaryDirectory() as directory:
            root = Path(directory)
            env = dict(PATH=f"{root}:/usr/bin", HOME=directory, XDG_RUNTIME_DIR=directory)
            for name, body in {
                "systemctl": 'case "$2" in show) cat current; touch checked; read -r ;; stop) cp current stopped ;; esac',
                "systemd-run": "echo new > current",
            }.items():
                tool = root / name
                tool.write_text("#!/bin/bash\n" + body + "\n")
                tool.chmod(0o700)
            start, stop = json.loads(subprocess.check_output(["node", "-e", js], env=env))
            (root / "current").write_text("old\n")
            with subprocess.Popen(stop, cwd=root, env=env, stdin=subprocess.PIPE) as proc:
                try:
                    deadline = time.monotonic() + 3
                    while not (root / "checked").exists():
                        if time.monotonic() >= deadline:
                            self.fail("Invocation check did not run")
                        time.sleep(.02)
                    conflict = subprocess.run(start, cwd=root, env=env, timeout=3)
                finally:
                    proc.communicate(b"resume\n", timeout=4)
            self.assertEqual(proc.returncode, 0)
            self.assertEqual((root / "stopped").read_text(), "old\n")
            self.assertEqual(conflict.returncode, 73)
            subprocess.run(start, cwd=root, env=env, check=True, timeout=3)
            self.assertEqual((root / "current").read_text(), "new\n")

    def test_failure_keeps_output_path_and_reports_empty_recording(self):
        script = Path(__file__).resolve().parents[1] / "config/hypr/scripts/screen-record.sh"
        with TemporaryDirectory() as directory:
            root = Path(directory)
            for tool, body in {
                "xdg-user-dir": 'echo "$HOME/video folder"',
                "hyprctl": """echo '[{"focused":true,"name":"HEADLESS-1"}]'""",
                "notify-send": 'echo "$*" >> "$HOME/notices"',
                "wf-recorder": 'printf "%s" "$PAYLOAD" > "${!#}"; exit "$CODE"',
                "systemctl": 'echo 1234',
                "qs": 'test -f "$XDG_RUNTIME_DIR/rice-recording-$INVOCATION_ID.path" && printf "%s\\n" "${!#}" >> "$HOME/receipt"',
            }.items():
                stub = root / tool
                stub.write_text("#!/bin/bash\n" + body + "\n")
                stub.chmod(0o700)
            for payload, code in [("partial", 1), ("", 0), ("video", 0)]:
                with self.subTest(payload=payload):
                    env = dict(HOME=directory, PATH=f"{directory}:/usr/bin", XDG_RUNTIME_DIR=directory,
                               INVOCATION_ID="a" * 32, RICE_RECORD_SCRIPT=str(script), PAYLOAD=payload, CODE=str(code))
                    notice = root / "notices"
                    notice.unlink(missing_ok=True)
                    receipt_file = root / "receipt"
                    receipt_file.unlink(missing_ok=True)
                    result = subprocess.run(["bash", script], env=env, timeout=5, capture_output=True)
                    self.assertEqual(result.returncode, code, result.stderr)
                    marker = root / ("rice-recording-" + env["INVOCATION_ID"] + ".path")
                    target = Path(marker.read_text().splitlines()[0])
                    env["SERVICE_RESULT"] = "exit-code" if code else "success"
                    subprocess.run(["bash", script, "finished"], env=env, check=True, capture_output=True, timeout=5)
                    self.assertFalse(marker.exists())
                    self.assertEqual(target.read_text(), payload)
                    receipt = json.loads(receipt_file.read_text())
                    self.assertEqual(receipt["captureId"], env["INVOCATION_ID"])
                    self.assertEqual(receipt["kind"], "recording")
                    self.assertEqual(receipt["monitor"], "HEADLESS-1")
                    if code or not payload:
                        self.assertEqual(receipt["status"], "failed")
                        self.assertIsNone(receipt["path"])
                        self.assertIn(str(target), notice.read_text())
                        self.assertIn("--expire-time=0", notice.read_text())
                        self.assertIn("chưa hoàn chỉnh" if payload else "không có dữ liệu", notice.read_text())
                    else:
                        self.assertEqual(receipt["status"], "success")
                        self.assertEqual(receipt["path"], str(target))
                        self.assertFalse(notice.exists())
                    subprocess.run(["bash", script, "finished"], env=env, check=True, capture_output=True, timeout=5)
                    self.assertEqual(json.loads(receipt_file.read_text()), receipt)


@requires_quickshell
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
            (fake / "systemd-run").write_text("""#!/bin/bash
printf '%s\\n' "$@" >> "$HOME/started"
if [[ "${!#}" == "--audio=both" ]]; then
    printf 'ActiveState=inactive\\nMainPID=0\\nResult=success\\n' > "$RECORDER_STATUS"
    exit 0
fi
printf 'ActiveState=activating\\nMainPID=0\\nInvocationID=bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb\\nResult=success\\n' > "$RECORDER_STATUS"
""")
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
                fixture.step = 4;
                ScreenRecorder.toggle();
            } else if (fixture.step === 4 && ScreenRecorder.canCancelStartup) {
                fixture.step = 5;
                ScreenRecorder.cancelStartup();
            } else if (fixture.step === 5 && !ScreenRecorder.pending && ScreenRecorder.state === "inactive") {
                if (row?.status !== "cancelled") return Qt.exit(27);
                fixture.step = 6;
                ScreenRecorder.toggle("region", "both");
            } else if (fixture.step === 6 && !ScreenRecorder.pending && ScreenRecorder.state === "inactive") {
                if (row?.status !== "cancelled" || ScreenRecorder.selectingRegion) return Qt.exit(28);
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
                self.assertEqual(stop_log.read_text().splitlines(), ["rice-screen-recording.service"] * 2)
                starts = (base / "started").read_text().splitlines()
                self.assertEqual(starts[-2:], ["--region", "--audio=both"])
                self.assertEqual(starts.count("--region"), 1)
                self.assertEqual(starts.count("--audio=both"), 1)
                self.assertNotRegex(result.stdout + result.stderr, r"ReferenceError|TypeError|Binding loop")
            finally:
                os.killpg(recorder.pid, signal.SIGTERM)
                recorder.wait(timeout=3)
