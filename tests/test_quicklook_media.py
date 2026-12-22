"""Behavior of the private media snapshot and its worker lifetime."""
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import unittest
import wave

from test_launcher_files import BACKEND


@unittest.skipUnless(shutil.which("ffprobe"), "requires FFmpeg probing")
class QuickLookMediaTests(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.home = Path(temp.name)
        runtime = self.home / "runtime"
        runtime.mkdir(mode=0o700)
        self.env = dict(os.environ, HOME=temp.name, XDG_RUNTIME_DIR=str(runtime))
        self.audio = self.home / "Âm thanh thử.wav"
        with wave.open(str(self.audio), "wb") as audio:
            audio.setparams((1, 2, 8000, 0, "NONE", "not compressed"))
            audio.writeframes(bytes(16000))
        self.request = {"preview": True, "path": str(self.audio), "kind": "files"}

    def worker(self):
        worker = subprocess.Popen([sys.executable, "-B", str(BACKEND), "--quick-look"],
                                  env=self.env, stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True)
        self.addCleanup(worker.stdout.close)
        self.addCleanup(worker.stdin.close)
        self.addCleanup(lambda: (worker.terminate(), worker.wait(timeout=5)) if worker.poll() is None else None)
        worker.stdin.write(json.dumps(self.request) + "\n")
        worker.stdin.flush()
        response = json.loads(worker.stdout.readline())
        return worker, response

    def test_valid_media_uses_a_private_snapshot_until_worker_finishes(self):
        worker, response = self.worker()
        target = Path(response["mediaPath"])
        original = self.audio.read_bytes()
        self.assertNotEqual(target, self.audio)
        self.assertEqual(target.read_bytes(), original)
        self.assertEqual(target.stat().st_mode & 0o777, 0o600)
        self.assertEqual(target.parent.stat().st_mode & 0o777, 0o700)
        self.audio.write_bytes(b"replacement")
        self.assertEqual(target.read_bytes(), original)
        worker.stdin.close()
        self.assertEqual(worker.wait(timeout=5), 0)
        self.assertFalse(target.exists())

    def test_basic_preview_keeps_local_text_without_a_media_snapshot(self):
        self.env["RICE_EXTENDED_PREVIEW"] = "0"
        worker, response = self.worker()
        self.assertEqual(worker.wait(timeout=4), 0)
        self.assertIn("detail", response)
        self.assertNotIn("mediaPath", response)
        self.assertFalse(list((self.home / "runtime").glob("rice-quick-look-*")))
        text = self.home / "Văn bản.txt"
        text.write_text("Đang đọc")
        self.request["path"] = str(text)
        worker, response = self.worker()
        self.assertEqual(worker.wait(timeout=4), 0)
        self.assertEqual(response["text"], "Đang đọc")

    def test_cancelling_media_worker_releases_snapshot(self):
        worker, response = self.worker()
        target = Path(response["mediaPath"])
        worker.terminate()
        worker.wait(timeout=5)
        self.assertFalse(target.exists())

    def test_media_budget_keeps_active_sources_and_reuses_released_slot(self):
        first, response = self.worker()
        second, other = self.worker()
        _, full = self.worker()
        self.assertIn("error", full)
        self.assertNotIn("mediaPath", full)
        self.assertTrue(Path(response["mediaPath"]).is_file())
        self.assertTrue(Path(other["mediaPath"]).is_file())
        first.stdin.close()
        first.wait(timeout=5)
        _, reused = self.worker()
        self.assertIn("mediaPath", reused)
        second.stdin.close()

    def test_remote_and_disguised_playlist_never_reach_decoder(self):
        self.request["path"] = "file://remote/share/video.mp4"
        _, response = self.worker()
        self.assertEqual(response.get("error"), "File unavailable")
        playlist = self.home / "fake.mp4"
        playlist.write_text("#EXTM3U\nhttps://example.invalid/segment.ts\n")
        self.request["path"] = str(playlist)
        _, response = self.worker()
        self.assertIn("error", response)
        self.assertNotIn("mediaPath", response)

    def test_slot_never_cleans_or_materializes_through_a_symlink(self):
        runtime = Path(self.env["XDG_RUNTIME_DIR"])
        other = self.home / "documents"
        other.mkdir(mode=0o700)
        kept = other / "source-test"
        kept.mkdir()
        (kept / "original").write_bytes(b"preserve")
        for index in range(2):
            (runtime / f"rice-quick-look-{index}").symlink_to(other)
        _, response = self.worker()
        self.assertNotIn("mediaPath", response)
        self.assertEqual((kept / "original").read_bytes(), b"preserve")
        self.assertEqual(list(other.iterdir()), [kept])

    def test_oversized_media_returns_metadata_only(self):
        with self.audio.open("r+b") as audio:
            audio.truncate(256 * 1024 * 1024 + 1)
        _, response = self.worker()
        self.assertIn("error", response)
        self.assertIn("detail", response)
        self.assertNotIn("mediaPath", response)


@unittest.skipUnless(os.environ.get("RICE_TEST_QUICKSHELL") and shutil.which("ffprobe") and shutil.which("ffmpeg"),
                     "requires the private Quickshell and FFmpeg runtimes")
class QuickLookQmlTests(unittest.TestCase):
    def test_actual_decoder_seeks_and_clears_on_switch_lock_and_close(self):
        from qml_fixture import copy_component

        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            runtime = root / "runtime"
            runtime.mkdir(mode=0o700)
            for name in ("launcher/UniversalPreview.qml", "launcher/QuickLookJob.qml",
                         "launcher/MediaPreview.qml", "launcher/universal_search.py",
                         "services/SessionPrivacy.qml", "services/local_file_policy.py",
                         "overlays/QuickLook.qml", "theme/qmldir", "theme/Tokens.qml",
                         "theme/GlassSurface.qml", "theme/MotionPreference.qml"):
                copy_component(root, name)
            (root / "services/qmldir").write_text("singleton SessionPrivacy 1.0 SessionPrivacy.qml\n")
            lock = root / "lock-state"
            lock.write_text("false")
            hyprctl = root / "hyprctl"
            hyprctl.write_text('#!/bin/sh\ncat "$PRIVACY_LOCK"\n')
            hyprctl.chmod(0o700)
            audio_path = root / "Bản ghi.wav"
            video_path = root / "Đoạn tiếp.mp4"
            with wave.open(str(audio_path), "wb") as audio:
                audio.setparams((1, 2, 8000, 0, "NONE", "not compressed"))
                audio.writeframes(bytes(16000 * 5))
            video = subprocess.run(["ffmpeg", "-v", "error", "-f", "lavfi", "-i", "color=blue:s=64x64:r=10",
                                    "-t", "2", "-c:v", "mpeg4", str(video_path)], capture_output=True, timeout=5)
            self.assertEqual(video.returncode, 0, video.stderr.decode())
            rows = []
            for path in (audio_path, video_path):
                info = path.stat()
                identity = f"{info.st_dev}:{info.st_ino}"
                rows.append(dict(kind="files", name=path.name, path=str(path), identity=identity,
                                 fileVersion=f"{identity}:{info.st_size}:{info.st_mtime_ns}:{info.st_ctime_ns}"))
            env = dict(os.environ, PATH=f"{root}:{os.environ['PATH']}", HOME=directory,
                       XDG_RUNTIME_DIR=str(runtime), PRIVACY_LOCK=str(lock), PREVIEW_ROWS=json.dumps(rows),
                       XDG_CONFIG_HOME=str(root / "config"), XDG_DATA_HOME=str(root / "data"),
                       XDG_STATE_HOME=str(root / "state"), XDG_CACHE_HOME=str(root / "cache"))
            if env.get("WAYLAND_DISPLAY"):
                env["WAYLAND_DISPLAY"] = str(Path(os.environ["XDG_RUNTIME_DIR"]) / env["WAYLAND_DISPLAY"])
            (root / "shell.qml").write_text("""import QtQuick
import Quickshell
import Quickshell.Io
import "services"
import "overlays"

FloatingWindow {
    id: window
    visible: true
    implicitWidth: 360
    implicitHeight: 220
    property var rows: JSON.parse(Quickshell.env("PREVIEW_ROWS"))
    property int stage: 0
    property int ticks: 0
    property url snapshot
    property double lockStarted
    Process { id: lock; command: ["/bin/sh", "-c", 'printf true > "$PRIVACY_LOCK"'] }
    QuickLook {
        id: preview
        anchors.fill: parent
        active: true
        Component.onCompleted: setSelection(window.rows, 0)
    }
    function findMedia(item) {
        if (item.objectName === "quickLookMedia") return item;
        for (const child of item.children) {
            const found = findMedia(child);
            if (found) return found;
        }
        return null;
    }
    Timer {
        interval: 50
        repeat: true
        running: true
        onTriggered: {
            window.ticks++;
            const player = window.findMedia(preview)?.item;
            if (window.stage === 0 && player?.seekable && !player.video) {
                window.snapshot = player.source;
                player.seek(1200);
                window.stage++;
            } else if (window.stage === 1 && player?.position >= 1000) {
                console.log("PREVIEW_SEEKED");
                preview.moveFile(1);
                window.stage++;
            } else if (window.stage === 2 && player?.seekable && player.video && player.source.toString() !== window.snapshot.toString()) {
                console.log("PREVIEW_SWITCHED", preview.selectedIndex);
                window.lockStarted = Date.now();
                lock.running = true;
                window.stage++;
            } else if (window.stage === 3 && SessionPrivacy.locked && !player) {
                console.log("PREVIEW_LOCKED", Date.now() - window.lockStarted);
                preview.close();
                window.stage++;
            } else if (window.stage === 4 && !SessionPrivacy.watching && !player) {
                console.log("PREVIEW_CLOSED");
                Qt.quit();
            }
            if (window.ticks > 140) {
                console.log("PREVIEW_TIMEOUT", window.stage, SessionPrivacy.known, preview.mediaFailed);
                Qt.quit();
            }
        }
    }
}
""")
            run = subprocess.run([os.environ["RICE_TEST_QUICKSHELL"], "-p", str(root)], env=env,
                                 text=True, capture_output=True, timeout=12)
            output = run.stdout + run.stderr
            self.assertEqual(run.returncode, 0, output)
            for marker in ("PREVIEW_SEEKED", "PREVIEW_SWITCHED 1", "PREVIEW_LOCKED", "PREVIEW_CLOSED"):
                self.assertIn(marker, output)
            self.assertNotIn("PREVIEW_TIMEOUT", output)
            latency = next(line.split()[-1] for line in output.splitlines() if "PREVIEW_LOCKED " in line)
            self.assertLess(int(latency), 1500)
            self.assertNotRegex(output, r"(TypeError|ReferenceError|is not a function|Cannot assign)")
            self.assertFalse(list(runtime.glob("rice-quick-look-*/source-*")))
