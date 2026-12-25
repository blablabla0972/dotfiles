"""Offscreen Qt regressions for Dashboard seek, sliders and scan feedback."""

import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path

from qml_fixture import copy_component, isolated_qs_env, offline_material
from test_island_monitor_dispatch import extract_qml_block


ROOT = Path(__file__).resolve().parents[1]
DASHBOARD = ROOT / "config/quickshell/rice-shell/dashboard"
QML_TEST = shutil.which("/usr/lib/qt6/bin/qmltestrunner") or shutil.which("qmltestrunner")


@unittest.skipUnless(QML_TEST, "Qt Quick Test runner required")
class DashboardControlMotionTest(unittest.TestCase):
    def test_native_seek_trajectory_input_and_reduced_motion(self):
        with tempfile.TemporaryDirectory(prefix="rice-player-seek-") as directory:
            base = Path(directory)
            offline_material(base)
            copy_component(base, "dashboard/QuickSettingSlider.qml")
            copy_component(base, "dashboard/PlayerCard.qml")
            (base / "services").mkdir()
            (base / "services/qmldir").write_text("singleton Media 1.0 Media.qml\n")
            (base / "services/Media.qml").write_text("""pragma Singleton
import QtQuick
QtObject {
    property bool hasPlayer: true
    property bool isPlaying: false
    property bool canPrev: true
    property bool canToggle: true
    property bool canNext: true
    property var players: []
    property var excluded: []
    property var pinnedPlayer: null
    property string trackTitle: "Buổi sáng trên đồi"
    property string trackArtist: "Nghệ sĩ · Tuyển tập"
    property string trackArtUrl: ""
    property real position: 20
    property real length: 100
    property int seekCalls: 0
    property real requestedPosition: -1
    property bool updatesOnRequest: false
    property QtObject firstPlayer: QtObject {
        property string identity: "Rice fixture"
        property bool canSeek: true
        property int uniqueId: 1
        signal trackChanged()
    }
    property QtObject otherPlayer: QtObject {
        property string identity: "Another player"
        property bool canSeek: true
        property int uniqueId: 1
        signal trackChanged()
    }
    property QtObject activePlayer: firstPlayer
    function formatTime(seconds) { return "0:" + String(Math.floor(seconds)).padStart(2, "0"); }
    function setPosition(seconds) {
        requestedPosition = seconds;
        seekCalls++;
        if (updatesOnRequest) position = seconds;
    }
    function choose(player) { pinnedPlayer = player; }
    function setExcluded(player, hidden) { excluded = hidden ? [player] : []; }
}
""")
            (base / "tst_player.qml").write_text("""import QtQuick
import QtTest
import "dashboard" as Dashboard
import "services"
import "theme" as Theme

TestCase {
    name: "PlayerSeek"
    when: windowShown
    visible: true
    width: 420
    height: 260
    Component { id: player; Dashboard.PlayerCard { x: 12; y: 12; width: 396; height: implicitHeight } }
    Component { id: slider; Dashboard.QuickSettingSlider { width: 260; height: 64 } }

    function probes(card) {
        return {hit: findChild(card, "player-seek"), fill: findChild(card, "player-seek-fill"),
            knob: findChild(card, "player-seek-knob")};
    }
    function fillProgress(seek) { return seek.fill.width / seek.fill.parent.width; }
    function knobProgress(seek) { return seek.knob.x / (seek.hit.width - seek.knob.width); }
    function near(actual, expected, message) {
        verify(Math.abs(actual - expected) < 0.007, message + ": " + actual + " != " + expected);
    }

    function init() {
        Theme.Tokens.reduceMotion = false;
        Media.activePlayer = Media.firstPlayer;
        Media.firstPlayer.uniqueId = 1;
        Media.firstPlayer.canSeek = true;
        Media.position = 20;
        Media.seekCalls = 0;
        Media.requestedPosition = -1;
        Media.updatesOnRequest = false;
    }

    function test_trajectoryAndInput() {
        const card = createTemporaryObject(player, this);
        const seek = probes(card);
        tryVerify(() => Math.abs(fillProgress(seek) - 0.2) < 0.007);
        Media.position = 80;
        tryVerify(() => fillProgress(seek) > 0.24 && fillProgress(seek) < 0.76, 140);
        near(knobProgress(seek), fillProgress(seek), "fill and knob share the intermediate pose");
        const pose = fillProgress(seek);
        Media.position = 10;
        near(fillProgress(seek), pose, "position change reverses from the displayed pose");
        Theme.Tokens.reduceMotion = true;
        wait(1);
        near(fillProgress(seek), 0.1, "reduced motion settles the current flight");
        near(knobProgress(seek), 0.1, "reduced motion settles the knob");
        Theme.Tokens.reduceMotion = false;
        const y = seek.hit.height / 2;
        mousePress(seek.hit, Math.round(seek.hit.width * 0.35), y, Qt.LeftButton);
        near(fillProgress(seek), 0.35, "pointer press updates the fill directly");
        const target = Math.round(seek.hit.width * 0.65);
        mouseMove(seek.hit, target, y, 0, Qt.LeftButton);
        near(fillProgress(seek), 0.65, "pointer movement updates the fill directly");
        near(knobProgress(seek), 0.65, "pointer movement updates the knob directly");
        Media.position = 25;
        near(fillProgress(seek), 0.65, "backend jump leaves the drag preview in place");
        compare(Media.seekCalls, 0);
        mouseRelease(seek.hit, target, y, Qt.LeftButton);
        compare(Media.seekCalls, 1);
        near(Media.requestedPosition / Media.length, 0.65, "release requests the previewed position");
        compare(card.seeking, false);
        compare(Media.position, 25);
        near(fillProgress(seek), 0.65, "stale backend position cannot pull the release pose back");
        tryVerify(() => Math.abs(fillProgress(seek) - 0.25) < 0.007);
        Media.position = 67; // Backend acknowledges later and may report an adjusted position.
        tryVerify(() => Math.abs(fillProgress(seek) - 0.67) < 0.007);
        near(knobProgress(seek), 0.67, "knob settles on the acknowledged position");
        compare(Media.seekCalls, 1);
    }

    function test_interruptedSeek_data() {
        return [{ tag: "track" }, { tag: "trackSignal" }, { tag: "player" }, { tag: "disabled" }, { tag: "hidden" }];
    }

    function test_syncPositionKeepsTheReleasePose() {
        Media.updatesOnRequest = true;
        const card = createTemporaryObject(player, this);
        const seek = probes(card);
        const x = Math.round(seek.hit.width * 0.65);
        const y = seek.hit.height / 2;
        mousePress(seek.hit, x, y, Qt.LeftButton);
        near(fillProgress(seek), 0.65, "drag preview");
        mouseRelease(seek.hit, x, y, Qt.LeftButton);
        compare(Media.seekCalls, 1);
        verify(!card.seeking);
        near(fillProgress(seek), 0.65, "release keeps fill at the synchronously reported position");
        near(knobProgress(seek), 0.65, "release keeps knob at the synchronously reported position");
        Media.position = 20;
        wait(80);
        near(fillProgress(seek), 0.65, "an old position reply cannot displace the release pose");
        Media.firstPlayer.uniqueId = 2;
        tryVerify(() => Math.abs(fillProgress(seek) - 0.2) < 0.007, 350);
    }

    function test_interruptedSeek(data) {
        Theme.Tokens.reduceMotion = true;
        const card = createTemporaryObject(player, this);
        const seek = probes(card);
        tryVerify(() => seek.hit.width > 0);
        const x = Math.round(seek.hit.width * 0.65);
        const y = seek.hit.height / 2;
        mousePress(seek.hit, x, y, Qt.LeftButton);
        verify(card.seeking);

        switch (data.tag) {
        case "track": Media.firstPlayer.uniqueId = 2; break;
        case "trackSignal": Media.firstPlayer.trackChanged(); break;
        case "player": Media.activePlayer = Media.otherPlayer; break;
        case "disabled": Media.firstPlayer.canSeek = false; break;
        case "hidden": card.visible = false; break;
        }
        const canceled = !card.seeking;
        Media.position = 30;
        card.visible = true;
        Media.firstPlayer.canSeek = true;
        mouseRelease(seek.hit, x, y, Qt.LeftButton);

        verify(canceled, "interruption discards the preview before release");
        compare(card.seeking, false);
        compare(Media.seekCalls, 0);
        near(fillProgress(seek), 0.3, "the latest backend position replaces the preview");
    }

    function test_reducedBeforeConstruction() {
        Theme.Tokens.reduceMotion = true;
        Media.position = 30;
        const seek = probes(createTemporaryObject(player, this));
        tryVerify(() => seek.hit.width > 0);
        Media.position = 60;
        wait(1);
        near(fillProgress(seek), 0.6, "construction with reduced motion");
        near(knobProgress(seek), 0.6, "knob with reduced motion");
    }

    function test_narrowMediaStacksSections() {
        Theme.Tokens.reduceMotion = true;
        const card = createTemporaryObject(player, this);
        const artwork = findChild(card, "playerArtwork");
        const metadata = findChild(card, "playerMetadata");
        const seek = findChild(card, "player-seek");
        function top(item) { return item.mapToItem(card, 0, 0).y; }

        compare(card.twoColumnMedia, false);
        verify(top(metadata) >= top(artwork) + artwork.height - 1);
        verify(top(seek) >= top(metadata) + metadata.height - 1);
    }

    function test_wideMediaKeepsArtworkAndControlsInTwoRegions() {
        Theme.Tokens.reduceMotion = true;
        const card = createTemporaryObject(player, this, { width: 444 });
        const artwork = findChild(card, "playerArtwork");
        const metadata = findChild(card, "playerMetadata");
        const seek = findChild(card, "player-seek");
        const surface = findChild(card, "playerArtworkSurface");
        function top(item) { return item.mapToItem(card, 0, 0).y; }

        compare(card.twoColumnMedia, true);
        verify(surface.width <= 220);
        verify(artwork.x < metadata.x);
        verify(top(seek) >= top(metadata) + metadata.height - 1);
    }

    function test_sourceSelectorKeepsHideActionInsideCard() {
        Theme.Tokens.reduceMotion = true;
        Media.players = [Media.firstPlayer, Media.otherPlayer];
        Media.excluded = [];
        Media.pinnedPlayer = null;
        const card = createTemporaryObject(player, this, { width: 444 });
        const selector = findChild(card, "player-source-selector");
        const hide = findChild(card, "player-hide");
        tryVerify(() => selector && hide && selector.width > 0 && hide.width > 0);
        verify(hide.x + hide.width <= card.width - 16);
        Media.players = [];
    }

    function test_sliderOnlyLaysOutTheIconForItsMode() {
        const icon = "󰕾";
        const control = createTemporaryObject(slider, this, { icon, compact: true });

        function matchingLabels(item) {
            let matches = [];
            for (const child of item.children) {
                if (child.text === icon) matches.push(child);
                matches = matches.concat(matchingLabels(child));
            }
            return matches;
        }

        for (const compact of [true, false]) {
            control.compact = compact;
            const labels = matchingLabels(control);
            compare(labels.length, 1);
            verify(labels[0].visible);
            compare(labels[0].font.family, Theme.Tokens.iconFamily);
        }
    }

    function test_sliderSettles() {
        Theme.Tokens.reduceMotion = true;
        const control = createTemporaryObject(slider, this, { value: 0.2 });
        near(control.displayedValue, 0.2, "slider constructed with reduced motion");
        Theme.Tokens.reduceMotion = false;
        control.value = 0.8;
        tryVerify(() => control.displayedValue > 0.24 && control.displayedValue < 0.76, 140);
        Theme.Tokens.reduceMotion = true;
        wait(1);
        near(control.displayedValue, 0.8, "slider settles the current flight");
    }

}
""")
            result = subprocess.run([QML_TEST, "-input", str(base / "tst_player.qml")],
                                    env=isolated_qs_env(base), capture_output=True, text=True, timeout=10)
            output = result.stdout + result.stderr
            self.assertEqual(result.returncode, 0, output)
            self.assertNotRegex(output, r"ReferenceError|TypeError|Binding loop")

    def test_osd_interrupt_settles_and_preserves_binding(self):
        with tempfile.TemporaryDirectory(prefix="rice-osd-motion-") as directory:
            base = Path(directory)
            offline_material(base)
            source = (DASHBOARD.parent / "island/Island.qml").read_text()
            ring = extract_qml_block(source, "Shape {\n                            id: osdRing")
            (base / "tst_osd.qml").write_text("""pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Shapes
import QtTest
import "theme"

TestCase {
    id: islandWindow
    name: "OsdMotion"
    when: windowShown
    visible: true
    width: 32; height: 32
    property bool reduceMotion: false
    property real osdFill: 0.2

    Item {
        id: osdContent
        anchors.fill: parent
        property bool microphone: false
        readonly property color ink: "white"
        """ + ring + """
    }

    function test_interrupt() {
        for (const mode of ["hidden", "microphone", "reduced"]) {
            osdFill = 0.9;
            tryVerify(() => osdRing.displayedProgress > 0.2 && osdRing.displayedProgress < 0.9);
            if (mode === "hidden") osdContent.visible = false;
            if (mode === "microphone") osdContent.microphone = true;
            if (mode === "reduced") reduceMotion = true;
            compare(osdRing.displayedProgress, 0.9, mode);
            osdFill = 0.2;
            compare(osdRing.displayedProgress, 0.2, mode);
            osdContent.visible = true;
            osdContent.microphone = false;
            reduceMotion = false;
            compare(osdRing.displayedProgress, 0.2);
        }
    }
}
""")
            result = subprocess.run([QML_TEST, "-input", str(base / "tst_osd.qml")],
                                    env=isolated_qs_env(base), capture_output=True, text=True, timeout=10)
            output = result.stdout + result.stderr
            self.assertEqual(result.returncode, 0, output)
            self.assertNotRegex(output, r"ReferenceError|TypeError|Binding loop")


    def test_wifi_scan_feedback_only_runs_for_visible_affordance(self):
        with tempfile.TemporaryDirectory(prefix="rice-wifi-motion-") as directory:
            base = Path(directory)
            offline_material(base)
            source = (DASHBOARD / "WifiDrawer.qml").read_text()
            refresh = extract_qml_block(source, "Rectangle {\n                            id: refreshButton")
            refresh = refresh.replace("Networking.", "root.networking.").replace(
                "target: refreshIcon", 'objectName: "spinner"\n target: refreshIcon', 1)
            (base / "tst_wifi.qml").write_text("""pragma ComponentBehavior: Bound
import QtQuick
import QtTest
import "dashboard/material"
import "theme" as Theme

TestCase {
    id: root
    name: "WifiScanMotion"
    when: windowShown
    visible: true
    width: 160
    height: 80
    property bool compactMenu: false
    property bool settingsPage: false
    property bool isScanning: false
    property bool hotspotBlocksSelectedWifi: false
    property QtObject wifiDevice: QtObject {}
    property QtObject scanOwnedDevice: wifiDevice
    property QtObject networking: QtObject {
        property bool wifiEnabled: true
        property bool wifiHardwareEnabled: true
    }
    function scan() {}
    Item {
        id: host
        anchors.fill: parent
        @REFRESH@
    }
    function test_running() {
        const spinner = findChild(host, "spinner");
        isScanning = true;
        compare(spinner.running, true);
        compactMenu = true;
        compare(spinner.running, false);
        compare(isScanning, true);
        compactMenu = false;
        host.visible = false;
        compare(spinner.running, false);
        host.visible = true;
        Theme.Tokens.reduceMotion = true;
        compare(spinner.running, false);
        Theme.Tokens.reduceMotion = false;
        compare(spinner.running, true);
        settingsPage = true;
        compare(spinner.running, false);
    }
}
""".replace("@REFRESH@", refresh))
            result = subprocess.run([QML_TEST, "-input", str(base / "tst_wifi.qml")],
                                    env=isolated_qs_env(base), capture_output=True, text=True, timeout=10)
            output = result.stdout + result.stderr
            self.assertEqual(result.returncode, 0, output)
            self.assertNotRegex(output, r"ReferenceError|TypeError|Binding loop")
