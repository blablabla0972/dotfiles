"""Exercise cancellation across real Quickshell Process callbacks."""
import errno
import os
from pathlib import Path
import subprocess
import tempfile
import unittest

from qml_fixture import copy_component


@unittest.skipUnless(os.environ.get("RICE_TEST_QUICKSHELL"), "requires the private Quickshell runtime")
class QuickLookJobTests(unittest.TestCase):
    def test_newest_page_reaps_obsolete_converter(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            runtime = root / "runtime"
            runtime.mkdir(mode=0o700)
            for name in ("launcher/QuickLookJob.qml", "launcher/universal_search.py",
                         "services/local_file_policy.py"):
                copy_component(root, name)
            (root / "fixture.pdf").write_text("%PDF-fixture")
            for name, script in (
                ("pdfinfo", "printf 'Pages: 3\\n'"),
                ("pdftoppm", '''
if test "$2" = 1; then
    printf '%s\\n' "$$" > "$HOME/rendering"
    exec sleep 20
fi
printf '\\211PNG%s' "$2"
'''),
            ):
                fake = root / name
                fake.write_text("#!/bin/sh\n" + script + "\n")
                fake.chmod(0o700)
            (root / "shell.qml").write_text("""import QtQuick
import Quickshell
import Quickshell.Io
import "launcher"

Scope {
    QuickLookJob {
        id: job
        request: ({kind: "files", path: Quickshell.env("HOME") + "/fixture.pdf", page: 1})
        onResultChanged: if (result.image) {
            console.log("PREVIEW_PAGE", result.page, result.pages);
            Qt.quit();
        }
    }
    Process {
        id: ready
        command: ["test", "-s", Quickshell.env("HOME") + "/rendering"]
        onExited: (code, status) => {
            if (code !== 0 || job.request.page !== 1) return;
            const path = job.request.path;
            job.request = {kind: "files", path, page: 2};
            job.request = {kind: "files", path, page: 3};
        }
    }
    Timer {
        repeat: true
        running: job.request.page === 1
        interval: 30
        onTriggered: if (!ready.running) ready.running = true
    }
    Timer {
        running: true
        interval: 4000
        onTriggered: Qt.quit()
    }
}
""")
            env = dict(os.environ, HOME=directory, XDG_RUNTIME_DIR=str(runtime),
                       PATH=f"{root}:{os.environ['PATH']}", QT_QPA_PLATFORM="offscreen",
                       XDG_CONFIG_HOME=str(root / "config"), XDG_CACHE_HOME=str(root / "cache"),
                       XDG_STATE_HOME=str(root / "state"), XDG_DATA_HOME=str(root / "data"))
            run = subprocess.run([os.environ["RICE_TEST_QUICKSHELL"], "-p", str(root)], env=env,
                                 text=True, capture_output=True, timeout=7)
            output = run.stdout + run.stderr
            self.assertEqual(run.returncode, 0, output)
            self.assertIn("PREVIEW_PAGE 3 3", output)
            self.assertNotIn("PREVIEW_PAGE 2", output)
            pid = int((root / "rendering").read_text())
            with self.assertRaises(OSError) as gone:
                os.kill(pid, 0)
            self.assertEqual(gone.exception.errno, errno.ESRCH)
