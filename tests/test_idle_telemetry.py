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


if __name__ == "__main__":
    unittest.main()

