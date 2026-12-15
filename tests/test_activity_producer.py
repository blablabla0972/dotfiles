"""Producer CLI tests; all IPC targets are fake or isolated."""
import json
import os
from pathlib import Path
import signal
import shutil
import subprocess
import sys
import tempfile
import time
import unittest

from qml_fixture import copy_component, isolated_qs_env, requires_quickshell
from test_island_monitor_dispatch import extract_qml_block

ROOT = Path(__file__).resolve().parents[1]
CLI = [sys.executable, str(ROOT / "bin/rice-activity")]


class ProducerTest(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.base = Path(self.tmp.name)
        self.log = self.base / "log"
        self.identity = self.base / "identity"
        self.identity.write_text("a" * 32)
        self.env = dict(os.environ, PATH=str(self.base) + os.pathsep + os.environ["PATH"],
                        ACT_LOG=str(self.log), ACT_IDENTITY=str(self.identity), ACT_PID=str(os.getpid()))
        self.fake("qs", """import json, os, sys, time
args = sys.argv[1:]
with open(os.environ['ACT_LOG'], 'a') as f:
    f.write(json.dumps(args) + '\\n')
if os.environ.get('ACT_TIMEOUT'): time.sleep(5)
print(json.dumps({'ok': not bool(os.environ.get('ACT_REJECT')), 'activities': []}))
""")
        self.fake("systemctl", """import os
print('MainPID=' + os.environ['ACT_PID'])
print('InvocationID=' + open(os.environ['ACT_IDENTITY']).read())
""")

    def fake(self, name, script):
        path = self.base / name
        path.write_text("#!" + sys.executable + "\n" + script)
        path.chmod(0o700)

    def call(self, *args, **kwargs):
        return subprocess.run(CLI + list(args), env=kwargs.pop("env", self.env),
                              capture_output=True, text=True, timeout=10, **kwargs)

    def rows(self):
        return [json.loads(line) for line in self.log.read_text().splitlines()] if self.log.exists() else []

    def writes(self):
        return [(row[5], json.loads(row[6])) for row in self.rows() if len(row) == 7]

    def run_command(self, command, **kwargs):
        return self.call("run", "--kind", "build", "--title", "Build\nsafe", "--",
                         sys.executable, "-c", command, **kwargs)

    def test_lifecycle_and_output(self):
        result = self.run_command("import sys; print(input()); print('stderr',file=sys.stderr); sys.exit(7)",
                                  input="hello\n")
        self.assertEqual((result.returncode, result.stdout, result.stderr), (7, "hello\n", "stderr\n"))
        (start, first), (end, last) = self.writes()
        self.assertEqual((start, end), ("activityStart", "activityEnd"))
        self.assertEqual(first["title"], "Build safe")
        self.assertIsNone(first["progress"])
        self.assertEqual(first["ttlMs"], 60000)
        self.assertEqual(last["status"], "failed")
        self.assertEqual((last["id"], last["generation"], last["revision"]),
                         (first["id"], first["generation"], 1))
        self.assertNotIn("stderr", json.dumps(self.rows()))

    def test_concurrent_ids_and_success(self):
        args = CLI + ["run", "--kind", "task", "--title", "Task", "--", "true"]
        jobs = [subprocess.Popen(args, env=self.env) for _ in range(2)]
        self.assertEqual([job.wait(timeout=8) for job in jobs], [0, 0])
        starts = [data for method, data in self.writes() if method == "activityStart"]
        self.assertEqual(len({d["id"] for d in starts}), 2)
        self.assertTrue(all(d["status"] == "completed" for m, d in self.writes() if m == "activityEnd"))

    def test_ipc_timeout_and_rejection_do_not_retry_command(self):
        for flag in ("ACT_TIMEOUT", "ACT_REJECT"):
            env = dict(self.env, **{flag: "1"})
            result = self.run_command("print('once')", env=env)
            self.assertEqual((result.returncode, result.stdout), (0, "once\n"))
        self.assertEqual(len(self.writes()), 2)

    def test_shell_restart(self):
        result = self.run_command("import os; from pathlib import Path; import time; time.sleep(.4); "
                                  "Path(os.environ['ACT_IDENTITY']).write_text('b'*32)")
        self.assertEqual(result.returncode, 0)
        self.assertEqual([m for m, _ in self.writes()], ["activityStart"])

    def test_missing_shell(self):
        self.identity.write_text("")
        result = self.run_command("print('once')")
        self.assertEqual((result.returncode, result.stdout), (0, "once\n"))
        self.assertEqual(self.rows(), [])

    def test_cancel_signal(self):
        cmd = CLI + ["run", "--kind", "task", "--title", "Task", "--", sys.executable, "-c",
                     "import os,time; print(os.getpid(),flush=True); time.sleep(30)"]
        with subprocess.Popen(cmd, env=self.env, stdout=subprocess.PIPE, text=True) as job:
            child = int(job.stdout.readline())
            deadline = time.monotonic() + 3
            while not self.rows() and time.monotonic() < deadline:
                time.sleep(.02)
            job.send_signal(signal.SIGTERM)
            self.assertEqual(job.wait(timeout=8), -signal.SIGTERM)
        self.assertFalse(Path(f"/proc/{child}").exists())
        self.assertEqual(self.writes()[-1][1]["status"], "cancelled")

    def test_send_validation_and_pin(self):
        data = dict(id="job", generation=time.time_ns() // 1000000, kind="download",
                    title="Download", progress=None)
        result = self.call("send", "start", input=json.dumps(data))
        self.assertEqual(result.returncode, 0, result.stderr)
        token = json.loads(result.stdout)["instance"]
        update = dict(id="job", generation=data["generation"], revision=1, progress=.25)
        result = self.call("--instance", token, "send", "update", input=json.dumps(update))
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(self.writes()[-1][1]["progress"], .25)
        for bad in ("{", json.dumps(dict(data, title="😀"*61)), json.dumps(dict(data, argv=["secret"])),
                    json.dumps(dict(data, progress=True))):
            self.assertNotEqual(self.call("send", "start", input=bad).returncode, 0)
        self.identity.write_text("b"*32)
        self.assertNotEqual(self.call("--instance", token, "send", "update", input=json.dumps(update)).returncode, 0)
        self.assertEqual(len(self.writes()), 2)

    def test_heartbeat_revisions(self):
        # Shorten only the test clock interval, not the production CLI.
        loader = ("import runpy; m=runpy.run_path(" + repr(CLI[1]) + "); "
                  "m['run'].__globals__['HEARTBEAT']=.1; "
                  "raise SystemExit(m['main']())")
        result = subprocess.run([sys.executable, "-c", loader, "run", "--kind", "task",
                                 "--title", "Heartbeat", "--", sys.executable, "-c",
                                 "import time; time.sleep(.55)"], env=self.env,
                                capture_output=True, text=True, timeout=8)
        self.assertEqual(result.returncode, 0, result.stderr)
        rows = self.writes()
        self.assertEqual(rows[0][0], "activityStart")
        self.assertEqual(rows[-1][0], "activityEnd")
        self.assertGreaterEqual(len(rows), 3)
        self.assertEqual([d["revision"] for _, d in rows[1:]], list(range(1, len(rows))))
        self.assertTrue(all(set(d) == {"id", "generation", "revision"} for _, d in rows[1:-1]))

    def test_interactive_tty(self):
        import errno
        import pty
        import select

        pid, fd = pty.fork()
        if pid == 0:
            os.execvpe(CLI[0], CLI + ["run", "--kind", "task", "--title", "Interactive", "--",
                      sys.executable, "-c", "import os,signal; signal.signal(signal.SIGINT, lambda *_: print('interrupted',flush=True)); print('tty', all(os.isatty(i) for i in range(3)), flush=True); print('answer', input())"], self.env)
        output = b""
        status = None
        try:
            deadline = time.monotonic() + 9
            sent = False
            interrupt_at = None
            while time.monotonic() < deadline:
                ready, _, _ = select.select([fd], [], [], .1)
                if ready:
                    try:
                        chunk = os.read(fd, 4096)
                    except OSError as exc:
                        if exc.errno != errno.EIO:
                            raise
                        break
                    if not chunk:
                        break
                    output += chunk
                if interrupt_at is None and b"tty True" in output:
                    os.write(fd, b"\x03")
                    interrupt_at = time.monotonic()
                if not sent and interrupt_at is not None and time.monotonic() - interrupt_at >= 3.3:
                    os.write(fd, b"hello\n")
                    sent = True
            waited, status = os.waitpid(pid, os.WNOHANG)
            if not waited:
                status = None
            self.assertIsNotNone(status, output)
            self.assertEqual(os.waitstatus_to_exitcode(status), 0)
            self.assertIn(b"tty True", output)
            self.assertIn(b"answer hello", output)
            self.assertEqual(output.count(b"interrupted"), 1)
            self.assertEqual(self.writes()[-1][1]["status"], "completed")
        finally:
            os.close(fd)
            if status is None:
                try:
                    os.killpg(pid, signal.SIGKILL)
                except ProcessLookupError:
                    pass
                os.waitpid(pid, 0)

    def test_direct_interactive_cancellation_reaches_grandchild(self):
        import pty
        import select
        for sig in (signal.SIGINT, signal.SIGQUIT):
            with self.subTest(sig=sig):
                pid, fd = pty.fork()
                if pid == 0:
                    script = ("import subprocess, sys; subprocess.run([sys.executable, '-c', "
                              "'import time, signal; signal.signal(signal.SIGINT, signal.SIG_IGN); "
                              "print(12345, flush=True); time.sleep(30)'])")
                    os.execvpe(CLI[0], CLI + ["run", "--kind", "task", "--title", "Test",
                               "--", sys.executable, "-c", script], self.env)
                status = None
                try:
                    self.assertTrue(select.select([fd], [], [], 5)[0])
                    self.assertIn(b"12345", os.read(fd, 4096))
                    os.kill(pid, sig)
                    deadline = time.monotonic() + 6
                    while time.monotonic() < deadline:
                        if os.waitpid(pid, os.WNOHANG)[0]:
                            status = True
                            break
                        time.sleep(.05)
                    self.assertTrue(status)
                    self.assertEqual(self.writes()[-1][1]["status"], "cancelled")
                    # EOF/EIO means neither descendant still holds the slave.
                    self.assertTrue(select.select([fd], [], [], 1)[0])
                    try:
                        while os.read(fd, 4096):
                            self.assertTrue(select.select([fd], [], [], 1)[0])
                    except OSError as exc:
                        self.assertEqual(exc.errno, 5)
                finally:
                    os.close(fd)
                    if status is None:
                        try:
                            os.killpg(pid, signal.SIGKILL)
                        except ProcessLookupError:
                            pass
                        os.waitpid(pid, 0)

    def test_list_explicit_pid(self):
        result = self.call("--pid", str(os.getpid()), "list")
        self.assertTrue(json.loads(result.stdout)["ok"])
        self.assertEqual(self.rows()[0], ["ipc", "--pid", str(os.getpid()), "call", "rice", "activityList"])


@requires_quickshell
class RealProducerTest(unittest.TestCase):
    def test_isolated_ipc(self):
        binary = shutil.which("quickshell")
        self.assertIsNotNone(binary)
        with tempfile.TemporaryDirectory() as directory:
            base = Path(directory)
            for name in ("ActivityState.js", "LiveActivities.qml"):
                copy_component(base, "services/" + name)
            text = (ROOT / "config/quickshell/rice-shell/shell.qml").read_text()
            storage = extract_qml_block(text, "    PersistentProperties {\n        id: retainedActivities")
            methods = "\n".join(line for line in text.splitlines() if line.lstrip().startswith(
                ("function activityStart(", "function activityUpdate(", "function activityEnd(", "function activityList(")))
            shell = base / "shell.qml"
            shell.write_text('import QtQuick\nimport Quickshell\nimport Quickshell.Io\nimport "services"\nShellRoot {\n'
                             + storage + '\nLiveActivities { id: liveActivityRegistry; storage: retainedActivities; '
                             'outputs: ["DP-1"]; focusedOutput: "DP-1" }\nIpcHandler { target: "rice"\n'
                             + methods + '\n}\n}\n')
            env = isolated_qs_env(base)
            with (base / "qs").open("w") as log:
                process = subprocess.Popen([binary, "-p", str(shell), "--no-color"], env=env, stdout=log, stderr=log)
                try:
                    args = CLI + ["--pid", str(process.pid)]
                    for _ in range(50):
                        probe = subprocess.run(args + ["list"], env=env, capture_output=True, text=True, timeout=4)
                        if probe.returncode == 0:
                            break
                        time.sleep(.04)
                    self.assertEqual(probe.returncode, 0, probe.stderr + (base / "qs").read_text()[-2000:])
                    run = subprocess.run(args + ["run", "--kind", "build", "--title", "Real fixture", "--", "true"],
                                         env=env, capture_output=True, text=True, timeout=5)
                    self.assertEqual(run.returncode, 0)
                    for _ in range(30):
                        rows = json.loads(subprocess.check_output(args + ["list"], env=env))["activities"]
                        if rows and rows[0]["status"] == "completed":
                            break
                        time.sleep(.04)
                    self.assertEqual(rows[0]["status"], "completed")
                    self.assertEqual(rows[0]["title"], "Real fixture")
                finally:
                    process.terminate()
                    process.wait(timeout=5)
