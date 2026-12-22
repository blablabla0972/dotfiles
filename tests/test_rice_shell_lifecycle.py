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

    def run_script(self, mode, *, compat=0, first_ipc=":", pid=None):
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
                'if [ "$1" = ipc ]; then\n'
                '    printf "ok\\n"\n'
                f'    if [ "$(wc -l < "$TRACE")" = 1 ]; then {first_ipc}; fi\n'
                'fi\n'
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

    def test_readiness_retries_failed_or_timed_out_ipc_even_after_ok(self):
        pid = os.getpid()
        for action in ("exit 1", "sleep 3"):
            with self.subTest(action=action):
                result, trace = self.run_script("ready", first_ipc=action, pid=pid)
                self.assertEqual(result.returncode, 0, result.stderr)
                self.assertEqual(trace, [f"ipc --pid {pid} prop get rice status"] * 2)

    def test_readiness_fails_when_shell_has_exited(self):
        child = subprocess.Popen(["true"])
        child.wait()
        result, trace = self.run_script("ready", pid=child.pid)
        self.assertEqual(result.returncode, 1)
        self.assertEqual(trace, [])

    def test_run_uses_the_duplicate_guard(self):
        result, trace = self.run_script("run")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(trace[0], "--private-check-compat")
        self.assertEqual(sum("--no-duplicate" in call for call in trace), 1)


if __name__ == "__main__":
    raise SystemExit(unittest.main())
