"""Profile selection must never hide collection errors or a missing workload."""
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import unittest


class ProfileGates(unittest.TestCase):
    def test_discovery_errors_precede_filtering(self):
        for name in ('list', 'unit', 'integration', 'wayland', 'performance'):
            with self.subTest(profile=name):
                result = self.profile(name, 'raise ImportError("broken fixture")')
                self.assertNotEqual(result.returncode, 0)
                self.assertIn('broken fixture', result.stderr)

    def test_performance_requires_executed_workload(self):
        for action, success in [('pass', True), ('self.skipTest("missing Qt")', False), ('self.fail()', False)]:
            code = 'import unittest\nclass Motion(unittest.TestCase):\n    def test_frame(self): ' + action
            self.assertEqual(self.profile('performance', code).returncode == 0, success, action)
        self.assertNotEqual(self.profile('performance', '').returncode, 0)

    def profile(self, name, code):
        with tempfile.TemporaryDirectory() as temp:
            script = shutil.copy(Path(__file__).with_name('suite_profiles.py'), temp)
            Path(temp, 'test_dashboard_motion.py').write_text(code)
            return subprocess.run([sys.executable, script, name], capture_output=True, text=True, timeout=10)
