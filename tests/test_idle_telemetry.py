import importlib.util
import json
import unittest
from pathlib import Path
from unittest.mock import patch

SCRIPT = Path(__file__).resolve().parents[1] / "config/quickshell/rice-shell/dashboard/telemetry.py"
SPEC = importlib.util.spec_from_file_location("rice_telemetry", SCRIPT)
telemetry = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(telemetry)


class PowerProxy(dict):
    owner = ":1.1"

    def get_name_owner(self):
        return self.owner

    def get_cached_property(self, key):
        from types import SimpleNamespace
        return SimpleNamespace(unpack=lambda: self[key]) if key in self else None


class IdleTelemetryTest(unittest.TestCase):
    def test_summary_stream_keeps_metrics_without_enumerating_processes(self):
        def stop_after_sample(*args, **kwargs):
            self.sample = json.loads(args[0])
            raise StopIteration

        with patch.object(telemetry, "watch_power", return_value=None), \
                patch.object(telemetry, "top_processes") as processes, \
                patch("builtins.print", side_effect=stop_after_sample):
            with self.assertRaises(StopIteration):
                telemetry.watch_telemetry(include_processes=False)
            processes.assert_not_called()

        self.assertTrue({"cpu_pct", "ram_pct", "disk_pct", "hostname"} <= self.sample.keys())
        self.assertNotIn("processes", self.sample)

    def test_partial_power_discovery_keeps_other_service_usable(self):
        supply = PowerProxy(OnBattery=True)
        display = PowerProxy(Type=2, IsPresent=True, Percentage=75)
        modes = PowerProxy(ActiveProfile="balanced")
        for source, battery in ((None, display), (supply, None)):
            sample = telemetry.power_sample(source, battery, modes)
            self.assertIsNone(sample["battery"])
            self.assertEqual(sample["profile"], "balanced")
        sample = telemetry.power_sample(supply, display, None)
        self.assertEqual(sample["battery"]["percentage"], .75)
        self.assertEqual(sample["profile"], "")

    def test_cpu_measurement_services_power_events_during_both_waits(self):
        waits = []

        def dispatch(seconds):
            waits.append(seconds)
            if len(waits) == 2:
                raise StopIteration

        with patch.object(telemetry, "watch_power", return_value=dispatch), \
                patch.object(telemetry.time, "sleep", side_effect=AssertionError("blocking sleep")), \
                patch.object(telemetry, "cpu_times", side_effect=[(100, 10), (200, 35)]), \
                patch("builtins.print") as output:
            with self.assertRaises(StopIteration):
                telemetry.watch_telemetry(include_processes=False)
        output.assert_called_once()
        self.assertEqual(json.loads(output.call_args.args[0])["cpu_pct"], 75)
        self.assertEqual(waits[0], .2)
        self.assertGreater(waits[1], 0)
        self.assertLessEqual(waits[1], 5)

    def test_power_sample_does_not_mix_owners_or_retain_missing_profiles(self):
        supply = PowerProxy(OnBattery=True)
        display = PowerProxy(Type=2, IsPresent=True, Percentage=18.0)
        modes = PowerProxy(ActiveProfile="power-saver", Profiles=[{"Profile": "power-saver"}])
        self.assertEqual(telemetry.power_sample(supply, display, modes)["battery"]["percentage"], .18)
        supply.owner = ":1.2"
        modes.owner = None
        self.assertEqual(telemetry.power_sample(supply, display, modes), {"battery": None, "profile": ""})
        display.owner = supply.owner
        self.assertTrue(telemetry.power_sample(supply, display, modes)["onBattery"])

    def test_power_sample_handles_invalid_energy_and_caps_display_percentage(self):
        display = PowerProxy(Type=2, IsPresent=True, Percentage=125.0, EnergyRate=float("nan"))
        supply = PowerProxy(OnBattery=False)
        modes = PowerProxy(ActiveProfile="balanced", Profiles=[{"Profile": "performance"}])
        sample = telemetry.power_sample(supply, display, modes)
        json.dumps(sample, allow_nan=False)
        self.assertTrue(sample["performance"])
        self.assertEqual(sample["battery"]["percentage"], 1.0)
        self.assertEqual(sample["battery"]["changeRate"], 0)
        display["Percentage"] = float("nan")
        self.assertIsNone(telemetry.power_sample(supply, display, modes)["battery"])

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
    print('{"power":{"battery":{"ready":true,"isPresent":true,"isLaptopBattery":true,"percentage":0.18},"onBattery":true,"profile":"balanced"}}', flush=True)
    time.sleep(30)
print('{"power":{"battery":null,"profile":"power-saver"}}', flush=True)
while True:
    print('{"hostname":"fixture","cpu_pct":41,"ram_pct":52}', flush=True)
    time.sleep(.05)
''')
            (base / "shell.qml").write_text('''import QtQuick
import Quickshell
import "services"
ShellRoot {
    id: root
    property bool sawBattery: false
    property bool sawDisconnect: false
    Connections {
        target: SystemTelemetry
        function onPowerChanged() { Qt.callLater(root.checkSource); }
    }
    function checkSource() {
        if (SystemTelemetry.power?.profile === "balanced")
            root.sawBattery = SystemTelemetry.usingBattery && SystemTelemetry.charge === 18;
        if (root.sawBattery && SystemTelemetry.power?.profile === "")
            root.sawDisconnect = !SystemTelemetry.hasBattery && SystemTelemetry.profile < 0;
    }
    Component.onCompleted: SystemTelemetry.start()
    Timer {
        interval: 900; running: true
        onTriggered: Qt.exit(root.sawDisconnect && SystemTelemetry.power?.profile === "power-saver"
            && !SystemTelemetry.hasBattery && SystemTelemetry.sampleHealthy
            && SystemTelemetry.sample.cpu_pct === 41 ? 0 : 71)
    }
}
''')
            result = subprocess.run(["quickshell", "-p", str(base / "shell.qml"), "--no-color"],
                                    env=isolated_qs_env(base), capture_output=True, text=True, timeout=4)
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
            self.assertEqual(starts.read_text().splitlines(), ["start", "start"])


if __name__ == "__main__":
    unittest.main()

