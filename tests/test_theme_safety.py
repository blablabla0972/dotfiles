"""Exercise Matugen isolation and rollback with real rendering in a temporary HOME."""
import contextlib
import hashlib
import importlib.util
import io
import json
import os
from pathlib import Path
import shlex
import shutil
import subprocess
import tempfile
import unittest
from unittest.mock import patch


ROOT = Path(__file__).resolve().parents[1]
SCRIPT = ROOT / 'config/hypr/scripts/generate-theme.py'
spec = importlib.util.spec_from_file_location('theme_safety', SCRIPT)
theme = importlib.util.module_from_spec(spec)
spec.loader.exec_module(theme)


class TransitionFpsTest(unittest.TestCase):
    def test_uses_highest_active_refresh_and_handles_unavailable_ipc(self):
        cases = [
            ([{'refreshRate': 59.94}], 60),
            ([{'refreshRate': 60}, {'refreshRate': 143.97}], 144),
            ([{'refreshRate': 359.98}], 360),
            ([{'refreshRate': 60}, {'refreshRate': 240, 'disabled': True}], 60),
            ([{'refreshRate': 60}, {'refreshRate': 240, 'dpmsStatus': False}], 60),
            ([{'refreshRate': None}, {'refreshRate': 165}], 165),
            ([{'refreshRate': float('inf')}, {'refreshRate': -1}], 60),
            ([{'refreshRate': 100000}], 65535),
            ([], 60), ({'error': 'unavailable'}, 60),
        ]
        for monitors, expected in cases:
            with self.subTest(monitors=monitors), patch.object(theme, 'command', return_value=json.dumps(monitors)):
                self.assertEqual(theme.transition_fps(), expected)
        for error in (RuntimeError('IPC unavailable'), FileNotFoundError(), subprocess.TimeoutExpired('hyprctl', 2)):
            with self.subTest(error=error), patch.object(theme, 'command', side_effect=error):
                self.assertEqual(theme.transition_fps(), 60)
        with patch.object(theme, 'command', return_value='invalid JSON'):
            self.assertEqual(theme.transition_fps(), 60)




class SnapshotSafetyTest(unittest.TestCase):
    def test_publish_preserves_file_edited_after_revision_check(self):
        with tempfile.TemporaryDirectory() as directory, patch.object(theme.shutil, 'which', return_value=None):
            root = Path(directory)
            path = root / 'theme.conf'
            path.write_bytes(b'original')
            snapshot = theme.Snapshot([path], root / 'state', track_writes=True)
            exchange = theme.exchange
            updated = False

            def race(first, second):
                nonlocal updated
                if not updated:
                    second.write_bytes(b'external edit')
                    updated = True
                exchange(first, second)

            with snapshot.publishing(), patch.object(theme, 'exchange', side_effect=race):
                with self.assertRaisesRegex(RuntimeError, 'Changed by another process'):
                    theme.atomic_write(path, b'replacement')
            with self.assertRaisesRegex(RuntimeError, 'Changed by another process'):
                snapshot.restore()
            self.assertEqual(path.read_bytes(), b'external edit')

    def test_cache_retention_keeps_recent_owned_entries_and_unrelated_files(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            paths = [root / f'{number:064x}.json' for number in range(8)]
            for number, path in enumerate(paths, start=1):
                path.write_text('{}')
                os.utime(path, (number, number))
            unrelated = root / 'notes.json'
            unrelated.write_text('keep')
            link = root / f'{10:064x}.json'
            link.symlink_to(unrelated)
            theme.cache_retention().prune(root, 3)
            self.assertEqual(set(root.iterdir()), {*paths[-3:], unrelated, link})
            self.assertEqual(unrelated.read_text(), 'keep')

    def test_restore_keeps_recovering_files_and_appearance_after_a_path_failure(self):
        with tempfile.TemporaryDirectory() as directory, patch.object(theme.shutil, 'which', return_value='gsettings'), \
                patch.object(theme, 'command', return_value="'prefer-dark'") as command:
            root = Path(directory)
            blocked, valid = root / 'blocked.conf', root / 'valid.conf'
            valid.write_bytes(b'ORIGINAL')
            snap = theme.Snapshot([blocked, valid], root / 'state')
            blocked.mkdir()
            valid.write_bytes(b'CHANGED')

            with self.assertRaisesRegex(RuntimeError, 'blocked.conf'):
                snap.restore()

            self.assertTrue(blocked.is_dir())
            self.assertEqual(valid.read_bytes(), b'ORIGINAL')
            self.assertEqual([call.args[0][3] for call in command.call_args_list if call.args[0][1] == 'set'],
                             ['gtk-theme', 'color-scheme', 'icon-theme'])

    def test_restore_preserves_symlink_and_target_contents_and_mode(self):
        with tempfile.TemporaryDirectory() as directory, patch.object(theme.shutil, 'which', return_value=None):
            root = Path(directory)
            target = root / 'original.conf'
            target.write_bytes(b'ORIGINAL')
            target.chmod(0o640)
            link = root / 'theme.conf'
            link.symlink_to(target.name)
            snap = theme.Snapshot([link], root / 'state')
            link.write_bytes(b'CHANGED THROUGH LINK')
            target.chmod(0o600)
            link.unlink()
            link.write_bytes(b'REPLACED LINK')
            snap.restore()
            self.assertTrue(link.is_symlink())
            self.assertEqual(os.readlink(link), target.name)
            self.assertEqual(target.read_bytes(), b'ORIGINAL')
            self.assertEqual(target.stat().st_mode & 0o777, 0o640)

    def test_restore_removes_new_referent_of_a_preexisting_dangling_link(self):
        with tempfile.TemporaryDirectory() as directory, patch.object(theme.shutil, 'which', return_value=None):
            root = Path(directory)
            target = root / 'missing.conf'
            link = root / 'theme.conf'
            link.symlink_to(target.name)
            snap = theme.Snapshot([link], root / 'state')
            link.write_bytes(b'NEW CONTENT')
            snap.restore()
            self.assertTrue(link.is_symlink())
            self.assertFalse(target.exists())


@unittest.skipUnless(all(shutil.which(name) for name in ('matugen', 'magick')),
                     'Real Matugen and ImageMagick are required')
class MatugenSafetyTest(unittest.TestCase):
    outputs = ('hypr/colors.conf', 'rice/theme/matugen.json', 'micro/colorschemes/adaptive.micro')

    def setUp(self):
        temporary = tempfile.TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        self.root = Path(temporary.name) / 'space "Ảnh"'
        self.home = self.root / 'home'
        self.home_config = self.home / '.config'
        self.config = self.root / 'xdg-config'
        for config in (self.home_config, self.config):
            shutil.copytree(ROOT / 'config/matugen', config / 'matugen')
        self.image = self.root / 'wallpaper.png'
        subprocess.run(['magick', '-size', '8x8', 'gradient:#14263e-#77a6ca', str(self.image)],
                       check=True, capture_output=True)
        env = dict(os.environ, HOME=str(self.home), XDG_CONFIG_HOME=str(self.config),
                   XDG_CACHE_HOME=str(self.root / 'cache'),
                   XDG_STATE_HOME=str(self.root / 'state'), XDG_DATA_HOME=str(self.root / 'data'),
                   XDG_RUNTIME_DIR=str(self.root / 'runtime'),
                   THEME_BACKEND='quickshell')
        for key in ('HYPRLAND_INSTANCE_SIGNATURE', 'WAYLAND_DISPLAY', 'DBUS_SESSION_BUS_ADDRESS'):
            env.pop(key, None)
        self.env_patch = patch.dict(os.environ, env, clear=True)
        self.env_patch.start()
        self.addCleanup(self.env_patch.stop)
        self.real_command = theme.command
        self.fail_resolver = False
        command_patch = patch.object(theme, 'command', side_effect=self.command)
        command_patch.start()
        self.addCleanup(command_patch.stop)

    def command(self, argv):
        if argv[0] == 'gsettings': return "'dark'" if argv[1] == 'get' else ''
        if self.fail_resolver and argv[0] == 'matugen':
            result = self.real_command(argv)
            raise RuntimeError('injected failure after partial render')
        return self.real_command(argv)

    def write_sentinels(self, config):
        for relative in self.outputs:
            path = config / relative
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_bytes(b'PRESERVE')

    def test_xdg_render_does_not_touch_default_home_outputs(self):
        self.write_sentinels(self.home_config)
        theme.palette_for(self.image, self.config)
        for relative in self.outputs:
            self.assertTrue((self.config / relative).is_file(), relative)
            self.assertEqual((self.home_config / relative).read_bytes(), b'PRESERVE')

    def test_xdg_render_with_symlinked_matugen_directory(self):
        self.write_sentinels(self.home_config)
        shutil.rmtree(self.config / 'matugen')
        (self.config / 'matugen').symlink_to(self.home_config / 'matugen', target_is_directory=True)
        theme.palette_for(self.image, self.config)
        for relative in self.outputs:
            self.assertTrue((self.config / relative).is_file(), relative)
            self.assertEqual((self.home_config / relative).read_bytes(), b'PRESERVE')

    def test_relative_template_paths_stay_under_xdg_config(self):
        self.write_sentinels(self.home_config)
        config_file = self.config / 'matugen/config.toml'
        config_file.write_text(config_file.read_text().replace('~/.config/matugen/templates/', 'templates/')
                               .replace('~/.config/', '../'))
        theme.palette_for(self.image, self.config)
        for relative in self.outputs:
            self.assertTrue((self.config / relative).is_file(), relative)
            self.assertEqual((self.home_config / relative).read_bytes(), b'PRESERVE')

    def test_unprotected_output_is_rejected_before_matugen_writes(self):
        config_file = self.config / 'matugen/config.toml'
        outside = self.root / 'unprotected.conf'
        outside.write_bytes(b'PRESERVE')
        config_file.write_text(config_file.read_text().replace('~/.config/hypr/colors.conf', str(outside)))
        with self.assertRaisesRegex(RuntimeError, 'must stay inside the managed config directory'):
            theme.palette_for(self.image, self.config)
        self.assertEqual(outside.read_bytes(), b'PRESERVE')
        self.assertFalse((self.config / 'rice/theme/matugen.json').exists())

    def test_matugen_wallpaper_setter_is_rejected_before_rendering(self):
        config_file = self.config / 'matugen/config.toml'
        original_config = config_file.read_text()
        stub = self.root / 'bin'
        stub.mkdir()
        setter = stub / 'swww'
        setter.write_text('#!/bin/sh\nprintf SET > "$HOME/wallpaper-side-effect"\n')
        setter.chmod(0o700)
        for setting in ('set = true', ''):
            with self.subTest(setting=setting):
                self.write_sentinels(self.config)
                config_file.write_text(original_config.replace('set = false', setting))
                with patch.dict(os.environ, PATH=str(stub) + os.pathsep + os.environ['PATH']), \
                     patch.object(theme, 'command', side_effect=self.command) as command:
                    with self.assertRaisesRegex(RuntimeError, 'wallpaper.*transaction'):
                        theme.render_matugen(self.image, self.config, 'dark')
                command.assert_not_called()
                self.assertFalse((self.home / 'wallpaper-side-effect').exists())
                for relative in self.outputs:
                    self.assertEqual((self.config / relative).read_bytes(), b'PRESERVE')

    def test_unprotected_template_hooks_are_rejected_before_matugen_writes(self):
        config_file = self.config / 'matugen/config.toml'
        original = config_file.read_text()
        outside = self.root / 'unprotected.conf'
        for hook in ('pre_hook', 'post_hook'):
            with self.subTest(hook=hook):
                outside.write_bytes(b'PRESERVE')
                config_file.write_text(original + f'\n{hook} = ' + json.dumps(f'printf CHANGED > {shlex.quote(str(outside))}') + '\n')
                with self.assertRaisesRegex(RuntimeError, 'hooks.*backup paths'):
                    theme.palette_for(self.image, self.config)
                self.assertEqual(outside.read_bytes(), b'PRESERVE')
                self.assertFalse((self.config / 'rice/theme/matugen.json').exists())

    def test_plain_regeneration_rolls_back_existing_and_new_micro_output(self):
        self.config = self.home_config
        self.fail_resolver = True
        with patch.dict(os.environ, XDG_CONFIG_HOME=str(self.config)):
            for existing in (True, False):
                with self.subTest(existing_micro=existing):
                    self.write_sentinels(self.config)
                    micro = self.config / self.outputs[-1]
                    if not existing: micro.unlink()
                    with patch('sys.argv', [str(SCRIPT), str(self.image)]), contextlib.redirect_stderr(io.StringIO()):
                        self.assertEqual(theme.main(), 1)
                    self.assertEqual(micro.read_bytes() if existing else micro.exists(), b'PRESERVE' if existing else False)
                    for relative in self.outputs[:-1]:
                        self.assertEqual((self.config / relative).read_bytes(), b'PRESERVE')


if __name__ == '__main__':
    unittest.main()
