"""Offline Qt checks for compact Dashboard status and keyboard access."""
import os
from pathlib import Path
import re
import shutil
import subprocess
import tempfile
import unittest

from qml_fixture import copy_component, offline_material, isolated_qs_env

ROOT = Path(__file__).resolve().parents[1]


def qt_flags():
    if not shutil.which("c++") or not shutil.which("pkg-config"):
        raise unittest.SkipTest("Qt development tools required")
    flags = subprocess.run(["pkg-config", "--cflags", "--libs", "Qt6Quick", "Qt6Qml", "Qt6Test"],
                           capture_output=True, text=True)
    if flags.returncode:
        raise unittest.SkipTest("Qt6 Quick/Qml/Test development packages unavailable")
    return flags.stdout.split()


class QuickTileTests(unittest.TestCase):
    def test_compact_status_and_keyboard_details(self):
        flags = qt_flags()
        source = (ROOT / 'config/quickshell/rice-shell/dashboard/QuickSettings.qml').read_text()
        hotspot = source[source.index('label: qsTr("Hotspot")'):source.index('onDetailsRequested: root.requestSideDrawer("hotspot")')]
        hotspot = hotspot.replace('Hotspot.', 'hotspot.').replace('root.requestSideDrawer("hotspot")', 'details++')
        awake = source[source.index('label: qsTr("Awake")'):source.index("onActivated: DesktopControls.toggleCaffeine()")]
        awake_status = re.search(r"sublabel: (.*?)\n\s*active:", awake, re.S).group(1).replace(
            "DesktopControls.caffeineActive", "true")
        recorder = source[source.index('label: ScreenRecorder.statusUnavailable'):source.index('onDetailsRequested: root.requestSideDrawer(\"capture-results\")')]
        recorder_label = re.search(r'label: (.*?)\n\s*sublabel:', recorder, re.S).group(1).replace('ScreenRecorder.', 'recorder.')
        recorder_status = re.search(r'sublabel: (.*?)\n\s*active:', recorder, re.S).group(1).replace('ScreenRecorder.', 'recorder.')
        with tempfile.TemporaryDirectory(prefix='quick-tiles-') as temp:
            base = Path(temp)
            offline_material(base)
            copy_component(base, 'dashboard/QuickSettingTile.qml')
            tile = base / 'dashboard/QuickSettingTile.qml'
            text = tile.read_text().replace('id: root', '''id: root
    property alias probeAction: primaryAction
    property alias probeLabel: visibleLabel
    property alias probeStatus: visibleStatus''', 1)
            text = text.replace('text: root.label\n', 'id: visibleLabel\n                    text: root.label\n', 1)
            text = text.replace('text: root.sublabel ||', 'id: visibleStatus\n                    text: root.sublabel ||', 1)
            tile.write_text(text)
            (base / 'main.qml').write_text('''import QtQuick
import "dashboard"
Window {
    width: 300; height: 140; visible: true
    id: root
    property bool hotspotRequested: false
    property int toggles: 0
    QtObject {
        id: hotspot
        property string tileStatus: "Service unavailable"
        property bool active: false
        property bool available: false
        property bool canStart: false
        property bool busy: false
        property bool clientConflict: false
        property bool wifiEnabled: true
        property string pendingOperation: ""
        function toggle() { toggles++; }
    }
    property var recorder: ({statusUnavailable: true, recording: false, pending: false})
    property int details: 0
    readonly property bool clipped: one.probeStatus.truncated || two.probeLabel.truncated || two.probeStatus.truncated
    readonly property string description: one.probeAction.Accessible.description
    readonly property string recordingLabel: two.label
    readonly property bool awakeFits: !awake.probeStatus.truncated
        && awake.probeAction.Accessible.description.includes("automatic locking")
    QuickSettingTile { id: awake; x: 0; y: 62; width: 136; height: 54; compact: true; label: "Awake";
        sublabel: ''' + awake_status + ''' }
    function focusTile() { one.probeAction.forceActiveFocus(); }
    function setup() { hotspot.available = true; hotspot.tileStatus = "Set up hotspot"; }
    function conflict() { hotspot.canStart = true; hotspot.clientConflict = true; hotspot.tileStatus = "Ready"; }
    function radioOff() { hotspot.clientConflict = false; hotspot.wifiEnabled = false; }
    function ready() { hotspot.wifiEnabled = true; }
    function runningAp() { hotspot.active = true; hotspot.canStart = false; }
    QuickSettingTile { id: one; x: 0; y: 0; width: 136; height: 54; compact: true;
        ''' + hotspot + '''
        onDetailsRequested: details++ }
    QuickSettingTile { id: two; x: 145; y: 0; width: 136; height: 54; compact: true;
        label: ''' + recorder_label + '''; sublabel: ''' + recorder_status + ''' }
}''')
            (base / 'main.cpp').write_text(r'''#include <QGuiApplication>
#include <QQmlApplicationEngine>
#include <QQuickWindow>
#include <QTest>
#include <cstdio>
int main(int argc, char **argv) {
 QGuiApplication app(argc, argv); QQmlApplicationEngine e;
 e.load(QUrl::fromLocalFile(argv[1])); if (e.rootObjects().isEmpty()) return 2;
 auto w = qobject_cast<QQuickWindow*>(e.rootObjects().first()); QTest::qWait(100);
 if (!w->property("awakeFits").toBool()) return 8;
 if (w->property("clipped").toBool()) return 3;
 if (!w->property("description").toString().contains("Service unavailable")) return 4;
 if (w->property("recordingLabel").toString() != "Check recording") return 5;
 QMetaObject::invokeMethod(w, "focusTile"); QTest::keyClick(w, Qt::Key_F10, Qt::ShiftModifier);
 if (w->property("details").toInt() != 1) return 6;
 for (const auto *state : {"setup", "conflict", "radioOff"}) {
    QMetaObject::invokeMethod(w, state);
    QTest::keyClick(w, Qt::Key_Space);
 }
 if (w->property("details").toInt() != 4 || w->property("toggles").toInt() != 0) return 9;
 for (const auto *state : {"ready", "runningAp"}) {
    QMetaObject::invokeMethod(w, state);
    QTest::keyClick(w, Qt::Key_Space);
 }
 if (w->property("details").toInt() != 4 || w->property("toggles").toInt() != 2) return 10;
 return 0;
}''')
            build = subprocess.run(['c++', '-fPIC', str(base / 'main.cpp'), '-o', str(base / 'check')]
                                   + flags, capture_output=True, text=True)
            self.assertEqual(build.returncode, 0, build.stderr)
            result = subprocess.run([str(base / 'check'), str(base / 'main.qml')],
                                    env=isolated_qs_env(base), capture_output=True, text=True, timeout=10)
            self.assertEqual(result.returncode, 0, result.stderr)

    def test_default_audio_unplugged_state(self):
        self.assertIsNotNone(shutil.which('node'), 'node required')
        source = (ROOT / 'config/quickshell/rice-shell/dashboard/AudioDrawer.qml').read_text()
        function = source[source.index('    function isDisconnected('):source.index('    PwObjectTracker {')]
        function = function.replace('node: PwNode): bool', 'node)')
        row = source[source.index('readonly property bool disconnected:'):source.index('onActivated: {', source.index('readonly property bool disconnected:'))]
        disconnected = re.search(r'disconnected: (.*)', row).group(1)
        sublabel = re.search(r'sublabel: (.*?)\n\s*active:', row, re.S).group(1)
        script = '''const routeMonitor = {cards: {"1": {EnumRoute: [{direction: "Output", devices: [2], available: "no"}]}}};
''' + function + '''
const root = {isDisconnected}; const modelData = {properties: {"device.id": "1", "card.profile.device": "2"}, isSink: true};
const qsTr = x => x; const active = true;
function check() { const disconnected = ''' + disconnected + '''; return ''' + sublabel + '''; }
if (check() !== "Current default · Unplugged") process.exit(1);
routeMonitor.cards["1"].EnumRoute[0].available = "yes";
if (check() !== "Current default") process.exit(2);
'''
        result = subprocess.run(['node', '-e', script], capture_output=True, text=True)
        self.assertEqual(result.returncode, 0, result.stderr)

    def test_calendar_adjacent_dates_keep_readable_contrast(self):
        import json
        calendar = (ROOT / 'config/quickshell/rice-shell/dashboard/CalendarCard.qml').read_text()
        self.assertIn('if (cellItem.isCurrentMonth) return Tokens.text_primary;\n                                return Tokens.text_secondary;', calendar)
        colors = json.loads((ROOT / 'config/rice/theme/neutral.json').read_text())
        def luminance(color):
            channels = [int(color[i:i + 2], 16) / 255 for i in (1, 3, 5)]
            linear = [v / 12.92 if v <= 0.04045 else ((v + 0.055) / 1.055) ** 2.4 for v in channels]
            return sum(a * b for a, b in zip(linear, (0.2126, 0.7152, 0.0722)))
        for scheme in colors.values():
            effective = scheme['neutral'] | scheme.get('shell', {}).get('colors', {}) | scheme.get('dashboard', {}).get('colors', {})
            foreground, background = effective['text_secondary'], effective['surface_high']
            values = sorted((luminance(foreground), luminance(background)))
            self.assertGreaterEqual((values[1] + 0.05) / (values[0] + 0.05), 4.5)

    def test_recording_badge_reports_stale_active_status(self):
        self.assertIsNotNone(shutil.which('node'), 'node required')
        bar = (ROOT / 'config/quickshell/rice-shell/bar/Bar.qml').read_text()
        block = bar[bar.index('visible: ScreenRecorder.recording'):bar.index('tint: Tokens.danger')]
        expression = re.search(r'label: (.*?)\n\s*tint:', block + 'tint:', re.S).group(1)
        script = """const qsTr = x => x; const ScreenRecorder = {recording: true, statusKnown: true, activity: {output: "DP-1"}};
function label() { return """ + expression + """; }
if (label() !== 'Screen recording in progress') process.exit(1);
ScreenRecorder.statusKnown = false;
if (label() !== 'Recording status unavailable; last known active') process.exit(2);
ScreenRecorder.statusKnown = true;
ScreenRecorder.activity = null;
if (label() !== 'Waiting for recorder') process.exit(3);
ScreenRecorder.state = 'deactivating';
if (label() !== 'Stopping screen recording') process.exit(4);
"""
        result = subprocess.run(['node', '-e', script], capture_output=True, text=True)
        self.assertEqual(result.returncode, 0, result.stderr)

    def test_slider_accessibility_range_and_actions(self):
        flags = qt_flags()
        with tempfile.TemporaryDirectory(prefix='quick-slider-access-') as temp:
            base = Path(temp)
            offline_material(base)
            copy_component(base, 'dashboard/QuickSettingSlider.qml')
            (base / 'main.qml').write_text('''import QtQuick
import "dashboard"
Window {
 visible: true; width: 300; height: 100
 property int requests: 0
 Item { objectName: "previous"; activeFocusOnTab: true }
 QuickSettingSlider { objectName: "slider"; width: 250; value: 1.45; maximum: 1.5; step: 0.05
   onValueRequested: v => { requests++; value = v; } }
 Item { objectName: "following"; activeFocusOnTab: true }
}
''')
            (base / 'main.cpp').write_text(r'''#include <QGuiApplication>
#include <QQmlApplicationEngine>
#include <QQuickWindow>
#include <QQuickItem>
#include <QAccessible>
#include <QTest>
#include <cmath>
int main(int argc, char **argv) {
 QGuiApplication app(argc, argv); QQmlApplicationEngine e;
 e.load(QUrl::fromLocalFile(argv[1])); if (e.rootObjects().isEmpty()) return 2;
 auto w = e.rootObjects().first(); auto slider = w->findChild<QObject*>("slider");
 if (!slider) return 3;
 auto iface = QAccessible::queryAccessibleInterface(slider);
 if (!iface || iface->role() != QAccessible::Slider) return 4;
 auto value = iface->valueInterface(); auto action = iface->actionInterface();
 if (!value || !action) return 5;
 if (std::abs(value->currentValue().toDouble() - 1.45) > .001 || value->minimumValue().toDouble() != 0
     || value->maximumValue().toDouble() != 1.5 || value->minimumStepSize().toDouble() != .05) return 6;
 action->doAction(QAccessibleActionInterface::increaseAction());
 if (std::abs(value->currentValue().toDouble() - 1.5) > .001 || w->property("requests").toInt() != 1) return 7;
 action->doAction(QAccessibleActionInterface::decreaseAction());
 if (std::abs(value->currentValue().toDouble() - 1.45) > .001 || w->property("requests").toInt() != 2) return 8;
 auto window = qobject_cast<QQuickWindow *>(w);
 auto previous = w->findChild<QQuickItem*>("previous");
 auto following = w->findChild<QQuickItem*>("following");
 window->requestActivate();
 if (!QTest::qWaitForWindowActive(window)) return 10;
 previous->forceActiveFocus();
 QTest::keyClick(window, Qt::Key_Tab);
 if (!slider->property("activeFocus").toBool()) return 11;
 slider->setProperty("available", false);
 if (!following->hasActiveFocus() || !iface->state().disabled) return 12;
 QTest::keyClick(window, Qt::Key_Backtab, Qt::ShiftModifier);
 if (!previous->hasActiveFocus()) return 13;
 action->doAction(QAccessibleActionInterface::increaseAction());
 if (w->property("requests").toInt() != 2) return 9;
 slider->setProperty("available", true);
 if (!previous->hasActiveFocus() || iface->state().disabled) return 14;
 QTest::keyClick(window, Qt::Key_Tab);
 if (!slider->property("activeFocus").toBool()) return 15;
 return 0;
}''')
            build = subprocess.run(['c++', '-fPIC', str(base / 'main.cpp'), '-o', str(base / 'check')]
                                   + flags, capture_output=True, text=True)
            self.assertEqual(build.returncode, 0, build.stderr)
            result = subprocess.run([str(base / 'check'), str(base / 'main.qml')],
                                    env=isolated_qs_env(base), capture_output=True, text=True, timeout=10)
            self.assertEqual(result.returncode, 0, result.stderr)

    def test_focus_reveals_overflowing_dashboard_content(self):
        flags = qt_flags()
        source = (ROOT / 'config/quickshell/rice-shell/dashboard/Dashboard.qml').read_text()
        start = source.index('                        Connections {\n                            target: dashboardWindow.Window.window')
        end = source.index('\n                        Flickable {\n                            id: tabScroll', start)
        handler = source[start:end].replace('Tokens.spaceXs', 'tokens.spaceXs')
        with tempfile.TemporaryDirectory(prefix='dashboard-focus-') as temp:
            base = Path(temp)
            (base / 'main.qml').write_text('''import QtQuick
Window { visible: true; width: 600; height: 480
 Item { id: dashboardWindow; anchors.fill: parent
 QtObject { id: tokens; property int spaceXs: 4 }
''' + handler + '''
 Flickable { id: tabScroll; width: 300; height: parent.height - 380; contentHeight: 400; interactive: true
 Item { id: tabContent; width: 300; height: 400
 Item { objectName: "first"; y: 10; width: 100; height: 25; activeFocusOnTab: true }
 Item { objectName: "last"; y: 350; width: 100; height: 25; activeFocusOnTab: true }
 } }
 property real scroll: tabScroll.contentY
 }
 property alias scroll: dashboardWindow.scroll
}
''')
            (base / 'main.cpp').write_text(r'''#include <QGuiApplication>
#include <QQmlApplicationEngine>
#include <QQuickItem>
#include <QQuickWindow>
#include <QTest>
int main(int argc, char **argv) {
 QGuiApplication app(argc, argv); QQmlApplicationEngine e;
 e.load(QUrl::fromLocalFile(argv[1])); if (e.rootObjects().isEmpty()) return 2;
 auto w = qobject_cast<QQuickWindow*>(e.rootObjects().first());
 auto first = w->findChild<QQuickItem*>("first"); auto last = w->findChild<QQuickItem*>("last");
 if (!first || !last) return 3;
 w->requestActivate(); first->forceActiveFocus(); QTest::qWait(50);
 QTest::keyClick(w, Qt::Key_Tab); QTest::qWait(50);
 if (!last->hasActiveFocus() || w->property("scroll").toDouble() < 275) return 4;
 w->resize(600, 440);
 if (!QTest::qWaitFor([&]{ return w->property("scroll").toDouble() >= 315; }, 500)
     || !last->hasActiveFocus()) return 6;
 QTest::keyClick(w, Qt::Key_Backtab, Qt::ShiftModifier); QTest::qWait(50);
 if (!first->hasActiveFocus() || w->property("scroll").toDouble() > 10) return 5;
 return 0;
}''')
            build = subprocess.run(['c++', '-fPIC', str(base / 'main.cpp'), '-o', str(base / 'check')]
                                   + flags, capture_output=True, text=True)
            self.assertEqual(build.returncode, 0, build.stderr)
            result = subprocess.run([str(base / 'check'), str(base / 'main.qml')],
                                    env=isolated_qs_env(base), capture_output=True, text=True, timeout=10)
            self.assertEqual(result.returncode, 0, result.stderr)

    def test_capture_monitoring_disconnect_clears_stale_icons(self):
        self.assertIsNotNone(shutil.which('node'), 'node required')
        service = (ROOT / 'config/quickshell/rice-shell/services/CaptureActivity.qml').read_text()
        bar = (ROOT / 'config/quickshell/rice-shell/bar/CaptureIndicators.qml').read_text()
        active = re.search(r'property var active: (.*)', service).group(1)
        start = bar.index('model: !CaptureActivity.monitoringAvailable') + len('model: ')
        end = bar.index('\n\n            Text {', start)
        model = bar[start:end].strip()
        script = '''const qsTr = x => x; const CaptureActivity = {monitoringAvailable: true, active: []};
let monitoringAvailable = true; let captureLinks = ['microphone'];
const activeKinds = links => links;
function getActive() { return ''' + active + '''; }
function icons() { return ''' + model + '''; }
if (icons().length !== 0) process.exit(1);
CaptureActivity.active = getActive();
if (icons()[0].kind !== 'microphone') process.exit(2);
monitoringAvailable = false; CaptureActivity.monitoringAvailable = false; CaptureActivity.active = getActive();
if (CaptureActivity.active.length || icons()[0].kind !== 'unavailable') process.exit(3);
monitoringAvailable = true; CaptureActivity.monitoringAvailable = true; CaptureActivity.active = getActive();
if (icons()[0].kind !== 'microphone') process.exit(4);
captureLinks = []; CaptureActivity.active = getActive();
if (icons().length) process.exit(5);
'''
        result = subprocess.run(['node', '-e', script], capture_output=True, text=True)
        self.assertEqual(result.returncode, 0, result.stderr)

    def test_low_battery_latch_rearms_after_recovery(self):
        self.assertIsNotNone(shutil.which('node'), 'node required')
        source = (ROOT / 'config/quickshell/rice-shell/services/LowBatteryNotice.qml').read_text()
        start = source.index('    function updateNotice(): void {')
        function = source[start:source.rindex('\n}')].replace('updateNotice(): void', 'updateNotice()')
        function = re.sub(r'(?<![.\w])(loaded|condition|battery)(?![\w])', r'root.\1', function)
        script = '''const LowBatteryNotice = {PluggedIn: 1, OnBattery: 2, Low: 3};
const root = {loaded: true, condition: 2, battery: {percentage: .60}};
const retained = {warned: true, sync() {}}; let notifications = 0;
const Quickshell = {execDetached() { notifications++; }};
const qsTr = x => ({arg: () => x});
''' + function + '''
updateNotice(); if (retained.warned) process.exit(1);
root.condition = 3; root.battery.percentage = .20; updateNotice();
if (!retained.warned || notifications !== 1) process.exit(2);
root.battery.percentage = .19; updateNotice(); if (notifications !== 1) process.exit(3);
root.condition = 2; root.battery.percentage = .24; updateNotice(); if (!retained.warned) process.exit(4);
root.battery.percentage = .26; updateNotice(); if (retained.warned) process.exit(5);
'''
        result = subprocess.run(['node', '-e', script], capture_output=True, text=True)
        self.assertEqual(result.returncode, 0, result.stderr)

    def test_audio_alternate_input_profiles_and_confirmation(self):
        source = (ROOT / 'config/quickshell/rice-shell/dashboard/AudioDrawer.qml').read_text()
        start = source.index('    function alternateProfiles(')
        end = source.index('\n    readonly property var outputRoutes:', start)
        function = source[start:end].replace('output: bool): var', 'output)')
        script = '''const routeMonitor = {cards: {7: {Profile: [{index: 1}],
EnumProfile: [{index: 1}, {index: 2}, {index: 3}], EnumRoute: [
{direction: 'Input', index: 7, available: 'yes', devices: [4], profiles: [2], description: 'Mic'},
{direction: 'Output', index: 8, available: 'yes', devices: [5], profiles: [3], description: 'Speaker'},
{direction: 'Input', available: 'no', devices: [6], profiles: [2], description: 'Offline'}]}}};
''' + function + '''
const inputs = alternateProfiles(false), outputs = alternateProfiles(true);
if (inputs.length !== 1 || inputs[0].label !== 'Mic' || inputs[0].output !== false || inputs[0].index !== 2) process.exit(1);
if (outputs.length !== 1 || outputs[0].label !== 'Speaker' || outputs[0].output !== true) process.exit(2);
'''
        result = subprocess.run(['node', '-e', script], capture_output=True, text=True)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn('profileConfirmed ? Audio.devices.find', source)
        self.assertIn('node.isSink === switchingProfile.output', source)

    def test_audio_current_profile_offers_available_alternate_routes(self):
        source = (ROOT / 'config/quickshell/rice-shell/dashboard/AudioDrawer.qml').read_text()
        start = source.index('    function availableRoutes(')
        end = source.index('    function routeLabel(', start)
        function = source[start:end].replace('output: bool): var', 'output)')
        script = '''const Audio = {devices: [{isSink: true, properties: {'device.id': '7', 'card.profile.device': '4'}}]};
const routeMonitor = {cards: {7: {Profile: [{index: 1}], Route: [{index: 5, device: 4}], EnumRoute: [
{direction: 'Output', index: 5, available: 'yes', devices: [4], profiles: [1], description: 'Current'},
{direction: 'Output', index: 6, available: 'yes', devices: [4], profiles: [1], description: 'Headphones'},
{direction: 'Output', index: 7, available: 'no', devices: [4], profiles: [1], description: 'Unplugged'}]}}};
''' + function + '''
const choices = availableRoutes(true);
if (choices.length !== 1 || choices[0].label !== 'Headphones' || choices[0].device !== 4 || choices[0].index !== 6) process.exit(1);
'''
        result = subprocess.run(['node', '-e', script], capture_output=True, text=True)
        self.assertEqual(result.returncode, 0, result.stderr)

    @unittest.skipUnless(shutil.which("quickshell"), "Quickshell required")
    def test_audio_confirms_profile_route_and_late_node_before_selecting_default(self):
        source = (ROOT / 'config/quickshell/rice-shell/dashboard/AudioDrawer.qml').read_text()
        block = source[source.index('    property var switchingProfile:'):source.index('    Process {')]
        block = block.replace("property PwNode", "property var").replace("Audio.", "audio.")
        harness = '''import QtQuick
import Quickshell
Scope {
    id: root
    property var speaker: ({isSink:true, properties:{"device.id":7, "card.profile.device":4}})
    property var mic: ({isSink:false, properties:{"device.id":7, "card.profile.device":8}})
    QtObject {
        id: audio
        property var devices: [root.speaker]
        property var pendingDevice: null
        property var selected: []
        property string error: "stale"
        property var sink: root.speaker
        property var source: null
        function selectDevice(node) {
            selected.push(node);
            if (node.isSink) sink = node;
            else source = node;
        }
    }
    QtObject { id: profileCommand; property bool running: false; property var calls: []
        function exec(args) { calls.push(args) } }
    Timer { id: profileTimeout; interval: 2500 }
    QtObject {
        id: routeMonitor
        property var cards: ({})
        function update(profile, route, device) {
            cards = {7:{Profile:[{index:profile}], EnumProfile:[{index:1},{index:2}],
                Route:[{index:route, device:device}], EnumRoute:[
                {direction:"Output",index:5,devices:[4],profiles:[1],description:"Speakers"},
                {direction:"Output",index:6,devices:[4],profiles:[1],description:"Headphones"},
                {direction:"Input",index:9,devices:[8],profiles:[2],description:"Mic"}]}}
        }
    }
''' + block + '''
    Timer {
        running: true; repeat: true; interval: 30
        property int step: 0
        onTriggered: {
            switch (step++) {
            case 0: routeMonitor.update(1,5,4); break;
            case 1:
                if (root.routeLabel(root.speaker) !== "Speakers" || root.outputRoutes.length !== 1 || root.outputRoutes[0].label !== "Headphones"
                    || root.alternateInputs.length !== 1 || root.alternateInputs[0].label !== "Mic") Qt.exit(11);
                root.switchRoute(root.outputRoutes[0]); audio.devices = [];
                routeMonitor.update(1,6,4); break;
            case 2:
                if (audio.selected.length || !root.switchingRoute) Qt.exit(12);
                audio.devices = [root.speaker]; break;
            case 3:
                if (audio.error || root.routeLabel(audio.sink) !== "Headphones"
                    || audio.selected.length !== 1 || audio.selected[0] !== root.speaker) Qt.exit(13);
                root.switchProfile(root.alternateInputs[0]); audio.devices = [root.speaker,root.mic]; break;
            case 4:
                if (audio.selected.length !== 1) Qt.exit(14);
                profileCommand.running = true; routeMonitor.update(2,10,8); break;
            case 5:
                if (audio.selected.length !== 1 || !root.switchingProfile || profileCommand.calls.length !== 2) Qt.exit(17);
                profileCommand.running = false; root.finishProfileSwitch();
                if (audio.selected.length !== 1 || !root.switchingRoute || profileCommand.calls.length !== 3
                    || profileCommand.calls[1][3] !== "Profile" || !profileCommand.calls[2][4].includes("index: 9,")) Qt.exit(15);
                routeMonitor.update(2,9,8); break;
            case 6:
                if (root.switchingRoute || root.switchingProfile || profileTimeout.running
                    || root.routeLabel(audio.source) !== "Mic" || audio.source !== root.mic
                    || audio.selected.length !== 2 || audio.selected[1] !== root.mic) Qt.exit(16);
                console.log("AUDIO_ROUTE_CONFIRMED"); Qt.quit();
            }
        }
    }
}'''
        with tempfile.TemporaryDirectory(prefix="audio-routes-") as temp:
            path = Path(temp) / "shell.qml"
            path.write_text(harness)
            result = subprocess.run(["quickshell", "-p", str(path), "--no-color"],
                                    env=isolated_qs_env(path.parent), capture_output=True, text=True, timeout=6)
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertIn("AUDIO_ROUTE_CONFIRMED", result.stdout + result.stderr)
