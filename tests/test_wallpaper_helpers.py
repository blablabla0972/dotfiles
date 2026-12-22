"""Isolated helper regressions; never contact the running compositor or UI."""

import fcntl
import hashlib
import json
import os
from pathlib import Path
import re
import select
import shutil
import signal
import subprocess
import sys
import tempfile
import time
import unittest
from urllib.parse import unquote, urlparse


ROOT = Path(__file__).resolve().parents[1]
SWITCHER = ROOT / "config/quickshell/wallpaper-switcher"


class IsolatedHome(unittest.TestCase):
    def setUp(self):
        temporary = tempfile.TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        self.home = Path(temporary.name)
        self.bin = self.home / "bin"
        self.bin.mkdir()
        self.env = dict(os.environ, HOME=str(self.home),
                        XDG_CACHE_HOME=str(self.home / "cache"),
                        XDG_CONFIG_HOME=str(self.home / "config"),
                        XDG_RUNTIME_DIR=str(self.home / "runtime"),
                        HYPRLAND_INSTANCE_SIGNATURE="test",
                        PATH=f"{self.bin}:{os.environ['PATH']}")

    def executable(self, name, source):
        path = self.bin / name
        path.write_text(source)
        path.chmod(0o755)

    def run_helper(self, path):
        return subprocess.run(["bash", str(path)], env=self.env,
                              capture_output=True, text=True, timeout=20)


@unittest.skipUnless(shutil.which("jq") and shutil.which("lua"), "jq and Lua required")
class ToggleDesktopTests(IsolatedHome):
    def setUp(self):
        super().setUp()
        # Execute the generated Lua in an environment containing only fake dispatchers.
        # Splitting at semicolons also models hyprctl's batch framing.
        self.executable("hyprctl", f"#!{sys.executable}\n" + r'''
import json, os, pathlib, subprocess, sys
home = pathlib.Path(os.environ["HOME"])
if sys.argv[1:] == ["monitors", "-j"]:
    print((home / "monitors.json").read_text())
    sys.exit(0)
if sys.argv[1] != "--batch":
    sys.exit("unexpected hyprctl invocation")
if (home / "fail-dispatch").exists():
    print("error: simulated dispatch failure")
    sys.exit(0)
prelude = r"""
local function record(kind, value)
    local hex = (value or ""):gsub(".", function(c) return string.format("%02x", c:byte()) end)
    print(kind .. ":" .. hex)
end
local env = {hl = {dsp = {
    focus = function(args) record("focus", args.workspace) end,
    workspace = {toggle_special = function(name) record("special", name) end}
}}}
local chunk, err = load(io.read("*a"), "dispatch", "t", env)
assert(chunk, err)
chunk()
"""
for command in sys.argv[2].split(";"):
    command = command.strip()
    if not command.startswith("dispatch "):
        sys.exit("error: unexpected batch command")
    result = subprocess.run(["lua", "-e", prelude], input=command[9:],
                            text=True, capture_output=True)
    if result.returncode:
        sys.exit("error: " + result.stderr)
    with (home / "calls.jsonl").open("a") as log:
        for line in result.stdout.splitlines():
            kind, value = line.split(":", 1)
            log.write(json.dumps([kind, bytes.fromhex(value).decode()]) + "\n")
print("ok")
''')
        self.state = self.home / "runtime/hypr/test/toggle-desktop.state"

    def monitor(self, workspace, special="", special_id=0):
        (self.home / "monitors.json").write_text(json.dumps([{
            "focused": True, "activeWorkspace": {"name": workspace},
            "specialWorkspace": {"id": special_id, "name": special},
        }]))

    def calls(self):
        return [json.loads(line) for line in
                (self.home / "calls.jsonl").read_text().splitlines()]

    def test_special_workspaces_round_trip(self):
        for special, expected in [("special:notes", "notes"), ("special", ""),
                                  ("special:", ""), ("", ""),
                                  ('special:Ảnh "x"\\; ) | 7\x01', 'Ảnh "x"\\; ) | 7\x01')]:
            with self.subTest(special=special):
                (self.home / "calls.jsonl").write_text("")
                self.monitor("3", special, -99)
                result = self.run_helper(ROOT / "bin/toggle-desktop")
                self.assertEqual(result.returncode, 0, result.stderr)
                self.assertEqual(self.calls(), [["special", expected], ["focus", "10"]])
                self.monitor("10")
                result = self.run_helper(ROOT / "bin/toggle-desktop")
                self.assertEqual(result.returncode, 0, result.stderr)
                self.assertEqual(self.calls()[-2:], [["focus", "3"], ["special", expected]])
                self.assertFalse(self.state.exists())

    def test_normal_workspace_names_are_lua_and_batch_safe(self):
        workspace = 'Ảnh "quoted"\\; hl.dsp.workspace.toggle_special("injected")\x01'
        desktop = 'desk "top"\\; 9'
        self.env["HYPR_DESKTOP_WS"] = desktop
        self.monitor(workspace)
        result = self.run_helper(ROOT / "bin/toggle-desktop")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.monitor(desktop)
        result = self.run_helper(ROOT / "bin/toggle-desktop")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(self.calls(), [["focus", desktop], ["focus", workspace]])

    def test_failed_restore_preserves_state(self):
        self.state.parent.mkdir(parents=True)
        self.state.write_text("3|special:special:notes")
        self.monitor("10")
        (self.home / "fail-dispatch").touch()
        result = self.run_helper(ROOT / "bin/toggle-desktop")
        self.assertNotEqual(result.returncode, 0)
        self.assertEqual(self.state.read_text(), "3|special:special:notes")


@unittest.skipUnless(shutil.which("node"), "Node required to execute QML image selection")
class ThumbnailSourceTests(unittest.TestCase):
    def test_originals_wait_for_generation_and_ready_keys_stream_incrementally(self):
        qml = (SWITCHER / 'shell.qml').read_text()
        functions = '\n'.join(re.search(r'    function ' + name + r'\([^\n]*\) \{.*?\n    \}',
                                        qml, re.S).group()
                              for name in ('updateThumbnailKeys', 'thumbnailSource'))
        binding = re.search(r'source: (root\.thumbnailSource\([^\n]+\))', qml).group(1)
        script = r'''
const vm = require('vm'), assert = require('assert/strict');
const context = vm.createContext({thumbnailKeys: {}, thumbnailsComplete: false,
    thumbKey: 'a'.repeat(32), thumbUrl: 'file:///thumb.jpg', fileUrl: 'file:///original.jpg', thumbnailFailed: false});
context.root = context;
context.cardItem = context;
vm.runInContext(process.argv[1], context);
const source = () => vm.runInContext(process.argv[2], context);
assert.equal(source(), '');
context.updateThumbnailKeys('noise\n' + 'a'.repeat(16));
assert.equal(source(), '');
context.updateThumbnailKeys('a'.repeat(32) + '\n' + 'invalid\n');
assert.equal(source(), 'file:///thumb.jpg');
context.thumbnailFailed = true;
assert.equal(source(), '');
context.thumbnailsComplete = true;
assert.equal(source(), 'file:///original.jpg');
context.thumbnailFailed = false;
context.thumbnailsComplete = false;
context.thumbKey = 'b'.repeat(32);
assert.equal(source(), '');
context.thumbnailsComplete = true;
assert.equal(source(), 'file:///original.jpg');
context.thumbKey = 'a'.repeat(32);
assert.equal(source(), 'file:///thumb.jpg');
'''
        result = subprocess.run(['node', '-e', script, functions, binding],
                                capture_output=True, text=True, timeout=10)
        self.assertEqual(result.returncode, 0, result.stderr)


@unittest.skipUnless(shutil.which("magick") and shutil.which("md5sum"),
                     "ImageMagick and md5sum required")
class ThumbnailTests(IsolatedHome):
    def setUp(self):
        super().setUp()
        self.wallpapers = self.home / "Pictures/Wallpaper"
        self.wallpapers.mkdir(parents=True)
        self.env["XDG_PICTURES_DIR"] = str(self.wallpapers.parent)
        self.cache = self.home / "cache/wallpaper-switcher-thumbs-v3"

    def image(self, name, color="red"):
        path = self.wallpapers / name
        subprocess.run(["magick", "-size", "4x3", f"xc:{color}", str(path)],
                       env=self.env, check=True, capture_output=True)
        return path

    def thumb(self, image):
        return self.cache / (hashlib.md5(os.fsencode(image)).hexdigest() + ".jpg")

    def test_notifications_include_valid_cold_and_cached_thumbnails(self):
        image = self.image('Ảnh\nready.png')
        (self.wallpapers / 'broken.png').write_bytes(b'not an image')
        command = ['bash', str(SWITCHER / 'generate-thumbs.sh'), '--notify']
        result = subprocess.run(command, env=self.env, capture_output=True, text=True, timeout=20)
        self.assertEqual(result.returncode, 1)
        self.assertEqual(result.stdout.splitlines(), [self.thumb(image).stem])
        modified = self.thumb(image).stat().st_mtime_ns
        result = subprocess.run(command, env=self.env, capture_output=True, text=True, timeout=20)
        self.assertEqual(result.stdout.splitlines(), [self.thumb(image).stem])
        self.assertEqual(self.thumb(image).stat().st_mtime_ns, modified)

    def test_notifying_reader_waits_for_existing_cache_writer(self):
        image = self.image('locked.png')
        self.cache.mkdir(parents=True)
        with (self.cache / 'generate.lock').open('w') as lock:
            fcntl.flock(lock, fcntl.LOCK_EX)
            process = subprocess.Popen(['bash', str(SWITCHER / 'generate-thumbs.sh'), '--notify'],
                                       env=self.env, stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)
            try:
                self.assertEqual(select.select([process.stdout], [], [], 0.1)[0], [])
                self.assertIsNone(process.poll())
                fcntl.flock(lock, fcntl.LOCK_UN)
                stdout, stderr = process.communicate(timeout=20)
                self.assertEqual(process.returncode, 0, stderr)
                self.assertEqual(stdout.splitlines(), [self.thumb(image).stem])
            finally:
                if process.poll() is None:
                    process.kill()
                process.communicate()

    def test_next_thumbnail_run_reclaims_interrupted_owned_temporary_files(self):
        image = self.image("recover.png")
        self.cache.mkdir(parents=True)
        stale = [self.cache / f".thumbnail-a2B4e8.jpg{suffix}" for suffix in ("", ".stat")]
        unrelated = self.cache / ".thumbnail-user-notes.txt"
        for path in [*stale, unrelated]:
            path.write_bytes(b"retained data")
        result = self.run_helper(SWITCHER / "generate-thumbs.sh")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertTrue(self.thumb(image).is_file())
        self.assertTrue((self.cache / "generate.lock").is_file())
        self.assertEqual(unrelated.read_bytes(), b"retained data")
        self.assertFalse(any(path.exists() for path in stale))

    def test_spaces_unicode_long_names_and_qml_keys(self):
        images = [self.image(name) for name in
                  ["spaces here.png", "Ảnh 🌄.png", "a" * 251 + ".png", "ảnh" * 35 + ".png"]]
        result = self.run_helper(SWITCHER / "generate-thumbs.sh")
        self.assertEqual(result.returncode, 0, result.stderr)
        for image in images:
            self.assertTrue(self.thumb(image).is_file(), image.name)
        if not shutil.which("node"):
            self.skipTest("Node required to execute the QML model function without a UI")
        qml = (SWITCHER / "shell.qml").read_text()
        function = re.search(r"    function updateDisplayModel\(\) \{.*?\n    \}", qml, re.S).group()
        sync = re.search(r"    function syncSelection\(\) \{.*?\n    \}", qml, re.S).group()
        local_url = re.search(r"    function localFileUrl\(path\) \{.*?\n    \}", qml, re.S).group()
        # Run the actual model function with Qt's UTF-8 MD5 semantics and fake models.
        javascript = r'''
const crypto = require("crypto");
const fs = require("fs"), vm = require("vm"), assert = require("assert/strict");
const ApplyState = vm.createContext({});
vm.runInContext(fs.readFileSync(process.argv[2], "utf8"), ApplyState);
const names = JSON.parse(process.argv[1]);
let applyState = ApplyState.create("thumbnail-fixture");
const libraryRoot = names[0].slice(0, names[0].lastIndexOf("/"));
let initialWallpaperLoaded = true, initialWallpaper = "", rebuildingModel = false;
applyState = ApplyState.reduce(applyState, {type: "select", wallpaper: names[1]});
const transition = event => { applyState = ApplyState.reduce(applyState, event); };
const carousel = {currentIndex: 0};
const Qt = {md5: name => crypto.createHash("md5").update(name, "utf8").digest("hex")};
const Quickshell = {env: key => process.env[key]};
const FolderListModel = {Ready: 1};
const folderModel = {status: FolderListModel.Ready, count: names.length,
    get: (i, role) => role === "fileName" ? names[i] : names[i]};
const items = [];
const displayModel = {get count() { return items.length; }, clear: () => { items.length = 0; },
    append: item => items.push(item), get: i => items[i]};
''' + function + sync + local_url + '''
updateDisplayModel();
assert.equal(carousel.currentIndex, 1);
assert.equal(applyState.selection, names[1]);
console.log(JSON.stringify(items.map(item => item.thumbUrl)));
'''
        result = subprocess.run(["node", "-e", javascript, json.dumps([str(p) for p in images]),
                                 str(SWITCHER / "ApplyState.js")],
                                env=self.env, capture_output=True, text=True, timeout=10)
        self.assertEqual(result.returncode, 0, result.stderr)
        urls = json.loads(result.stdout)
        for image, url in zip(images, urls):
            self.assertEqual(Path(unquote(urlparse(url).path)), self.thumb(image))

    def test_corrupt_first_image_does_not_stop_remaining_images(self):
        corrupt = self.wallpapers / "broken.png"
        corrupt.write_bytes(b"not an image")
        valid = self.image("valid after broken.png")
        # Ensure iteration order instead of depending on filesystem enumeration.
        self.executable("find", f"#!{sys.executable}\nimport os, sys\n" +
                        f"sys.stdout.buffer.write(os.fsencode({str(corrupt)!r}) + b'\\0' + " +
                        f"os.fsencode({str(valid)!r}) + b'\\0')\n")
        result = self.run_helper(SWITCHER / "generate-thumbs.sh")
        self.assertNotEqual(result.returncode, 0)
        self.assertTrue(self.thumb(valid).is_file(), result.stderr)
        self.assertFalse(self.thumb(corrupt).exists())
        self.assertEqual(list(self.cache.glob(".thumbnail-*")), [])

    def test_literal_image_names_are_not_magick_patterns(self):
        original = self.image("original.png")
        images = []
        for name in ["scene%02d.png", "wild*.png", "single?.png", "frame[1].png",
                     "line\nbreak.png", "slash\\name.png"]:
            image = self.wallpapers / name
            image.write_bytes(original.read_bytes())
            images.append(image)
        result = self.run_helper(SWITCHER / "generate-thumbs.sh")
        self.assertEqual(result.returncode, 0, result.stderr)
        for image in images:
            self.assertTrue(self.thumb(image).is_file(), image.name)

    def test_empty_cached_thumbnail_is_regenerated(self):
        image = self.image("empty cache.png")
        self.cache.mkdir(parents=True)
        thumb = self.thumb(image)
        thumb.touch()
        result = self.run_helper(SWITCHER / "generate-thumbs.sh")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertGreater(thumb.stat().st_size, 0)

    def test_directory_enumeration_failure_is_reported(self):
        self.executable("find", "#!/bin/sh\necho 'enumeration failed' >&2\nexit 1\n")
        result = self.run_helper(SWITCHER / "generate-thumbs.sh")
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("enumeration failed", result.stderr)

    def test_animated_image_uses_only_first_frame(self):
        image = self.wallpapers / "animated.webp"
        subprocess.run(["magick", "-size", "4x3", "xc:red", "xc:blue", str(image)],
                       env=self.env, check=True, capture_output=True)
        result = self.run_helper(SWITCHER / "generate-thumbs.sh")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertTrue(self.thumb(image).is_file())
        self.assertEqual(list(self.cache.glob(".thumbnail-*")), [])

    def test_stale_refresh_and_fresh_cache_reuse(self):
        image = self.image("refresh.png")
        result = self.run_helper(SWITCHER / "generate-thumbs.sh")
        self.assertEqual(result.returncode, 0, result.stderr)
        thumb = self.thumb(image)
        self.assertTrue(thumb.exists())
        first = thumb.read_bytes()
        stamp = thumb.stat().st_mtime_ns
        result = self.run_helper(SWITCHER / "generate-thumbs.sh")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(thumb.stat().st_mtime_ns, stamp)
        self.image(image.name, "blue")
        os.utime(thumb, (1, 1))
        result = self.run_helper(SWITCHER / "generate-thumbs.sh")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertNotEqual(thumb.read_bytes(), first)

    def test_source_change_with_preserved_mtime_refreshes_thumbnail(self):
        image = self.image("preserved%\ntime.png")
        self.assertEqual(self.run_helper(SWITCHER / "generate-thumbs.sh").returncode, 0)
        thumb = self.thumb(image)
        first = thumb.read_bytes()
        stamp = image.stat()
        self.image(image.name, "blue")
        os.utime(image, ns=(stamp.st_atime_ns, stamp.st_mtime_ns))
        result = self.run_helper(SWITCHER / "generate-thumbs.sh")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertNotEqual(thumb.read_bytes(), first)

    def test_directory_at_thumbnail_path_is_not_announced_or_written_into(self):
        image = self.image('directory-cache.png')
        thumb = self.thumb(image)
        thumb.mkdir(parents=True)
        result = subprocess.run(['bash', str(SWITCHER / 'generate-thumbs.sh'), '--notify'],
                                env=self.env, capture_output=True, text=True, timeout=20)
        self.assertNotEqual(result.returncode, 0)
        self.assertEqual(result.stdout, '')
        self.assertEqual(list(thumb.iterdir()), [])

    def test_nonempty_corrupt_cache_with_preserved_mtime_is_regenerated(self):
        image = self.image("corrupt-cache.png")
        self.assertEqual(self.run_helper(SWITCHER / "generate-thumbs.sh").returncode, 0)
        thumb = self.thumb(image)
        first = thumb.read_bytes()
        stamp = thumb.stat()
        thumb.write_bytes(b"x" * len(first))
        os.utime(thumb, ns=(stamp.st_atime_ns, stamp.st_mtime_ns))
        result = subprocess.run(["bash", str(SWITCHER / "generate-thumbs.sh"), "--notify"],
                                env=self.env, capture_output=True, text=True, timeout=20)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(result.stdout.splitlines(), [thumb.stem])
        self.assertEqual(thumb.read_bytes(), first)

    def test_validated_warm_cache_needs_no_magick_but_legacy_cache_does(self):
        image = self.image("warm.png")
        self.assertEqual(self.run_helper(SWITCHER / "generate-thumbs.sh").returncode, 0)
        self.executable("magick", "#!/bin/sh\nexit 99\n")
        self.assertEqual(self.run_helper(SWITCHER / "generate-thumbs.sh").returncode, 0)
        Path(str(self.thumb(image)) + ".stat").unlink()
        result = subprocess.run(["bash", str(SWITCHER / "generate-thumbs.sh"), "--notify"],
                                env=self.env, capture_output=True, text=True, timeout=20)
        self.assertNotEqual(result.returncode, 0)
        self.assertEqual(result.stdout, "")

    def test_sidecar_update_failure_does_not_notify_or_keep_old_record(self):
        image = self.image("record-failure.png")
        self.assertEqual(self.run_helper(SWITCHER / "generate-thumbs.sh").returncode, 0)
        self.image(image.name, "blue")
        real_mv = shutil.which("mv")
        self.executable("mv", f"#!{sys.executable}\nimport os, sys\n"
                        "if sys.argv[-1].endswith('.stat'): sys.exit(1)\n"
                        f"os.execv({real_mv!r}, [{real_mv!r}] + sys.argv[1:])\n")
        result = subprocess.run(["bash", str(SWITCHER / "generate-thumbs.sh"), "--notify"],
                                env=self.env, capture_output=True, text=True, timeout=20)
        self.assertNotEqual(result.returncode, 0)
        self.assertEqual(result.stdout, "")
        self.assertFalse(Path(str(self.thumb(image)) + ".stat").exists())
        self.assertEqual(list(self.cache.glob(".thumbnail-*")), [])
        (self.bin / "mv").unlink()
        self.assertEqual(self.run_helper(SWITCHER / "generate-thumbs.sh").returncode, 0)

    def test_source_changed_during_render_is_refreshed_next_run(self):
        image = self.image("during-render.png")
        blue = self.image("blue.png", "blue").read_bytes()
        (self.wallpapers / "blue.png").unlink()
        real_magick = shutil.which("magick")
        self.executable("magick", f"#!{sys.executable}\nimport pathlib, subprocess, sys\n"
                        f"result = subprocess.run([{real_magick!r}] + sys.argv[1:])\n"
                        f"if sys.argv[1] == '-[0]': pathlib.Path({str(image)!r}).write_bytes({blue!r})\n"
                        "sys.exit(result.returncode)\n")
        self.assertEqual(self.run_helper(SWITCHER / "generate-thumbs.sh").returncode, 0)
        first = self.thumb(image).read_bytes()
        (self.bin / "magick").unlink()
        self.assertEqual(self.run_helper(SWITCHER / "generate-thumbs.sh").returncode, 0)
        self.assertNotEqual(self.thumb(image).read_bytes(), first)

    def test_symlink_target_change_with_preserved_mtime_refreshes_thumbnail(self):
        source = self.image("source.png")
        link = self.wallpapers / "linked%\nimage.png"
        link.symlink_to(source)
        self.assertEqual(self.run_helper(SWITCHER / "generate-thumbs.sh").returncode, 0)
        first = self.thumb(link).read_bytes()
        stamp = source.stat()
        self.image(source.name, "blue")
        os.utime(source, ns=(stamp.st_atime_ns, stamp.st_mtime_ns))
        self.assertEqual(self.run_helper(SWITCHER / "generate-thumbs.sh").returncode, 0)
        self.assertNotEqual(self.thumb(link).read_bytes(), first)

    def test_failed_refresh_keeps_old_thumbnail_and_removes_temporary(self):
        image = self.image("refresh.png")
        self.cache.mkdir(parents=True)
        thumb = self.thumb(image)
        thumb.write_bytes(b"previous cached thumbnail")
        os.utime(thumb, (1, 1))
        self.executable("magick", "#!/bin/sh\nfor output do :; done\nprintf partial > \"$output\"\nexit 1\n")
        result = self.run_helper(SWITCHER / "generate-thumbs.sh")
        self.assertNotEqual(result.returncode, 0)
        self.assertEqual(thumb.read_bytes(), b"previous cached thumbnail")
        self.assertEqual(list(self.cache.glob(".thumbnail-*")), [])

    def test_lock_skips_generation(self):
        image = self.image("locked.png")
        self.cache.mkdir(parents=True)
        with (self.cache / "generate.lock").open("w") as lock:
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
            result = self.run_helper(SWITCHER / "generate-thumbs.sh")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertFalse(self.thumb(image).exists())


class WallpaperOutputTests(IsolatedHome):
    @unittest.skipUnless(os.environ.get("RICE_PRIVATE_OUTPUT_TEST") == "1",
                         "requires tests/run_headless.sh with private Sway")
    def test_picker_remaps_and_accepts_escape_when_output_disappears(self):
        runtime = Path(os.environ["XDG_RUNTIME_DIR"])
        self.assertEqual(runtime.parent, Path("/tmp"))
        self.assertTrue(runtime.name.startswith("rice-lab."))
        self.assertEqual(Path.home(), runtime / "home")
        self.assertEqual(Path(os.environ["SWAYSOCK"]).resolve().parent, runtime)
        self.assertNotIn("WAYLAND_SOCKET", os.environ)
        self.assertEqual(os.environ["WAYLAND_DISPLAY"], "wayland-1")
        self.assertTrue((runtime / "wayland-1").is_socket())
        config = Path(self.env["XDG_CONFIG_HOME"])
        config.mkdir()
        (config / "quickshell").symlink_to(SWITCHER.parent)
        (self.home / "Pictures/Wallpaper").mkdir(parents=True)
        self.env.update(XDG_RUNTIME_DIR=str(runtime), XDG_PICTURES_DIR=str(self.home / "Pictures"),
                        HYPRLAND_INSTANCE_SIGNATURE="", QT_QUICK_BACKEND="software")

        def sway(*args):
            return json.loads(subprocess.check_output(["swaymsg", "-r", *args], timeout=4))

        def pixels(output):
            data = subprocess.check_output(["grim", "-o", output, "-t", "ppm", "-"], timeout=4)
            return hashlib.sha256(data).digest()

        def wait_for_picture(output, background):
            deadline = time.monotonic() + 5
            while pixels(output) == background:
                if time.monotonic() >= deadline:
                    self.fail(f"Picker not visible on {output}")
                time.sleep(0.05)

        a = "HEADLESS-1"
        # Provide a keyboard before the layer surface requests exclusive focus.
        keyboard = subprocess.Popen(["wtype", "-s", "20000"])
        self.addCleanup(keyboard.wait, timeout=3)
        self.addCleanup(keyboard.terminate)
        # Earlier input tests may leave a disabled output with a lower number.
        known = {out["name"] for out in sway("-t", "get_outputs")}
        sway("create_output")
        b, = [out["name"] for out in sway("-t", "get_outputs") if out["name"] not in known]
        self.addCleanup(sway, "output", b, "disable")
        sway("focus", "output", a)
        self.assertEqual([o["name"] for o in sway("-t", "get_outputs") if o.get("focused")], [a])
        first, second = pixels(a), pixels(b)
        command = ["bash", str(ROOT / "config/hypr/scripts/start-rice-shell.sh"), "wallpaper", b]
        process = subprocess.Popen(command, env=self.env, start_new_session=True,
                                   stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        try:
            wait_for_picture(b, second)
            self.assertEqual(pixels(a), first)
            sway("output", b, "disable")
            wait_for_picture(a, first)
            sway("output", b, "enable")
            wait_for_picture(b, second)
            self.assertIsNone(process.poll())
            subprocess.run(["wtype", "-s", "150", "-k", "Escape"], check=True, timeout=3)
            self.assertEqual(process.wait(timeout=5), 0)
        finally:
            if process.poll() is None:
                os.killpg(process.pid, signal.SIGTERM)
                process.wait(timeout=3)


if __name__ == "__main__":
    unittest.main()
