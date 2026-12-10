import runpy
from pathlib import Path
from types import SimpleNamespace
import unittest
from unittest.mock import patch


restore = runpy.run_path(str(Path(__file__).resolve().parents[1] / "config/hypr/scripts/session-restore.py"))
header = "rice-session-v1\tprevious\nM\teDP-1\t3\t1\tspecial:tools\n"
row = "W\t{}\t{}\t{}\teDP-1\t40\t60\t800\t600\t1\t0\t0\t0\n"


class SessionRestore(unittest.TestCase):
    def test_snapshot_matches_titles_first_and_rejects_invalid_state(self):
        one = restore["title_hash"]("document")
        monitors, windows = restore["snapshot"](
            header + row.format("Editor", 0, "2") + row.format("Editor", one, "name:projet%20été"), "current"
        )
        live = {
            "0x1": {"initialClass": "Editor", "initialTitle": "document"},
            "0x2": {"initialClass": "editor", "initialTitle": "other"},
        }
        self.assertEqual(restore["matches"](windows, live), {0: "0x2", 1: "0x1"})
        self.assertEqual(windows[1].workspace, "name:projet été")
        self.assertEqual(monitors, [("eDP-1", "3", True, "special:tools")])
        self.assertEqual(restore["snapshot"](header, "previous"), ([], []))
        for value in ("+1", "name:%0A", "active", "name:" + "a" * 129):
            with self.assertRaises(ValueError):
                restore["snapshot"](header + row.format("Editor", one, value), "current")

    def test_launch_once_for_native_app_and_skip_autostart_and_missing(self):
        def app(app_id, app_class, exe, args=""):
            return SimpleNamespace(get_id=lambda: app_id, get_startup_wm_class=lambda: app_class,
                                   get_executable=lambda: exe, get_filename=lambda: "/applications/" + app_id,
                                   get_commandline=lambda: exe + args)

        apps = {"brave-origin": app("brave-origin.desktop", "brave-origin", "brave-origin", " %U"),
                "com.t3tools.t3code": app("com.t3tools.T3Code.desktop", None, "t3-code"),
                "autostart": app("autostart.desktop", "autostart", "auto"),
                "removed": app("removed.desktop", "removed", "removed")}
        _, windows = restore["snapshot"](
            header + "".join(row.format(name, 0, "2") for name in
                             ("brave-origin", "autostart", "brave-origin", "removed", "unknown",
                              "com.t3tools.T3Code")), "current"
        )
        automatic = {"autostart", ""}
        with patch("shutil.which", side_effect=lambda name: name if name != "removed" else None):
            self.assertEqual(list(restore["launch_plan"](windows, apps, automatic, set())), [
                ["uwsm", "app", "-t", "service", "--", "brave-origin", "--restore-last-session"],
                ["uwsm", "app", "-t", "service", "--", "com.t3tools.T3Code.desktop"],
            ])
            self.assertEqual(list(restore["launch_plan"](windows, apps, automatic,
                                                        {"brave-origin", "com.t3tools.t3code"})), [])


if __name__ == "__main__":
    unittest.main()
