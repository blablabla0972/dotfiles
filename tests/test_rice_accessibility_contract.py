"""Keep modal focus, labels and reduced-motion contracts explicit."""
from pathlib import Path
import unittest

ROOT = Path(__file__).resolve().parents[1]
CONTRACT = {
    "launcher/Launcher.qml": ("Accessible.name", "forceActiveFocus", "Keys.onPressed", "reducedMotion"),
    "dashboard/Dashboard.qml": ("Accessible.name", "forceActiveFocus", "Keys.onEscapePressed", "reduceMotion"),
    "settings/SettingsWindow.qml": ("Accessible.name", "forceActiveFocus", "Keys.onEscapePressed", "reducedMotion"),
    "overlays/ClipboardHistory.qml": ("Accessible.name", "forceActiveFocus", "Shortcut", "reducedMotion"),
    "dashboard/PowerMenu.qml": ("Accessible.name", "forceActiveFocus", "Keys.onPressed", "reduceMotion"),
}


class RiceAccessibilityContractTests(unittest.TestCase):
    def test_modal_contracts_have_focus_labels_keyboard_escape_and_motion_switch(self):
        for relative, markers in CONTRACT.items():
            text = (ROOT / "config/quickshell/rice-shell" / relative).read_text()
            with self.subTest(relative=relative):
                for marker in markers:
                    self.assertIn(marker, text)

    def test_clipboard_close_control_is_named(self):
        text = (ROOT / "config/quickshell/rice-shell/overlays/ClipboardHistory.qml").read_text()
        self.assertIn('Accessible.name: qsTr("Đóng lịch sử clipboard")', text)

    def test_modal_contracts_restore_focus_and_disable_motion(self):
        files = {
            "launcher/Launcher.qml": ("searchInput.forceActiveFocus()", "reducedMotion ? 0 :"),
            "dashboard/Dashboard.qml": ("dashboardWindow.forceActiveFocus()", "!dashboardWindow.reduceMotion"),
            "settings/SettingsWindow.qml": ("currentPage.heading.forceActiveFocus()", "!root.reducedMotion"),
            "overlays/ClipboardHistory.qml": ("search.forceActiveFocus()", "!root.reducedMotion"),
            "dashboard/PowerMenu.qml": ("keyTarget.forceActiveFocus", "property bool reduceMotion"),
        }
        for relative, markers in files.items():
            text = (ROOT / "config/quickshell/rice-shell" / relative).read_text()
            with self.subTest(relative=relative):
                for marker in markers:
                    self.assertIn(marker, text)


if __name__ == "__main__":
    raise SystemExit(unittest.main())
