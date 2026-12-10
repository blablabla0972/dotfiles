"""Check the live file search worker across successive requests."""
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import unittest


BACKEND = (Path(__file__).resolve().parents[1]
           / "config/quickshell/rice-shell/launcher/universal_search.py")


@unittest.skipUnless(shutil.which("fd"), "requires fd for live file discovery")
class LauncherFilesTests(unittest.TestCase):
    @unittest.skipUnless(shutil.which("updatedb") and shutil.which("plocate"), "requires plocate index tools")
    def test_index_limits_results_inside_launcher_scope(self):
        with tempfile.TemporaryDirectory(prefix="launcher-index-") as directory:
            root = Path(directory)
            outside = root / "aaa-outside"
            outside.mkdir()
            for index in range(170):
                (outside / f"ivoryprobe-{index:03d}.txt").touch()
            home = root / "home"
            target = home / "Documents/a/b/c/d/e/f/g/ivoryprobe.txt"
            target.parent.mkdir(parents=True)
            target.touch()
            database = root / "index.db"
            subprocess.run(["updatedb", "--config-file", "/dev/null", "-l", "no", "-U", directory,
                            "-o", str(database)], check=True, capture_output=True, timeout=5)
            env = dict(os.environ, HOME=str(home), LOCATE_PATH=str(database),
                       XDG_CONFIG_HOME=str(home / "config"))
            request = json.dumps({"sources": ["documents"], "query": "ivoryprobe"})
            result = subprocess.run([sys.executable, "-B", str(BACKEND)], input=request + "\n", env=env,
                                    text=True, check=True, capture_output=True, timeout=5)
            self.assertEqual([row["path"] for row in json.loads(result.stdout)["rows"]], [str(target)])

    def test_worker_keeps_search_current_and_applies_exclusions(self):
        with tempfile.TemporaryDirectory(prefix="launcher-files-") as directory:
            home = Path(directory)
            docs = home / "Documents"
            excluded = docs / "excluded"
            excluded.mkdir(parents=True)
            (excluded / "báocáo-hidden.txt").touch()
            (docs / "báocáo-secrets.txt").touch()
            report = docs / "báocáo-first.txt"
            report.write_text("Fixture text")
            home_file = home / "launcher-root-proof.txt"
            home_file.touch()
            env = dict(os.environ, HOME=directory, XDG_CONFIG_HOME=str(home / "config"), XDG_DATA_HOME=directory)
            with subprocess.Popen([sys.executable, "-B", str(BACKEND), "--stream"], env=env,
                                  stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True) as worker:
                def query(payload):
                    worker.stdin.write(json.dumps(payload) + "\n")
                    worker.stdin.flush()
                    return json.loads(worker.stdout.readline())

                search = {"sources": ["documents"], "query": "baocao", "exclusions": [str(excluded)]}
                self.assertEqual([item["path"] for item in query(search)["rows"]], [str(report)])
                self.assertEqual(query({"preview": True, "kind": "files", "path": str(report)})["text"],
                                 "Fixture text")
                report.unlink()
                updated = docs / "báocáo-new.txt"
                updated.touch()
                self.assertEqual([item["path"] for item in query(search)["rows"]], [str(updated)])
                root_search = {"sources": ["files"], "query": "launcher-root-proof", "explicit": True}
                self.assertEqual([item["path"] for item in query(root_search)["rows"]], [str(home_file)])
                (home / ".fdignore").write_text(home_file.name + "\n")
                self.assertEqual(query(root_search)["rows"], [])
                recent = home / "recently-used.xbel"
                recent.write_text(f'<xbel><bookmark href="{home_file.as_uri()}" /></xbel>')
                recent_search = {"sources": ["recent"], "query": "launcher-root"}
                self.assertEqual([item["path"] for item in query(recent_search)["rows"]], [str(home_file)])
                recent.write_text(f'<xbel xmlns:test="http://www.freedesktop.org/standards/desktop-bookmarks">'
                                  f'<bookmark href="{home_file.as_uri()}"><test:private/></bookmark></xbel>')
                self.assertEqual(query(recent_search)["rows"], [])
                self.assertEqual(query([]), {"error": "Source unavailable"})
                self.assertEqual(query(search)["errors"], [])
                preview = {"preview": True, "kind": "files", "exclusions": [str(excluded)]}
                for alias, target in ((docs / "alias.txt", excluded / "báocáo-hidden.txt"),
                                      (excluded / "alias.txt", updated)):
                    alias.symlink_to(target)
                    self.assertEqual(query(dict(preview, path=str(alias))), {"error": "File unavailable"})
                updated.write_text("a" * 16383 + "ô!")
                output = query(dict(preview, path=str(updated)))
                self.assertEqual(output.get("text"), "a" * 16383)
                self.assertTrue(output.get("truncated"))
                updated.write_text("password: fake-fixture-value")
                self.assertNotIn("text", query(dict(preview, path=str(updated))))
