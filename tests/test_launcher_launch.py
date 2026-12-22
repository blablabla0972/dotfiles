"""Execute the launch wrapper with real argv, cwd and failed service registration."""
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]
SOURCE = ROOT / 'config/quickshell/rice-shell/launcher/LaunchCommand.js'


@unittest.skipUnless(shutil.which('node'), 'node required')
class LauncherLaunchTests(unittest.TestCase):
    def context(self, app, home, terminal='kitty'):
        script = SOURCE.read_text().replace('.pragma library', '')
        script += '\nconsole.log(JSON.stringify(launchContext(' + ','.join(
            json.dumps(v) for v in (app, terminal, str(home))) + ')));'
        return json.loads(subprocess.check_output(['node', '-e', script], text=True))

    def test_service_launch_keeps_literal_arguments_and_working_directory(self):
        with tempfile.TemporaryDirectory() as tmp:
            base = Path(tmp)
            fake = base / 'systemd-run'
            fake.write_text('#!/bin/sh\nprintf "%s\\n" "$@" > service-args\n')
            fake.chmod(0o755)
            literal = 'spaces $(touch SHOULD_NOT_EXIST); `touch BAD`'
            ctx = self.context({'command': ['/bin/echo', literal],
                                'workingDirectory': tmp}, base)
            env = dict(os.environ, PATH=str(base) + ':' + os.environ['PATH'])
            subprocess.run(ctx['command'], cwd=ctx['workingDirectory'], env=env, check=True)
            args = (base / 'service-args').read_text().splitlines()
            self.assertEqual(args[-2:], ['/bin/echo', literal])
            self.assertIn('--working-directory=' + tmp, args)
            self.assertIn('--service-type=exec', args)
            self.assertIn('--property=ExitType=cgroup', args)
            self.assertFalse((base / 'SHOULD_NOT_EXIST').exists())
            self.assertFalse((base / 'BAD').exists())

    def test_failed_service_registration_falls_back_once(self):
        with tempfile.TemporaryDirectory() as tmp:
            base = Path(tmp)
            fake = base / 'systemd-run'
            fake.write_text('#!/bin/sh\nexit 1\n')
            fake.chmod(0o755)
            ctx = self.context({'command': ['/bin/printf', '%s', 'fallback once']}, base)
            env = dict(os.environ, PATH=str(base) + ':' + os.environ['PATH'])
            result = subprocess.run(ctx['command'], cwd=ctx['workingDirectory'],
                                    env=env, capture_output=True, text=True, check=True)
            self.assertEqual(result.stdout, 'fallback once')

    def test_service_timeout_never_retries_an_already_started_application(self):
        with tempfile.TemporaryDirectory() as tmp:
            base = Path(tmp)
            fake = base / 'systemd-run'
            fake.write_text('#!/bin/sh\nwhile [ "$#" -gt 0 ] && [ "$1" != -- ]; do shift; done\n'
                            'shift\n"$@"\nexit "$TIMEOUT_STATUS"\n')
            fake.chmod(0o755)
            ctx = self.context({'command': ['/bin/echo', 'started']}, base)
            for status in (124, 137):
                with self.subTest(status=status):
                    env = dict(os.environ, PATH=str(base) + ':' + os.environ['PATH'],
                               TIMEOUT_STATUS=str(status))
                    result = subprocess.run(ctx['command'], cwd=base, env=env,
                                            capture_output=True, text=True, timeout=3)
                    self.assertEqual(result.returncode, status)
                    self.assertEqual(result.stdout, 'started\n')

    def test_terminal_entries_are_wrapped_and_default_to_home(self):
        ctx = self.context({'command': ['btop', '--utf-force'], 'runInTerminal': True}, '/tmp')
        self.assertEqual(ctx['command'][-4:], ['kitty', '-e', 'btop', '--utf-force'])
        self.assertEqual(ctx['workingDirectory'], '/tmp')

    def test_missing_program_or_terminal_fails_without_a_service(self):
        with tempfile.TemporaryDirectory() as tmp:
            base = Path(tmp)
            fake = base / 'systemd-run'
            fake.write_text('#!/bin/sh\nexit 1\n')
            fake.chmod(0o755)
            env = dict(os.environ, PATH=str(base) + ':' + os.environ['PATH'])
            for entry in ({"command":["rice-missing-program"]}, {"command":["echo"], "runInTerminal":True}):
                context = self.context(entry, base, "rice-absent-terminal")
                result = subprocess.run(context["command"], cwd=base, env=env, capture_output=True, timeout=4)
                self.assertEqual(result.returncode, 127)

    def test_missing_terminal_child_is_not_recorded_as_a_successful_launch(self):
        with tempfile.TemporaryDirectory() as tmp:
            context = self.context({"command": ["rice-missing-terminal-program"], "runInTerminal": True},
                                   tmp, "/bin/true")
            result = subprocess.run(context["command"], cwd=tmp, capture_output=True, timeout=4)
            self.assertEqual(result.returncode, 127)

    def test_empty_command_cannot_launch(self):
        self.assertIsNone(self.context({'command': []}, '/tmp'))

    @unittest.skipUnless(shutil.which('systemd-run') and shutil.which('systemctl'),
                         'systemd user manager required')
    def test_real_service_preserves_dollar_variables_in_arguments(self):
        if subprocess.run(['systemctl', '--user', 'show-environment'],
                          capture_output=True).returncode:
            self.skipTest('systemd user manager unavailable')
        with tempfile.TemporaryDirectory() as tmp:
            base = Path(tmp)
            shim = base / 'systemd-run'
            shim.write_text('#!/bin/sh\nexec ' + shutil.which('systemd-run')
                            + ' --wait --pipe "$@"\n')
            shim.chmod(0o755)
            literal = '$HOME/${USER}'
            ctx = self.context({'command': ['/bin/printf', '%s', literal]}, base)
            env = dict(os.environ, PATH=str(base) + ':' + os.environ['PATH'])
            result = subprocess.run(ctx['command'], cwd=ctx['workingDirectory'],
                                    env=env, capture_output=True, text=True, timeout=8, check=True)
            self.assertEqual(result.stdout, literal)

    def test_repeated_activation_during_close_only_launches_once(self):
        source = (SOURCE.parent / 'Launcher.qml').read_text()
        functions = []
        for name in ('launchSelected', 'launchApp', 'dismiss'):
            body = re.search(r'    function ' + name + r'\([^)]*\): void \{.*?\n    \}',
                             source, re.S).group()
            functions.append(body.replace('): void', ')', 1))
        script = SOURCE.read_text().replace('.pragma library', '') + '''
const LaunchCommand = {launchContext};
const universalActions = {startApplication() { count++; dismiss(); }};
let visible = true, closing = false, closingSnapshot = null, count = 0, cancellations = 0;
const card = {showingPreview: false, status: "ready"}; let previewOpen = false;
const resultsBody = {page: "apps"}, appList = {currentIndex: 0};
const mode = "", store = null;
const selectedKey = "";
const selectedResult = {command:["kitty"], execute() {count++;}};
const filteredApps = [selectedResult];
const selectedIndex = 0;
const Quickshell = {env:() => "/tmp", execDetached:() => {count++;}};
function cancelConfirmation() { cancellations++; }
''' + '\n'.join(functions) + '''
launchSelected(); launchSelected();
console.log(JSON.stringify({count, closing, visible, cancellations, closingSnapshot}));
'''
        result = json.loads(subprocess.check_output(['node', '-e', script], text=True))
        self.assertEqual(result, {'count': 1, 'closing': True, 'visible': True, 'cancellations': 1,
                                  'closingSnapshot': {'page': 'apps', 'index': 0, 'status': 'ready'}})


@unittest.skipUnless(shutil.which('qs'), 'compatible Quickshell required')
class LauncherActionIdentityTests(unittest.TestCase):
    def test_multi_window_and_desktop_actions_keep_their_targets(self):
        with tempfile.TemporaryDirectory(prefix="launcher-action-identity-") as tmp:
            base = Path(tmp)
            (base / "launcher").mkdir()
            for name in ("UniversalActions.qml", "UniversalJob.qml", "UniversalSearch.js",
                         "LauncherSearch.js", "QuickActions.js"):
                shutil.copyfile(SOURCE.parent / name, base / "launcher" / name)
            (base / "settings").symlink_to(SOURCE.parent.parent / "settings")
            actions = base / "launcher/UniversalActions.qml"
            actions.write_text(actions.read_text().replace("import Quickshell.Hyprland\n", "")
                               .replace("Hyprland.", "launcher.compositor."))
            qml = base / "shell.qml"
            qml.write_text('''
import QtQuick
import Quickshell
import "./launcher"
import "./launcher/UniversalSearch.js" as Search
ShellRoot {
    Item {
        id: host
        property bool closing: false
        property var actionTarget: null
        property int actionRevision: 0
        property int session: 1
        property var store: null
        property var allApps: [app]
        property var app: ({id: "fixture", name: "Fixture", actions: [
            {id: "first", name: "Open a document"}, {id: "second", name: "Open a document"}]})
        property var compositor: ({usingLua: true, toplevels: {values: windows},
                                    dispatch: command => dispatched.push(command)})
        property var windows: [
            Search.result("windows", "0xab", "One", "Workspace 1", {address: "0xab", appId: "fixture", workspace: 1}),
            Search.result("windows", "0xcd", "Two", "Workspace 2", {address: "0xcd", appId: "fixture", workspace: 2})
        ]
        property var dispatched: []
        property string feedback: ""
        function dismiss() {}
        function isFavorite(app) { return false; }
        UniversalActions {
            id: palette
            launcher: host
            sources: QtObject {
                property var workspaces: [{id: 1, name: "One"}, {id: 2, name: "Two"}, {id: 3, name: "Three"}]
                function windowItems() { return host.windows; }
                function enabled(source) { return true; }
            }
        }
        Timer {
            interval: 40
            running: true
            onTriggered: {
                const entries = palette.entries(host.app);
                const ids = entries.map(row => row.id);
                if (new Set(ids).size !== ids.length) { console.error("duplicate action identity"); Qt.exit(3); return; }
                const choices = palette.windowChoices(host.app);
                if (choices.length !== 2 || new Set(choices.map(row => row.id)).size !== 2) { Qt.exit(4); return; }
                const moved = palette.workspaceActions(host.windows[1]).find(row => row.id.endsWith(":3"));
                moved.perform();
                palette.windowCommand("focus", "0xcd");
                palette.windowCommand("close", "0xcd");
                host.windows = host.windows.slice(0, 1);
                palette.windowCommand("close", "0xcd");
                if (host.dispatched.length !== 3 || host.dispatched.some(command => !command.includes("address:0xcd"))
                        || !host.dispatched[0].includes("workspace=3")
                        || !host.feedback.includes("available")) {
                    console.error("wrong window dispatch", JSON.stringify(host.dispatched), host.feedback);
                    Qt.exit(5);
                    return;
                }
                Qt.quit();
            }
        }
    }
}
''', encoding="utf-8")
            run = subprocess.run(["qs", "--no-color", "-p", str(qml)], text=True, capture_output=True,
                                 env=dict(os.environ, QT_QPA_PLATFORM="offscreen", QT_QUICK_BACKEND="software"),
                                 timeout=8)
            self.assertEqual(run.returncode, 0, (run.stdout + run.stderr)[-3500:])


if __name__ == '__main__':
    unittest.main()
