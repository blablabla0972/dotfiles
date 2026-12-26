import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import time
import unittest


ROOT = Path(__file__).resolve().parents[1]
QUICKSHELL = os.getenv("RICE_TEST_QUICKSHELL") or shutil.which("quickshell")
SCRIPT = ROOT / "config/hypr/scripts/rice-profile.sh"


class RiceProfileScriptTests(unittest.TestCase):
    def run_script(self, args, home, stub, supply):
        env = {
            **os.environ,
            "HOME": str(home),
            "XDG_RUNTIME_DIR": str(home.parent / "runtime"),
            "RICE_PROFILE_POWER_SUPPLY_DIR": str(supply),
            "PATH": f"{stub.parent}:{os.environ['PATH']}",
        }
        result = subprocess.run(["bash", str(SCRIPT), *args], env=env,
                                capture_output=True, text=True, timeout=5)
        self.assertEqual(result.returncode, 0, result.stderr)
        return result.stdout.strip()

    def test_set_and_restore_preserve_the_original_native_profile(self):
        with tempfile.TemporaryDirectory(prefix="rice-profile-") as directory:
            root = Path(directory)
            home, runtime, supply, bin_dir = [root / name for name in ("home", "runtime", "supply", "bin")]
            for path in (home, runtime, supply, bin_dir):
                path.mkdir()
            (supply / "BAT0").mkdir()
            (supply / "BAT0/status").write_text("Discharging\n")
            state = home / "profile-state"
            current = root / "current"
            current.write_text("balanced\n")
            stub = bin_dir / "powerprofilesctl"
            stub.write_text("""#!/bin/sh
case "$1" in
  get) cat "$RICE_CURRENT" ;;
  set) printf '%s\\n' "$2" > "$RICE_CURRENT" ;;
  *) exit 2 ;;
esac
""")
            stub.chmod(0o700)
            os.environ["RICE_CURRENT"] = str(current)
            try:
                env = {**os.environ, "RICE_CURRENT": str(current)}
                subprocess.run(["bash", str(SCRIPT), "capture"], env={**env, "HOME": str(home),
                                "XDG_RUNTIME_DIR": str(runtime), "PATH": f"{bin_dir}:{os.environ['PATH']}"},
                               check=True, capture_output=True, text=True)
                self.run_script(["set", "battery-saver"], home, stub, supply)
                self.assertEqual(current.read_text().strip(), "power-saver")
                self.run_script(["restore"], home, stub, supply)
                self.assertEqual(current.read_text().strip(), "balanced")
                self.assertFalse((runtime / "rice-profile/original").exists())
            finally:
                os.environ.pop("RICE_CURRENT", None)

    def test_invalid_profile_does_not_change_state(self):
        with tempfile.TemporaryDirectory(prefix="rice-profile-invalid-") as directory:
            root = Path(directory)
            for name in ("home", "runtime", "supply", "bin"):
                (root / name).mkdir()
            current = root / "current"
            current.write_text("balanced\n")
            stub = root / "bin/powerprofilesctl"
            stub.write_text("#!/bin/sh\n[ \"$1\" = get ] && cat \"$RICE_CURRENT\" || printf '%s\\n' \"$2\" > \"$RICE_CURRENT\"\n")
            stub.chmod(0o700)
            result = subprocess.run(["bash", str(SCRIPT), "set", "broken"], env={
                **os.environ, "HOME": str(root / "home"), "XDG_RUNTIME_DIR": str(root / "runtime"),
                "PATH": f"{stub.parent}:{os.environ['PATH']}", "RICE_CURRENT": str(current)},
                capture_output=True, text=True, timeout=5)
            self.assertEqual(result.returncode, 2)
            self.assertEqual(current.read_text(), "balanced\n")

    def test_capture_failure_blocks_native_change(self):
        with tempfile.TemporaryDirectory(prefix="rice-profile-capture-failure-") as directory:
            root = Path(directory)
            for name in ("home", "runtime", "bin"):
                (root / name).mkdir()
            marker = root / "set-called"
            stub = root / "bin/powerprofilesctl"
            stub.write_text(f"#!/bin/sh\n[ \"$1\" = set ] && touch '{marker}'\n[ \"$1\" = get ] && exit 1\n")
            stub.chmod(0o700)
            result = subprocess.run(["bash", str(SCRIPT), "set", "battery-saver"], env={
                **os.environ, "HOME": str(root / "home"), "XDG_RUNTIME_DIR": str(root / "runtime"),
                "PATH": f"{stub.parent}:{os.environ['PATH']}"}, capture_output=True, text=True)
            self.assertNotEqual(result.returncode, 0)
            self.assertFalse(marker.exists())

    def test_failed_native_readback_keeps_restore_guard(self):
        with tempfile.TemporaryDirectory(prefix="rice-profile-readback-") as directory:
            root = Path(directory)
            for name in ("home", "runtime", "bin"):
                (root / name).mkdir()
            current = root / "current"
            current.write_text("balanced\n")
            stub = root / "bin/powerprofilesctl"
            stub.write_text("#!/bin/sh\nif [ \"$1\" = get ]; then cat \"$RICE_CURRENT\"; else :; fi\n")
            stub.chmod(0o700)
            env = {**os.environ, "HOME": str(root / "home"), "XDG_RUNTIME_DIR": str(root / "runtime"),
                   "PATH": f"{stub.parent}:{os.environ['PATH']}", "RICE_CURRENT": str(current)}
            result = subprocess.run(["bash", str(SCRIPT), "set", "battery-saver"], env=env,
                                    capture_output=True, text=True)
            self.assertNotEqual(result.returncode, 0)
            guard = root / "runtime/rice-profile/original"
            self.assertEqual(guard.read_text().strip(), "balanced")
            current.write_text("performance")
            (guard.parent / "applied").write_text("performance")
            for args in (["restore"], ["manual", "battery-saver"]):
                result = subprocess.run(["bash", str(SCRIPT), *args], env=env, capture_output=True, timeout=5)
                self.assertNotEqual(result.returncode, 0)
                self.assertEqual(guard.read_text().strip(), "balanced")

    def test_manual_readback_failure_rolls_back_native_profile(self):
        with tempfile.TemporaryDirectory(prefix="rice-profile-manual-rollback-") as directory:
            root = Path(directory)
            for name in ("home", "runtime", "bin"):
                (root / name).mkdir()
            current = root / "current"
            current.write_text("balanced\n")
            stub = root / "bin/powerprofilesctl"
            stub.write_text("""#!/bin/sh
if [ "$1" = get ]; then
    if [ -f "$RICE_CURRENT.fail" ]; then rm "$RICE_CURRENT.fail"; exit 1; fi
    cat "$RICE_CURRENT"; exit 0
fi
if [ "$1" = set ]; then
    echo "$2" > "$RICE_CURRENT"
    [ "$2" = performance ] && touch "$RICE_CURRENT.fail"
    exit 0
fi
exit 2
""")
            stub.chmod(0o700)
            env = {**os.environ, "HOME": str(root / "home"), "XDG_RUNTIME_DIR": str(root / "runtime"),
                   "PATH": f"{stub.parent}:{os.environ['PATH']}", "RICE_CURRENT": str(current)}
            result = subprocess.run(["bash", str(SCRIPT), "manual", "performance"], env=env,
                                    capture_output=True, text=True, timeout=5)
            self.assertNotEqual(result.returncode, 0)
            self.assertEqual(current.read_text().strip(), "balanced")

    def test_automatic_profile_preserves_external_change(self):
        with tempfile.TemporaryDirectory() as directory:
            base = Path(directory)
            stub = base / "powerprofilesctl"
            stub.write_text('#!/bin/sh\nif [ "$1" = get ]; then cat "$HOME/current"; else echo "$2" > "$HOME/current"; fi\n')
            stub.chmod(0o700)
            current = base / "current"
            current.write_text("balanced")
            env = dict(os.environ, HOME=directory, XDG_RUNTIME_DIR=directory, PATH=f"{base}:{os.environ['PATH']}")

            def run(*args):
                subprocess.run([SCRIPT, *args], check=True, env=env, capture_output=True, timeout=5)

            run("capture")
            current.write_text("power-saver")
            run("set", "gaming")
            run("set", "coding-focus")
            run("restore")
            self.assertEqual(current.read_text().strip(), "power-saver")
            run("set", "gaming")
            current.write_text("balanced")
            run("restore")
            self.assertEqual(current.read_text().strip(), "balanced")

    def test_release_wins_over_an_inflight_capture(self):
        with tempfile.TemporaryDirectory(prefix="rice-profile-race-") as directory:
            root = Path(directory)
            home, runtime, bin_dir = [root / name for name in ("home", "runtime", "bin")]
            for path in (home, runtime, bin_dir):
                path.mkdir()
            stub = bin_dir / "powerprofilesctl"
            stub.write_text("""#!/bin/sh
touch "$HOME/started"
while [ ! -e "$HOME/proceed" ]; do sleep 0.01; done
echo balanced
""")
            stub.chmod(0o700)
            env = {**os.environ, "HOME": str(home), "XDG_RUNTIME_DIR": str(runtime),
                   "PATH": f"{bin_dir}:{os.environ['PATH']}"}
            with subprocess.Popen(["bash", str(SCRIPT), "capture"], env=env) as capture:
                for _ in range(100):
                    if (home / "started").exists():
                        break
                    time.sleep(0.01)
                self.assertTrue((home / "started").exists())
                with subprocess.Popen(["bash", str(SCRIPT), "release"], env=env) as release:
                    try:
                        with self.assertRaises(subprocess.TimeoutExpired):
                            release.wait(timeout=0.1)
                    finally:
                        (home / "proceed").touch()
                    self.assertEqual(capture.wait(timeout=5), 0)
                    self.assertEqual(release.wait(timeout=5), 0)
            self.assertFalse((runtime / "rice-profile/original").exists())

    def test_lock_timeout_fails_without_changing_profile(self):
        with tempfile.TemporaryDirectory(prefix="rice-profile-lock-") as directory:
            root = Path(directory)
            for name in ("home", "runtime", "bin"):
                (root / name).mkdir()
            current = root / "current"
            current.write_text("balanced\n")
            stub = root / "bin/powerprofilesctl"
            stub.write_text("#!/bin/sh\n[ \"$1\" = get ] && cat \"$RICE_CURRENT\"\n")
            stub.chmod(0o700)
            env = {**os.environ, "HOME": str(root / "home"), "XDG_RUNTIME_DIR": str(root / "runtime"),
                   "PATH": f"{stub.parent}:{os.environ['PATH']}", "RICE_CURRENT": str(current)}
            lock = root / "runtime/rice-profile/.lock"
            lock.parent.mkdir(parents=True)
            with lock.open("w") as held:
                import fcntl
                fcntl.flock(held, fcntl.LOCK_EX | fcntl.LOCK_NB)
                result = subprocess.run(["bash", str(SCRIPT), "capture"], env=env,
                                        capture_output=True, text=True, timeout=6)
            self.assertNotEqual(result.returncode, 0)
            self.assertFalse((root / "runtime/rice-profile/original").exists())

    def test_release_drops_the_restore_guard_without_changing_profile(self):
        with tempfile.TemporaryDirectory(prefix="rice-profile-release-") as directory:
            root = Path(directory)
            home, runtime, bin_dir = [root / name for name in ("home", "runtime", "bin")]
            for path in (home, runtime, bin_dir):
                path.mkdir()
            current = root / "current"
            current.write_text("balanced\n")
            stub = bin_dir / "powerprofilesctl"
            stub.write_text("#!/bin/sh\n[ \"$1\" = get ] && cat \"$RICE_CURRENT\" || printf '%s\\n' \"$2\" > \"$RICE_CURRENT\"\n")
            stub.chmod(0o700)
            env = {**os.environ, "HOME": str(home), "XDG_RUNTIME_DIR": str(runtime),
                   "PATH": f"{bin_dir}:{os.environ['PATH']}", "RICE_CURRENT": str(current)}
            subprocess.run(["bash", str(SCRIPT), "capture"], env=env, check=True,
                           capture_output=True, text=True)
            subprocess.run(["bash", str(SCRIPT), "release"], env=env, check=True,
                           capture_output=True, text=True)
            self.assertEqual(current.read_text(), "balanced\n")
            self.assertFalse((runtime / "rice-profile/original").exists())

    @unittest.skipUnless(QUICKSHELL, "quickshell binary unavailable")
    def test_qml_profiles_switch_context_and_restore_native_state(self):
        with tempfile.TemporaryDirectory(prefix="rice-profile-qml-") as directory:
            base = Path(directory)
            services = base / "services"
            services.mkdir()
            (services / "RiceProfiles.qml").write_text((ROOT / "config/quickshell/rice-shell/services/RiceProfiles.qml").read_text())
            (services / "qmldir").write_text("singleton RiceProfiles 1.0 RiceProfiles.qml\n")
            (base / "shell.qml").write_text('''
import QtQuick
import Quickshell
import Quickshell.Services.UPower
import "services"
ShellRoot {
    QtObject {
        id: telemetry
        property int profile: PowerProfile.Balanced
        property bool hasPerformanceProfile: true
        property bool usingBattery: false
        property int charge: 100
        property int writes: 0
        function setProfile(value) { profile = value; writes++; }
    }
    Timer {
        property int step: 0
        interval: 40; running: true; repeat: true
        onTriggered: {
            const profiles = RiceProfiles;
            switch (step) {
            case 0:
                profiles.telemetry = telemetry;
                profiles.select("battery-saver");
                if (profiles.reduceMotion || !profiles.pendingProfile) return Qt.exit(2);
                break;
            case 1:
                if (!profiles.pendingProfile || profiles.reduceMotion) return Qt.exit(3);
                telemetry.profile = PowerProfile.PowerSaver;
                break;
            case 2:
                if (profiles.pendingProfile) return;
                if (!profiles.reduceMotion || profiles.automatic) return Qt.exit(4);
                profiles.setAutomatic(true);
                profiles.evaluate({class: "steam_app"});
                if (profiles.activeProfile !== "battery-saver" || !profiles.pendingProfile) return Qt.exit(5);
                telemetry.profile = PowerProfile.Performance;
                break;
            case 3:
                if (profiles.pendingProfile) return;
                if (profiles.activeProfile !== "gaming" || !profiles.automatic) return Qt.exit(6);
                profiles.evaluate({});
                if (!profiles.pendingProfile || profiles.activeProfile !== "gaming") return Qt.exit(7);
                break;
            case 4:
                telemetry.profile = PowerProfile.PowerSaver;
                break;
            case 5:
                if (profiles.pendingProfile) return;
                if (profiles.activeProfile !== "battery-saver" || profiles.error) return Qt.exit(8);
                telemetry.profile = PowerProfile.Balanced;
                if (profiles.activeProfile !== "balanced" || profiles.reduceMotion) return Qt.exit(9);
                profiles.select("coding-focus");
                break;
            case 6:
                if (profiles.pendingProfile) return;
                if (profiles.activeProfile !== "coding-focus" || !profiles.reduceMotion) return Qt.exit(10);
                profiles.select("performance");
                profiles.select("battery-saver");
                telemetry.profile = PowerProfile.Performance;
                break;
            case 7:
                if (profiles.pendingProfile !== "battery-saver") return;
                telemetry.profile = PowerProfile.PowerSaver;
                break;
            case 8:
                if (profiles.pendingProfile) return;
                if (profiles.activeProfile !== "battery-saver" || profiles.error) return Qt.exit(11);
                profiles.select("performance");
                break;
            case 9:
                if (profiles.pendingProfile) return;
                if (!profiles.error || profiles.activeProfile !== "battery-saver"
                        || profiles.manualProfile !== "battery-saver") return Qt.exit(12);
                profiles.error = "";
                profiles.start();
                break;
            case 10:
                if (!profiles.error) return;
                if (profiles.error !== "Could not inspect the focused window." || profiles.pendingProfile
                        || profiles.activeProfile !== "battery-saver") return Qt.exit(14);
                console.log("RICE_PROFILE_QML_PASS");
                Qt.quit();
            }
            step++;
        }
    }
    Timer { interval: 6800; running: true; onTriggered: Qt.exit(13) }
}
''')
            (base / "current").write_text("balanced")
            stub = base / "powerprofilesctl"
            stub.write_text("""#!/bin/sh
case "$1" in
  get) cat "$HOME/current" ;;
  set)
    if [ "$2" = performance ]; then
        if [ -e "$HOME/twice" ]; then exit 1; fi
        if [ -e "$HOME/once" ]; then touch "$HOME/twice"; fi
        touch "$HOME/once"
    fi
    echo "$2" >> "$HOME/writes"
    echo "$2" > "$HOME/current" ;;
  *) exit 2 ;;
esac
""")
            stub.chmod(0o700)
            hyprctl = base / "hyprctl"
            hyprctl.write_text("#!/bin/sh\nexit 1\n")
            hyprctl.chmod(0o700)
            env = dict(os.environ, HOME=str(base), PATH=f"{base}:{os.environ['PATH']}", XDG_CONFIG_HOME=str(base / "config"),
                       XDG_STATE_HOME=str(base / "state"), XDG_RUNTIME_DIR=str(base / "runtime"),
                       RICE_PROFILE_SCRIPT=str(SCRIPT), QT_QPA_PLATFORM="offscreen",
                       QT_QUICK_BACKEND="software", NO_AT_BRIDGE="1")
            (base / "runtime").mkdir(mode=0o700)
            result = subprocess.run([os.environ.get("RICE_TEST_QUICKSHELL", QUICKSHELL), "--path", str(base / "shell.qml"), "--no-color"],
                                    env=env, capture_output=True, text=True, timeout=8)
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
            self.assertNotIn("ReferenceError", result.stdout + result.stderr)
            self.assertIn("RICE_PROFILE_QML_PASS", result.stdout + result.stderr)
            self.assertEqual((base / "writes").read_text().splitlines(),
                             ["power-saver", "performance", "power-saver", "balanced", "performance", "power-saver"])
            self.assertFalse((base / "runtime/rice-profile/original").exists())


if __name__ == "__main__":
    unittest.main()
