"""Verify Rice Shell service ownership and startup failure paths."""
import os
from pathlib import Path
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]
START = ROOT / "config/hypr/scripts/start-rice-shell.sh"
UNIT = ROOT / "config/systemd/user/rice-shell.service"


class RiceShellLifecycleTests(unittest.TestCase):
    def test_service_owns_readiness_and_restarts_one_process(self):
        text = UNIT.read_text()
        for setting in ("Type=exec", "ExecStartPost=%E/hypr/scripts/start-rice-shell.sh ready ${MAINPID}",
                        "TimeoutStartSec=15s", "TimeoutStopSec=5s", "Restart=always",
                        "RestartMode=direct"):
            self.assertIn(setting, text)

    def run_script(self, mode, *, compat=0, ipc=0, pid=None):
        with tempfile.TemporaryDirectory(prefix="rice-lifecycle-") as directory:
            base = Path(directory)
            stub = base / "bin"
            stub.mkdir()
            trace = base / "trace"
            quickshell = stub / "quickshell"
            quickshell.write_text(
                "#!/bin/sh\n"
                "printf '%s\\n' \"$*\" >> \"$TRACE\"\n"
                f"if [ \"$1\" = --private-check-compat ]; then exit {compat}; fi\n"
                f"if [ \"$1\" = ipc ]; then printf 'ok\\n'; exit {ipc}; fi\n"
            )
            quickshell.chmod(0o700)
            env = dict(os.environ, HOME=directory, XDG_CONFIG_HOME=str(base / "config"),
                       XDG_RUNTIME_DIR=directory, TRACE=str(trace),
                       PATH=f"{stub}:{os.environ['PATH']}")
            args = ["bash", str(START), mode]
            if pid is not None:
                args.append(str(pid))
            result = subprocess.run(args, env=env, capture_output=True, text=True, timeout=5)
            return result, trace.read_text().splitlines() if trace.exists() else []

    def test_missing_runtime_does_not_start_a_second_shell(self):
        result, trace = self.run_script("run", compat=1)
        self.assertNotEqual(result.returncode, 0)
        self.assertEqual(trace, ["--private-check-compat"])

    def test_readiness_timeout_returns_failure(self):
        child = subprocess.Popen(["sleep", "0.25"])
        self.addCleanup(lambda: child.poll() is None and child.kill())
        result, trace = self.run_script("ready", ipc=1, pid=child.pid)
        self.assertEqual(result.returncode, 1)
        self.assertTrue(any("ipc --pid" in line and "prop get rice status" in line for line in trace))

    def test_run_uses_the_duplicate_guard(self):
        result, trace = self.run_script("run")
        self.assertEqual(result.returncode, 0, result.stderr)
        calls = trace
        self.assertEqual(calls[0], "--private-check-compat")
        self.assertEqual(sum("--no-duplicate" in call for call in calls), 1)


if __name__ == "__main__":
    raise SystemExit(unittest.main())
