"""Exercise the real bar layout with isolated monitor, tray, and capture data."""
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import tempfile
import unittest

from qml_fixture import SHELL, copy_component, isolated_qs_env, offline_material


QML_TEST = shutil.which("/usr/lib/qt6/bin/qmltestrunner") or shutil.which("qmltestrunner")
TRAY_ICON = ("iVBORw0KGgoAAAANSUhEUgAAABAAAAAQAgMAAABinRfyAAAADFBMVEUAAAB0i9N0i9N0i9P67f9aAAAA"
             "A3RSTlMAKLP1Q4hCAAAAKUlEQVQI12NggAPG/f8nMLD///+Fgfv//x8M/P///yFAgNWBdYD1ggAAeYUl0pUhRtIAAAAASUVORK5CYII=")


@unittest.skipUnless(QML_TEST, "Qt Quick Test runner required")
class BarWidthTest(unittest.TestCase):
    def test_width_budget_and_overflow(self):
        with tempfile.TemporaryDirectory(prefix="rice-bar-width-") as directory:
            base = Path(directory)
            offline_material(base)
            theme = base / "theme/Tokens.qml"
            theme.write_text(theme.read_text().replace(
                'readonly property string mode: (isValid && parsedData.mode) ? parsedData.mode : "dark"',
                'property string mode: "dark"'))
            copy_component(base, "island/IslandState.js")
            for name in ("Bar", "BarButton", "BarSurface", "CaptureIndicators", "Workspaces", "StatusTray"):
                relative = f"bar/{name}.qml"
                copy_component(base, relative)
                path = base / relative
                source = re.sub(r"^import Quickshell.*\n", "", path.read_text(), flags=re.M)
                source = source.replace("required property ShellScreen", "required property var")
                source = source.replace("required property ShellPresentation", "required property var")
                source = source.replace("required property SystemTrayItem", "required property var")
                if name == "Bar":
                    source = source.replace("PanelWindow {", "Item {", 1)
                    source = re.sub(r"    mask: Region \{[\s\S]*?^    \}\n", "", source, count=1, flags=re.M)
                    source = re.sub(r"^    (screen:|color:|exclusiveZone:|anchors \{|WlrLayershell\.).*\n",
                                    "", source, flags=re.M)
                    if "margins.top:" in source:
                        source = source.replace("margins.top:", "property int barY:")
                    else:
                        source = source.replace("id: barRoot", "id: barRoot\n    property int barY: 0")
                    for id_name in ("workspacesSurface", "statusSurface", "workspaceOverflow",
                                    "statusOverflow", "clockPill"):
                        source = source.replace(f"id: {id_name}", f'id: {id_name}\n objectName: "{id_name}"')
                if name == "BarButton":
                    source = re.sub(r"    PopupWindow \{[\s\S]*\n    \}", "    Item { id: tooltip; visible: false }", source)
                if name in ("Workspaces", "StatusTray"):
                    source = source.replace("import \"../theme\"", 'import "../theme"\nimport "../services"')
                if name == "Workspaces":
                    source = source.replace("width: 19", 'objectName: "workspace-title-" + wsBadge.wsId\n width: 19')
                path.write_text(source)

            (base / "bar/TrayContextMenu.qml").write_text('''import QtQuick
QtObject { property var anchorWindow; property var owner; property bool visible: false
    property var shortcuts: []
    function openShortcuts(icon, actions) { owner = icon; shortcuts = actions; visible = true; }
    function openMenu(menu, x, y, icon) { owner = icon; visible = true; } function closeMenu() { visible = false; owner = null; } }
''')
            (base / "bar/SystemClock.qml").write_text('''import QtQuick
QtObject {
    enum Precision { Minutes, Seconds }
    property int precision
    property date date: new Date(2026, 11, 13, 12, 34, 56)
}
''')
            (base / "services").mkdir()
            mocks = {
                "Networking": '''property bool wifiEnabled: true
                    property bool wifiHardwareEnabled: true
                    property bool canCheckConnectivity: false
                    property var devices: ({ values: [] })''',
                "Bluetooth": "property var defaultAdapter: null",
                "SystemTelemetry": "property var battery: ({ state: 0 }); property bool hasBattery: true; property int charge: 83",
                "UPowerDeviceState": "enum State { Unknown, Charging }",
                "ScreenRecorder": "property bool recording: true",
                "CaptureActivity": 'property bool monitoringAvailable: true; property var active: ["microphone", "camera", "screen"]',
                "SystemTray": '''property int clicks: 0
                    property var items: Array.from({length: 9}, (_, i) => ({
                        id: i === 0 ? "nm-applet" : String(i),
                        icon: "data:image/png;base64,@TRAY_ICON@",
                        onlyMenu: false, hasMenu: false,
                        activate: () => clicks++
                    }))''',
                "Hyprland": '''signal rawEvent(var event)
                    property var workspaces: ({ values: [] })
                    function monitorFor(screen) { return screen.monitor; }''',
                "Quickshell": '''property var lastBounds: []
                    function execDetached(args) { lastBounds = args; }''',
            }
            for name, body in mocks.items():
                body = body.replace("@TRAY_ICON@", TRAY_ICON)
                (base / f"services/{name}.qml").write_text(f"pragma Singleton\nimport QtQuick\nQtObject {{ {body} }}\n")
            (base / "services/qmldir").write_text("".join(f"singleton {name} 1.0 {name}.qml\n" for name in mocks))

            connectivity = (SHELL / "dashboard/ConnectivityMenu.qml").read_text()
            popup_top = next(line.split("margins.top:", 1)[1].strip()
                             for line in connectivity.splitlines() if "margins.top:" in line)
            (base / "tst_bar.qml").write_text(r'''import QtQuick
import QtTest
import "bar"
import "services"
import "theme"
import "island/IslandState.js" as Island

TestCase {
    id: test
    name: "RiceBar"
    when: windowShown
    visible: true
    width: 1920
    height: 108
    readonly property string captureDir: @CAPTURE@
    readonly property var monitor: QtObject {
        property string name: "panel"
        property var lastIpcObject: ({ id: 4 })
        property var activeWorkspace: Hyprland.workspaces.values[0]
    }
    readonly property var presentation: ({
        showTray: true, showConnectivity: true, showBattery: true, showClockSeconds: true
    })
    property int dashboardRequests: 0
    property real requestedAnchorX: -1
    readonly property int connectivityTop: @POPUP_TOP@

    Rectangle {
        id: fixture
        width: 360
        height: test.height
        color: Tokens.mode === "dark" ? "#20232e" : "#d4dbea"
        Bar {
            id: bar
            width: fixture.width
            height: implicitHeight
            y: barY
            targetScreen: ({ width: fixture.width, height: 900, devicePixelRatio: 1.25, monitor: test.monitor })
            presentation: test.presentation
            reduceMotion: true
            onRequestDashboard: () => test.dashboardRequests++
            onRequestConnectivityMenu: (type, anchorItem) => {
                test.requestedAnchorX = anchorItem.mapToItem(bar, anchorItem.width / 2, 0).x;
                connectivityMenuPage = type;
            }
        }
        Rectangle {
            id: capsule
            anchors.horizontalCenter: parent.horizontalCenter
            y: 6
            width: Island.targetDimensions(Island.State.ACTIVITY).width
            height: 32
            radius: 16
            color: Tokens.mode === "dark" ? "#14161e" : "#f1f4fa"
            Text {
                anchors.fill: parent
                anchors.leftMargin: 12
                anchors.rightMargin: 12
                verticalAlignment: Text.AlignVCenter
                horizontalAlignment: Text.AlignHCenter
                elide: Text.ElideRight
                text: "Đang tập trung · Tổng hợp báo cáo cuối tuần"
                color: Tokens.text_primary
            }
        }
    }

    function initTestCase() {
        Hyprland.workspaces = { values: Array.from({length: 12}, (_, i) => ({
            id: i + 1, name: i === 0 ? "Nghiên cứu giao diện làm việc" : String(i + 1),
            monitor: { name: "panel" }, lastIpcObject: { windows: i % 3 }
        })) };
    }
    function test_capture() {
        if (!captureDir) return;
        for (const width of [360, 800, 1080, 1920]) {
            fixture.width = width;
            for (const mode of ["dark", "light"]) {
                Tokens.mode = mode;
                waitForRendering(fixture);
                grabImage(fixture).save(captureDir + "/" + width + "-" + mode + ".png");
            }
        }
        Tokens.mode = "dark";
    }

    function test_capsulesDoNotOccupyIsland() {
        const left = findChild(bar, "workspacesSurface");
        const right = findChild(bar, "statusSurface");
        const collisions = [];
        for (const width of [360, 800, 1080, 1920]) {
            fixture.width = width;
            waitForRendering(fixture);
            const sameRow = bar.y < capsule.y + capsule.height;
            console.log("BAR_BOUNDS " + JSON.stringify({width: width, y: bar.y,
                leftEnd: left.x + left.width, islandStart: capsule.x, islandEnd: capsule.x + capsule.width,
                rightStart: right.x, rightEnd: right.x + right.width}));
            if (left.x + left.width > right.x || (sameRow
                    && (left.x + left.width > capsule.x || right.x < capsule.x + capsule.width)))
                collisions.push(width);
        }
        compare(collisions, []);
    }

    function test_firstTrayTargetFitsAtTheSharedRowBreakpoint() {
        const status = findChild(bar, "statusOverflow");
        const tray = findChild(bar, "bar-system-tray");
        fixture.width = 720;
        waitForRendering(fixture);
        verify(bar.y >= capsule.y + capsule.height);
        fixture.width = 800;
        waitForRendering(fixture);
        compare(bar.y, 0);
        verify(status.width >= 2 * 26 + 4);
        mouseClick(tray, 13, 14);
        compare(SystemTray.clicks, 1);
        SystemTray.clicks = 0;
    }

    function test_statusShortcuts() {
        bar.connectivityMenuPage = "";
        fixture.width = 1920;
        waitForRendering(fixture);
        const tray = findChild(bar, "bar-system-tray");
        const actions = [];
        const collect = route => actions.push(route);
        bar.requestSettings.connect(collect);
        for (const [name, route] of [["bar-connectivity", "network#wifi"], ["bar-bluetooth", "bluetooth"],
                ["bar-battery", "power-input#battery"], ["clockPill", "shell#shell-showClockSeconds"]]) {
            const icon = findChild(bar, name);
            mouseClick(icon, icon.width / 2, icon.height / 2, Qt.RightButton);
            compare(tray.contextMenu.owner, icon);
            verify(tray.contextMenu.visible);
            tray.contextMenu.shortcuts[0].triggered();
            compare(actions.pop(), route);
            tray.contextMenu.closeMenu();
        }
        bar.requestSettings.disconnect(collect);
        compare(bar.connectivityMenuPage, "");
    }

    function test_trayKeyboard() {
        SystemTray.clicks = 0;
        fixture.width = 800;
        bar.focusTray();
        verify(bar.trayFocused);
        keyClick(Qt.Key_Tab);
        keyClick(Qt.Key_Backtab);
        keyClick(Qt.Key_Return);
        compare(SystemTray.clicks, 1);
        SystemTray.clicks = 0;
        verify(!bar.trayFocused);
        bar.focusTray();
        keyClick(Qt.Key_Escape);
        verify(!bar.trayFocused);
    }

    function test_overflowKeepsPrivacyClockAndWorkspaceBounds() {
        fixture.width = 360;
        const viewport = findChild(bar, "workspaceOverflow");
        const tools = findChild(bar, "statusOverflow");
        verify(viewport !== null && tools !== null);
        tryVerify(() => viewport.interactive && tools.interactive);
        compare(connectivityTop, bar.y + bar.implicitHeight);
        compare(findChild(bar, "workspace-title-1").text, "1");
        for (const type of ["microphone", "camera", "screen"])
            verify(findChild(bar, "bar-capture-" + type).visible, type);
        mouseClick(findChild(bar, "clockPill"));
        compare(dashboardRequests, 1);
        mouseClick(findChild(bar, "bar-system-tray"), 13, 14);
        compare(SystemTray.clicks, 1);
        const net = findChild(bar, "bar-connectivity");
        net.forceActiveFocus();
        tryVerify(() => tools.contentX > 0);
        verify(net.mapToItem(tools, net.width, 0).x <= tools.width + 1);
        const scrolled = tools.contentX;
        bar.connectivityMenuPage = "wifi";
        verify(!tools.interactive && tools.clip);
        compare(tools.contentX, scrolled);
        bar.connectivityMenuPage = "";
        verify(tools.interactive);

        waitForRendering(fixture);
        viewport.contentX = 67;
        const registered = () => Quickshell.lastBounds[2] || "";
        tryVerify(() => registered().includes("{4,") && !registered().includes("{1,"));
        const bounds = registered().match(/\{\d+,[\d.]+,[\d.]+\}/g)
            .map(match => match.slice(1, -1).split(",").map(Number));
        const left = viewport.mapToItem(null, 0, 0).x;
        verify(bounds.length > 0 && bounds.every(([, x, width]) => x >= left - 0.01
            && x + width <= left + viewport.width + 0.01));
        fixture.width = 1920;
        tryVerify(() => !viewport.interactive && !tools.interactive);
        compare(viewport.contentX, 0);
        compare(tools.contentX, 0);
        monitor.activeWorkspace = Hyprland.workspaces.values[11];
        fixture.width = 360;
        const activeTitle = findChild(bar, "workspace-title-12");
        tryVerify(() => viewport.contentX > 0);
        verify(activeTitle.mapToItem(viewport, activeTitle.width, 0).x <= viewport.width + 0.01);

        viewport.contentX = 0;
        tryVerify(() => registered().includes("{1,"));
        let publishedWhileMoving = false;
        for (let x = 14; x <= 168; x += 14) {
            viewport.contentX = x;
            wait(12);
            if (!registered().includes("{1,")) publishedWhileMoving = true;
        }
        verify(publishedWhileMoving, "native bounds follow continuous scrolling");

        fixture.width = 800;
        waitForRendering(fixture);
        fixture.forceActiveFocus();
        tools.contentX = 0;
        const pillStart = net.mapToItem(tools, 0, 0).x;
        tools.contentX = pillStart - tools.width + 6;
        const visibleCenter = Qt.point(tools.width - 3, tools.height / 2);
        mouseClick(tools, visibleCenter.x, visibleCenter.y);
        compare(bar.connectivityMenuPage, "wifi");
        compare(requestedAnchorX, net.mapToItem(bar, net.width / 2, 0).x);
    }
}
'''.replace("@CAPTURE@", json.dumps(os.environ.get("RICE_BAR_CAPTURE", ""))).replace("@POPUP_TOP@", popup_top))
            result = subprocess.run([QML_TEST, "-input", str(base / "tst_bar.qml")],
                                    env=isolated_qs_env(base), capture_output=True, text=True, timeout=12)
            output = result.stdout + result.stderr
            if os.environ.get("RICE_BAR_LOG"):
                Path(os.environ["RICE_BAR_LOG"]).write_text(output)
            self.assertEqual(result.returncode, 0, output)
            self.assertNotRegex(output, r"ReferenceError|TypeError|Binding loop|Unable to assign")
