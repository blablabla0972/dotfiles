"""Deliver native Qt input to the real navigation handlers in an isolated window."""
import importlib.util
import os
from pathlib import Path
import subprocess
import sys
import unittest

ROOT = Path(__file__).resolve().parents[1] / "config/quickshell"


class WheelNavigationTest(unittest.TestCase):
    @unittest.skipUnless(importlib.util.find_spec("PySide6"), "PySide6 required")
    def test_wheel_navigation(self):
        result = subprocess.run([sys.executable, __file__, "--probe"], capture_output=True,
                                text=True, timeout=10, env={**os.environ, "QT_QPA_PLATFORM": "offscreen",
                                                           "QT_QUICK_BACKEND": "software"})
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)


def probe():
    from PySide6.QtCore import QPoint, Qt
    from PySide6.QtGui import QGuiApplication, QInputDevice, QPointingDevice, QWheelEvent
    from PySide6.QtQml import QQmlApplicationEngine
    from PySide6.QtQuick import QQuickWindow
    from PySide6.QtTest import QTest

    app = QGuiApplication([])
    mouse = QPointingDevice.primaryPointingDevice()
    pad = QPointingDevice("Synthetic", 42, QInputDevice.TouchPad, QPointingDevice.Finger,
                          QInputDevice.Scroll | QInputDevice.PixelScroll | QInputDevice.Position, 4, 0)
    workspace = (ROOT / "rice-shell/bar/Workspaces.qml").read_text()
    picker = (ROOT / "wallpaper-switcher/shell.qml").read_text()
    # Keep the production handlers and replace compositor actions with counters.
    handlers = workspace[workspace.index("property real wheelSteps"):workspace.rindex("}")]
    start = picker.index("Keys.enabled: !root.closing")
    controls = picker[start:picker.index("Component.onCompleted:", start)]
    engine = QQmlApplicationEngine()
    engine.warnings.connect(lambda warnings: print([w.toString() for w in warnings], file=sys.stderr))
    engine.loadData(("""pragma ComponentBehavior: Bound
import QtQuick
Window {
    id: window
    visible: true; width: 400; height: 200
    property int workspaces: 0
    property int selection: 0
    property int applied: 0
    property int closed: 0
    property real offset: rail.contentX
    Flickable {
        id: rail; width: 200; height: 28; contentWidth: 600; clip: true
        flickableDirection: Flickable.HorizontalFlick
        boundsBehavior: Flickable.StopAtBounds
        interactive: !workspaces.wheelLocked
        component Workspaces: Item {
            id: root; width: 600; height: 28
            function cycleWorkspace(direction) { window.workspaces += direction }
            """ + handlers + """
        }
        Workspaces { id: workspaces }
    }
    Item { y: 60; width: 200; height: 100
        id: root; focus: true
        property bool closing: false
        property real rowWidth: width
        function applyCurrent() { window.applied++ }
        function closeShell() { window.closed++ }
        QtObject { id: displayModel; property int count: 10 }
        QtObject {
            id: carousel
            function incrementCurrentIndex() { window.selection++ }
            function decrementCurrentIndex() { window.selection-- }
        }
        """ + controls + """
    }
}""").encode())
    window, = engine.rootObjects()
    assert isinstance(window, QQuickWindow)
    QTest.qWaitForWindowExposed(window)

    timestamp = 0

    def wheel(angle=0, pixels=0, phase=Qt.NoScrollPhase):
        nonlocal timestamp
        def delta(amount):
            if isinstance(amount, QPoint):
                return amount
            return QPoint(amount, 0) if horizontal else QPoint(0, amount)
        device = pad if pixels or phase != Qt.NoScrollPhase else mouse
        event = QWheelEvent(pos, window.mapToGlobal(pos), delta(pixels), delta(angle), Qt.NoButton,
                            Qt.NoModifier, phase, False, device=device)
        timestamp += 20
        event.setTimestamp(timestamp)
        event.setAccepted(False)
        app.sendEvent(window, event)

    for name, pos, threshold, horizontal, sign in [
        ("workspaces", QPoint(50, 14), 28, False, 1),
        ("selection", QPoint(50, 100), 26, False, -1),
        ("selection", QPoint(50, 100), 26, True, -1),
    ]:
        def check(steps, label):
            actual = window.property(name)
            assert actual == sign * steps, (name, horizontal, label, actual, sign * steps)

        QTest.mouseMove(window, pos)
        wheel(120)
        check(1, "detent")
        for _ in range(7):
            wheel(15)
        check(1, "partial")
        wheel(15)
        check(2, "eighth")
        wheel(-120)
        check(1, "reverse")
        wheel(pixels=threshold // 2)
        check(1, "pixel half")
        wheel(pixels=threshold // 2)
        check(2, "pixel step")
        wheel(pixels=-threshold)
        check(1, "pixel reverse")
        wheel(phase=Qt.ScrollBegin)
        for _ in range(3):
            wheel(pixels=threshold // 2, phase=Qt.ScrollUpdate)
        check(2, "phased pixel step")
        wheel(phase=Qt.ScrollEnd)
        wheel(pixels=threshold // 2)
        check(2, "gesture end")
        QTest.mouseMove(window, QPoint(300, 180))
        QTest.mouseMove(window, pos)
        wheel(60)
        check(2, "pointer leave")
        wheel(60)
        check(3, "after leave")
        wheel(angle=120, pixels=-threshold)
        check(2, "pixel precedence")
        window.setProperty(name, 0)

    pos, horizontal = QPoint(50, 14), True
    QTest.qWait(120)
    QTest.mouseMove(window, pos)
    wheel(phase=Qt.ScrollBegin)
    for _ in range(4):
        wheel(angle=QPoint(-48, 84), pixels=QPoint(-16, 28), phase=Qt.ScrollUpdate)
        QTest.qWait(20)
    wheel(phase=Qt.ScrollEnd)
    QTest.qWait(300)
    assert window.property("workspaces") == 4, window.property("workspaces")
    assert window.property("offset") == 0, window.property("offset")
    window.setProperty("workspaces", 0)
    wheel(-120)
    QTest.qWait(200)
    assert window.property("offset") > 0, "horizontal overflow did not scroll"
    wheel(QPoint(-240, 120))
    assert window.property("workspaces") == 0, "horizontal overflow selected a workspace"
    for key, prop, value in [(Qt.Key_Left, "selection", -1), (Qt.Key_Right, "selection", 0),
                             (Qt.Key_Return, "applied", 1), (Qt.Key_Enter, "applied", 2),
                             (Qt.Key_Escape, "closed", 1)]:
        QTest.keyClick(window, key)
        assert window.property(prop) == value, key


if __name__ == "__main__":
    if "--probe" in sys.argv:
        probe()
    else:
        unittest.main()
