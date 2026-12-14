import importlib.util
import json
import unittest
from pathlib import Path
from unittest.mock import patch

SCRIPT = Path(__file__).resolve().parents[1] / "config/quickshell/rice-shell/dashboard/telemetry.py"
SPEC = importlib.util.spec_from_file_location("rice_telemetry", SCRIPT)
telemetry = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(telemetry)


class IdleTelemetryTest(unittest.TestCase):
    def test_summary_stream_keeps_metrics_without_enumerating_processes(self):
        def stop_after_sample(*args, **kwargs):
            self.sample = json.loads(args[0])
            raise StopIteration

        with patch.object(telemetry, "top_processes") as processes, \
                patch("builtins.print", side_effect=stop_after_sample):
            with self.assertRaises(StopIteration):
                telemetry.watch_telemetry(include_processes=False)
            processes.assert_not_called()

        self.assertTrue({"cpu_pct", "ram_pct", "disk_pct", "hostname"} <= self.sample.keys())
        self.assertNotIn("processes", self.sample)

    def test_full_snapshot_still_includes_processes(self):
        expected = [{"pid": 1, "name": "systemd", "cpu": 0.0, "mib": 10}]
        with patch.object(telemetry, "top_processes", return_value=expected):
            self.assertEqual(telemetry.get_telemetry()["processes"], expected)


    def test_qml_watchdog_recovers_once_from_a_stalled_sample_worker(self):
        import shutil
        import subprocess
        from tempfile import TemporaryDirectory

        from qml_fixture import copy_component, isolated_qs_env

        if not shutil.which("quickshell"):
            self.skipTest("Quickshell required")
        with TemporaryDirectory(prefix="rice-telemetry-recovery-") as directory:
            base = Path(directory)
            copy_component(base, "services/SystemTelemetry.qml")
            qml = base / "services/SystemTelemetry.qml"
            qml.write_text(qml.read_text().replace("interval: 12000", "interval: 250")
                           .replace("interval: 1500", "interval: 80"))
            (base / "services/qmldir").write_text("singleton SystemTelemetry 1.0 SystemTelemetry.qml\n")
            (base / "dashboard").mkdir()
            starts = base / "starts"
            (base / "dashboard/telemetry.py").write_text('''from pathlib import Path
import os, time
starts = Path(os.environ["HOME"]) / "starts"
stalled = not starts.exists()
with starts.open("a") as log:
    log.write("start\\n")
if stalled:
    time.sleep(30)
while True:
    print('{"hostname":"fixture","cpu_pct":41,"ram_pct":52}', flush=True)
    time.sleep(.05)
''')
            (base / "shell.qml").write_text('''import QtQuick
import Quickshell
import "services"
ShellRoot {
    Component.onCompleted: SystemTelemetry.start()
    Timer {
        interval: 900; running: true
        onTriggered: Qt.exit(SystemTelemetry.sampleHealthy && SystemTelemetry.sample.cpu_pct === 41 ? 0 : 71)
    }
}
''')
            result = subprocess.run(["quickshell", "-p", str(base / "shell.qml"), "--no-color"],
                                    env=isolated_qs_env(base), capture_output=True, text=True, timeout=4)
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
            self.assertEqual(starts.read_text().splitlines(), ["start", "start"])


if __name__ == "__main__":
    unittest.main()

