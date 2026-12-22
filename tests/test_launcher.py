"""Tests for Quickshell App Launcher and Top Bar Integration."""
from pathlib import Path
import unittest

ROOT = Path(__file__).resolve().parents[1]
LAUNCHER_QML = ROOT / "config/quickshell/rice-shell/launcher/Launcher.qml"
BAR_QML = ROOT / "config/quickshell/rice-shell/bar/Bar.qml"
SHELL_QML = ROOT / "config/quickshell/rice-shell/shell.qml"
BINDS_LUA = ROOT / "config/hypr/config/binds.lua"


class QuickshellAppLauncherTest(unittest.TestCase):
    def visibility_handler(self, content):
        # SearchInput below the window handler processes explicit key events.
        block, end, _ = content.split("\n    onVisibleChanged: {", 1)[1].partition("\n    }")
        self.assertTrue(end)
        return block

    def test_launcher_desktop_entries_native_api(self):
        self.assertTrue(LAUNCHER_QML.exists(), "Launcher.qml must exist")
        content = LAUNCHER_QML.read_text()

        # Must use DesktopEntries.applications (native Quickshell singleton)
        self.assertIn("DesktopEntries.applications", content)
        # Must NOT use Quickshell.applications (does not exist in Quickshell 0.3.2)
        self.assertNotIn("Quickshell.applications", content)

    def test_launcher_categories_and_zero_state(self):
        content = LAUNCHER_QML.read_text()

        # Categories
        for cat in ["All", "Internet", "Development", "Multimedia", "System", "Settings"]:
            self.assertIn(f'"{cat}"', content)

        # Zero state method without pinned separation
        self.assertIn("readonly property var zeroStateApps:", content)
        self.assertNotIn("isPinnedApp", content)
        self.assertNotIn('text: "Pinned"', content)

    def test_launcher_command_runner(self):
        content = LAUNCHER_QML.read_text()

        # Command runner with '>'
        self.assertIn('mode === ">"', content)
        self.assertIn("executeCommand", content)

    def test_launcher_reset_is_owned_by_visible_transition(self):
        content = LAUNCHER_QML.read_text()
        toggle = content.split("function toggle(): void {", 1)[1].split("function cycleCategory", 1)[0]
        visible_changed = self.visibility_handler(content)

        self.assertNotIn("searchText =", toggle)
        self.assertTrue("if (visible)" in visible_changed, "visible transition must guard opening resets")
        for reset in (
            'searchText = "";',
            'selectedCategory = "All";',
            "searchInput.forceActiveFocus();",
            "resetSelection()",
        ):
            self.assertTrue(reset in visible_changed, f"visible transition must restore {reset}")
        reset_selection = content.split("function resetSelection(): void {", 1)[1].split("}", 1)[0]
        self.assertIn("selectedIndex = filteredApps.length ? 0 : -1;", reset_selection)
        self.assertIn("appList.positionViewAtBeginning()", reset_selection)

    def test_launcher_commands_share_the_acknowledged_execution_path(self):
        content = LAUNCHER_QML.read_text()
        execute_command = content.split("function executeCommand(cmd: string): void {", 1)[1].split("function isFavorite(", 1)[0]

        self.assertIn("universalActions.startApplication(", execute_command)
        self.assertIn('terminal, "-e", "bash", "-c", cmd', execute_command)
        self.assertNotIn("execDetached", execute_command)
        self.assertNotIn("dismiss();", execute_command)

    def test_launcher_shell_execution_requires_explicit_command_mode(self):
        content = LAUNCHER_QML.read_text()
        launch_selected = content.split("function launchSelected(): void {", 1)[1].split("onSelectedIndexChanged:", 1)[0]

        command_branch = launch_selected.split('if (mode === ">" && item.kind === "command") {', 1)[1].split("} else", 1)[0]
        self.assertLess(command_branch.index("needsConfirmation(query"), command_branch.index("executeCommand(item.command)"))
        self.assertEqual(launch_selected.count("executeCommand("), 1)
        self.assertTrue(
            "else launchApp(item);" in launch_selected and "else item.execute();" in launch_selected,
            "app results must use DesktopEntry.execute when the detached context is unavailable",
        )
        self.assertNotIn("executeCommand(item.name)", launch_selected)

    def test_launcher_does_not_execute_commands_when_opened(self):
        content = LAUNCHER_QML.read_text()
        visible_changed = self.visibility_handler(content)

        self.assertFalse("launchSelected()" in visible_changed, "opening the launcher must not activate a result")
        self.assertFalse("executeCommand(" in visible_changed, "opening the launcher must not run a command")
        self.assertIn("case Qt.Key_Return:", content, "commands remain explicitly user-triggered")

    def test_launcher_preserves_escape_and_outside_close(self):
        content = LAUNCHER_QML.read_text()
        escape = content.split("case Qt.Key_Escape:", 1)[1].split("case Qt.Key_Return:", 1)[0]

        self.assertIn("dismiss();", escape, "Escape must dismiss the launcher")
        self.assertIn("launcherWindow.dismiss()", content, "outside click must dismiss the launcher")

    def test_launcher_has_explicit_dismiss_method(self):
        content = LAUNCHER_QML.read_text()

        dismiss = content.split("function dismiss(): void {", 1)[1].split("function cycleCategory", 1)[0]
        self.assertIn("closing = true;", dismiss)
        self.assertIn("closingSnapshot =", dismiss)
        closing = content.split("onClosingChanged: {", 1)[1].split("onReducedMotionChanged:", 1)[0]
        self.assertIn("reveal.retarget();", closing)
        self.assertIn("onFinished: if (launcherWindow.closing) launcherWindow.visible = false", content)

    def test_launcher_keyboard_navigation(self):
        content = LAUNCHER_QML.read_text()

        # Essential keyboard handlers
        self.assertIn("case Qt.Key_Escape:", content)
        self.assertIn("case Qt.Key_Return:", content)
        self.assertIn("case Qt.Key_Down:", content)
        self.assertIn("case Qt.Key_Up:", content)
        self.assertIn("case Qt.Key_Tab:", content)
        self.assertIn("cycleCategory", content)

    def test_launcher_layershell_input_mask(self):
        content = LAUNCHER_QML.read_text()

        # Prevent fullscreen click trapping when closed
        self.assertIn("mask: Region", content)
        self.assertIn("launcherWindow.visible && !launcherWindow.closing ? scrim : null", content)

    def test_bar_launcher_wiring(self):
        self.assertTrue(BAR_QML.exists(), "Bar.qml must exist")
        bar_content = BAR_QML.read_text()

        # Bar signals
        self.assertIn("signal requestLauncher()", bar_content)
        self.assertIn("signal requestDashboard(string tab)", bar_content)
        self.assertIn("barRoot.requestLauncher()", bar_content)

        # Shell wiring
        shell_content = SHELL_QML.read_text()
        self.assertIn("onRequestLauncher", shell_content)
        self.assertIn("root.toggleLauncher(modelData)", shell_content)
        self.assertIn("root.instanceOnScreen(launcherInstances, screen)", shell_content.replace("instanceOnScreen(launcherInstances, screen)", "root.instanceOnScreen(launcherInstances, screen)"))
        launcher_delegate = shell_content.split("id: screenLauncher", 1)[1].split("Component.onCompleted", 1)[0]
        for binding in ("store: launcherStore", "sharedIndex: root.launcherIndex", "actionStatuses: root.launcherActionStatuses"):
            self.assertIn(binding, launcher_delegate)

    def test_hyprland_binds_hotkeys(self):
        self.assertTrue(BINDS_LUA.exists(), "binds.lua must exist")
        content = BINDS_LUA.read_text()

        self.assertRegex(content, r'\+ Space".*toggleLauncher')
        self.assertRegex(content, r'\+ period".*toggleEmoji')
        emoji = SHELL_QML.read_text().split("function toggleEmoji()", 1)[1].split("\n        }", 1)[0]
        self.assertIn('launcher.selectMode("emoji: ")', emoji)
        self.assertIn('launcher.activeRequest.scope === "emoji"', emoji)
        self.assertIn("root.dismissOtherModals(launcher)", emoji)
        self.assertIn("toggleDashboard", content)


if __name__ == "__main__":
    unittest.main()
