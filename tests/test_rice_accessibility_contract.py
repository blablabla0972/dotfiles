"""Guard accessible modal names and the escape, focus and motion wiring between components."""
from pathlib import Path
import unittest

SHELL = Path(__file__).resolve().parents[1] / "config/quickshell/rice-shell"


class RiceAccessibilityContractTests(unittest.TestCase):
    def test_modal_roles_and_names(self):
        for path, role, name in (
            ("launcher/Launcher.qml", "Pane", 'qsTr("Application launcher")'),
            ("dashboard/Dashboard.qml", "Pane", 'qsTr("Dashboard")'),
            ("dashboard/PowerMenu.qml", "Pane", 'qsTr("Power menu")'),
            ("overlays/ClipboardHistory.qml", "Dialog", 'qsTr("Lịch sử clipboard")'),
            ("settings/SettingsWindow.qml", "Dialog", "root.title"),
        ):
            with self.subTest(path=path):
                source = " ".join((SHELL / path).read_text().split())
                self.assertIn(f"Accessible.role: Accessible.{role} Accessible.name: {name}", source)

    def test_clipboard_close_control_is_named(self):
        source = (SHELL / "overlays/ClipboardHistory.qml").read_text()
        self.assertIn('Accessible.name: qsTr("Đóng lịch sử clipboard")', source)

    def test_modal_focus_escape_and_motion(self):
        for path, focus, escape, motion in (
            ("launcher/Launcher.qml", "searchInput.forceActiveFocus()", "case Qt.Key_Escape:", "reducedMotion ? 0 :"),
            ("dashboard/Dashboard.qml", "dashboardWindow.forceActiveFocus()", "onActivated: dashboardWindow.handleEscape()", "tabEntrance.stop()"),
            ("settings/SettingsWindow.qml", "currentPage.heading.forceActiveFocus()", "Keys.onEscapePressed", "!root.reducedMotion"),
            ("overlays/ClipboardHistory.qml", "search.forceActiveFocus()", 'sequence: "Escape"', "!root.reducedMotion"),
            ("dashboard/PowerMenu.qml", "keyTarget.forceActiveFocus", "function handleEscape()", "property bool reduceMotion"),
            ("island/Island.qml", "sessionMenu.opened", "sessionMenu.handleEscape()", "reduceMotion: islandWindow.reduceMotion"),
        ):
            with self.subTest(path=path):
                source = (SHELL / path).read_text()
                for binding in (focus, escape, motion):
                    self.assertIn(binding, source)
