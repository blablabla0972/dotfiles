import importlib.util
from pathlib import Path
from threading import Event, Thread
import unittest

service = Path(__file__).resolve().parents[1] / "config/quickshell/rice-shell/services/display_brightness.py"
spec = importlib.util.spec_from_file_location("display_brightness", service)
brightness = importlib.util.module_from_spec(spec)
spec.loader.exec_module(brightness)


class DisplayBrightnessTests(unittest.TestCase):
    def setUp(self):
        self.panel = brightness.Identity("panel-edid", None, 1)
        self.left = brightness.Identity("same-edid", 5, 1)
        self.right = brightness.Identity("same-edid", 6, 1)
        self.devices = [
            brightness.Capability("eDP-1", "backlight", self.panel),
            brightness.Capability("DP-1", "ddc", self.left),
            brightness.Capability("DP-2", "ddc", self.right),
        ]
        self.values = {self.panel: 45, self.left: 20, self.right: 25}
        self.calls = []
        self.service = brightness.DisplayBrightness(lambda: self.devices, self.read, self.write)

    def read(self, device):
        self.calls.append(("read", device.identity))
        return self.values[device.identity]

    def write(self, device, value):
        self.calls.append(("write", device.identity, value))
        self.values[device.identity] = min(value, 70)

    def test_internal_and_ddc_coexist_with_identical_edids(self):
        rows = self.service.discover()
        self.assertEqual([(row["output"], row["backend"], row["identity"], row["available"], row["error"])
                          for row in rows], [
            ("eDP-1", "backlight", self.panel, True, None),
            ("DP-1", "ddc", self.left, True, None),
            ("DP-2", "ddc", self.right, True, None),
        ])
        self.assertEqual(self.service.read("eDP-1", self.panel), 45)
        self.assertEqual(self.service.set("DP-2", self.right, 1, 50).result(), 50)
        with self.assertRaises(brightness.CapabilityError):
            self.service.read("DP-1", self.right)
        self.assertEqual(self.service.read("DP-1", self.left), 20)

    def test_permission_denied_is_unavailable(self):
        self.devices[1] = self.devices[1]._replace(available=False, error="permission denied")
        self.assertEqual(self.service.discover()[1]["error"], "permission denied")
        with self.assertRaisesRegex(brightness.CapabilityError, "permission denied"):
            self.service.set("DP-1", self.left, 1, 50)
        self.assertEqual(self.calls, [])

    def test_ddc_requires_an_unambiguous_edid_and_bus(self):
        fixtures = (
            self.left._replace(bus=None),
            self.left._replace(edid=""),
            self.left._replace(bus=self.right.bus),
        )
        for identity in fixtures:
            with self.subTest(identity=identity):
                self.devices[1] = self.devices[1]._replace(identity=identity)
                row = self.service.discover()[1]
                self.assertFalse(row["available"])
                self.assertTrue(row["error"])
                with self.assertRaises(brightness.CapabilityError):
                    self.service.read("DP-1", identity)
        self.assertEqual(self.calls, [])

    def test_write_timeout_still_attempts_readback(self):
        def timeout(device, value):
            self.write(device, value)
            raise TimeoutError("write timed out")

        controller = brightness.DisplayBrightness(lambda: self.devices, self.read, timeout)
        with self.assertRaisesRegex(TimeoutError, "write timed out"):
            controller.set("DP-1", self.left, 1, 50).result()
        self.assertEqual(self.calls, [("write", self.left, 50), ("read", self.left)])

    def test_unplug_during_write_rejects_reused_connector_and_bus(self):
        replacement = brightness.Identity("same-edid", 5, 2)

        def unplug(device, value):
            self.write(device, value)
            self.devices[1] = self.devices[1]._replace(identity=replacement)

        controller = brightness.DisplayBrightness(lambda: self.devices, self.read, unplug)
        with self.assertRaises(brightness.CapabilityError):
            controller.set("DP-1", self.left, 1, 50).result()
        self.assertEqual(self.calls, [("write", self.left, 50)])

    def test_newest_pending_wins_and_other_output_can_continue(self):
        started, release = Event(), Event()

        def blocked_write(device, value):
            self.write(device, value)
            if device.identity == self.left and value == 30:
                started.set()
                if not release.wait(5):
                    raise TimeoutError("fixture blocked")

        controller = brightness.DisplayBrightness(lambda: self.devices, self.read, blocked_write)
        first = []
        worker = Thread(target=lambda: first.append(controller.set("DP-1", self.left, 1, 30)))
        worker.start()
        try:
            self.assertTrue(started.wait(5))
            obsolete = controller.set("DP-1", self.left, 2, 40)
            newest = controller.set("DP-1", self.left, 3, 95)
            self.assertTrue(obsolete.cancelled())
            self.assertFalse(newest.done())
            with self.assertRaises(brightness.StaleRevision):
                controller.set("DP-1", self.left, 2, 55)
            self.assertEqual(controller.set("DP-2", self.right, 1, 60).result(), 60)
        finally:
            release.set()
            worker.join(5)
        self.assertFalse(worker.is_alive())
        self.assertEqual(first[0].result(), 30)
        self.assertEqual(newest.result(), 70)
        with self.assertRaises(brightness.StaleRevision):
            controller.set("DP-1", self.left, 3, 30)
        self.assertEqual([call for call in self.calls if call[1] == self.left], [
            ("write", self.left, 30), ("read", self.left),
            ("write", self.left, 95), ("read", self.left),
        ])
