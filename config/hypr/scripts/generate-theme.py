#!/usr/bin/env python3
"""Synchronize Rice Dark/Light with a wallpaper-derived focus accent."""
import argparse
import configparser
import contextlib
from contextvars import ContextVar
import ctypes
import fcntl
from functools import cache
import hashlib
import importlib.util
import io
import json
import math
import os
from pathlib import Path
import re
import shutil
import signal
import subprocess
import sys
import tempfile
import time
import tomllib
import uuid


MATUGEN_OUTPUTS = ('hypr/colors.conf', 'rice/theme/matugen.json', 'micro/colorschemes/adaptive.micro')
MATUGEN_QUICKSHELL_OUTPUTS = ('alacritty/themes/rice.toml',
    'gtk-3.0/gtk.css', 'gtk-4.0/gtk.css', 'qt5ct/colors/rice.conf',
    'qt6ct/colors/rice.conf', 'btop/themes/rice.theme')
MATUGEN_FLAGS = ('--prefer', 'less-saturation', '--source-color-index', '0', '--quiet')
ACTIVE_SNAPSHOT = ContextVar('active_snapshot', default=None)


class TransactionError(RuntimeError):
    """Carry a proven rollback outcome to the request acknowledgment boundary."""
    def __init__(self, message, rolled_back, palette_revision=None):
        super().__init__(message)
        self.rolled_back = rolled_back
        self.palette_revision = palette_revision if rolled_back else None


class Interrupted(BaseException):
    pass


class PreserveStaged(RuntimeError):
    pass


def adaptive_path(state_dir):
    return state_dir / 'desktop-wallpaper/adaptive-theme.json'


@cache
def token_module():
    # Resolve source beside this script, including when ~/.config/hypr is a symlink.
    source = Path(__file__).resolve().parents[2] / 'rice/theme/derive_tokens.py'
    spec = importlib.util.spec_from_file_location('rice_derive_tokens', source)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


@cache
def cache_retention():
    source = Path(__file__).resolve().parents[2] / 'rice/theme/cache_retention.py'
    spec = importlib.util.spec_from_file_location('rice_cache_retention', source)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


def stage_adaptive_theme(wallpaper, config_dir, mode):
    palette = (config_dir / 'rice/theme/matugen.json').read_bytes()
    revision = hashlib.sha256(palette).hexdigest()
    with wallpaper.open('rb') as stream:
        wallpaper_sha = hashlib.file_digest(stream, 'sha256').hexdigest()
    tokens = token_module().derive_neutral_tokens(json.loads(palette), wallpaper_sha, revision, mode)
    if not tokens['contrast']['satisfied']:
        raise ValueError('Insufficient Rice palette contrast: ' + ', '.join(tokens['contrast']['unsatisfied_roles']))
    return (json.dumps(tokens, ensure_ascii=False, sort_keys=True, separators=(',', ':')) + '\n').encode(), revision


def command(argv, timeout=30):
    try:
        result = subprocess.run(argv, check=True, capture_output=True, text=True, timeout=timeout)
    except subprocess.CalledProcessError as error:
        detail = (error.stderr or error.stdout or '').strip()
        raise RuntimeError(detail or f'Command failed with exit code {error.returncode}') from error
    output = result.stdout.strip()
    if output.lower().startswith('error:'):
        raise RuntimeError(output)
    return output


def transition_fps():
    """Use the fastest active output; IPC failure must not abort a transaction."""
    try:
        monitors = json.loads(command(['hyprctl', 'monitors', '-j'], timeout=2))
        rates = [monitor.get('refreshRate') for monitor in monitors
                 if isinstance(monitor, dict) and not monitor.get('disabled', False)
                 and monitor.get('dpmsStatus', True)]
        rates = [rate for rate in rates if isinstance(rate, (int, float))
                 and not isinstance(rate, bool) and math.isfinite(rate) and rate > 0]
        return max(1, min(65535, round(max(rates, default=60))))
    except (RuntimeError, OSError, TypeError, ValueError, subprocess.TimeoutExpired):
        return 60


def wallpaper_reduce_motion(config_dir):
    source = Path(__file__).resolve().parents[2] / 'quickshell/rice-shell/settings/preferences.py'
    spec = importlib.util.spec_from_file_location('rice_preferences', source)
    module = importlib.util.module_from_spec(spec)
    try:
        spec.loader.exec_module(module)
    except FileNotFoundError:
        return False
    return module.reduce_motion_enabled(config_dir)


def acquire_request_lock(lock, timeout=15):
    """Fail before starting a transaction if its existing owner stays busy."""
    deadline = time.monotonic() + timeout
    while True:
        try:
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
            return
        except BlockingIOError:
            remaining = deadline - time.monotonic()
            if remaining <= 0:
                raise TimeoutError('Another wallpaper transaction still owns the lock')
            time.sleep(min(0.05, remaining))


def atomic_write(path, data, *, mode=None, expected=None, track=True):
    path.parent.mkdir(parents=True, exist_ok=True)
    fd, name = tempfile.mkstemp(prefix='.' + path.name + '-', dir=path.parent)
    try:
        with os.fdopen(fd, 'wb') as stream:
            stream.write(data)
        if mode is None:
            mode = path.stat().st_mode & 0o777 if path.exists() else 0o600
        os.chmod(name, mode)
        if not track:
            os.replace(name, path)
        elif expected is None:
            publish_file(name, path)
        else:
            replace_known(Path(name), path, expected)
    except PreserveStaged:
        name = None
        raise
    finally:
        if name is not None and os.path.lexists(name): os.unlink(name)


def file_revision(path):
    if path.is_symlink():
        return 'link', os.readlink(path)
    if path.is_file():
        with path.open('rb') as stream:
            mode = os.fstat(stream.fileno()).st_mode & 0o777
            return 'file', mode, hashlib.file_digest(stream, 'sha256').hexdigest()
    if path.exists():
        raise RuntimeError(f'Expected file: {path}')
    return None


@cache
def rename_exchange():
    rename = ctypes.CDLL(None, use_errno=True).renameat2
    rename.argtypes = (ctypes.c_int, ctypes.c_char_p, ctypes.c_int, ctypes.c_char_p, ctypes.c_uint)
    rename.restype = ctypes.c_int
    return rename


def exchange(first, second):
    if rename_exchange()(-100, os.fsencode(first), -100, os.fsencode(second), 2):
        error = ctypes.get_errno()
        raise OSError(error, os.strerror(error), str(second))


def replace_known(staged, path, expected):
    if expected is None:
        os.link(staged, path, follow_symlinks=False)
        return
    previous_mask = signal.pthread_sigmask(signal.SIG_BLOCK, {signal.SIGINT, signal.SIGTERM})
    try:
        installed = file_revision(staged)
        exchange(staged, path)
        try:
            if file_revision(staged) == expected:
                return
        except (OSError, RuntimeError):
            pass
        # The overwritten path is still available even when an outside writer won the race.
        reverted = False
        try:
            if file_revision(path) == installed:
                exchange(staged, path)
                reverted = file_revision(staged) == installed
        except (OSError, RuntimeError):
            pass
        if reverted:
            raise RuntimeError(f'Changed by another process during theme update: {path}')
        preserved = path.with_name(f'.{path.name}.rice-conflict-{uuid.uuid4().hex}')
        try:
            staged.rename(preserved)
        except OSError as error:
            raise PreserveStaged(f'Changed by another process; preserved at {staged}') from error
        raise RuntimeError(f'Changed by another process during theme update: {path}. Preserved at {preserved}')
    finally:
        signal.pthread_sigmask(signal.SIG_SETMASK, previous_mask)


def publish_file(staged, path):
    snapshot = ACTIVE_SNAPSHOT.get()
    key = str(path.parent.resolve() / path.name)
    if snapshot is None:
        os.replace(staged, path)
        return
    if key not in snapshot.revisions:
        raise RuntimeError(f'Theme output was not snapshotted: {path}')
    expected = snapshot.writes.get(key, snapshot.revisions[key])
    if file_revision(path) != expected:
        raise RuntimeError(f'File changed during theme update: {path}')
    written_before = key in snapshot.writes
    snapshot.writes[key] = file_revision(Path(staged))
    try:
        snapshot.save_intent({key: expected} if written_before else {})
        replace_known(Path(staged), path, expected)
    except (OSError, PreserveStaged):
        if written_before:
            snapshot.writes[key] = expected
        else:
            del snapshot.writes[key]
        raise


class Snapshot:
    def __init__(self, paths, state_dir, link_only=(), *, track_writes=False):
        root = state_dir / 'desktop-wallpaper/backups'
        root.mkdir(parents=True, exist_ok=True)
        self.directory = Path(tempfile.mkdtemp(prefix=time.strftime('%Y%m%d-%H%M%S-'), dir=root))
        self.intent = None
        self.entries = {}
        self.revisions = {}
        self.writes = {} if track_writes else None
        self.pending = state_dir / 'desktop-wallpaper/pending.json' if track_writes else None
        self.appearance_writes = {} if track_writes else None
        paths = list(paths)
        paths.extend(path.resolve() for path in tuple(paths) if path.is_symlink() and path not in link_only)
        for index, path in enumerate(dict.fromkeys(paths)):
            name = str(path.parent.resolve() / path.name)
            if path.is_symlink():
                self.entries[name] = {'link': os.readlink(path)}
                self.revisions[name] = 'link', self.entries[name]['link']
            elif path.is_file():
                copy = self.directory / str(index)
                shutil.copy2(path, copy)
                self.revisions[name] = file_revision(copy)
                self.entries[name] = {'copy': str(copy), 'mode': self.revisions[name][1]}
            elif path.exists():
                raise RuntimeError(f'Expected file, found directory: {path}')
            else:
                self.entries[name] = {'new': True}
                self.revisions[name] = None
        (self.directory / 'manifest.json').write_text(json.dumps(self.entries, indent=2))
        self.appearance = {}
        if shutil.which('gsettings'):
            for key in ['gtk-theme', 'color-scheme', 'icon-theme']:
                self.appearance[key] = command(['gsettings', 'get', 'org.gnome.desktop.interface', key])
        (self.directory / 'appearance.json').write_text(json.dumps(self.appearance))

        # Retention policy: keep at most 15 most recent backup snapshots
        retention_limit = 15
        try:
            existing = sorted(
                [p for p in root.iterdir() if p.is_dir() and p != self.directory],
                key=lambda p: p.stat().st_mtime,
                reverse=True
            )
            for old in existing[retention_limit - 1:]:
                shutil.rmtree(old, ignore_errors=True)
        except OSError:
            pass

    @contextlib.contextmanager
    def publishing(self):
        token = ACTIVE_SNAPSHOT.set(self)
        try:
            yield
        finally:
            ACTIVE_SNAPSHOT.reset(token)

    def mark_pending(self, *, reload_config=True, wallpaper=None):
        if os.path.lexists(self.pending):
            raise RuntimeError(f'Unresolved theme transaction: {self.pending}')
        self.intent = dict(snapshot=str(self.directory), version=1, reload=reload_config,
                           wallpaper=wallpaper, revisions=self.revisions, writes=self.writes,
                           appearance=self.appearance_writes)
        self.save_intent()

    def save_intent(self, prior=None):
        # Record the expected revision BEFORE publication. A crash on either
        # side of rename leaves an identifiable old or new value on disk.
        if self.intent is not None:
            # Two configured outputs can resolve to the same file.
            record = dict(self.intent, prior=prior or {})
            atomic_write(self.pending, json.dumps(record).encode(), track=False)

    @classmethod
    def recover_pending(cls, config_dir, state_dir, *, replacement=None):
        pending = state_dir / 'desktop-wallpaper/pending.json'
        if not os.path.lexists(pending):
            return
        try:
            if pending.is_symlink() or not pending.is_file():
                raise ValueError('Invalid transaction marker')
            record = json.loads(pending.read_bytes())
            directory = Path(record['snapshot'])
            if (record.get('version') != 1 or directory.is_symlink()
                    or directory.resolve().parent != (pending.parent / 'backups').resolve()):
                raise ValueError('Unrecognized theme snapshot')
            # Never create a new snapshot (or run retention) until recovery succeeds.
            previous = cls.__new__(cls)
            previous.directory = directory
            previous.entries = json.loads((directory / 'manifest.json').read_bytes())
            previous.appearance = json.loads((directory / 'appearance.json').read_bytes())
            previous.appearance_writes = record['appearance']
            if not previous.appearance_writes.keys() <= {'gtk-theme', 'color-scheme', 'icon-theme'}:
                raise ValueError('Invalid appearance setting')
            previous.revisions, previous.writes = {}, {}
            link = config_dir / 'hypr/current_wallpaper'
            paths = theme_snapshot_paths(config_dir, state_dir)
            allowed = {str(p.parent.resolve() / p.name) for p in paths}
            allowed.update(str(p.resolve()) for p in paths if p != link and p.is_symlink())
            for name, written in record['writes'].items():
                if name not in allowed:
                    raise ValueError(f'Unmanaged theme path: {name}')
                entry = previous.entries[name]
                revision = record['revisions'][name]
                original = tuple(revision) if revision is not None else None
                if original and original[0] == 'file':
                    copy = Path(entry['copy'])
                    if (entry.keys() != {'copy', 'mode'} or copy.parent != directory or not copy.name.isdigit() or copy.is_symlink()
                            or not copy.is_file() or file_revision(copy) != original
                            or entry['mode'] != original[1]):
                        raise ValueError(f'Invalid backup: {name}')
                elif entry != ({'new': True} if original is None else {'link': original[1]}):
                    raise ValueError(f'Invalid backup entry: {name}')
                previous.revisions[name] = original
                prior = record['prior'].get(name)
                previous.writes[name] = (tuple(prior) if prior and file_revision(Path(name)) == tuple(prior)
                                         else tuple(written))
            previous.restore()
            if record['wallpaper'] is not None:
                old = link.resolve() if os.path.lexists(link) else None
                if (str(old) if old else '') != record['wallpaper']:
                    raise ValueError('Previous wallpaper link changed')
                if old and old.is_file():
                    command(['swww', 'img', str(old), '--transition-type', 'none'])
                elif replacement is None or not replacement.is_file():
                    raise ValueError('Previous wallpaper missing. Apply an existing image to continue.')
                else:
                    print('Previous wallpaper missing. Continuing with requested image.', file=sys.stderr)
            if record['reload']:
                reload_compositor()
            pending.replace(directory / 'previous-pending.json')
        except Exception as error:
            raise TransactionError(f'Cannot recover {pending}: {error}', False) from error

    def finish(self):
        if self.pending:
            self.pending.unlink(missing_ok=True)

    def restore(self):
        failures = []
        for name in self.entries if self.writes is None else self.writes:
            entry = self.entries[name]
            path = Path(name)
            try:
                if self.writes is not None:
                    current = file_revision(path)
                    if current == self.revisions[name]:
                        continue
                    if current != self.writes[name]:
                        raise RuntimeError('Changed by another process during theme update')
                if 'link' in entry:
                    if self.writes is None: atomic_link(path, entry['link'])
                    else: atomic_link(path, entry['link'], expected=current)
                elif 'copy' in entry:
                    data = Path(entry['copy']).read_bytes()
                    if self.writes is None:
                        atomic_write(path, data, mode=entry['mode'])
                    else:
                        atomic_write(path, data, mode=entry['mode'], expected=current)
                elif path.is_file() or path.is_symlink():
                    # Remove only a generated leaf which did not exist before this transaction.
                    if self.writes is None: path.unlink()
                    else: remove_known(path, current)
                elif path.exists():
                    raise RuntimeError('Expected a generated file')
            except (OSError, RuntimeError) as error:
                failures.append(f'{path}: {error}')
        for key in self.appearance if self.appearance_writes is None else self.appearance_writes:
            try:
                value = self.appearance[key]
                if self.appearance_writes is not None:
                    current = command(['gsettings', 'get', 'org.gnome.desktop.interface', key])
                    if current == value:
                        continue
                    if current.strip("'") != self.appearance_writes[key]:
                        raise RuntimeError('Changed by another process during theme update')
                command(['gsettings', 'set', 'org.gnome.desktop.interface', key, value])
            except Exception as error:
                failures.append(f'{key}: {error}')
        if failures:
            raise RuntimeError('\n'.join(failures))


def remove_known(path, expected):
    fd, temp = tempfile.mkstemp(prefix=f'.{path.name}.rice-conflict-', dir=path.parent)
    os.close(fd)
    staged = Path(temp)
    try:
        path.rename(staged)
    except OSError:
        staged.unlink()
        raise
    if file_revision(staged) == expected:
        staged.unlink()
        return
    try:
        os.link(staged, path, follow_symlinks=False)
        staged.unlink()
    except OSError as error:
        raise RuntimeError(f'Changed by another process; preserved at {staged}') from error
    raise RuntimeError(f'Changed by another process during theme update: {path}')


def atomic_link(path, target, *, expected=None):
    fd, temp = tempfile.mkstemp(prefix='.' + path.name + '-', dir=path.parent)
    os.close(fd)
    os.unlink(temp)
    try:
        os.symlink(target, temp)
        publish_file(temp, path) if expected is None else replace_known(Path(temp), path, expected)
    except PreserveStaged:
        temp = None
        raise
    finally:
        if temp is not None and os.path.lexists(temp): os.unlink(temp)


def inline_toml(value):
    if isinstance(value, dict):
        return '{' + ', '.join(f'{json.dumps(key, ensure_ascii=False)} = {inline_toml(item)}' for key, item in value.items()) + '}'
    if isinstance(value, list):
        return '[' + ', '.join(inline_toml(item) for item in value) + ']'
    return json.dumps(value, ensure_ascii=False)


def matugen_cache_path(wallpaper, source, settings, mode, rice):
    binary = shutil.which('matugen')
    if not binary:
        return None
    binary = Path(binary).resolve()
    stat = binary.stat()
    inputs = [wallpaper, source]
    inputs.extend(Path(template['input_path']) for template in settings.get('templates', {}).values())
    hashes = []
    for path in dict.fromkeys(inputs):
        with path.open('rb') as stream:
            # Detect edits restored to the same bytes and mtime before rendering ends.
            stamp = os.fstat(stream.fileno())
            hashes.append((str(path), stamp.st_dev, stamp.st_ino, stamp.st_size,
                           stamp.st_mtime_ns, stamp.st_ctime_ns,
                           hashlib.file_digest(stream, 'sha256').hexdigest()))
    identity = [3, mode, MATUGEN_FLAGS,
                str(binary), stat.st_dev, stat.st_ino, stat.st_size, stat.st_mtime_ns,
                stat.st_ctime_ns, hashes, settings, rice]
    key = hashlib.sha256(json.dumps(identity, sort_keys=True).encode()).hexdigest()
    cache = Path(os.environ.get('XDG_CACHE_HOME') or str(Path.home() / '.cache'))
    return cache / 'desktop-wallpaper/matugen-v1' / (key + '.json')


def cached_matugen_outputs(cache, names):
    try:
        if cache is None or cache.stat().st_size > 1024 * 1024:
            return None
        record = json.loads(cache.read_text())
        if not isinstance(record, dict) or record.get('schema_version') != 1:
            return None
        outputs = record.get('outputs')
        if (not isinstance(outputs, dict) or set(outputs) != names
                or not all(isinstance(value, str) and value for value in outputs.values())):
            return None
        digest = hashlib.sha256(json.dumps(outputs, sort_keys=True).encode()).hexdigest()
        return outputs if record.get('sha256') == digest else None
    except (OSError, ValueError, UnicodeError):
        return None


def configured_matugen_outputs(config_dir):
    """Resolve every configured Matugen output so transaction backups stay complete."""
    source = config_dir / 'matugen/config.toml'
    settings = tomllib.loads(source.read_text()) if source.is_file() else {}
    home_config = Path.home() / '.config'
    outputs = set(MATUGEN_OUTPUTS + MATUGEN_QUICKSHELL_OUTPUTS)
    for template in settings.get('templates', {}).values():
        output = template.get('output_path')
        if not output:
            continue
        output_path = Path(output).expanduser()
        if output_path.is_relative_to(home_config):
            output_path = config_dir / output_path.relative_to(home_config)
        elif not output_path.is_absolute():
            output_path = source.parent / output_path
        output_path = Path(os.path.abspath(output_path))
        try:
            outputs.add(str(output_path.relative_to(config_dir)))
        except ValueError:
            raise RuntimeError('Matugen outputs must stay inside the managed config directory')
    return tuple(sorted(outputs))


def render_matugen(wallpaper, config_dir, mode, backend=None):
    source = config_dir / 'matugen/config.toml'
    settings = tomllib.loads(source.read_text())
    wallpaper_options = settings.get('config', {}).get('wallpaper')
    if wallpaper_options is not None and wallpaper_options.get('set', True):
        raise RuntimeError('Matugen wallpaper changes bypass the transaction; set config.wallpaper.set=false')
    home_config = Path.home() / '.config'
    output_names = configured_matugen_outputs(config_dir)
    outputs = {config_dir / name for name in output_names}
    for template in settings.get('templates', {}).values():
        if any(template.get(hook) for hook in ('pre_hook', 'post_hook')):
            raise RuntimeError('Matugen template hooks need backup paths before transactional theme generation')
        for key in ('input_path', 'output_path'):
            if key not in template: continue
            path = Path(template[key]).expanduser()
            if path.is_relative_to(home_config):
                path = config_dir / path.relative_to(home_config)
            elif not path.is_absolute():
                path = source.parent / path
            path = Path(os.path.abspath(path))
            if key == 'input_path':
                path = path.resolve()
            if key == 'output_path' and path not in outputs:
                raise RuntimeError('Additional Matugen outputs need backup paths before theme generation')
            template[key] = str(path)
    templates = settings.get('templates', {})
    names = {str(Path(template['output_path']).relative_to(config_dir)) for template in templates.values()}
    rice = {}
    for scheme_mode in ('dark', 'light'):
        scheme = token_module().load_scheme(scheme_mode)
        roles = {**scheme['neutral'], **scheme['semantic'], **scheme['terminal']}
        for color in roles.values():
            token_module().hex_to_srgb(color)
        rice[scheme_mode] = {role: {'color': color} for role, color in roles.items()}
    rice['default'] = rice[mode]
    try:
        cache = matugen_cache_path(wallpaper, source, settings, mode, rice) if names else None
    except (OSError, ValueError):
        cache = None  # Cache availability must never prevent normal generation.
    rendered = cached_matugen_outputs(cache, names)
    if rendered is None:
        with tempfile.TemporaryDirectory(prefix='matugen-config-') as directory:
            scratch = Path(directory)
            staged_templates = {}
            for key, template in templates.items():
                name = Path(template['output_path']).relative_to(config_dir)
                staged_templates[key] = dict(template, output_path=str(scratch / name))
            staged_settings = dict(settings, templates=staged_templates)
            config = scratch / 'config.toml'
            config.write_text('\n'.join(f'{json.dumps(key, ensure_ascii=False)} = {inline_toml(value)}'
                                        for key, value in staged_settings.items()))
            command(['matugen', 'image', str(wallpaper), '--config', str(config),
                     '--import-json-string', json.dumps({'rice': rice}), '--mode', mode, *MATUGEN_FLAGS])
            rendered = {name: (scratch / name).read_bytes().decode('utf-8') for name in names}
        try:
            # Do not retain output if an input changed while Matugen was working.
            if cache is not None and matugen_cache_path(wallpaper, source, settings, mode, rice) == cache:
                record = dict(schema_version=1, outputs=rendered,
                              sha256=hashlib.sha256(json.dumps(rendered, sort_keys=True).encode()).hexdigest())
                atomic_write(cache, json.dumps(record, ensure_ascii=False).encode(), track=False)
                cache_retention().prune(cache.parent, 128)
        except (OSError, ValueError):
            pass
    for name, value in rendered.items():
        target = (config_dir / name).resolve()
        contents = value.encode()
        if not target.is_file() or target.read_bytes() != contents:
            atomic_write(target, contents)


_CURRENT_MODE = None


def detect_backend(backend_opt=None):
    return 'quickshell'


def generate_hyprland_lua(palette_json, mode):
    scheme = token_module().load_scheme(mode)
    colors = {**scheme['neutral'], **scheme['semantic']}
    def rgb(hex_code):
        return f'rgb({hex_code.lstrip("#")})'
    primary = rgb(colors['accent'])
    surface = rgb(colors['surface'])
    on_surface = rgb(colors['text_primary'])
    secondary = rgb(colors['surface_high'])
    on_secondary = on_surface
    error = rgb(colors['danger'])
    on_error = rgb(colors['on_danger'])
    inactive = rgb(colors['outline'])
    active = rgb(colors['outline_strong'])
    focus = rgb(token_module().wallpaper_accent(palette_json[mode].get('mDynamicAccent'), colors))

    return f"""-- Generated by Rice's Dark/Light theme transaction.

local primary = "{primary}"
local surface = "{surface}"
local on_surface = "{on_surface}"
local secondary = "{secondary}"
local on_secondary = "{on_secondary}"
local error = "{error}"
local on_error = "{on_error}"

local function apply_theme()
    hl.config({{
        general = {{
            col = {{
                active_border = "{active}",
                inactive_border = "{inactive}",
            }},
        }},
        group = {{
            col = {{
                border_active = "{active}",
                border_inactive = "{inactive}",
                border_locked_active = error,
                border_locked_inactive = surface,
            }},

            groupbar = {{
                col = {{
                    active = secondary,
                    inactive = surface,
                    locked_active = error,
                    locked_inactive = surface,
                }},
                text_color = on_secondary,
                text_color_inactive = on_surface,
                text_color_locked_active = on_error,
                text_color_locked_inactive = on_surface,
            }},
        }},
    }})
    hl.window_rule({{
        name = "rice-maximized-accent",
        match = {{ fullscreen_state_internal = 1, focus = true }},
        border_color = "{focus}",
    }})
end

return {{
    colors = {{
        primary = primary,
        surface = surface,
        on_surface = on_surface,
        secondary = secondary,
        on_secondary = on_secondary,
        error = error,
        on_error = on_error,
    }},
    apply_theme = apply_theme
}}
"""


def palette_for(wallpaper, config_dir, backend=None, target_mode=None):
    mode = target_mode or _CURRENT_MODE
    if mode not in ('dark', 'light'):
        state_dir = Path(os.environ.get('XDG_STATE_HOME', str(Path.home() / '.local/state')))
        try:
            mode = json.loads(adaptive_path(state_dir).read_text()).get('mode')
        except (OSError, ValueError, AttributeError):
            pass
    if mode not in ('dark', 'light'):
        if shutil.which('gsettings'):
            try:
                scheme = command(['gsettings', 'get', 'org.gnome.desktop.interface', 'color-scheme'])
                if 'prefer-light' in scheme:
                    mode = 'light'
                elif 'prefer-dark' in scheme:
                    mode = 'dark'
            except Exception:
                pass
    if mode not in ('dark', 'light'):
        mode = 'dark'

    palette_path = config_dir / 'rice/theme/matugen.json'
    previous_palette = palette_path.read_bytes() if palette_path.is_file() else None
    render_matugen(wallpaper, config_dir, mode)

    try:
        palette_json = json.loads(palette_path.read_text())
    except (OSError, ValueError):
        palette_json = {}

    for scheme in ('dark', 'light'):
        colors = palette_json.get(scheme) if isinstance(palette_json, dict) else None
        if not isinstance(colors, dict) or not isinstance(colors.get('mDynamicAccent'), str) \
                or re.fullmatch(r'#[0-9a-fA-F]{6}', colors['mDynamicAccent']) is None:
            raise ValueError(f'Matugen palette is missing a valid {scheme} accent')
    lua_code = generate_hyprland_lua(palette_json, mode).encode()
    target = (config_dir / 'hypr/rice-theme.lua').resolve()
    if not target.is_file() or target.read_bytes() != lua_code:
        atomic_write(target, lua_code)

    changed = previous_palette != (palette_path.read_bytes() if palette_path.is_file() else None)
    config = {'theme': {'source': 'wallpaper', 'matugen_palette': 'matugen', 'mode': mode}}
    return palette_json, config, [], changed, mode



def sync_toolkit_settings(config_dir, mode):
    """Set the toolkit mode while keeping unrelated application settings."""
    icons = 'Papirus-Dark' if mode == 'dark' else 'Papirus'
    gtk_theme = 'adw-gtk3-dark' if mode == 'dark' else 'adw-gtk3'
    icon_dirs = [
        Path('/usr/share/icons'),
        Path(os.environ.get('XDG_DATA_HOME', Path.home() / '.local/share')) / 'icons',
        Path.home() / '.icons',
    ]
    icon_available = any((d / icons).is_dir() for d in icon_dirs)

    for app in ('gtk-3.0', 'gtk-4.0', 'qt5ct', 'qt6ct'):
        path = config_dir / app / ('settings.ini' if app.startswith('gtk') else f'{app}.conf')
        if not path.parent.is_dir() or (app.startswith('qt') and not path.is_file()):
            continue
        ini = configparser.ConfigParser(interpolation=None)
        ini.optionxform = str
        ini.read(path)
        section = 'Settings' if app.startswith('gtk') else 'Appearance'
        if not ini.has_section(section): ini.add_section(section)
        if app.startswith('gtk'):
            ini[section]['gtk-theme-name'] = gtk_theme
            ini[section]['gtk-application-prefer-dark-theme'] = str(int(mode == 'dark'))
        if app.startswith('qt'):
            ini[section]['custom_palette'] = 'true'
            ini[section]['color_scheme_path'] = str(config_dir / app / 'colors/rice.conf')
        if icon_available:
            ini[section]['gtk-icon-theme-name' if app.startswith('gtk') else 'icon_theme'] = icons
        output = io.StringIO()
        ini.write(output, space_around_delimiters=False)
        target = path.resolve()
        contents = (output.getvalue().rstrip() + '\n').encode()
        try:
            unchanged = target.read_bytes() == contents
        except OSError:
            unchanged = False
        if not unchanged:
            atomic_write(target, contents)
    appearance = {'gtk-theme': gtk_theme, 'color-scheme': f'prefer-{mode}'}
    if icon_available:
        appearance['icon-theme'] = icons
    return appearance


def publish_appearance(settings, previous):
    snapshot = ACTIVE_SNAPSHOT.get()
    for key, value in settings.items():
        if key in previous and previous[key].strip("'") != value:
            if snapshot is not None:
                current = command(['gsettings', 'get', 'org.gnome.desktop.interface', key])
                if current != previous[key]:
                    raise RuntimeError(f'Appearance setting changed during theme update: {key}')
                snapshot.appearance_writes[key] = value
                snapshot.save_intent()
            command(['gsettings', 'set', 'org.gnome.desktop.interface', key, value])


def theme_snapshot_paths(config_dir, state_dir):
    names = ['hypr/current_wallpaper', 'hypr/rice-theme.lua', 'gtk-3.0/settings.ini',
             'gtk-4.0/settings.ini', 'qt5ct/qt5ct.conf', 'qt6ct/qt6ct.conf']
    outputs = configured_matugen_outputs(config_dir)
    return [config_dir / p for p in (*names, *outputs)] + [adaptive_path(state_dir)]


def reload_compositor():
    if os.environ.get('HYPRLAND_INSTANCE_SIGNATURE') or shutil.which('hyprctl'):
        command(['hyprctl', 'reload', 'config-only'])
        errors = command(['hyprctl', 'configerrors'])
        if errors:
            raise RuntimeError(errors)


def rollback(snapshot, *, reload_config=False, restore_wallpaper=None):
    failures = []
    try:
        snapshot.restore()
    except Exception as error:
        failures.append(str(error))
    steps = [restore_wallpaper] if restore_wallpaper is not None else []
    if reload_config and not failures:
        steps.append(reload_compositor)
    for step in steps:
        try:
            step()
        except Exception as error:
            failures.append(str(error))
    if failures:
        print(f'Rollback incomplete; snapshot retained at {snapshot.directory}:', *failures, sep='\n', file=sys.stderr)
    return not failures


def apply(wallpaper, config_dir, state_dir, runtime, backend='quickshell', target_mode=None):
    global _CURRENT_MODE
    _CURRENT_MODE = target_mode
    link = config_dir / 'hypr/current_wallpaper'
    old_wallpaper = link.resolve() if os.path.lexists(link) else None
    snapshot = Snapshot(theme_snapshot_paths(config_dir, state_dir), state_dir, link_only=(link,), track_writes=True)
    snapshot.mark_pending(wallpaper=str(old_wallpaper) if old_wallpaper else '')
    palette_path = config_dir / 'rice/theme/matugen.json'
    previous_revision = hashlib.sha256(palette_path.read_bytes()).hexdigest() if palette_path.is_file() else None
    changed_backend = False
    try:
        skip_transition = wallpaper_reduce_motion(config_dir)
        image = ['swww', 'img', str(wallpaper), '--transition-type']
        deadline = None
        changed_backend = True
        if skip_transition:
            command([*image, 'none'])
        else:
            duration_sec = 1.8
            command([*image, 'grow', '--transition-pos', 'center', '--transition-fps', str(transition_fps()),
                     '--transition-duration', str(duration_sec), '--transition-bezier', '.54,0,.34,.99'])
            deadline = time.monotonic() + duration_sec + 0.05
        with snapshot.publishing():
            _, _, _, _, mode = palette_for(wallpaper, config_dir, target_mode=target_mode)
            adaptive, revision = stage_adaptive_theme(wallpaper, config_dir, mode)
            if deadline is not None:
                remaining = deadline - time.monotonic()
                if remaining > 0:
                    time.sleep(remaining)
            appearance = sync_toolkit_settings(config_dir, mode)
            reload_compositor()
            publish_appearance(appearance, snapshot.appearance)
            atomic_link(link, str(wallpaper))
            atomic_write(adaptive_path(state_dir), adaptive)
        snapshot.finish()
        print('WALLPAPER_AND_THEME_OK', wallpaper, '\nBACKUP', snapshot.directory)
        return revision
    except (Exception, Interrupted) as cause:
        def restore_wallpaper():
            if not old_wallpaper or not old_wallpaper.is_file():
                raise RuntimeError('Previous wallpaper is unknown; backend recovery cannot be verified')
            command(['swww', 'img', str(old_wallpaper), '--transition-type', 'none'])

        restored = rollback(snapshot, reload_config=True,
                            restore_wallpaper=restore_wallpaper if changed_backend else None)
        if restored: snapshot.finish()
        if restored:
            print('RESTORED_SNAPSHOT', snapshot.directory, file=sys.stderr)
        raise TransactionError(str(cause), restored, previous_revision) from cause


def wallpaper_changed(config_dir, state_dir, runtime, mode_changed=False, backend='quickshell', target_mode=None):
    global _CURRENT_MODE
    _CURRENT_MODE = target_mode
    link = config_dir / 'hypr/current_wallpaper'
    runtime.mkdir(parents=True, exist_ok=True)
    with (runtime / 'rice-wallpaper-apply.lock').open('a') as lock:
        acquire_request_lock(lock)
        Snapshot.recover_pending(config_dir, state_dir)
        wallpaper = link.resolve(strict=True)
        if not wallpaper.is_file():
            raise ValueError('Wallpaper path is invalid')
        snapshot = Snapshot(theme_snapshot_paths(config_dir, state_dir), state_dir, link_only=(link,), track_writes=True)
        snapshot.mark_pending()
        try:
            with snapshot.publishing():
                _, _, _, _, mode = palette_for(wallpaper, config_dir, target_mode=target_mode)
                adaptive, _ = stage_adaptive_theme(wallpaper, config_dir, mode)
                appearance = sync_toolkit_settings(config_dir, mode)
                reload_compositor()
                publish_appearance(appearance, snapshot.appearance)
                atomic_write(adaptive_path(state_dir), adaptive)
        except (Exception, Interrupted):
            if rollback(snapshot, reload_config=True): snapshot.finish()
            raise
        snapshot.finish()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    action = parser.add_mutually_exclusive_group()
    action.add_argument('--apply-wallpaper', action='store_true')
    action.add_argument('--wallpaper-changed', action='store_true')
    action.add_argument('--theme-mode-changed', action='store_true',
                        help='Synchronize palette outputs for the current wallpaper and theme mode')
    parser.add_argument('wallpaper', nargs='?')
    parser.add_argument('--request-id', default=None, help='Opaque carousel request identifier')
    parser.add_argument('--json', action='store_true', help='Emit one final transaction outcome as JSON')
    parser.add_argument('--backend', choices=['auto', 'quickshell'], default='quickshell',
                        help='Desktop shell backend for theme synchronization')
    parser.add_argument('--mode', choices=['dark', 'light'], default=None,
                        help='Target theme mode (dark or light)')
    args = parser.parse_args()
    home = Path(os.path.expanduser('~'))
    config_dir = Path(os.environ.get('XDG_CONFIG_HOME', str(home / '.config')))
    state_dir = Path(os.environ.get('XDG_STATE_HOME', str(home / '.local/state')))
    runtime = Path(os.environ.get('XDG_RUNTIME_DIR', str(state_dir / 'desktop-wallpaper/runtime')))
    record = {'schema_version': 1, 'request_id': args.request_id or uuid.uuid4().hex,
              'status': 'failed', 'wallpaper': os.path.abspath(os.path.expanduser(
                  args.wallpaper or str(config_dir / 'hypr/current_wallpaper'))),
              'palette_revision': None, 'error_code': 'invalid_wallpaper'}
    try:
        if not re.fullmatch(r'[A-Za-z0-9_-]{1,80}', record['request_id']):
            record['error_code'] = 'invalid_request'
            raise ValueError('Request identifier must contain 1–80 letters, digits, underscores or hyphens')
        if (args.json or args.request_id) and not args.apply_wallpaper:
            record['error_code'] = 'invalid_request'
            raise ValueError('Request acknowledgment requires --apply-wallpaper')
        runtime.mkdir(parents=True, exist_ok=True)
        backend = detect_backend(args.backend)
        if args.wallpaper_changed or args.theme_mode_changed:
            wallpaper_changed(config_dir, state_dir, runtime, mode_changed=args.theme_mode_changed, backend=backend, target_mode=args.mode)
            return 0
        with (runtime / 'rice-wallpaper-apply.lock').open('a') as lock:
            if args.apply_wallpaper:
                record['error_code'] = 'transaction_busy'
            acquire_request_lock(lock)
            record['error_code'] = 'invalid_wallpaper'
            def checked_image(path):
                image = path.expanduser().resolve(strict=True)
                if not image.is_file() or '\n' in str(image) or '\r' in str(image):
                    raise ValueError('Wallpaper must be a regular image file with a single-line path')
                return image
            # An invalid explicit request cannot finish a pending transaction.
            requested = checked_image(Path(args.wallpaper)) if args.wallpaper else None
            Snapshot.recover_pending(config_dir, state_dir, replacement=requested if args.apply_wallpaper else None)
            wallpaper = requested or checked_image(config_dir / 'hypr/current_wallpaper')
            record['error_code'] = 'apply_failed'
            if args.apply_wallpaper:
                with contextlib.redirect_stdout(sys.stderr) if args.json else contextlib.nullcontext():
                    record['palette_revision'] = apply(wallpaper, config_dir, state_dir, runtime, backend=backend, target_mode=args.mode)
                record.update(status='applied', error_code=None)
            else:
                snap = Snapshot(theme_snapshot_paths(config_dir, state_dir), state_dir,
                                link_only=(config_dir / 'hypr/current_wallpaper',), track_writes=True)
                snap.mark_pending(reload_config=False)
                try:
                    with snap.publishing():
                        _, _, _, _, mode = palette_for(wallpaper, config_dir, target_mode=args.mode)
                        adaptive, _ = stage_adaptive_theme(wallpaper, config_dir, mode)
                        atomic_write(adaptive_path(state_dir), adaptive)
                except (Exception, Interrupted):
                    if rollback(snap): snap.finish()
                    raise
                snap.finish()
        return 0
    except (Exception, Interrupted) as error:
        if isinstance(error, TransactionError):
            record.update(status='rolled_back' if error.rolled_back else 'failed',
                          palette_revision=error.palette_revision,
                          error_code='apply_failed' if error.rolled_back else 'rollback_incomplete')
        print('Wallpaper/theme update failed:', error, file=sys.stderr)
        return 1
    finally:
        if args.json:
            print(json.dumps(record, ensure_ascii=False, sort_keys=True))


def terminate(signum, _frame):
    raise Interrupted(f'Theme update interrupted by {signal.Signals(signum).name}')


if __name__ == '__main__':
    signal.signal(signal.SIGTERM, terminate)
    signal.signal(signal.SIGINT, terminate)
    sys.exit(main())

