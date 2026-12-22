"""Run the real privacy singleton against a private compositor-command fixture."""
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest


SHELL = Path(__file__).resolve().parents[1] / "config/quickshell/rice-shell"
QUICKSHELL = os.environ.get("RICE_TEST_QUICKSHELL")


@unittest.skipUnless(QUICKSHELL, "requires the private Quickshell runtime")
class SessionPrivacyTests(unittest.TestCase):
    def test_observer_fails_closed_recovers_and_stops_with_last_surface(self):
        with tempfile.TemporaryDirectory() as directory:
            local = Path(directory)
            (local / "services").mkdir()
            (local / "launcher").symlink_to(SHELL / "launcher", target_is_directory=True)
            (local / "services/qmldir").write_text("singleton SessionPrivacy 1.0 SessionPrivacy.qml\n")
            shutil.copy2(SHELL / "services/SessionPrivacy.qml", local / "services")
            hyprctl = local / "hyprctl"
            hyprctl.write_text("""#!/usr/bin/env python3
from pathlib import Path
import os
import sys
import time
from fcntl import flock, LOCK_EX, LOCK_NB

assert sys.argv[1:] == ["-j", "locked"]
calls = Path(os.environ["PRIVACY_CALLS"])
with calls.open("a+") as log:
    flock(log, LOCK_EX | LOCK_NB)
    log.seek(0)
    query = len(log.readlines())
    log.write("query\\n")
    log.flush()
    if query == 0:
        time.sleep(.2)
        print('{"locked":false}')
    elif query == 1:
        print('{"locked":true}')
    elif query == 2:
        sys.exit(1)
    elif query == 3:
        print("x" * 5000)
    elif query == 4:
        time.sleep(2)
    else:
        print('false')
""")
            hyprctl.chmod(0o700)
            (local / "shell.qml").write_text("""import QtQuick
import Quickshell
import "services"

Scope {
    Timer {
        running: true
        repeat: true
        interval: 100
        property int tick: 0
        onTriggered: {
            tick++;
            const p = SessionPrivacy;
            if ([1, 3, 6, 11, 16, 21, 28, 37, 38, 47].includes(tick))
                console.log("privacy", tick, p.watching, p.known, p.locked, p.safeToPresent);
            if (tick === 2) p.previewOpen = true;
            if (tick === 35) p.replyOpen = true;
            if (tick === 36) p.previewOpen = false;
            if (tick === 37) p.replyOpen = false;
            if (tick === 47) {
                p.captureOpen = true;
                console.log("privacy reopened", p.watching, p.known, p.locked, p.safeToPresent);
            }
            if (tick === 48) p.captureOpen = false;
            if (tick === 52) Qt.quit();
        }
    }
}
""")
            env = dict(os.environ, PATH=f"{local}:{os.environ['PATH']}", PRIVACY_CALLS=str(local / "calls"))
            run = subprocess.run([QUICKSHELL, "-p", str(local)], env=env, text=True, capture_output=True, timeout=10)
            output = run.stdout + run.stderr
            self.assertEqual(run.returncode, 0, output)
            for state in (
                "1 false false false false", "3 true false false false", "6 true true false true",
                "11 true true true false", "16 true false false false", "21 true false false false",
                "28 true false false false", "37 true true false true", "38 false false false false",
                "47 false false false false", "reopened true false false false",
            ):
                self.assertIn("privacy " + state, output)
            self.assertLessEqual(len((local / "calls").read_text().splitlines()), 9)
