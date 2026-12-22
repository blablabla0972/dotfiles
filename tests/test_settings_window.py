"""Exercise the real Settings window without a compositor or live preferences."""
import os
import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path

from qml_fixture import ROOT, SHELL, isolated_qs_env


QUICKSHELL = os.environ.get("RICE_TEST_QUICKSHELL") or shutil.which("quickshell")


@unittest.skipUnless(QUICKSHELL, "Quickshell native runtime required")
class SettingsWindowTest(unittest.TestCase):
    def test_navigation_and_mode_previews(self):
        with tempfile.TemporaryDirectory(prefix="rice-settings-ui-") as tmp:
            base = Path(tmp)
            (base / "rice").symlink_to(SHELL, target_is_directory=True)
            palette = base / "config/rice/theme/neutral.json"
            palette.parent.mkdir(parents=True)
            shutil.copyfile(ROOT / "config/rice/theme/neutral.json", palette)
            wallpaper = base / "config/hypr/current_wallpaper"
            wallpaper.parent.mkdir(parents=True)
            wallpaper.write_bytes(b"P6\n1 1\n255\nabc")
            main = base / "shell.qml"
            main.write_text("""pragma ComponentBehavior: Bound
import QtQuick
import Quickshell
import "rice/settings"

ShellRoot {
    id: test
    readonly property bool wide: Quickshell.env("SIZE") === "wide"
    property int stage: 0
    property int layoutChecks: 0
    SettingsWindow {
        id: win
        Item { id: disabledControl; enabled: false }
        implicitWidth: test.wide ? 1120 : 560
        implicitHeight: test.wide ? 760 : 420
        Component.onCompleted: open("appearance", null)
    }
    function find(item, name) {
        if (item.objectName === name) return item;
        for (const child of item.children) {
            const match = find(child, name);
            if (match) return match;
        }
        return null;
    }
    function findToggle(item) {
        if (item && item.indicator && typeof item.checked === "boolean") return item;
        for (const child of item.children) {
            const match = findToggle(child);
            if (match) return match;
        }
        return null;
    }
    Timer {
        running: true; repeat: true; interval: 60
        onTriggered: {
            const page = test.find(win.contentItem, "settings-page");
            const search = test.find(win.contentItem, "settings-search");
            if (!page?.loaded) return;
            if (win.wide !== test.wide || !search.visible) return Qt.exit(10);
            switch (test.stage) {
            case 0: {
                const light = page.findItem("color-mode-light");
                if (!light?.wallpaper.toString()) return;
                const dark = page.findItem("color-mode-dark");
                if (!light || !dark || !dark.checked || light.checked) return Qt.exit(11);
                const reduceMotion = test.findToggle(page.findItem("reduce-motion"));
                const compactRows = test.findToggle(page.findItem("compact-rows"));
                if (!reduceMotion || !compactRows
                        || reduceMotion.width < reduceMotion.indicator.width
                        || compactRows.width < compactRows.indicator.width) return Qt.exit(22);
                const left = light.mapToItem(page, 0, 0).x;
                const right = dark.mapToItem(page, 0, 0).x;
                if (left < 0 || left + light.width > right || right + dark.width > page.width) return Qt.exit(12);
                light.click();
                break;
            }
            case 1:
                if (page.draftMode !== "light" || !page.findItem("color-mode-light").checked) return Qt.exit(13);
                const cancel = page.findItem("cancel-color-mode");
                if (cancel.mapToItem(win.contentItem, 0, cancel.height).y > win.contentItem.height) return Qt.exit(20);
                cancel.click();
                break;
            case 2:
                if (page.draftMode || !page.findItem("color-mode-dark").checked) return Qt.exit(14);
                search.forceActiveFocus();
                win.beforeSearch = disabledControl;
                win.endSearch();
                if (!page.heading.focus) return Qt.exit(23);
                search.text = "dynamic island";
                break;
            case 3:
                if (!win.showingResults || win.matchingRoutes[0]?.route !== "shell#dynamic-island") return Qt.exit(15);
                win.openSearchResult();
                break;
            case 4:
                if (search.text || !page.findItem("dynamic-island") || !page.heading.visible) return Qt.exit(16);
                const target = page.findItem("dynamic-island");
                const top = target.mapToItem(win.contentItem, 0, 0).y;
                // Loader.Ready can precede the first complete frame of the section.
                if (target.height <= 0 || top < 0 || top + Math.min(180, target.height) > win.contentItem.height) {
                    if (++test.layoutChecks < 10) return;
                    console.error("Section outside the viewport", top, target.height, page.height);
                    return Qt.exit(21);
                }
                win.back();
                break;
            case 5:
                if (win.route !== "appearance" || !page.heading.visible) return Qt.exit(17);
                if (!win.wide) win.showCategories();
                break;
            case 6:
                const category = test.find(win.contentItem, "nav-appearance");
                if (!category?.visible) return Qt.exit(18);
                if (category.Accessible.name !== win.page.label || !category.Accessible.selected)
                    return Qt.exit(24);
                Qt.quit();
            }
            test.stage++;
        }
    }
    Timer { running: true; interval: 6000; onTriggered: Qt.exit(19) }
}
""")
            for size in ("wide", "narrow"):
                with self.subTest(size=size):
                    env = dict(isolated_qs_env(base), SIZE=size)
                    result = subprocess.run([QUICKSHELL, "-p", main, "--no-color"], env=env,
                                            capture_output=True, text=True, timeout=10)
                    output = result.stdout + result.stderr
                    self.assertEqual(result.returncode, 0, output)
                    self.assertNotRegex(output, r"ReferenceError|TypeError|Binding loop|Unable to assign")
