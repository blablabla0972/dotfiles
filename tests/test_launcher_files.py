"""Check the live file search worker across successive requests."""
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import unittest
import zipfile


BACKEND = (Path(__file__).resolve().parents[1]
           / "config/quickshell/rice-shell/launcher/universal_search.py")


@unittest.skipUnless(shutil.which("fd"), "requires fd for live file discovery")
class LauncherFilesTests(unittest.TestCase):
    def test_file_actions_revalidate_paths_content_and_clipboard_mime(self):
        with tempfile.TemporaryDirectory(prefix="launcher-actions-") as directory:
            home = Path(directory)
            docs = home / "Documents"
            docs.mkdir()
            report = docs / "Báo cáo $() 'test'.txt"
            report.write_text("Nội dung thử nghiệm", encoding="utf-8")
            alias = docs / "shortcut.txt"
            alias.symlink_to(report)
            other = docs / "replacement.txt"
            other.write_text("replacement")
            tools = home / "bin"
            tools.mkdir()
            copy = tools / "wl-copy"
            copy.write_text('#!/bin/sh\nprintf "%s" "$2" > "$HOME/mime"\ncat > "$HOME/copied"\n')
            copy.chmod(0o700)
            env = dict(os.environ, HOME=directory, WAYLAND_DISPLAY="fixture",
                       XDG_CONFIG_HOME=str(home / "config"), PATH=str(tools) + os.pathsep + os.environ["PATH"])

            def request(payload):
                result = subprocess.run([sys.executable, "-B", str(BACKEND)], input=json.dumps(payload) + "\n",
                                        env=env, text=True, check=True, capture_output=True, timeout=6)
                return json.loads(result.stdout)

            row = request({"sources": ["path"], "query": str(alias)})["rows"][0]
            target = {"path": row["path"], "originPath": str(alias), "identity": row.get("identity")}
            self.assertIn("copy-contents", request(dict(target, fileAction="probe"))["actions"])
            self.assertTrue(request(dict(target, fileAction="copy-contents"))["ok"])
            self.assertEqual((home / "copied").read_text(encoding="utf-8"), report.read_text(encoding="utf-8"))
            self.assertTrue(request(dict(target, fileAction="copy-uri"))["ok"])
            self.assertEqual((home / "mime").read_text(), "text/uri-list")
            self.assertEqual((home / "copied").read_bytes(), (report.as_uri() + "\r\n").encode())
            for data in ("password: test-only", "a" * 16385, "\0looks like text"):
                report.write_text(data)
                self.assertNotIn("copy-contents", request(dict(target, fileAction="probe"))["actions"])
                self.assertIn("error", request(dict(target, fileAction="copy-contents")))
            self.assertIn("error", request(dict(target, fileAction="copy-uri", exclusions=[str(docs)])))
            alias.unlink()
            alias.symlink_to(other)
            self.assertIn("error", request(dict(target, fileAction="copy-uri")))
            alias.unlink()
            alias.symlink_to(report)
            report.rename(docs / "original.txt")
            os.mkfifo(report)
            self.assertIn("error", request(dict(target, fileAction="copy-contents")))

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

    @unittest.skipUnless(shutil.which("updatedb") and shutil.which("plocate"), "requires index tools")
    def test_live_match_survives_full_index_and_excluded_subtree(self):
        with tempfile.TemporaryDirectory() as directory:
            home = Path(directory)
            docs = home / "Documents"
            blocked = docs / "a-excluded"
            blocked.mkdir(parents=True)
            for i in range(180):
                (blocked / f"newprobe-{i}.txt").touch()
            for i in range(12):
                (docs / f"older-newprobe-{i}.txt").touch()
            database = home / "index.db"
            subprocess.run(["updatedb", "--config-file", "/dev/null", "-l", "no", "-U", directory,
                            "-o", str(database)], check=True, capture_output=True, timeout=5)
            new = docs / "z-newprobe.txt"
            new.touch()
            env = dict(os.environ, HOME=directory, LOCATE_PATH=str(database), XDG_CONFIG_HOME=str(home / "config"))
            request = {"sources": ["files"], "query": "newprobe", "explicit": True, "exclusions": [str(blocked)]}
            reply = subprocess.run([sys.executable, "-B", str(BACKEND)], env=env, text=True, timeout=5,
                                   input=json.dumps(request) + "\n", check=True, capture_output=True)
            paths = {row["path"] for row in json.loads(reply.stdout)["rows"]}
            self.assertEqual(len(paths), 13)
            self.assertIn(str(new), paths)
            self.assertFalse(any(str(blocked) in item for item in paths))

    def test_bad_pdf_reports_conversion_error_with_metadata(self):
        with tempfile.TemporaryDirectory() as directory:
            home = Path(directory)
            pdf = home / "invalid.pdf"
            pdf.write_bytes(b"%PDF-Invalid")
            request = {"preview": True, "kind": "files", "path": str(pdf)}
            result = subprocess.run([sys.executable, "-B", str(BACKEND)], env=dict(os.environ, HOME=directory),
                                    input=json.dumps(request) + "\n", text=True, capture_output=True, timeout=5, check=True)
            data = json.loads(result.stdout)
            self.assertIn("error", data)
            self.assertIn("application/pdf", data["detail"])
            self.assertNotIn("image", data)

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


class QuickLookFilesTests(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.home = Path(temp.name)
        self.tools = self.home / "bin"
        self.tools.mkdir()
        self.env = dict(os.environ, HOME=temp.name, PATH=f"{self.tools}:{os.environ['PATH']}")
        self.pdf = self.home / "Tài liệu hai trang.pdf"
        objects = [
            b"<< /Type /Catalog /Pages 2 0 R >>",
            b"<< /Type /Pages /Kids [3 0 R 4 0 R] /Count 2 >>",
            b"<< /Type /Page /Parent 2 0 R /MediaBox [0 0 100 100] /Contents 5 0 R >>",
            b"<< /Type /Page /Parent 2 0 R /MediaBox [0 0 150 80] /Contents 5 0 R >>",
            b"<< /Length 0 >>\nstream\n\nendstream",
        ]
        document = b"%PDF-1.4\n"
        offsets = []
        for index, obj in enumerate(objects, 1):
            offsets.append(len(document))
            document += f"{index} 0 obj\n".encode() + obj + b"\nendobj\n"
        start = len(document)
        document += b"xref\n0 6\n0000000000 65535 f \n"
        document += b"".join(f"{offset:010d} 00000 n \n".encode() for offset in offsets)
        document += f"trailer\n<< /Size 6 /Root 1 0 R >>\nstartxref\n{start}\n%%EOF\n".encode()
        self.pdf.write_bytes(document)
        self.request = {"preview": True, "kind": "files", "path": str(self.pdf)}

    def query(self, request):
        result = subprocess.run([sys.executable, "-B", str(BACKEND)], env=self.env,
                                input=json.dumps(request) + "\n", text=True,
                                capture_output=True, timeout=5, check=True)
        return json.loads(result.stdout)

    def tool(self, name, script):
        executable = self.tools / name
        executable.write_text("#!/bin/sh\n" + script + "\n")
        executable.chmod(0o700)

    @unittest.skipUnless(shutil.which("pdfinfo") and shutil.which("pdftoppm"), "requires Poppler")
    def test_pdf_page_validation_and_rendered_page(self):
        first = self.query(self.request)
        second = self.query(dict(self.request, page=2))
        self.assertEqual((first.get("page"), first.get("pages")), (1, 2))
        self.assertEqual((second.get("page"), second.get("pages")), (2, 2))
        self.assertNotEqual(first["image"], second["image"])
        for page in (0, -1, 3, "2", 1.5, True):
            with self.subTest(page=page):
                failure = self.query(dict(self.request, page=page))
                self.assertIn("error", failure)
                self.assertNotIn("image", failure)

    def test_converter_reads_a_snapshot_and_output_is_bounded(self):
        self.tool("pdfinfo", "printf 'Pages: 2\\n'")
        self.env["ORIGINAL"] = str(self.pdf)
        self.tool("pdftoppm", 'for snapshot; do :; done\n'
                  'test "$snapshot" != "$ORIGINAL" && test -f "$snapshot" || exit 1\n'
                  'rm "$ORIGINAL" && ln -s /etc/passwd "$ORIGINAL"\n'
                  'printf "\\211PNGfixture"')
        self.assertIn("image", self.query(self.request))
        self.pdf.unlink()
        self.pdf.write_text("fixture")
        self.tool("pdftoppm", 'exec head -c 700000 /dev/zero')
        self.assertIn("error", self.query(self.request))
        self.tool("pdftoppm", "exec sleep 20")
        self.assertIn("timed out", self.query(self.request)["error"])

    def test_zip_listing_and_tray_intake_validation(self):
        archive = self.home / "Hồ sơ.zip"
        with zipfile.ZipFile(archive, "w") as zipped:
            for index in range(50):
                zipped.writestr(f"../Tài liệu {index}.txt", "fixture")
        response = self.query(dict(self.request, path=str(archive)))
        self.assertIn("Tài liệu 0.txt", response["text"])
        self.assertTrue(response["truncated"])
        self.assertNotIn("Tài liệu 48.txt", response["text"])
        self.assertFalse((self.home.parent / "Tài liệu 0.txt").exists())
        row = self.query({"sources": ["path"], "query": str(archive)})["rows"][0]
        request = dict(row, fileAction="add-to-tray")
        self.assertTrue(self.query(request)["ok"])
        with archive.open("ab") as stream:
            stream.write(b"changed")
        self.assertIn("error", self.query(request))

    def test_preview_rejects_excluded_alias_and_changed_version(self):
        blocked = self.home / "Excluded"
        blocked.mkdir()
        alias = blocked / self.pdf.name
        alias.symlink_to(self.pdf)
        rejected = self.query(dict(self.request, originPath=str(alias), exclusions=[str(blocked)]))
        self.assertEqual(rejected, {"error": "File unavailable"})
        version = self.query({"sources": ["path"], "query": str(self.pdf)})["rows"][0]["fileVersion"]
        with self.pdf.open("ab") as stream:
            stream.write(b"\n% changed")
        self.assertEqual(self.query(dict(self.request, fileVersion=version)), {"error": "File unavailable"})
