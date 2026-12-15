"""Run the real wrapper against local stand-ins for both builds."""
import os
from pathlib import Path
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]


class QuickshellRuntime(unittest.TestCase):
    def test_never_start_incompatible_binary(self):
        with tempfile.TemporaryDirectory() as directory:
            base = Path(directory)
            packaged = base / 'packaged'
            rebuilt = base / '.runtime/quickshell/current/bin/quickshell'
            wrapper = base / 'bin/quickshell'
            wrapper.parent.mkdir()
            wrapper.write_text((ROOT / 'bin/quickshell').read_text().replace(
                '/usr/bin/quickshell', str(packaged)))
            wrapper.chmod(0o700)
            alias = base / 'qs'
            alias.symlink_to(wrapper)
            for executable, name in ((packaged, 'SYSTEM'), (rebuilt, 'LOCAL')):
                executable.parent.mkdir(exist_ok=True, parents=True)
                executable.write_text('#!/bin/sh\n'
                                      f'if [ "$1" = --private-check-compat ]; then exit "${name}"; fi\n'
                                      f'printf "%s\\n" {name} "$@"\n')
                executable.chmod(0o700)
            for system, local, expected in [(0, 0, 'SYSTEM'), (0, 1, 'SYSTEM'),
                                            (1, 0, 'LOCAL'), (1, 1, None)]:
                with self.subTest(system=system, local=local):
                    result = subprocess.run([alias, '-p', 'a b'], capture_output=True, text=True,
                                            env=dict(os.environ, SYSTEM=str(system), LOCAL=str(local)))
                    if expected:
                        self.assertEqual(result.returncode, 0, result.stderr)
                        self.assertEqual(result.stdout.splitlines(), [expected, '-p', 'a b'])
                    else:
                        self.assertNotEqual(result.returncode, 0)
                        self.assertFalse(result.stdout)
                        self.assertIn('Qt', result.stderr)
