"""Exercise theme transactions with desktop IPC replaced at the command boundary."""
import contextlib
import configparser
import hashlib
import importlib.util
import io
import json
import os
import subprocess
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch


SCRIPT = Path(__file__).resolve().parents[1] / 'config/hypr/scripts/generate-theme.py'
spec = importlib.util.spec_from_file_location('theme_sync', SCRIPT)
theme = importlib.util.module_from_spec(spec)
spec.loader.exec_module(theme)


class ThemeSyncTest(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        root = Path(self.temp.name)
        self.config, self.state, self.runtime = root / 'config', root / 'state', root / 'runtime'
        self.runtime.mkdir()
        self.wallpaper = root / 'wallpaper.png'
        self.wallpaper.write_bytes(b'image fixture')
        self.outputs = [self.config / p for p in ('hypr/colors.conf', 'micro/colorschemes/adaptive.micro',
                        'rice/theme/matugen.json', 'alacritty/themes/rice.toml')]
        for p in self.outputs:
            p.parent.mkdir(parents=True, exist_ok=True)
            p.write_text('dark')
        for icon in ('Papirus', 'Papirus-Dark'):
            (root / 'data/icons' / icon).mkdir(parents=True, exist_ok=True)
        (self.config / 'hypr/current_wallpaper').symlink_to(self.wallpaper)
        self.settings = self.state / 'noctalia/settings.toml'
        self.settings.parent.mkdir(parents=True)
        self.settings.write_text('mode = "light"\n')
        self.selected = str(self.wallpaper)
        self.mode = 'light'
        self.fail_templates = False
        self.backend_changes = []
        self.addCleanup(patch.stopall)
        patch.dict(os.environ, {'XDG_CONFIG_HOME': str(self.config), 'XDG_STATE_HOME': str(self.state),
                                'XDG_DATA_HOME': str(root / 'data'),
                                'XDG_RUNTIME_DIR': str(self.runtime),
                                'NOCTALIA_WALLPAPER_PATH': str(self.wallpaper),
                                'HYPRLAND_INSTANCE_SIGNATURE': 'test-instance'}).start()
        patch.object(theme, 'command', side_effect=self.command).start()
        patch.object(theme, 'palette_for', side_effect=self.palette_for).start()
        # This fixture models generated palette files as mode strings; the real
        # token derivation/transaction boundary is covered in test_adaptive_transaction.
        patch.object(theme, 'stage_adaptive_theme', side_effect=lambda w, c, mode: (
            json.dumps({'mode': mode}).encode(), hashlib.sha256(mode.encode()).hexdigest())).start()

    def command(self, argv):
        if argv[0] in ('swww', 'awww', 'magick'):
            self.backend_changes.append(argv)
            raise AssertionError('Mode sync must not change wallpaper or thumbnail')
        if argv[0] == 'gsettings': return "'prefer-light'"
        if argv[0] == 'hyprctl': return ''
        raise AssertionError(f'Unexpected external command: {argv}')

    def palette_for(self, wallpaper, config, **kwargs):
        for p in self.outputs: theme.atomic_write(p, self.mode.encode())
        if self.fail_templates: raise RuntimeError("injected render failure")
        return {}, {'theme': {'source': 'wallpaper', 'matugen_palette': 'matugen'}}, [], True, self.mode


    def run_mode_event(self):
        # Missing CLI support must fail as a result, not as a test import error.
        with patch('sys.argv', [str(SCRIPT), '--theme-mode-changed']), contextlib.redirect_stderr(io.StringIO()):
            try: return theme.main()
            except SystemExit as e: return e.code

    def test_mode_event_updates_outputs_and_preserves_wallpaper(self):
        self.assertEqual(self.run_mode_event(), 0)
        self.assertEqual([p.read_text() for p in self.outputs], ['light'] * len(self.outputs))
        self.assertEqual((self.config / 'hypr/current_wallpaper').resolve(), self.wallpaper)
        self.assertEqual(self.backend_changes, [])







    def test_repeated_mode_switches_leave_the_latest_palette(self):
        for mode in ['light', 'dark', 'light']:
            self.mode = mode
            self.assertEqual(self.run_mode_event(), 0)
            self.assertEqual([p.read_text() for p in self.outputs], [mode] * len(self.outputs))

    def test_mode_event_updates_gtk_preferences_without_losing_user_settings(self):
        gtk3 = self.config / 'gtk-3.0/settings.ini'
        gtk3.parent.mkdir()
        gtk3.write_text('[Settings]\ngtk-theme-name=adw-gtk3-dark\ngtk-application-prefer-dark-theme=1\ngtk-cursor-theme-size=24\n')
        (self.config / 'gtk-4.0').mkdir()
        self.assertEqual(self.run_mode_event(), 0)
        ini = configparser.ConfigParser()
        ini.read(gtk3)
        self.assertEqual(ini['Settings']['gtk-application-prefer-dark-theme'], '0')
        self.assertEqual(ini['Settings']['gtk-theme-name'], 'adw-gtk3')
        self.assertEqual(ini['Settings']['gtk-cursor-theme-size'], '24')
        ini.read(self.config / 'gtk-4.0/settings.ini')
        self.assertEqual(ini['Settings']['gtk-icon-theme-name'], 'Papirus')

    def test_toolkit_sync_preserves_leaf_symlinks_and_updates_their_targets(self):
        for app in ('gtk-3.0', 'qt5ct'):
            with self.subTest(app=app):
                folder = self.config / app
                folder.mkdir()
                target = folder / 'user-settings.ini'
                section = 'Settings' if app.startswith('gtk') else 'Appearance'
                target.write_text(f'[{section}]\nuser-setting=keep\n')
                target.chmod(0o640)
                link = folder / ('settings.ini' if app.startswith('gtk') else 'qt5ct.conf')
                link.symlink_to(target.name)
                theme.sync_toolkit_settings(self.config, 'light')
                self.assertTrue(link.is_symlink())
                self.assertEqual(os.readlink(link), target.name)
                ini = configparser.ConfigParser()
                ini.read(target)
                self.assertEqual(ini[section]['user-setting'], 'keep')
                self.assertEqual(ini[section]['gtk-icon-theme-name' if app.startswith('gtk') else 'icon_theme'], 'Papirus')
                self.assertEqual(target.stat().st_mode & 0o777, 0o640)


    def test_failed_event_removes_a_new_micro_colorscheme(self):
        micro = self.config / 'micro/colorschemes/adaptive.micro'
        micro.unlink()
        self.fail_templates = True
        self.assertEqual(self.run_mode_event(), 1)
        self.assertFalse(micro.exists())

    def test_event_rollback_reloads_restored_compositor_and_preserves_failure(self):
        for recovery_error in (None, 'reload', 'configerrors'):
            with self.subTest(recovery_error=recovery_error):
                loaded, checks = ['dark'], []
                failure = RuntimeError('original compositor failure')

                def command(argv):
                    if argv[:2] == ['hyprctl', 'reload']:
                        loaded.append(self.outputs[0].read_text())
                        if len(loaded) == 3 and recovery_error == 'reload':
                            raise OSError('recovery reload failed')
                    if argv[:2] == ['hyprctl', 'configerrors']:
                        checks.append(loaded[-1])
                        if len(checks) == 1:
                            raise failure
                        return 'recovery configerrors failed' if recovery_error == 'configerrors' else ''
                    return self.command(argv)

                diagnostics = io.StringIO()
                with patch.object(theme, 'command', side_effect=command), \
                     patch.object(theme.subprocess, 'Popen') as restart, \
                     contextlib.redirect_stderr(diagnostics):
                    with self.assertRaises(RuntimeError) as caught:
                        theme.wallpaper_changed(self.config, self.state, self.runtime, mode_changed=True)
                self.assertIs(caught.exception, failure)
                self.assertEqual(loaded, ['dark', 'light', 'dark'])
                self.assertEqual(checks, ['light'] if recovery_error == 'reload' else ['light', 'dark'])
                self.assertEqual([p.read_text() for p in self.outputs], ['dark'] * len(self.outputs))
                restart.assert_not_called()
                if recovery_error:
                    self.assertIn(f'recovery {recovery_error} failed', diagnostics.getvalue())
                    pending = self.state / 'desktop-wallpaper/pending.json'
                    self.assertTrue(pending.exists())
                    # Finish this failed reload with the healthy mock before the
                    # next independent failure injection.
                    theme.Snapshot.recover_pending(self.config, self.state)
                    self.assertFalse(pending.exists())
                    self.assertEqual([p.read_text() for p in self.outputs], ['dark'] * len(self.outputs))

    def test_event_rollback_without_compositor_session_does_not_reload(self):
        self.fail_templates = True
        with patch.dict(os.environ), patch.object(theme, 'command', side_effect=self.command) as command, patch('shutil.which', return_value=None):
            os.environ.pop('HYPRLAND_INSTANCE_SIGNATURE', None)
            with self.assertRaisesRegex(RuntimeError, 'injected render failure'):
                theme.wallpaper_changed(self.config, self.state, self.runtime, mode_changed=True)
        self.assertFalse(any(call.args[0][0] == 'hyprctl' for call in command.call_args_list))
        self.assertEqual([p.read_text() for p in self.outputs], ['dark'] * len(self.outputs))




    def test_missing_wallpaper_does_not_write_theme_files(self):
        self.wallpaper.unlink()
        self.assertEqual(self.run_mode_event(), 1)
        self.assertEqual([p.read_text() for p in self.outputs], ['dark'] * len(self.outputs))


    def test_snapshot_retention_prunes_old_directories(self):
        root = self.state / 'desktop-wallpaper/backups'
        root.mkdir(parents=True, exist_ok=True)
        # Create 20 mock backup directories
        created = []
        for i in range(20):
            d = root / f'20260101-0000{i:02d}-test'
            d.mkdir()
            # Stagger mtimes
            os.utime(d, (1000 + i * 10, 1000 + i * 10))
            created.append(d)

        # Creating a snapshot should prune older directories beyond 15
        dummy_file = self.config / 'test_file'
        dummy_file.write_text('content')
        snap = theme.Snapshot([dummy_file], self.state)
        remaining = list(root.iterdir())
        self.assertLessEqual(len(remaining), 16)
        # Oldest directory should have been pruned
        self.assertFalse(created[0].exists())


    def test_theme_mode_changed_without_noctalia(self):
        with patch.dict(os.environ, {'NOCTALIA_WALLPAPER_PATH': ''}, clear=False), \
             patch('shutil.which', side_effect=lambda cmd: None if cmd == 'noctalia' else '/usr/bin/' + cmd), \
             patch('sys.argv', [str(SCRIPT), '--theme-mode-changed', '--mode', 'light', '--backend', 'quickshell']), \
             contextlib.redirect_stderr(io.StringIO()):
            try:
                code = theme.main()
            except SystemExit as e:
                code = e.code
            self.assertEqual(code, 0)
            self.assertEqual((self.config / 'hypr/current_wallpaper').resolve(), self.wallpaper)
            self.assertEqual(self.backend_changes, [])


if __name__ == '__main__':
    unittest.main()
