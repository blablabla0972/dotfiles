import base64
import json
import os
from pathlib import Path
import struct
import subprocess
import tempfile
import unittest
import zlib

from qml_fixture import copy_component


SHELL = Path(__file__).resolve().parents[1] / "config/quickshell/rice-shell"
HELPER = SHELL / "services/capture_result.py"


def png_chunk(kind, data):
    return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data))


PNG = (b"\x89PNG\r\n\x1a\n" + png_chunk(b"IHDR", struct.pack(">IIBBBBB", 1, 1, 8, 0, 0, 0, 0))
       + png_chunk(b"IDAT", zlib.compress(b"\x00\xff")) + png_chunk(b"IEND", b""))


class CaptureResultTests(unittest.TestCase):
    def setUp(self):
        scratch = tempfile.TemporaryDirectory()
        self.addCleanup(scratch.cleanup)
        self.home = Path(scratch.name)
        self.pictures = self.home / "Ảnh đã chụp"
        self.pictures.mkdir()
        self.runtime = self.home / "runtime"
        self.runtime.mkdir(mode=0o700)
        self.path = self.pictures / "Ảnh 01.png"
        self.path.write_bytes(PNG)
        self.env = dict(os.environ, HOME=str(self.home), XDG_RUNTIME_DIR=str(self.runtime),
                        PATH=f"{self.home}:{os.environ['PATH']}")

    def receipt(self, path=None):
        source = path or self.path
        info = source.stat()
        return dict(captureId="screen-1", kind="screenshot", status="success", monitor=None,
                    path=str(source.resolve()), originPath=str(source) if source.is_symlink() else None,
                    identity=f"{info.st_dev}:{info.st_ino}")

    def request(self, operation, row, exclusions=()):
        request = json.dumps(dict(operation=operation, row=row, exclusions=exclusions))
        native = os.environ.get("RICE_TEST_DESKTOP_BINARY")
        command = [native, "capture-result"] if native else ["python3", "-B", str(HELPER)]
        run = subprocess.run([*command, "work"], env=self.env, input=request + "\n",
                             text=True, capture_output=True, timeout=5)
        self.assertEqual(run.returncode, 0, run.stderr)
        return json.loads(run.stdout)

    def test_local_pointer_is_rechecked_for_every_action(self):
        receipt = self.receipt()
        row = self.request("ingest", receipt)["row"]
        self.assertEqual(row["name"], self.path.name)
        self.assertEqual(self.request("check", row)["ok"], True)
        self.assertFalse(self.request("check", row, [str(self.pictures)])["ok"])
        old = self.path.with_suffix(".old")
        self.path.rename(old)
        self.assertFalse(self.request("check", row)["ok"])
        self.path.write_bytes(PNG)
        self.assertFalse(self.request("check", row)["ok"])
        self.assertFalse(self.request("ingest", receipt)["ok"])
        current = self.request("ingest", self.receipt())["row"]
        self.path.write_bytes(PNG + b"modified in place")
        self.assertFalse(self.request("check", current)["ok"])

    def test_alias_and_canonical_path_are_both_checked(self):
        aliases = self.home / "Aliases"
        aliases.mkdir()
        alias = aliases / "Ảnh.png"
        alias.symlink_to(self.path)
        row = self.request("ingest", self.receipt(alias))["row"]
        self.assertFalse(self.request("check", row, [str(aliases)])["ok"])
        self.assertFalse(self.request("check", row, [str(self.pictures)])["ok"])
        alternate = self.pictures / "alternate.png"
        os.link(self.path, alternate)
        alias.unlink()
        alias.symlink_to(alternate)
        self.assertFalse(self.request("check", row)["ok"])

    def test_payload_fields_and_local_reference_are_bounded(self):
        receipt = self.receipt()
        for fields in ({"command": "ignored"}, {"path": "file://host/tmp/image.png"},
                       {"kind": "script"}, {"captureId": "x" * 4096}):
            with self.subTest(fields=list(fields)):
                self.assertFalse(self.request("ingest", dict(receipt, **fields))["ok"])

    def test_pin_materializes_only_a_bounded_png_from_the_current_version(self):
        row = self.request("ingest", self.receipt())["row"]
        response = self.request("pin", row)
        self.assertEqual(base64.b64decode(response["image"]), PNG)
        oversized = PNG[:16] + struct.pack(">II", 100_000, 100_000) + PNG[24:]
        self.path.write_bytes(oversized)
        self.assertFalse(self.request("pin", row)["ok"])
        row = self.request("ingest", self.receipt())["row"]
        self.assertFalse(self.request("pin", row)["ok"])

    def test_satty_gets_a_private_copy_and_publishes_a_separate_save(self):
        satty = self.home / "satty"
        satty.write_text("""#!/usr/bin/env python3
import os
from pathlib import Path
import sys
args = sys.argv[1:]
source = Path(args[args.index('--filename') + 1])
target = Path(args[args.index('--output-filename') + 1])
assert source.parent == target.parent and source.parent.parent == Path(os.environ['XDG_RUNTIME_DIR'])
assert source.stat().st_mode & 0o777 == 0o600
assert args[args.index('--copy-command') + 1] == 'true'
assert source.name != target.name
target.write_bytes(source.read_bytes() + b'edited')
source.write_bytes(b'changed the private input')
""")
        satty.chmod(0o700)
        row = self.request("ingest", self.receipt())["row"]
        saved = self.request("edit", row)
        self.assertTrue(saved["ok"], saved)
        self.assertEqual(self.path.read_bytes(), PNG)
        edited = Path(saved["path"])
        self.assertEqual(edited.parent, self.pictures)
        self.assertEqual(edited.read_bytes(), PNG + b"edited")
        self.assertEqual(edited.stat().st_mode & 0o777, 0o600)
        self.assertEqual(list(self.runtime.iterdir()), [])

    @unittest.skipUnless(os.environ.get("RICE_TEST_QUICKSHELL") and os.environ.get("RICE_PRIVATE_OUTPUT_TEST") == "1",
                         "requires lab/wayland with layer-shell support")
    def test_drawer_receipts_preview_tray_and_pin_lifecycle(self):
        fixture = self.home / "fixture"
        for component in ("services/CaptureResults.qml", "services/SessionPrivacy.qml", "services/FileTray.qml",
                          "services/capture_result.py", "services/local_file_policy.py", "services/file_tray.py",
                          "overlays/CaptureResult.qml", "overlays/PinnedImage.qml"):
            copy_component(fixture, component)
        (fixture / "launcher").symlink_to(SHELL / "launcher", target_is_directory=True)
        (fixture / "services/qmldir").write_text("""singleton CaptureResults 1.0 CaptureResults.qml
singleton SessionPrivacy 1.0 SessionPrivacy.qml
singleton FileTray 1.0 FileTray.qml
""")
        from qml_fixture import offline_material
        offline_material(fixture)
        copy_component(fixture, "dashboard/AlertButton.qml")
        hyprctl = self.home / "hyprctl"
        hyprctl.write_text('#!/bin/sh\n[ "$*" = "-j locked" ] && cat "$HOME/lock-state"\n')
        hyprctl.chmod(0o700)
        lock = self.home / "lock-state"
        lock.write_text("false\n")
        locker = self.home / "lock-fixture"
        locker.write_text('#!/bin/sh\nprintf "true\\n" > "$HOME/lock-state"\n')
        locker.chmod(0o700)
        qml = """import QtQuick
import Quickshell
import "services"
import "overlays"

Scope {
    id: root
    property var receipt: (RECEIPT)
    property bool previewed: false

    function check(condition, label) {
        if (!condition) throw new Error(label);
    }

    FloatingWindow {
        implicitWidth: 360
        implicitHeight: 552
        CaptureResult {
            id: drawer
            anchors.fill: parent
            onPreviewRequested: (rows, index) => {
                root.check(rows.length === 8 && rows[index].captureId === "screen-9", "preview selection");
                root.check(rows[index].kind === "files" && !!rows[index].fileVersion, "preview row");
                root.previewed = true;
            }
        }
    }
    PinnedImage {}

    Timer {
        running: true
        repeat: true
        interval: 40
        property int step: 0
        property int count: 0
        property int pinnedTicks: 0
        property int ticks: 0
        onTriggered: {
            const service = CaptureResults;
            if (++ticks === 125) {
                console.error("Capture fixture stuck", step, count, service.items.length, service.busy,
                    service.safeToPresent, FileTray.error, service.message);
                Qt.quit();
            }
            if (step === 0) {
                root.check(!JSON.parse(service.receive(JSON.stringify(Object.assign({}, root.receipt, {command: "arbitrary"})))).ok, "unknown field");
                root.check(!JSON.parse(service.receive(JSON.stringify(root.receipt) + " ".repeat(4097))).ok, "oversize payload");
                step++;
            } else if (step === 1 && (count === 0 || service.items[0]?.captureId === "screen-" + (count - 1))) {
                if (count < 10) {
                    const row = Object.assign({}, root.receipt, {captureId: "screen-" + count++});
                    root.check(JSON.parse(service.receive(JSON.stringify(row))).queued, "ingest queued");
                } else {
                    root.check(service.items.length === 8 && service.items[7].captureId === "screen-2", "bounded history");
                    root.check(JSON.parse(service.receive(JSON.stringify(Object.assign({}, root.receipt, {captureId: "screen-0"})))).duplicate, "receipt replay");
                    root.check(!SessionPrivacy.watching && !drawer.showResults, "passive receipt");
                    drawer.active = true;
                    step++;
                }
            } else if (step === 2 && service.safeToPresent) {
                service.request("preview", "screen-9");
                step++;
            } else if (step === 3 && root.previewed && !service.busy) {
                service.request("tray", "screen-9");
                step++;
            } else if (step === 4 && FileTray.items.length === 1) {
                service.request("pin", "screen-9");
                step++;
            } else if (step === 5 && service.pin) {
                SessionPrivacy.previewOpen = true;
                drawer.active = false;
                root.check(SessionPrivacy.captureOpen, "pin keeps privacy watcher active");
                step++;
            } else if (step === 6 && ++pinnedTicks === 9) {
                SessionPrivacy.previewOpen = false;
                root.check(service.pin?.captureId === "screen-9", "pin survives the drawer closing and the image decoding");
                Quickshell.execDetached([LOCKER]);
                step++;
            } else if (step === 7 && !service.pin) {
                root.check(!SessionPrivacy.captureOpen, "lock releases pin watch");
                console.log("CAPTURE_RESULT_OK");
                Qt.quit();
            }
        }
    }
}
""".replace("RECEIPT", json.dumps(self.receipt())).replace("LOCKER", json.dumps(str(locker)))
        (fixture / "shell.qml").write_text(qml)
        wayland = Path(os.environ["XDG_RUNTIME_DIR"]) / os.environ["WAYLAND_DISPLAY"]
        run = subprocess.run([self.env["RICE_TEST_QUICKSHELL"], "-p", str(fixture), "--no-color"],
                             env=dict(self.env, WAYLAND_DISPLAY=str(wayland)), text=True, capture_output=True, timeout=8)
        output = run.stdout + run.stderr
        self.assertEqual(run.returncode, 0, output)
        self.assertIn("CAPTURE_RESULT_OK", output)
        self.assertNotIn("ERROR:", output)
        self.assertNotIn("WARN qml", output)
