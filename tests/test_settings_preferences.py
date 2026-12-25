"""Exercise the Settings helper with a private synthetic configuration store."""

import json
import importlib.util
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch


SCRIPT = Path(__file__).resolve().parents[1] / "config/quickshell/rice-shell/settings/preferences.py"
LIMIT = 65536


class SettingsPreferencesTest(unittest.TestCase):
    def setUp(self):
        fixture = tempfile.TemporaryDirectory()
        self.addCleanup(fixture.cleanup)
        self.config = Path(fixture.name)
        self.store = self.config / "rice-settings"
        self.store.mkdir(mode=0o700)
        self.current = self.store / "preferences.json"
        self.backup = self.store / "last-good.json"
        self.last_good = b'{"version":1,"ui":{"reduceMotion":true}}\n'
        self.write_private(self.backup, self.last_good)

    def write_private(self, path, content):
        path.write_bytes(content)
        path.chmod(0o600)

    def run_helper(self, action, **request):
        native = os.environ.get("RICE_TEST_DESKTOP_BINARY")
        command = [native, "preferences"] if native else [sys.executable, str(SCRIPT)]
        result = subprocess.run([*command, action],
                                input=json.dumps(request), capture_output=True, text=True,
                                env=dict(os.environ, XDG_CONFIG_HOME=str(self.config)),
                                check=True, timeout=5)
        return json.loads(result.stdout)

    def test_rejected_update_does_not_replace_last_good_copy(self):
        prefix = b'{"version":1,"ui":{},"unknown":"'
        original = prefix + b'x' * (LIMIT - len(prefix) - 2) + b'"}'
        self.write_private(self.current, original)
        state = self.run_helper("read")

        result = self.run_helper("update", revision=state["revision"], patch={"reduceMotion": True})

        self.assertEqual(result, {"status": "invalid", "reason": "too_large"})
        self.assertEqual(self.current.read_bytes(), original)
        self.assertEqual(self.backup.read_bytes(), self.last_good)

    def test_repeat_update_keeps_previous_values_available_for_restore(self):
        original = b'{"version":1,"ui":{"reduceMotion":false}}\n'
        self.write_private(self.current, original)
        state = self.run_helper("read")

        result = self.run_helper("update", revision=state["revision"], patch={"reduceMotion": False})

        self.assertEqual(result["status"], "applied")
        self.assertEqual(self.current.read_bytes(), original)
        self.assertEqual(self.backup.read_bytes(), self.last_good)

    def test_invalid_integer_can_be_restored_and_original_backup_bytes_are_kept(self):
        original = b'{"version":1,"ui":{},"unknown":' + b'9' * 5000 + b'}'
        self.write_private(self.current, original)

        state = self.run_helper("read")
        self.assertEqual((state["status"], state["reason"], state.get("canRestore")),
                         ("invalid", "invalid_document", True))
        result = self.run_helper("restore", revision=state["revision"])

        self.assertEqual(result["status"], "applied")
        self.assertTrue(result["values"]["reduceMotion"])
        self.assertEqual(self.current.read_bytes(), self.last_good)
        self.assertEqual(self.backup.read_bytes(), self.last_good)

    def test_oversized_current_can_be_restored_without_discarding_a_concurrent_change(self):
        self.write_private(self.current, b"x" * (LIMIT + 1))
        state = self.run_helper("read")
        self.assertEqual((state["status"], state["reason"], state["canRestore"]), ("invalid", "too_large", True))
        self.write_private(self.current, b"y" * (LIMIT + 2))
        self.assertEqual(self.run_helper("restore", revision=state["revision"])["status"], "conflict")
        self.assertEqual(self.current.stat().st_size, LIMIT + 2)
        updated = self.run_helper("read")
        self.assertEqual(self.run_helper("restore", revision=updated["revision"])["status"], "applied")
        self.assertEqual(self.current.read_bytes(), self.last_good)
        self.assertEqual(self.backup.read_bytes(), self.last_good)

    def test_failed_current_replace_keeps_original_restore_candidate(self):
        original = b'{"version":1,"ui":{"reduceMotion":false}}'
        self.write_private(self.current, original)
        spec = importlib.util.spec_from_file_location("rice_preferences", SCRIPT)
        helper = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(helper)
        replace = os.replace

        def fail_current(src, dst, **kwargs):
            if dst == helper.FILE:
                raise PermissionError("injected commit failure")
            replace(src, dst, **kwargs)

        with patch.dict(os.environ, XDG_CONFIG_HOME=str(self.config)), patch.object(os, "replace", fail_current):
            with self.assertRaisesRegex(PermissionError, "injected commit failure"):
                helper.execute("restore", {"revision": helper.revision(original)})
        self.assertEqual(self.current.read_bytes(), original)
        self.assertEqual(self.backup.read_bytes(), self.last_good)

    def test_notification_mutes_are_typed_bounded_and_revision_checked(self):
        old = self.run_helper("read")
        self.assertEqual(old["values"]["notificationMutes"], {})
        choices = {"org.example.mail": True, "tin nhắn": True}
        for invalid in ([], False, {"name": 1}, {"name": False}, {"": True},
                        {"tool\nname": True}, {"prototype": True}, {"__proto__": True},
                        {" a": True}, {"a"*257: True}, {str(i): True for i in range(129)}):
            with self.subTest(invalid=invalid):
                bad = self.run_helper("update", revision=old["revision"], patch={"notificationMutes": invalid})
                self.assertEqual(bad["status"], "invalid")
        saved = self.run_helper("update", revision=old["revision"], patch={"notificationMutes": choices})
        self.assertEqual(saved["values"]["notificationMutes"], choices)
        url = (self.config / "muted apps.json").as_uri()
        self.assertEqual(self.run_helper("export", revision=saved["revision"], url=url)["status"], "exported")
        preview = self.run_helper("inspect", revision=saved["revision"], url=url)
        self.assertEqual(preview["values"]["notificationMutes"], choices)
        stale = self.run_helper("update", revision=old["revision"], patch={"notificationMutes": {}})
        self.assertEqual(stale["status"], "conflict")
        self.assertEqual(self.run_helper("read")["values"]["notificationMutes"], choices)

    def test_presentation_preferences_persist_export_and_restore(self):
        original = self.run_helper("read")
        self.assertIs(original["values"]["showMediaQueue"], False)
        choices = dict(showMediaQueue=True, idleIslandAutoHide=True, showTray=False, showConnectivity=False, showBattery=False, showClockSeconds=True,
                       showMediaPreview=False, volumeOsd=False, brightnessOsd=False, microphoneOsd=False,
                       dashboardTab="Notifications")
        saved = self.run_helper("update", revision=original["revision"], patch=choices)
        read_back = self.run_helper("read")
        self.assertEqual(read_back, {**saved, "status": "ok"})
        self.assertEqual({key: read_back["values"][key] for key in choices}, choices)
        copy = (self.config / "Preferences copy.json").as_uri()
        self.assertEqual(self.run_helper("export", revision=saved["revision"], url=copy)["status"], "exported")
        self.assertEqual(self.run_helper("inspect", revision=saved["revision"], url=copy)["values"], read_back["values"])
        self.assertEqual(self.run_helper("update", revision=saved["revision"], patch={"dashboardTab": "Unknown"}),
                         {"status": "invalid", "reason": "invalid_request"})
        self.assertEqual(self.run_helper("restore", revision=saved["revision"])["values"], original["values"])
