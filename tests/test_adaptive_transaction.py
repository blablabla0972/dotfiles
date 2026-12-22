"""Exercise the real transaction with desktop commands replaced at the IPC edge."""
import contextlib
import copy
import hashlib
import importlib.util
import io
import json
import os
import signal
from pathlib import Path
import tempfile
from time import sleep as real_sleep
import unittest
from unittest.mock import Mock, patch

ROOT = Path(__file__).resolve().parents[1]
spec = importlib.util.spec_from_file_location('adaptive_transaction', ROOT / 'config/hypr/scripts/generate-theme.py')
theme = importlib.util.module_from_spec(spec)
spec.loader.exec_module(theme)


class AdaptiveTransactionTest(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name)
        self.config, self.state, self.runtime = [self.root / p for p in ('config', 'state', 'runtime')]
        self.runtime.mkdir()
        for app in ('hypr', 'rice/theme', 'micro/colorschemes', 'alacritty/themes'):
            (self.config / app).mkdir(parents=True)
        self.old = self.root / 'old.png'
        self.old.write_bytes(b'old wallpaper')
        self.wallpaper = self.root / 'ảnh mới có khoảng trắng.png'
        self.wallpaper.write_bytes(b'new wallpaper')
        self.link = self.config / 'hypr/current_wallpaper'
        self.link.symlink_to(self.old)
        self.raw = self.config / 'rice/theme/matugen.json'
        self.palette = json.loads((ROOT / 'config/rice/theme/matugen.json').read_text())
        self.raw.write_text(json.dumps(self.palette))
        self.native = self.config / 'alacritty/themes/rice.toml'
        self.native.write_text('old native')
        self.tokens = self.state / 'desktop-wallpaper/adaptive-theme.json'
        self.tokens.parent.mkdir(parents=True)
        self.tokens.write_text('old adaptive')
        self.tokens.chmod(0o640)
        self.mode, self.selected = 'dark', str(self.old)
        self.calls = []
        self.failure = None
        self.env = patch.dict(os.environ, {
            'XDG_CONFIG_HOME': str(self.config), 'XDG_STATE_HOME': str(self.state),
            'XDG_DATA_HOME': str(self.root / 'data'), 'XDG_RUNTIME_DIR': str(self.runtime),
            'HYPRLAND_INSTANCE_SIGNATURE': 'test', 'NOCTALIA_WALLPAPER_PATH': str(self.wallpaper),
        })
        self.env.start()
        self.addCleanup(self.env.stop)
        for name, value in [('command', self.command), ('render_matugen', self.render)]:
            p = patch.object(theme, name, side_effect=value)
            p.start()
            self.addCleanup(p.stop)
        p = patch.object(theme.time, 'sleep')
        self.sleep = p.start()
        self.addCleanup(p.stop)

    def render(self, wallpaper, config, mode, backend=None):
        theme.atomic_write(self.raw, json.dumps(self.palette, sort_keys=True).encode())
        for name in ('hypr/colors.conf', 'micro/colorschemes/adaptive.micro'):
            theme.atomic_write(self.config / name, mode.encode())
        if self.failure == 'matugen':
            raise RuntimeError('injected matugen failure after partial output')


    def command(self, argv, **kwargs):
        self.calls.append(argv)
        if argv[0] == 'hyprctl':
            if self.failure == 'hyprland' and argv[1] == 'configerrors': return 'injected config error'
            return ''
        if argv[0] == 'gsettings': return "'prefer-" + self.mode + "'"
        if argv[0] == 'swww': return ''
        raise AssertionError(argv)

    def invoke(self, *options, wallpaper=None):
        args = [str(theme.__file__), '--apply-wallpaper', '--request-id', 'test_request_01', '--json',
                str(self.wallpaper if wallpaper is None else wallpaper), *options]
        output = io.StringIO()
        diagnostics = io.StringIO()
        with patch('sys.argv', args), contextlib.redirect_stdout(output), contextlib.redirect_stderr(diagnostics):
            try: code = theme.main()
            except SystemExit as e: code = e.code
        self.diagnostics = diagnostics.getvalue()
        lines = output.getvalue().splitlines()
        self.assertEqual(len(lines), 1, output.getvalue())
        return code, json.loads(lines[0])

    def test_success_acknowledges_the_committed_palette_and_unicode_path(self):
        code, record = self.invoke()
        self.assertEqual(code, 0)
        self.assertEqual(set(record), {'schema_version', 'request_id', 'status', 'wallpaper', 'palette_revision', 'error_code'})
        self.assertEqual(record['request_id'], 'test_request_01')
        self.assertEqual(record['status'], 'applied')
        self.assertEqual(record['wallpaper'], str(self.wallpaper))
        self.assertIsNone(record['error_code'])
        revision = hashlib.sha256(self.raw.read_bytes()).hexdigest()
        self.assertEqual(record['palette_revision'], revision)
        tokens = json.loads(self.tokens.read_text())
        self.assertEqual(tokens['source_palette_sha256'], revision)
        self.assertEqual(tokens['wallpaper_sha256'], hashlib.sha256(self.wallpaper.read_bytes()).hexdigest())
        self.assertEqual(self.link.resolve(), self.wallpaper)
        self.assertEqual(self.tokens.stat().st_mode & 0o777, 0o640)

    def test_invalid_wallpaper_does_not_touch_outputs(self):
        before = self.raw.read_bytes()
        code, record = self.invoke(wallpaper=self.root / 'missing.png')
        self.assertEqual((code, record['status'], record['error_code']), (1, 'failed', 'invalid_wallpaper'))
        self.assertEqual(self.raw.read_bytes(), before)
        self.assertEqual(self.tokens.read_text(), 'old adaptive')
        self.assertFalse(self.calls)

    def write_preferences(self, contents):
        store = self.config / 'rice-settings'
        store.mkdir(mode=0o700)
        prefs = store / 'preferences.json'
        prefs.write_text(contents)
        prefs.chmod(0o600)
        return prefs

    def test_wallpaper_reduced_motion_skips_grow_and_its_deadline(self):
        self.write_preferences('{"version":1,"ui":{"reduceMotion":true}}')

        code, record = self.invoke()
        self.assertEqual((code, record['status']), (0, 'applied'))
        self.assertIn(['swww', 'img', str(self.wallpaper), '--transition-type', 'none'], self.calls)
        self.assertNotIn(['hyprctl', 'monitors', '-j'], self.calls)
        self.sleep.assert_not_called()

    def test_invalid_motion_preference_keeps_normal_transition(self):
        self.write_preferences('{"version":1,"ui":{"reduceMotion":true,"compactRows":12}}')

        code, record = self.invoke()
        self.assertEqual((code, record['status']), (0, 'applied'))
        self.assertIn(['swww', 'img', str(self.wallpaper), '--transition-type', 'grow',
                       '--transition-pos', 'center', '--transition-fps', '60',
                       '--transition-duration', '1.8', '--transition-bezier', '.54,0,.34,.99'], self.calls)
        self.sleep.assert_called_once()

    def test_overlong_json_integer_in_preferences_does_not_abort_apply(self):
        self.write_preferences('{"version":1,"ui":{"reduceMotion":true},"extra":' + '9' * 5000 + '}')

        code, record = self.invoke()
        self.assertEqual((code, record['status']), (0, 'applied'))
        self.assertIn(['hyprctl', 'monitors', '-j'], self.calls)

    def test_failed_steps_restore_old_palette_tokens_and_wallpaper_link(self):
        for failure in ('matugen',):
            with self.subTest(failure=failure):
                before = self.raw.read_bytes()
                self.failure = failure
                code, record = self.invoke()
                self.assertEqual((code, record['status']), (1, 'rolled_back'))
                self.assertEqual(record['palette_revision'], hashlib.sha256(before).hexdigest())
                self.assertEqual(self.raw.read_bytes(), before)
                self.assertEqual(self.tokens.read_text(), 'old adaptive')
                self.assertEqual(self.native.read_text(), 'old native')
                self.assertEqual(self.link.resolve(), self.old)

    def test_persistent_compositor_errors_make_rollback_incomplete(self):
        self.failure = 'hyprland'
        code, record = self.invoke()
        self.assertEqual((code, record['status'], record['error_code']),
                         (1, 'failed', 'rollback_incomplete'))
        self.assertIsNone(record['palette_revision'])
        self.assertIn('Rollback incomplete', self.diagnostics)
        self.assertNotIn('RESTORED_SNAPSHOT', self.diagnostics)





    def test_reduced_motion_token_publication_failure_restores_wallpaper_and_outputs(self):
        preferences = '{"version":1,"ui":{"reduceMotion":true}}'
        prefs = self.write_preferences(preferences)
        original = theme.atomic_write
        failed = False
        def write(path, data, **kwargs):
            nonlocal failed
            if path == self.tokens and not failed:
                self.assertEqual(self.link.resolve(), self.wallpaper)
                failed = True
                raise PermissionError('injected adaptive output permission error')
            return original(path, data, **kwargs)
        before = self.raw.read_bytes()
        with patch.object(theme, 'atomic_write', side_effect=write):
            code, record = self.invoke()
        self.assertTrue(failed)
        self.assertEqual((code, record['status'], record['error_code']), (1, 'rolled_back', 'apply_failed'))
        self.assertEqual(record['palette_revision'], hashlib.sha256(before).hexdigest())
        self.assertEqual([call for call in self.calls if call[0] == 'swww'], [
            ['swww', 'img', str(self.wallpaper), '--transition-type', 'none'],
            ['swww', 'img', str(self.old), '--transition-type', 'none'],
        ])
        self.assertNotIn(['hyprctl', 'monitors', '-j'], self.calls)
        self.sleep.assert_not_called()
        self.assertEqual(self.raw.read_bytes(), before)
        self.assertEqual(self.tokens.read_text(), 'old adaptive')
        self.assertEqual(self.native.read_text(), 'old native')
        self.assertFalse((self.config / 'hypr/colors.conf').exists())
        self.assertFalse((self.config / 'micro/colorschemes/adaptive.micro').exists())
        self.assertEqual(prefs.read_text(), preferences)
        self.assertEqual(self.link.resolve(), self.old)



    def test_incomplete_rollback_is_never_reported_as_rolled_back(self):
        self.failure = 'matugen'
        with patch.object(theme.Snapshot, 'restore', side_effect=OSError('restore denied')):
            code, record = self.invoke()
        self.assertEqual((code, record['status'], record['error_code']), (1, 'failed', 'rollback_incomplete'))
        self.assertIsNone(record['palette_revision'])
        self.assertIn(['swww', 'img', str(self.old), '--transition-type', 'none'], self.calls)
        self.assertIn('restore denied', self.diagnostics)

    def test_unknown_previous_wallpaper_cannot_claim_complete_rollback(self):
        self.old.unlink()
        self.failure = 'matugen'
        code, record = self.invoke()
        self.assertEqual((code, record['status'], record['error_code']), (1, 'failed', 'rollback_incomplete'))
        self.assertEqual(self.tokens.read_text(), 'old adaptive')

    def test_missing_wallpaper_does_not_block_an_explicit_replacement(self):
        self.link.unlink()
        self.failure = 'matugen'
        self.assertEqual(self.invoke()[1]['error_code'], 'rollback_incomplete')
        pending = self.tokens.parent / 'pending.json'
        marker = pending.read_bytes()
        invalid = self.root / 'bad\nname.png'
        invalid.write_bytes(b'image')
        self.assertEqual(self.invoke(wallpaper=invalid)[1]['error_code'], 'invalid_wallpaper')
        self.assertEqual(pending.read_bytes(), marker)
        self.failure = None
        self.assertEqual(self.invoke()[1]['status'], 'applied')
        self.assertEqual(self.link.resolve(), self.wallpaper)

    def test_rollback_preserves_external_changes_and_identifies_conflict(self):
        config = self.config / 'hypr/hyprland.lua'
        unused = self.config / 'btop/btop.conf'
        unused.parent.mkdir()
        config.write_bytes(b'original Hyprland configuration')
        before = self.raw.read_bytes()
        changed = self.config / 'hypr/colors.conf'

        def external_edit(*_args):
            config.write_bytes(b'user changed Hyprland configuration')
            unused.write_bytes(b'user created btop configuration')
            changed.write_bytes(b'user changed generated palette')
            raise RuntimeError('injected error after colors were published')

        with patch.object(theme, 'stage_adaptive_theme', side_effect=external_edit):
            code, record = self.invoke()
        self.assertEqual((code, record['status'], record['error_code']), (1, 'failed', 'rollback_incomplete'))
        self.assertIsNone(record['palette_revision'])
        self.assertIn('Changed by another process', self.diagnostics)
        self.assertEqual(changed.read_bytes(), b'user changed generated palette')
        self.assertEqual(config.read_bytes(), b'user changed Hyprland configuration')
        self.assertEqual(unused.read_bytes(), b'user created btop configuration')
        self.assertEqual(self.raw.read_bytes(), before)

    def test_transaction_interruption_rolls_back_published_outputs(self):
        before = self.raw.read_bytes()
        with patch.object(theme, 'stage_adaptive_theme', side_effect=lambda *_args: theme.terminate(signal.SIGTERM, None)):
            code, record = self.invoke()
        self.assertEqual((code, record['status']), (1, 'rolled_back'))
        self.assertEqual(self.raw.read_bytes(), before)
        self.assertEqual(self.link.resolve(), self.old)

    def test_killed_theme_transaction_recovers_before_the_next_snapshot(self):
        self.raw.write_bytes(self.raw.read_bytes() + b'\n')
        initial = self.raw.read_bytes()
        pid = os.fork()
        if pid == 0:
            with patch.object(theme, 'stage_adaptive_theme', side_effect=lambda *_args: os.kill(os.getpid(), signal.SIGKILL)):
                self.invoke()
            os._exit(1)
        _, status = os.waitpid(pid, 0)
        self.assertEqual(os.waitstatus_to_exitcode(status), -signal.SIGKILL)
        pending = self.state / 'desktop-wallpaper/pending.json'
        original = pending.read_text()
        backup = Path(json.loads(original)['snapshot'])
        self.assertTrue((backup / 'manifest.json').is_file())
        config = self.config / 'hypr/hyprland.lua'
        config.write_text('external edit after interruption')
        self.assertNotEqual(initial, self.raw.read_bytes())
        def retry(*args):
            self.assertEqual(self.raw.read_bytes(), initial)
            self.assertEqual(self.link.resolve(), self.old)
            self.assertEqual(self.tokens.read_text(), 'old adaptive')
            new = Path(json.loads(pending.read_bytes())['snapshot'])
            manifest = json.loads((new / 'manifest.json').read_bytes())
            self.assertEqual(Path(manifest[str(self.raw)]['copy']).read_bytes(), initial)
            self.render(*args)
        with patch.object(theme, 'render_matugen', side_effect=retry):
            code, record = self.invoke()
        self.assertEqual((code, record['status']), (0, 'applied'))
        self.assertFalse(pending.exists())
        self.assertEqual(config.read_text(), 'external edit after interruption')
        archived = list(backup.parent.glob('*/previous-pending.json'))
        self.assertEqual([item.read_text() for item in archived], [original])

    def test_interrupted_theme_refuses_conflicts_and_damaged_backups(self):
        pending = self.tokens.parent / 'pending.json'
        for damage in ('outside', 'backup', 'unknown-version'):
            with self.subTest(damage=damage):
                snap = theme.Snapshot([self.raw], self.state, track_writes=True)
                snap.mark_pending()
                with snap.publishing():
                    theme.atomic_write(self.raw, b'partial')
                if damage == 'outside':
                    self.raw.write_bytes(b'changed by user')
                elif damage == 'backup':
                    Path(snap.entries[str(self.raw)]['copy']).write_bytes(b'damaged')
                else:
                    pending.write_text(json.dumps({'snapshot': str(snap.directory)}))
                before = self.raw.read_bytes(), pending.read_bytes()
                code, ack = self.invoke()
                self.assertEqual((code, ack['error_code']), (1, 'rollback_incomplete'))
                self.assertEqual((self.raw.read_bytes(), pending.read_bytes()), before)
                self.assertFalse(any(c[0] == 'swww' for c in self.calls))
                pending.unlink()

    def test_interrupted_publish_before_rename_is_safe_for_the_mode_hook(self):
        snap = theme.Snapshot([self.raw], self.state, track_writes=True)
        snap.mark_pending()
        before = self.raw.read_bytes()
        with snap.publishing(), patch.object(theme, 'replace_known', side_effect=theme.Interrupted()):
            with self.assertRaises(theme.Interrupted):
                theme.atomic_write(self.raw, b'unpublished')
        with patch.object(theme, 'render_matugen', side_effect=self.render) as render:
            theme.wallpaper_changed(self.config, self.state, self.runtime, mode_changed=True)
        self.assertEqual(render.call_args.args[0], self.old)
        self.assertEqual(Path(snap.entries[str(self.raw)]['copy']).read_bytes(), before)
        self.assertTrue((snap.directory / 'previous-pending.json').exists())
        self.assertFalse(snap.pending.exists())

    def test_interrupted_second_write_recognizes_previous_publication(self):
        original = self.raw.read_bytes()
        snap = theme.Snapshot([self.raw], self.state, track_writes=True)
        snap.mark_pending()
        with snap.publishing():
            theme.atomic_write(self.raw, b'first')
            with patch.object(theme, 'replace_known', side_effect=theme.Interrupted()):
                with self.assertRaises(theme.Interrupted):
                    theme.atomic_write(self.raw, b'second')
        theme.Snapshot.recover_pending(self.config, self.state)
        self.assertEqual(self.raw.read_bytes(), original)
        self.assertFalse(snap.pending.exists())

    def test_mode_hook_resolves_wallpaper_while_holding_transaction_lock(self):
        original = theme.acquire_request_lock

        def concurrent_apply(lock):
            theme.atomic_link(self.link, str(self.wallpaper))
            original(lock)

        with patch.object(theme, 'acquire_request_lock', side_effect=concurrent_apply), \
             patch.object(theme, 'palette_for', wraps=theme.palette_for) as palette_for:
            theme.wallpaper_changed(self.config, self.state, self.runtime, mode_changed=True)
        self.assertEqual(palette_for.call_args.args[0], self.wallpaper)

    def test_partial_palette_is_rejected_and_rolled_back(self):
        before = self.raw.read_bytes()

        def partial_palette(*_args):
            theme.atomic_write(self.raw, b'{"light":{}}')

        with patch.object(theme, 'render_matugen', side_effect=partial_palette):
            code, record = self.invoke('--mode', 'light')
        self.assertEqual((code, record['status']), (1, 'rolled_back'))
        self.assertEqual(self.raw.read_bytes(), before)

    def test_malformed_saved_mode_falls_back_to_toolkit_setting(self):
        for mode in ([], {}):
            with self.subTest(mode=mode):
                self.mode = 'light'
                self.tokens.write_text(json.dumps({'mode': mode}))
                code, record = self.invoke()
                self.assertEqual((code, record['status']), (0, 'applied'))
                self.assertEqual(json.loads(self.tokens.read_text())['mode'], 'light')

    def test_invalid_request_id_is_rejected_before_transaction(self):
        code, record = self.invoke('--request-id', '../bad\nrequest')
        self.assertEqual((code, record['status'], record['error_code']), (1, 'failed', 'invalid_request'))
        self.assertFalse(self.calls)

    def test_mode_hook_publishes_matching_tokens_without_changing_wallpaper(self):
        self.selected, self.mode = str(self.old), 'light'
        with patch('sys.argv', [str(theme.__file__), '--theme-mode-changed']):
            self.assertEqual(theme.main(), 0)
        tokens = json.loads(self.tokens.read_text())
        self.assertEqual(tokens['mode'], 'light')
        self.assertEqual(tokens['wallpaper_sha256'], hashlib.sha256(self.old.read_bytes()).hexdigest())
        self.assertEqual(tokens['source_palette_sha256'], hashlib.sha256(self.raw.read_bytes()).hexdigest())
        self.assertEqual(self.link.resolve(), self.old)
        self.assertEqual(self.selected, str(self.old))
        self.assertFalse(any(args[0] == 'swww' for args in self.calls))
        self.assertFalse(any(args[:3] == ['noctalia', 'msg', 'wallpaper-set'] for args in self.calls))

    def test_failure_removes_a_new_artifact_instead_of_leaving_partial_state(self):
        self.tokens.unlink()
        self.failure = 'matugen'
        code, record = self.invoke()
        self.assertEqual((code, record['status']), (1, 'rolled_back'))
        self.assertFalse(self.tokens.exists())

    @unittest.skipUnless(hasattr(os, 'fork'), 'POSIX process isolation required')
    def test_competing_processes_serialize_complete_palette_and_mode_commits(self):
        trace = self.root / 'writer-trace'
        trace.write_text('')
        original_write = theme.atomic_write
        def event(kind):
            with trace.open('a') as stream:
                stream.write(f'{kind} {self.mode}\n')
        def render(*args, **kwargs):
            event('start')
            self.render(*args, **kwargs)
            real_sleep(.03)  # Force overlap if the actual main() lock is removed.
        def write(path, data, **kwargs):
            original_write(path, data, **kwargs)
            if path == self.tokens:
                event('commit')
        children = []
        with patch.object(theme, 'render_matugen', side_effect=render), patch.object(theme, 'atomic_write', side_effect=write):
            for index, mode in enumerate(('light', 'dark', 'light')):
                image = self.root / f'{index} ảnh.png'
                image.write_bytes(f'image{index}'.encode())
                result_path = self.root / f'result-{index}.json'
                pid = os.fork()
                if pid == 0:
                    try:
                        self.mode, self.wallpaper = mode, image
                        self.palette = copy.deepcopy(self.palette)
                        self.palette[mode]['mPrimary'] = ('#88ccaa', '#aaccee', '#cc99aa')[index]
                        code, record = self.invoke('--request-id', f'competing_{index}', '--mode', mode)
                        result_path.write_text(json.dumps({'code': code, 'record': record}))
                        os._exit(0)
                    except BaseException as error:
                        result_path.write_text(repr(error))
                        os._exit(1)
                children.append((pid, result_path))
            for pid, result_path in children:
                _, status = os.waitpid(pid, 0)
                self.assertEqual(os.waitstatus_to_exitcode(status), 0, result_path.read_text())
                result = json.loads(result_path.read_text())
                self.assertEqual((result['code'], result['record']['status']), (0, 'applied'))
        events = trace.read_text().splitlines()
        self.assertEqual(len(events), 6)
        for index in range(0, 6, 2):
            self.assertEqual(events[index].split()[0], 'start')
            self.assertEqual(events[index + 1], events[index].replace('start', 'commit', 1))
        tokens = json.loads(self.tokens.read_text())
        self.assertEqual(tokens['mode'], events[-1].split()[1])
        self.assertEqual(tokens['source_palette_sha256'], hashlib.sha256(self.raw.read_bytes()).hexdigest())
        self.assertEqual(tokens['wallpaper_sha256'], hashlib.sha256(self.link.resolve().read_bytes()).hexdigest())

    def test_quickshell_mode_applies_without_noctalia_on_path(self):
        with patch.dict(os.environ, {'NOCTALIA_WALLPAPER_PATH': ''}, clear=False), \
             patch('shutil.which', side_effect=lambda cmd: None if cmd == 'noctalia' else '/usr/bin/' + cmd):
            code, record = self.invoke('--backend', 'quickshell')
            self.assertEqual(code, 0)
            self.assertEqual(record['status'], 'applied')
            self.assertIsNone(record['error_code'])
            self.assertEqual(record['wallpaper'], str(self.wallpaper))
            self.assertEqual(self.link.resolve(), self.wallpaper)
            noctalia_calls = [c for c in self.calls if c[0] == 'noctalia']
            self.assertEqual(noctalia_calls, [], f'Expected zero noctalia calls, got: {noctalia_calls}')
            tokens = json.loads(self.tokens.read_text())
            self.assertEqual(tokens['mode'], self.mode)
            lua_path = self.config / 'hypr/rice-theme.lua'
            self.assertTrue(lua_path.is_file())
            self.assertIn('apply_theme', lua_path.read_text())

    def test_quickshell_mode_rolls_back_without_legacy_shell(self):
        self.failure = 'matugen'
        with patch.dict(os.environ, {'NOCTALIA_WALLPAPER_PATH': ''}, clear=False), \
             patch('shutil.which', side_effect=lambda cmd: None if cmd == 'noctalia' else '/usr/bin/' + cmd):
            code, record = self.invoke('--backend', 'quickshell')
            self.assertEqual(code, 1)
            self.assertEqual(record['status'], 'rolled_back')
            self.assertEqual(self.link.resolve(), self.old)
            self.assertEqual(self.tokens.read_text(), 'old adaptive')
            noctalia_calls = [c for c in self.calls if c[0] == 'noctalia']
            self.assertEqual(noctalia_calls, [], f'Expected zero noctalia calls, got: {noctalia_calls}')


if __name__ == '__main__':
    unittest.main()
