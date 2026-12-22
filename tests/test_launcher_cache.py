"""Check the real QML launcher cache and preserve search/category results."""

import os
from pathlib import Path
import re
import shutil
import subprocess
import tempfile
import time
import unittest


class LauncherSearchTests(unittest.TestCase):
    @unittest.skipUnless(shutil.which("node"), "requires Node.js")
    def test_shortcuts_group_chords_and_hide_command_arguments(self):
        launcher = Path(__file__).resolve().parents[1] / "config/quickshell/rice-shell/launcher"
        universal = "\n".join(line for line in (launcher / "UniversalSearch.js").read_text().splitlines()
                              if not line.startswith((".pragma", ".import")))
        checks = r'''
const assert = require("node:assert/strict");
const Match = {textScorer};
const bind = {description: "Open terminal", modmask: 64, arg: "private"};
const rows = shortcutIndex([null, {...bind, key:"Return"}, {...bind, key:"T"}, {...bind, key:"T"},
    {...bind, key:"Q", description:""}, {...bind, key:"B", submap:"other"},
    {...bind, keycode:14, description:"Focus workspace 5"}, {...bind, key:"bracketright", description:"Next width"}]);
assert.equal(rows.length, 3);
assert.equal(filterActions(rows, "terminal")[0].comment, "Super+Enter  ·  Super+T");
assert.equal(filterActions(rows, "super+5")[0].route, "keyboard#shortcuts");
assert.equal(filterActions(rows, "Super+]")[0].name, "Next width");
assert.ok(!JSON.stringify(rows).includes("private"));
'''
        subprocess.run(["node", "-e", "\n".join(((launcher / "LauncherSearch.js").read_text(), universal, checks))],
                       check=True, timeout=5)

    @unittest.skipUnless(shutil.which("node"), "requires Node.js")
    def test_rank_vietnamese_queries_and_use_desktop_categories(self):
        search = (Path(__file__).resolve().parents[1]
                  / "config/quickshell/rice-shell/launcher/LauncherSearch.js")
        source = r'''
const assert = require("node:assert/strict");
const scoreText = (text, query, metadata) => textScorer(query)(text, metadata);
const searchApps = (...args) => searchRankedApps(...args).map(match => match.item);
assert.equal(scoreText("Google Chrome", "chrme"), 24);
assert.equal(scoreText("Google Chrome", "chroem"), 32);
assert.equal(scoreText("Ứng dụng dọn dẹp", "uddd"), 13);
assert.equal(scoreText("Name", "foo bar", ["foo", "bar"]), 80);
assert.equal(scoreText("Name", "x".repeat(200)), Infinity);
const apps = indexApps([
    { id: "note", name: "Ghi ch\u00fa", categories: ["Office"] },
    { id: "settings", name: "C\u00e0i \u0111\u1eb7t", categories: ["Settings"] },
    { id: "random", name: "Random", comment: "Cai dat network" },
    { id: "editor", name: "Image Editor", categories: ["Graphics"] },
    { id: "hidden", name: "cai dat", noDisplay: true }
]);
const ids = query => searchApps(apps, query).map(app => app.id);
assert.deepEqual(ids("CAI DAT"), ["settings", "random"]);
assert.deepEqual(ids("cdt"), ["settings"]);
assert.deepEqual(ids("ghi chu"), ["note"]);
assert.deepEqual(ids("garbage"), []);
assert.equal(matchesCategory(apps[2].app, "Internet"), false);
assert.equal(matchesCategory(apps[3].app, "Development"), false);
assert.equal(matchesCategory(apps[3].app, "Multimedia"), true);
const tieIds = Array.from({length: 45}, (_, i) => "app-" + String(i).padStart(2, "0"));
const tied = indexApps(tieIds.slice().reverse().map(id => ({id, name: "Notes"})));
assert.deepEqual(searchApps(tied, "notes").map(app => app.id), tieIds.slice(0, 40));
const browsers = indexApps([
    {id: "ice", name: "Firefox ESR"}, {id: "ff", name: "Firefox"},
    {id: "code", name: "Visual Studio Code"}, {id: "coc", name: "C\u1ed1c C\u1ed1c"}
]);
assert.equal(searchApps(browsers, "firefox", ["ice"], ["ice"], {ice: 100})[0].id, "ff");
assert.equal(searchApps(browsers, "fire fox")[0].id, "ff");
assert.equal(searchApps(browsers, "firifox")[0].id, "ff");
assert.equal(searchApps(browsers, "vscd")[0].id, "code");
assert.equal(searchApps(browsers, "coc coc")[0].id, "coc");
'''
        result = subprocess.run(["node", "-e", search.read_text() + source],
                                capture_output=True, text=True, timeout=5)
        self.assertEqual(result.returncode, 0, result.stderr)

    @unittest.skipUnless(shutil.which("node"), "requires Node.js")
    def test_exact_cross_source_match_beats_a_frequently_used_app_prefix(self):
        launcher = Path(__file__).resolve().parents[1] / "config/quickshell/rice-shell/launcher"
        matching = (launcher / "LauncherSearch.js").read_text()
        universal = "\n".join(line for line in (launcher / "UniversalSearch.js").read_text().splitlines()
                              if not line.startswith((".pragma", ".import")))
        assertions = r'''
const Match = {normalize};
const app = {id: "writer", name: "Ghi chú nhanh"};
const file = result("files", "notes", "Ghi chú", "", {path: "/fixture/notes"});
const folder = result("folders", "notes-folder", "Ghi chú công việc", "");
const matches = [
    ...searchRankedApps(indexApps([app]), "ghi chu", ["writer"], ["writer"], {writer: 100}),
    {item: file, score: 1},
    {item: folder, score: 3}
];
require("node:assert/strict").deepEqual(merge(matches, "", "ghi chu").map(item => item.id),
    ["files:notes", "writer", "folders:notes-folder"]);
'''
        result = subprocess.run(["node", "-e", "\n".join((matching, universal, assertions))],
                                text=True, capture_output=True, timeout=5)
        self.assertEqual(result.returncode, 0, result.stderr)


@unittest.skipUnless(shutil.which("qs"), "compatible Quickshell required")
class LauncherWorkerRevisionTests(unittest.TestCase):
    def test_response_from_an_earlier_identical_query_is_discarded(self):
        launcher = Path(__file__).resolve().parents[1] / "config/quickshell/rice-shell/launcher"
        with tempfile.TemporaryDirectory(prefix="launcher-request-revision-") as directory:
            root = Path(directory)
            (root / "launcher").mkdir()
            shutil.copyfile(launcher / "UniversalJob.qml", root / "launcher/UniversalJob.qml")
            (root / "launcher/universal_search.py").write_text(
                "import json, sys, time\n"
                "for serial, line in enumerate(sys.stdin, 1):\n"
                "    time.sleep(.035)\n"
                "    print(json.dumps({'serial': serial}), flush=True)\n")
            qml = root / "shell.qml"
            qml.write_text('''
import QtQuick
import Quickshell
import "./launcher"
ShellRoot {
    UniversalJob {
        id: job
        request: ({query: "same"})
        warm: true
        property bool replaced: false
        onSentChanged: if (sent && !replaced) {
            replaced = true;
            Qt.callLater(() => {
                job.request = {query: "different"};
                job.request = {query: "same"};
            });
        }
        onResultChanged: if (result.serial) {
            console.log("Worker revision", result.serial);
            Qt.exit(result.serial === 2 ? 0 : 3);
        }
    }
    Timer { interval: 3000; running: true; onTriggered: Qt.exit(4) }
}
''')
            result = subprocess.run(["qs", "--no-color", "-p", str(qml)], capture_output=True, text=True,
                                    env=dict(os.environ, QT_QPA_PLATFORM="offscreen"), timeout=8)
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
            self.assertIn("Worker revision 2", result.stdout + result.stderr)


@unittest.skipUnless(shutil.which("qs") and os.environ.get("WAYLAND_DISPLAY"),
                     "requires Quickshell and a live Wayland session")
class LauncherCacheTests(unittest.TestCase):
    def test_failed_and_stale_launch_preserve_current_query_and_history(self):
        launcher = Path(__file__).resolve().parents[1] / "config/quickshell/rice-shell/launcher"
        with tempfile.TemporaryDirectory() as tmp:
            base = Path(tmp)
            for name in ("launcher", "theme", "settings", "services"):
                (base / name).symlink_to(launcher.parent / name, target_is_directory=True)
            (base / "systemd-run").write_text("#!/bin/sh\nsleep .15\nexit 124\n")
            (base / "systemd-run").chmod(0o755)
            qml = base / "check.qml"
            qml.write_text("""
import QtQuick
import Quickshell
import "launcher"
ShellRoot {
    LauncherStore { id: state }
    Launcher { id: panel; targetScreen: Quickshell.screens[0]; store: state; reduceMotion: true }
    Timer {
        interval: 25; repeat: true; running: true
        property int phase: 0
        property int waitTicks: 0
        onTriggered: {
            if (!state.ready) return;
            if (phase === 0) {
                panel.toggle();
                panel.searchText = "Tiếng Việt";
                panel.launchApp({id:"missing", command:["nonexistent-rice-probe"], execute() {}});
                // A late window match can change selection without changing the query.
                panel.selectedKey = "windows:fixture";
                panel.syncSelection();
                phase++;
                return;
            }
            if (panel.closing || !panel.visible || state.recents.length) { Qt.exit(3); return; }
            if (phase === 1 && panel.feedback.includes("Could not launch")) {
                if (panel.searchText !== "Tiếng Việt") { Qt.exit(4); return; }
                panel.executeCommand("true");
                phase++;
            } else if (phase === 2 && panel.feedback.includes("Could not start the terminal")) {
                panel.launchApp({id:"slow", command:["/bin/true"], execute() {}});
                panel.searchText = "updated query";
                panel.feedback = "updated feedback";
                phase++;
            } else if (phase === 3 && ++waitTicks >= 24) {
                if (panel.feedback !== "updated feedback" || panel.searchText !== "updated query") { Qt.exit(7); return; }
                waitTicks = 0;
                panel.launchApp({id:"late", command:["/bin/true"], execute() {}});
                panel.dismiss();
                panel.toggle();
                panel.searchText = "new query";
                panel.feedback = "new session";
                phase++;
            } else if (phase === 4 && ++waitTicks >= 24) {
                if (panel.feedback !== "new session" || panel.searchText !== "new query") { Qt.exit(5); return; }
                console.log("LAUNCH_FAILURE_OK");
                Qt.quit();
            }
        }
    }
    Timer { interval: 4000; running: true; onTriggered: { console.error(panel.feedback); Qt.exit(6); } }
}
""")
            env = dict(os.environ, XDG_STATE_HOME=tmp, XDG_DATA_HOME=tmp, XDG_DATA_DIRS=tmp,
                       TERMINAL="nonexistent-rice-terminal", PATH=tmp + ":" + os.environ["PATH"])
            run = subprocess.run(["qs", "--no-color", "-p", str(qml)], env=env,
                                 capture_output=True, text=True, timeout=8)
            output = run.stdout + run.stderr
            self.assertEqual(run.returncode, 0, output[-2400:])
            self.assertIn("LAUNCH_FAILURE_OK", output)

    def test_reused_rows_never_overlap_when_files_arrive_late(self):
        launcher = Path(__file__).resolve().parents[1] / "config/quickshell/rice-shell/launcher"
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            shutil.copytree(launcher, root / "launcher")
            for component in ("theme", "settings", "services"):
                (root / component).symlink_to(launcher.parent / component, target_is_directory=True)
            path = root / "launcher/Launcher.qml"
            source = path.read_text().replace("PanelWindow {", "Window {", 1).replace("import Quickshell.Wayland\n", "")
            source = re.sub(r"(?m)^    (required property ShellScreen targetScreen|screen: targetScreen|"
                            r"exclusiveZone:.*|WlrLayershell\..*)\n", "", source)
            source = re.sub(r"    (anchors|mask: Region) \{.*?\n    \}\n", "", source, count=2, flags=re.S)
            source = source.replace("id: launcherWindow\n", """id: launcherWindow
    width: 900
    height: 720
    property alias testRows: sources.queryRows
    property alias testList: appList
    readonly property var testLocalMatches: sources.localMatches
""")
            path.write_text(source)
            path = root / "launcher/UniversalSources.qml"
            path.write_text(path.read_text().replace("readonly property var queryRows: searchJob.result.rows || []",
                                                     "property var queryRows: []")
                            .replace("request: root.remoteRequest", "request: null"))
            path = root / "check.qml"
            path.write_text('''
import QtQuick
import Quickshell
import "./launcher"
import "./launcher/LauncherSearch.js" as Match
ShellRoot {
    Launcher {
        id: launcher
        reduceMotion: true
        store: ({favorites: [], recents: [], disabledSources: {windows: true, workspaces: true}})
        sharedIndex: Match.indexApps(Array.from({length: 25}, (_, i) => ({
            id: "app" + i, name: "Search App " + i, comment: "Edit faces and surfaces"
        })))
    }
    Timer {
        interval: 30; repeat: true; running: true
        property int tick: 0
        property var localMatches
        onTriggered: {
            const list = launcher.testList;
            const rows = list.contentItem.children.filter(row => ("result" in row) && row.visible
                && row.y + row.height > list.contentY + 1 && row.y < list.contentY + list.height - 1)
                .sort((a, b) => a.y - b.y);
            const invalid = rows.some((row, i) => row.index < 0 || row.text !== launcher.filteredApps[row.index]?.name
                || (i > 0 && row.y < rows[i-1].y + rows[i-1].height - 0.01));
            if (invalid || (tick % 4 === 3 && !rows.some(row => row.result.kind === "files"))) {
                console.error("Invalid result rows at phase", tick);
                Qt.exit(1);
                return;
            }
            switch (tick++ % 4) {
            case 0:
                if (!launcher.visible) launcher.toggle();
                launcher.searchText = "fac";
                launcher.testRows = [];
                break;
            case 1: launcher.searchText = "face"; break;
            case 2:
                localMatches = launcher.testLocalMatches;
                launcher.testRows = Array.from({length: 10}, (_, i) => ({
                    kind: "files", name: "face " + i + ".txt", path: "/fixture/" + i
                }));
                break;
            case 3:
                if (localMatches !== launcher.testLocalMatches) {
                    console.error("Delayed file results invalidated local matches");
                    Qt.exit(1);
                }
                break;
            }
            if (tick === 40) Qt.quit();
        }
    }
}
''')
            result = subprocess.run(["qs", "--no-color", "-p", str(path)], capture_output=True, text=True, timeout=10,
                                    env={**os.environ, "QT_QPA_PLATFORM": "offscreen", "QT_QUICK_BACKEND": "software"})
            output = result.stdout + result.stderr
            self.assertEqual(result.returncode, 0, output[-2400:])
            self.assertNotIn("TypeError", output)

    def test_cache_and_search_results(self):
        launcher = (Path(__file__).resolve().parents[1]
                    / "config/quickshell/rice-shell/launcher")
        source = '''
import QtQuick
import Quickshell
import "./launcher"
ShellRoot {
    LauncherStore { id: testStore }
    Timer {
        id: awaitLaunch
        interval: 25; repeat: true
        property int attempts: 0
        onTriggered: {
            if (testStore.recents[0] === "local-settings") Qt.quit();
            else if (++attempts > 100) {
                console.error("LAUNCHER_FAIL start acknowledgment missing: " + launcher.feedback);
                Qt.exit(1);
            }
        }
    }
    Launcher { id: launcher; targetScreen: Quickshell.screens[0]; store: testStore }
    Timer {
        interval: 150; running: true
        onTriggered: {
            var errors = [];
            launcher.toggle();
            const first = launcher.zeroStateApps;
            if (first !== launcher.zeroStateApps) errors.push("zero-state cache miss");
            launcher.searchText = "rnote";
            launcher.searchText = "";
            if (first !== launcher.zeroStateApps) errors.push("typing invalidated zero state");
            testStore.recordLaunch("local-other");
            if (launcher.filteredApps[0]?.id !== "local-other") errors.push("recent app priority");
            testStore.toggleFavorite("local-settings");
            if (launcher.filteredApps[0]?.id !== "local-settings") errors.push("favorite priority");
            launcher.searchText = "cai dat";
            if (launcher.filteredApps.filter(app => !app.universal).map(app => app.id).join() !== "local-settings,local-other")
                errors.push("native search ranking");
            launcher.selectedCategory = "Settings";
            if (launcher.filteredApps.map(app => app.id).join() !== "local-settings")
                errors.push("native category filter");
            launcher.searchText = "cdt";
            if (launcher.filteredApps.map(app => app.id).join() !== "local-settings")
                errors.push("native fuzzy matching");
            launcher.openContext(launcher.filteredApps[0]);
            const actionIndex = launcher.filteredApps.findIndex(item => item.name === "Test desktop action");
            if (actionIndex < 0) {
                errors.push("missing desktop action");
            } else {
                launcher.selectedIndex = actionIndex;
                launcher.launchSelected();
            }
            launcher.closeContext();
            launcher.searchText = "unmatched-xyz";
            if (launcher.filteredApps.length) errors.push("unexpected result");
            launcher.searchText = "> echo test";
            if (launcher.filteredApps.length !== 1 || launcher.filteredApps[0].kind !== "command"
                || launcher.filteredApps[0].command !== "echo test") errors.push("command mode");
            console.log(errors.length ? "LAUNCHER_FAIL " + errors.join("; ") : "LAUNCHER_PASS");
            awaitLaunch.start();
        }
    }
}
'''
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            (root / "launcher").symlink_to(launcher, target_is_directory=True)
            for component in ("theme", "settings", "services"):
                (root / component).symlink_to(launcher.parent / component, target_is_directory=True)
            path = root / "check.qml"
            path.write_text(source)
            desktop = root / "applications"
            desktop.mkdir()
            marker = root / "desktop-action-activated"
            for app, name, description, categories in (
                ("local-settings", "Cài đặt", "", "Settings"),
                ("local-other", "Other", "Cai dat", "Network"),
            ):
                (desktop / (app + ".desktop")).write_text(
                    f"[Desktop Entry]\nType=Application\nName={name}\n"
                    f"Comment={description}\nExec=true\nCategories={categories};\n"
                    + (f"Actions=Probe;\n\n[Desktop Action Probe]\nName=Test desktop action\n"
                       f"Exec=/usr/bin/touch {marker}\n" if app == "local-settings" else ""),
                    encoding="utf-8",
                )
            result = subprocess.run(["qs", "--no-color", "-p", str(path)],
                                    capture_output=True, text=True, timeout=15,
                                    env={**os.environ, "XDG_DATA_HOME": directory,
                                         "XDG_DATA_DIRS": directory, "XDG_STATE_HOME": directory})
            for _ in range(20):
                if marker.exists():
                    break
                time.sleep(0.05)
            action_launched = marker.exists()
        output = result.stdout + result.stderr
        self.assertEqual(result.returncode, 0, output[-3000:])
        self.assertIn("LAUNCHER_PASS", output, output[-3000:])
        self.assertNotIn("LAUNCHER_FAIL", output)
        self.assertTrue(action_launched, output[-3000:])


if __name__ == "__main__":
    unittest.main()
