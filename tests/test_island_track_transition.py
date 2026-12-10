"""Exercise the Island's track transition with the native QML animation clock."""

import os
import subprocess
import tempfile
import unittest
from pathlib import Path


ISLAND = Path(__file__).resolve().parents[1] / "config/quickshell/rice-shell/island/Island.qml"
QML_TEST_RUNNER = Path("/usr/lib/qt6/bin/qmltestrunner")


@unittest.skipUnless(QML_TEST_RUNNER.is_file(), "Qt 6 QML test runner required")
class IslandTrackTransitionTest(unittest.TestCase):
    def test_track_roll_and_reduced_motion(self):
        source = ISLAND.read_text()
        start = source.index("                readonly property var track: (")
        end = source.index("                Row {", start)
        transition = source[start:end].replace("Media.", "media.")
        qml = """
import QtQuick
import QtTest

Item {
    id: islandWindow
    property bool reduceMotion: false

    QtObject {
        id: media
        property string trackTitle: "First"
        property string trackArtist: ""
        property string trackAlbum: ""
        property var activePlayer: null
        property url trackArtUrl: ""
    }

    Item {
        id: mediaIdentity
        @@TRANSITION@@
    }

    TestCase {
        name: "IslandTrackTransition"
        when: windowShown

        function test_track_roll() {
            compare(mediaIdentity.shownTrack.title, "First")
            media.trackTitle = "Second"
            tryVerify(() => mediaIdentity.trackOffset < 0)
            compare(mediaIdentity.shownTrack.title, "First")
            tryVerify(() => mediaIdentity.trackOffset > 0)
            compare(mediaIdentity.shownTrack.title, "Second")

            media.trackTitle = "Third"
            media.trackTitle = "Fourth"
            tryVerify(() => mediaIdentity.shownTrack.title === "Fourth")
            tryCompare(mediaIdentity, "trackOffset", 0)
            compare(mediaIdentity.trackOpacity, 1)

            media.trackTitle = "Last"
            tryVerify(() => mediaIdentity.trackOffset < 0)
            islandWindow.reduceMotion = true
            tryVerify(() => mediaIdentity.shownTrack.title === "Last")
            compare(mediaIdentity.trackOffset, 0)
            compare(mediaIdentity.trackOpacity, 1)
        }
    }
}
""".replace("@@TRANSITION@@", transition)
        with tempfile.TemporaryDirectory() as directory:
            fixture = Path(directory) / "tst_island_track.qml"
            fixture.write_text(qml)
            result = subprocess.run(
                [str(QML_TEST_RUNNER), "-input", str(fixture), "-silent"],
                env=dict(os.environ, QT_QPA_PLATFORM="offscreen", QT_QUICK_BACKEND="software"),
                capture_output=True, text=True, timeout=8,
            )
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
