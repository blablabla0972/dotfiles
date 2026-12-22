pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import QtMultimedia

Item {
    id: media

    property bool video: false
    readonly property bool seekable: player.seekable
    readonly property int position: player.position
    readonly property var playbackState: player.playbackState
    readonly property url source: player.source
    signal failed()
    Component.onDestruction: stop()

    function load(path: string): void {
        stop();
        if (path.startsWith("/"))
            player.source = "file://" + path.split("/").map(encodeURIComponent).join("/");
    }

    function seek(position: int): void {
        if (player.seekable) player.position = position;
    }

    function stop(): void {
        output.muted = true;
        player.stop();
        player.source = "";
        picture.clearOutput();
    }

    MediaPlayer {
        id: player
        audioOutput: AudioOutput { id: output; muted: true }
        videoOutput: picture
        onErrorOccurred: if (source.toString()) Qt.callLater(media.failed)
    }

    ColumnLayout {
        anchors.fill: parent
        VideoOutput {
            id: picture
            Layout.fillWidth: true
            Layout.fillHeight: true
            visible: media.video
        }
        RowLayout {
            Layout.fillWidth: true
            Button {
                text: media.playbackState === MediaPlayer.PlayingState ? qsTr("Pause") : qsTr("Play")
                enabled: player.mediaStatus === MediaPlayer.LoadedMedia
                    || player.mediaStatus === MediaPlayer.BufferedMedia || player.mediaStatus === MediaPlayer.EndOfMedia
                onClicked: {
                    if (player.playbackState === MediaPlayer.PlayingState) player.pause();
                    else {
                        output.muted = false;
                        player.play();
                    }
                }
            }
            Slider {
                Layout.fillWidth: true
                Accessible.name: qsTr("Seek preview")
                enabled: media.seekable
                from: 0
                to: Math.max(1, player.duration)
                value: media.position
                onMoved: media.seek(value)
            }
        }
    }
}
