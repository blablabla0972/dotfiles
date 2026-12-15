"""Exercise ShellRoot modal dispatch with native QML objects and fake monitors."""
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest

from test_island_monitor_dispatch import extract_qml_block

ROOT = Path(__file__).resolve().parents[1]
SHELL = ROOT / "config/quickshell/rice-shell/shell.qml"
ISLAND_STATE = ROOT / "config/quickshell/rice-shell/island/IslandState.js"


@unittest.skipUnless(shutil.which("qml6"), "qml6 required")
class ModalOwnershipTest(unittest.TestCase):
    def test_one_interactive_modal_and_explicit_same_target_toggle(self):
        source = SHELL.read_text()
        names = ("instanceOnScreen", "hasInteractiveModal", "dismissOtherModals",
                 "toggleClipboard", "toggleLauncher", "toggleDashboard", "togglePowerMenu", "toggleSideDrawer",
                 "stepWindowSwitcher")
        functions = []
        for name in names:
            marker = f"    function {name}("
            functions.append(extract_qml_block(source, marker))
        functions[0] = functions[0].replace("Hyprland.focusedMonitor", "fakeHyprland.focusedMonitor")
        functions[3] = (functions[3].replace("Quickshell.screens", "fakeScreens")
                        .replace("Hyprland.focusedMonitor", "fakeHyprland.focusedMonitor"))

        with tempfile.TemporaryDirectory(prefix="rice-modal-owner-") as directory:
            base = Path(directory)
            shutil.copyfile(ISLAND_STATE, base / "IslandState.js")
            main = base / "main.qml"
            main.write_text('''import QtQuick
import "./IslandState.js" as IslandState
Item {
    id: root
    property int modalGeneration: 0
    property var islandInstances: [left, right]
    property var barInstances: [tray]
    QtObject { id: tray; property bool trayFocused: false; function releaseTray() { trayFocused = false; } }
    property var fakeScreens: [screenA, screenB]
    property var launcherInstances: [launcher]
    property var powerMenuInstances: [power]
    property var switcherInstances: [switcherA, switcherB]
    property var connectivityMenuInstances: [networkMenu]
    QtObject {
        id: clipboard
        property bool presented: false
        property bool busy: false
        property bool pastePending: false
        property int dismissals: 0
        function dismiss() { dismissals++; if (!busy && !pastePending) presented = false; }
        function showOn(screen) { presented = true; }
    }
    QtObject { id: networkMenu; property bool opened: false; function close() { opened = false; } }
    QtObject { id: fakeHyprland; property var focusedMonitor: screenA }
    QtObject { id: screenA; property string name: "A" }
    QtObject { id: screenB; property string name: "B" }
    QtObject {
        id: switcherA
        property var targetScreen: screenA
        property bool visible: false
        property int steps: 0
        function open(direction) { visible = true; steps = direction; }
        function step(direction) { steps += direction; }
        function dismiss() { visible = false; }
    }
    QtObject {
        id: switcherB
        property var targetScreen: screenB
        property bool visible: false
        function dismiss() { visible = false; }
    }
    QtObject {
        id: left
        property var targetScreen: screenA
        property bool dashboardExpanded: false
        property bool isPinned: false
        property bool activityExpanded: false
        property string dashboardCurrentTab: "Home"
        property string drawer: ""
        function dismissDashboard() { dashboardExpanded = false; }
        function collapse() { isPinned = false; activityExpanded = false; }
        function toggleDashboard(tab) {
            if (dashboardExpanded && dashboardCurrentTab === tab) dashboardExpanded = false;
            else { dashboardExpanded = true; dashboardCurrentTab = tab; }
        }
        function toggleSideDrawer(type) {
            if (!dashboardExpanded || dashboardCurrentTab !== "Home") toggleDashboard("Home");
            drawer = drawer === type ? "" : type;
        }
    }
    QtObject {
        id: right
        property var targetScreen: screenB
        property bool dashboardExpanded: false
        property bool isPinned: false
        property bool activityExpanded: false
        property string dashboardCurrentTab: "Home"
        property string drawer: ""
        function dismissDashboard() { dashboardExpanded = false; }
        function collapse() { isPinned = false; activityExpanded = false; }
        function toggleDashboard(tab) {
            if (dashboardExpanded && dashboardCurrentTab === tab) dashboardExpanded = false;
            else { dashboardExpanded = true; dashboardCurrentTab = tab; }
        }
        function toggleSideDrawer(type) {
            if (!dashboardExpanded || dashboardCurrentTab !== "Home") toggleDashboard("Home");
            drawer = drawer === type ? "" : type;
        }
    }
    QtObject {
        id: launcher
        property bool closing: false
        property var targetScreen: screenA
        property bool visible: false
        function dismiss() { visible = false; }
        function toggle() { visible = !visible; }
    }
    QtObject {
        id: power
        property var targetScreen: screenB
        property bool opened: false
        property bool visible: false
        function dismissMenu(immediate) {
            opened = false;
            if (immediate) visible = false;
        }
        function toggle() {
            if (opened) dismissMenu(false);
            else { opened = true; visible = true; }
        }
    }
''' + "\n".join(functions) + '''
    Timer {
        interval: 30; running: true; repeat: false
        onTriggered: {
            right.isPinned = true;
            if (!root.hasInteractiveModal()) throw new Error("Pinned media must own the modal");
            right.isPinned = false;
            right.activityExpanded = true;
            if (!root.hasInteractiveModal()) throw new Error("Expanded activity must own the modal");
            root.toggleLauncher(screenA);
            tray.trayFocused = true;
            root.dismissOtherModals(launcher);
            if (tray.trayFocused) throw Error("Launcher must release tray focus");
            if (right.activityExpanded || !launcher.visible)
                throw new Error("Launcher must release activity focus and dismissal surface");
            root.toggleLauncher(screenA);
            left.dashboardExpanded = true;
            right.isPinned = true;
            launcher.visible = true;
            clipboard.presented = true;
            networkMenu.opened = true;
            clipboard.busy = true;
            root.togglePowerMenu(screenB);
            if (power.opened || !clipboard.presented || clipboard.dismissals)
                throw new Error("busy clipboard allowed Power handoff or cancelled its transaction");
            launcher.visible = false;
            left.dashboardExpanded = false;
            root.toggleLauncher(screenA);
            if (!clipboard.presented || clipboard.dismissals || launcher.visible)
                throw new Error("busy clipboard allowed Launcher handoff");
            root.toggleDashboard("Home", screenA);
            if (left.dashboardExpanded || !clipboard.presented)
                throw new Error("busy clipboard allowed Dashboard handoff");
            root.stepWindowSwitcher(1);
            if (switcherA.visible) throw new Error("busy clipboard allowed Switcher handoff");
            clipboard.busy = false;
            clipboard.pastePending = true;
            root.togglePowerMenu(screenB);
            if (power.opened || !clipboard.presented)
                throw new Error("deferred paste lost ownership");
            clipboard.pastePending = false;
            root.togglePowerMenu(screenB);
            if (left.dashboardExpanded || right.isPinned || launcher.visible || clipboard.presented || networkMenu.opened || !power.visible)
                throw new Error("opening Power did not dismiss the other modal owners");
            if (!root.hasInteractiveModal()) throw new Error("Power was not recognized as modal");
            root.togglePowerMenu(screenB);
            if (power.opened || !power.visible || root.hasInteractiveModal())
                throw new Error("Power exit did not release logical ownership");
            launcher.visible = true;
            launcher.closing = true;
            if (root.hasInteractiveModal()) throw new Error("Closing Launcher intercepted modal routing");
            launcher.closing = false;
            root.togglePowerMenu(screenB);
            if (!power.opened || launcher.visible)
                throw new Error("Power did not reopen or take ownership during exit");
            root.togglePowerMenu(screenB);
            root.toggleDashboard("Home", screenA);
            root.toggleDashboard("System", screenA);
            if (!left.dashboardExpanded || left.dashboardCurrentTab !== "System")
                throw new Error("Dashboard tab switch closed or lost the target");
            root.toggleDashboard("System", screenA);
            if (left.dashboardExpanded) throw new Error("same-tab Dashboard toggle did not close");
            power.opened = true;
            power.visible = true;
            root.toggleLauncher(screenA);
            if (power.visible || !launcher.visible) throw new Error("Launcher did not take modal ownership");
            root.toggleLauncher(screenA);
            if (launcher.visible) throw new Error("same-target Launcher toggle did not close");
            root.toggleSideDrawer("wifi", screenB);
            if (!right.dashboardExpanded || right.dashboardCurrentTab !== "Home" || right.drawer !== "wifi")
                throw new Error("drawer did not open on its target monitor");
            root.toggleSideDrawer("wifi", screenB);
            if (right.drawer !== "") throw new Error("same drawer toggle did not close");
            root.toggleSideDrawer("bogus", screenB);
            if (right.drawer !== "" || right.dashboardCurrentTab !== "Home")
                throw new Error("unknown drawer changed dashboard state");
            right.dashboardCurrentTab = "System";
            root.toggleSideDrawer("wifi", screenB);
            if (right.dashboardCurrentTab !== "Home" || right.drawer !== "wifi")
                throw new Error("drawer from System did not route through Home");
            root.stepWindowSwitcher(1);
            if (!switcherA.visible || switcherB.visible || right.dashboardExpanded
                    || !root.hasInteractiveModal())
                throw new Error("Switcher did not take modal ownership on focused screen");
            fakeHyprland.focusedMonitor = screenB;
            root.stepWindowSwitcher(1);
            root.stepWindowSwitcher(-1);
            if (switcherA.steps !== 1 || switcherB.visible)
                throw new Error("Repeated hotkeys did not step on original screen");
            root.toggleLauncher(screenA);
            if (switcherA.visible || !launcher.visible)
                throw new Error("Launcher did not dismiss switcher");
            Qt.exit(73);
        }
    }
}
''')
            env = os.environ.copy()
            env.update(QT_QPA_PLATFORM="offscreen", QT_QUICK_BACKEND="software", NO_AT_BRIDGE="1")
            result = subprocess.run(["qml6", "-f", str(main), "--quit-after", "2000"],
                                    env=env, capture_output=True, text=True, timeout=4)
            self.assertEqual(result.returncode, 73, result.stdout + result.stderr)


if __name__ == "__main__":
    unittest.main()
