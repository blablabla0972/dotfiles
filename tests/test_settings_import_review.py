"""Render the production import review in a short offscreen Settings window."""
import json
import os
import runpy
import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path

from qml_fixture import SHELL, copy_component, isolated_qs_env, offline_material
from test_island_monitor_dispatch import extract_qml_block


QML_TEST = shutil.which("qmltestrunner") or shutil.which("/usr/lib/qt6/bin/qmltestrunner")
QUICKSHELL = os.environ.get("RICE_TEST_QUICKSHELL") or shutil.which("quickshell")
PREFERENCES = "settings/preferences.py"


def prepare_review(base):
    offline_material(base)
    for name in ("settings/SettingsDialog.qml", "settings/Registry.js", "launcher/LauncherSearch.js"):
        copy_component(base, name)
    source = (SHELL / "settings/SettingsPage.qml").read_text()
    return extract_qml_block(source, "property SettingsDialog importReview:")


class SettingsImportReviewTest(unittest.TestCase):
    @unittest.skipUnless(QML_TEST, "Qt Quick Test runner required")
    def test_all_preferences_fit_or_scroll_and_apply_once(self):
        with tempfile.TemporaryDirectory(prefix="rice-settings-review-") as directory:
            base = Path(directory)
            review = prepare_review(base)
            defaults = runpy.run_path(str(SHELL / PREFERENCES))["DEFAULTS"]
            (base / "tst_review.qml").write_text("""pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import QtTest
import "settings"
import "theme"

TestCase {
    id: root
    name: "SettingsImportReview"
    when: windowShown
    visible: true
    width: 280
    height: 240
    property QtObject preferences: QtObject {
        property var values: ({ liveActivities: true, showFocusActivity: true, dashboardTab: "Home" })
        property var importPreview: ({ values: { automaticSessionRestore: true,
            liveActivities: false, showFocusActivity: false, showExternalActivities: true, dashboardTab: "Notifications" } })
        property int applies: 0
        function confirmImport() { applies++; }
    }
    @REVIEW@

    function test_contentsAndApply() {
        importReview.open();
        tryVerify(() => importReview.opened);
        const scroll = importReview.contentItem;
        const rows = scroll.contentItem.contentItem.children[0].children.filter(child => child.text !== undefined);
        const keys = rows.slice(1).map(row => row.modelData.key).sort();
        compare(keys, @KEYS@);
        verify(rows[0].text.includes("defaults"));
        compare(rows[3].text, "Automatic session restore changes from off to on");
        compare(rows[4].text, "Live Activities changes from on to off");
        compare(rows[5].text, "Focus timer changes from on to off");
        compare(rows[6].text, "Tracked tasks changes from off to on");
        verify(rows.every(row => row.x + row.width <= scroll.availableWidth + 1));
        verify(importReview.height < importReview.parent.height);
        verify(scroll.contentHeight > scroll.availableHeight);
        verify(scroll.ScrollBar.vertical.size < 1);
        scroll.contentItem.contentY = scroll.contentHeight - scroll.availableHeight;
        const last = rows[rows.length - 1];
        compare(last.text, "Control Center opening tab changes from Home to Alerts");
        verify(last.mapToItem(scroll, 0, last.height).y <= scroll.availableHeight + 1);
        mouseClick(importReview.standardButton(Dialog.Apply));
        compare(preferences.applies, 1);
        verify(!importReview.visible);
    }
}
""".replace("@REVIEW@", review).replace("@KEYS@", json.dumps(sorted(defaults))))
            result = subprocess.run([QML_TEST, "-input", str(base / "tst_review.qml")],
                                    env=isolated_qs_env(base), capture_output=True, text=True, timeout=10)
            output = result.stdout + result.stderr
            self.assertEqual(result.returncode, 0, output)
            self.assertNotRegex(output, r"ReferenceError|TypeError|Binding loop")

    @unittest.skipUnless(QUICKSHELL, "Quickshell required")
    def test_outdated_review_cannot_overwrite_a_newer_saved_revision(self):
        with tempfile.TemporaryDirectory(prefix="rice-import-") as directory:
            base = Path(directory)
            review = prepare_review(base)
            copy_component(base, "settings/SettingsPreferences.qml")
            copy_component(base, PREFERENCES)
            store = base / "config/rice-settings"
            store.mkdir(parents=True, mode=0o700)
            saved = store / "preferences.json"
            initial = '{"version":1,"ui":{"reduceMotion":false}}'
            saved.write_text(initial)
            saved.chmod(0o600)
            imported = base / "import copy.json"
            imported.write_text('{"version":1,"ui":{"reduceMotion":true}}')
            (base / "shell.qml").write_text("""pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import "settings"
import "theme"

ShellRoot {
    Window {
        id: root
        width: 320
        height: 280
        visible: true
        property SettingsPreferences preferences: SettingsPreferences {
            id: prefs
            watching: true
        }
        @REVIEW@

        Process {
            id: writer
            command: ["python3", Quickshell.shellDir + "/settings/preferences.py", "update"]
            stdinEnabled: true
            stdout: StdioCollector { id: response }
            onStarted: write(JSON.stringify({
                revision: prefs.importPreview.revision, patch: { compactRows: true }
            }) + "\\n")
            onExited: code => {
                if (code !== 0 || JSON.parse(response.text).status !== "applied")
                    root.fail("external update failed: " + response.text);
                else
                    prefs.refresh();
            }
        }
        function fail(message) {
            console.error(message);
            Qt.exit(1);
        }
        Timer {
            id: workflow
            interval: 15
            repeat: true
            running: true
            property string step: "inspect"
            onTriggered: {
                if (!prefs.writable) return;
                switch (step) {
                case "inspect":
                    step = "review";
                    prefs.inspect(@IMPORT_URL@);
                    break;
                case "review":
                    if (!prefs.importPreview) return;
                    if (!prefs.importPreview.values.reduceMotion || prefs.importPreview.values.compactRows)
                        return root.fail("unexpected normalized import preview");
                    step = "apply";
                    root.importReview.open();
                    writer.running = true;
                    break;
                case "apply":
                    if (writer.running || !root.importReview.opened
                        || prefs.revision === prefs.importPreview.revision) return;
                    step = "verify";
                    root.importReview.standardButton(Dialog.Apply).clicked();
                    break;
                case "verify":
                    if (!prefs.values.compactRows || prefs.values.reduceMotion
                        || !prefs.draft?.reduceMotion || prefs.importPreview !== null
                        || !prefs.issue.includes("retry") || root.importReview.visible)
                        return root.fail("stale import did not preserve the newer settings for review");
                    console.log("STALE_IMPORT_REJECTED");
                    Qt.quit();
                    break;
                }
            }
        }
        Timer {
            interval: 4000
            running: true
            onTriggered: root.fail("import review stalled at " + workflow.step
                + " (preferences: " + prefs.status + ", " + prefs.issue + ", dialog: "
                + root.importReview.visible + "/" + root.importReview.opened + ")")
        }
    }
}
""".replace("@REVIEW@", review).replace("@IMPORT_URL@", json.dumps(imported.as_uri())))
            try:
                result = subprocess.run([QUICKSHELL, "--path", str(base / "shell.qml"), "--no-color"],
                                        env=isolated_qs_env(base), capture_output=True, text=True, timeout=8)
            except subprocess.TimeoutExpired as error:
                output = ((error.stdout or b"") + (error.stderr or b"")).decode(errors="replace")
                self.fail("Settings review timed out\n" + "\n".join(output.splitlines()[-12:]))
            output = result.stdout + result.stderr
            self.assertEqual(result.returncode, 0, output)
            self.assertIn("STALE_IMPORT_REJECTED", output)
            self.assertNotRegex(output, r"ReferenceError|TypeError|Binding loop")
            self.assertEqual(json.loads(saved.read_text())["ui"], {"reduceMotion": False, "compactRows": True})
            self.assertEqual((store / "last-good.json").read_text(), initial)
