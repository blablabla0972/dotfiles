pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import QtQuick.Controls as Controls
import QtQuick.Window
import QtQuick.Effects
import "material"
import "../services"
import "../island" as Island

Rectangle {
    id: root
    signal requestSideDrawer(string type)

    implicitWidth: 340
    implicitHeight: playerLayout.implicitHeight + playerLayout.anchors.topMargin + playerLayout.anchors.bottomMargin
    radius: Tokens.cardRadius
    color: Tokens.dashboardCard
    border.width: 1
    border.color: Tokens.cardLine
    clip: true
    gradient: Gradient {
        GradientStop { position: 0; color: Tokens.dashboardCard }
        GradientStop { position: 1; color: Tokens.surface }
    }

    readonly property bool hasArtwork: Media.hasPlayer && Media.trackArtUrl.length > 0
        && artImage.status === Image.Ready
    readonly property int artworkSize: !Media.hasPlayer ? 48
        : mediaGrid.columns === 2 ? Math.min(132, Math.floor(root.width * 0.31)) : 72
    readonly property int artworkPixels: Math.ceil(artworkSize * Math.min(3, Math.max(1, Screen.devicePixelRatio || 1)))
    readonly property string playerIdentity: Media.hasPlayer && Media.activePlayer
        ? (Media.activePlayer.identity || Media.activePlayer.desktopEntry || qsTr("Media player"))
        : qsTr("Media player")

    property bool seeking: false
    property real seekPreviewPosition: 0
    property var seekPlayer: null
    property int seekTrackId: -1
    readonly property int activeTrackId: Media.activePlayer?.uniqueId ?? -1
    onActiveTrackIdChanged: finishSeek(false)
    readonly property var queueCapability: queueProbe.item?.capability ?? null
    readonly property bool queueAvailable: visible && !!Media.activePlayer
        && queueCapability?.player === Media.activePlayer && queueCapability.busName === Media.queueBusName
    onVisibleChanged: if (!visible) finishSeek(false)

    Loader {
        id: queueProbe
        active: root.visible && !!Media.queueBusName
        source: active ? "MediaQueueProbe.qml" : ""
    }

    readonly property real displayedPosition: seeking || seekHold.running ? seekPreviewPosition : Media.position
    readonly property real displayedProgress: Media.length > 0
        ? Math.max(0, Math.min(1, displayedPosition / Media.length)) : 0

    function beginSeek(x: real, width: real): void {
        if (!Media.hasPlayer || !Media.activePlayer || !Media.activePlayer.canSeek
            || Media.length <= 0 || width <= 0)
            return;
        seeking = true;
        seekHold.stop();
        seekPlayer = Media.activePlayer;
        seekTrackId = activeTrackId;
        updateSeek(x, width);
    }

    function updateSeek(x: real, width: real): void {
        if (!seeking || width <= 0 || Media.length <= 0) return;
        var fraction = Math.max(0, Math.min(1, x / width));
        seekPreviewPosition = fraction * Media.length;
    }

    function finishSeek(commit: bool): void {
        const player = seekPlayer;
        if (commit && seeking && player && player === Media.activePlayer
                && player.uniqueId === seekTrackId && player.canSeek && Media.length > 0) {
            seekHold.restart();
            Media.setPosition(seekPreviewPosition);
        } else {
            seekHold.stop();
        }
        seeking = false;
        seekPlayer = null;
        seekTrackId = -1;
    }

    // shortcut: MPRIS exposes no authoritative seek acknowledgement here; bound the preview until one is available.
    Timer {
        id: seekHold
        interval: 400
    }

    // MPRIS positions are refreshed only while this visible card is playing.
    Timer {
        interval: 1000
        repeat: true
        running: root.visible && Media.isPlaying && Media.activePlayer !== null
            && Media.activePlayer.positionSupported
        onTriggered: {
            if (Media.activePlayer && Media.isPlaying)
                Media.activePlayer.positionChanged();
        }
    }

    Connections {
        target: Media
        function onActivePlayerChanged() {
            root.finishSeek(false);
        }
    }

    ColumnLayout {
        id: playerLayout
        anchors.fill: parent
        anchors.margins: Tokens.spaceLg
        anchors.topMargin: sourceSelector.active ? Tokens.spaceMd : Tokens.spaceLg
        anchors.bottomMargin: anchors.topMargin
        spacing: sourceSelector.active ? Tokens.spaceSm : Tokens.spaceMd

        Loader {
            id: sourceSelector
            active: (Media.players?.length ?? 0) > 1 || !!Media.excluded?.length || !!Media.pinnedPlayer
            visible: active
            Layout.fillWidth: true
            sourceComponent: RowLayout {
                Controls.ComboBox {
                    id: playerChoice
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    Accessible.name: qsTr("Media source")
                    font.family: Tokens.fontFamily
                    font.pixelSize: Tokens.textSmall
                    palette.button: Tokens.surface
                    palette.buttonText: Tokens.text_primary
                    palette.base: Tokens.panelFill
                    palette.text: Tokens.text_primary
                    palette.window: Tokens.panelFill
                    palette.windowText: Tokens.text_primary
                    palette.highlight: Tokens.accent
                    palette.highlightedText: Tokens.on_accent
                    model: [qsTr("Automatic")].concat((Media.players ?? []).map(player =>
                        (player.identity || player.desktopEntry || qsTr("Media player"))
                            + (Media.excluded.includes(player) ? qsTr(" · hidden") : "")))
                    currentIndex: (Media.players ?? []).indexOf(Media.pinnedPlayer) + 1
                    onActivated: index => {
                        const player = Media.players[index - 1];
                        if (player) Media.setExcluded(player, false);
                        Media.choose(player);
                    }
                }
                Island.IslandButton {
                    themeColors: Tokens
                    enabled: Media.hasPlayer
                    text: qsTr("Hide")
                    Accessible.name: qsTr("Hide %1 for this session").arg(root.playerIdentity)
                    onClicked: Media.setExcluded(Media.activePlayer, true)
                }
            }
        }

        GridLayout {
            id: mediaGrid
            Layout.fillWidth: true
            Layout.fillHeight: true
            Layout.alignment: Qt.AlignVCenter
            columns: Media.hasPlayer && root.width >= 288 ? 2 : 1
            columnSpacing: Tokens.spaceLg
            rowSpacing: Tokens.spaceSm

            Item {
                id: artworkFrame
                objectName: "playerArtwork"
                Layout.alignment: Qt.AlignCenter
                implicitWidth: root.artworkSize
                implicitHeight: implicitWidth

                Rectangle {
                    anchors.fill: parent
                    radius: root.hasArtwork ? 13 : width / 2
                    color: root.hasArtwork ? Tokens.surface : Tokens.selectedFill
                }

                Image {
                    id: artImage
                    anchors.fill: parent
                    source: Media.trackArtUrl
                    sourceSize: Qt.size(root.artworkPixels, root.artworkPixels)
                    fillMode: Image.PreserveAspectCrop
                    asynchronous: true
                    visible: root.hasArtwork
                    layer.enabled: visible
                    layer.effect: MultiEffect {
                        maskEnabled: true
                        maskSource: artworkMask
                    }
                }

                Rectangle {
                    id: artworkMask
                    layer.enabled: artImage.layer.enabled
                    anchors.fill: parent
                    radius: 13
                    color: "white"
                    visible: false
                }

                Text {
                    anchors.centerIn: parent
                    visible: !root.hasArtwork
                    text: "󰎆"
                    font.family: Tokens.iconFamily
                    font.pixelSize: Media.hasPlayer ? 36 : 24
                    color: Tokens.statusAccent
                }

                Rectangle {
                    anchors.fill: parent
                    radius: root.hasArtwork ? 13 : width / 2
                    color: "transparent"
                    border.color: Tokens.panelLine
                    border.width: 1
                }
            }

            ColumnLayout {
                objectName: "playerMetadata"
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                spacing: Tokens.spaceXs

                RowLayout {
                    Layout.fillWidth: true
                    spacing: Tokens.spaceXs
                    visible: Media.hasPlayer

                    Text {
                        Layout.fillWidth: true
                        Layout.minimumWidth: 0
                        text: root.playerIdentity
                        font.family: Tokens.fontFamily
                        font.pixelSize: Tokens.textSmall
                        color: Tokens.text_secondary
                        elide: Text.ElideRight
                        textFormat: Text.PlainText
                    }

                    Rectangle {
                        Layout.preferredWidth: 5
                        Layout.preferredHeight: 5
                        radius: 3
                        color: Media.isPlaying ? Tokens.statusAccent : Tokens.outline
                        Accessible.ignored: true
                    }

                    Text {
                        text: Media.isPlaying ? qsTr("Playing") : qsTr("Paused")
                        font.family: Tokens.fontFamily
                        font.pixelSize: Tokens.textSmall - 1
                        font.weight: Font.DemiBold
                        color: Media.isPlaying ? Tokens.statusAccent : Tokens.text_secondary
                    }

                    Island.IslandButton {
                        themeColors: Tokens
                        objectName: "player-queue"
                        visible: root.queueAvailable
                        enabled: visible
                        Layout.preferredWidth: 36
                        Layout.preferredHeight: 36
                        text: qsTr("Play queue")
                        glyph: "󰲸"
                        font.pixelSize: 18
                        onClicked: {
                            if (!root.queueAvailable) return;
                            Media.queueSelection = root.queueCapability;
                            root.requestSideDrawer("media-queue");
                        }
                    }
                }

                Text {
                    Layout.fillWidth: true
                    text: Media.hasPlayer ? Media.trackTitle : qsTr("Nothing playing")
                    font.family: Tokens.fontFamily
                    font.pixelSize: Tokens.textTitle + 1
                    font.weight: Font.DemiBold
                    color: Tokens.text_primary
                    horizontalAlignment: mediaGrid.columns === 2 ? Text.AlignLeft : Text.AlignHCenter
                    wrapMode: Text.Wrap
                    maximumLineCount: 3
                    elide: Text.ElideRight
                    textFormat: Text.PlainText
                }

                Text {
                    Layout.fillWidth: true
                    visible: !Media.hasPlayer || Media.trackArtist.length > 0
                    text: Media.hasPlayer ? Media.trackArtist : qsTr("Start playback in a media app")
                    font.family: Tokens.fontFamily
                    font.pixelSize: Tokens.textBody
                    color: Tokens.text_secondary
                    horizontalAlignment: mediaGrid.columns === 2 ? Text.AlignLeft : Text.AlignHCenter
                    elide: Text.ElideRight
                    textFormat: Text.PlainText
                }
            }
        }

        Rectangle {
            Layout.fillWidth: true
            visible: Media.hasPlayer
            implicitHeight: playbackControls.implicitHeight + 2 * Tokens.spaceSm
            radius: Tokens.controlRadius
            color: Tokens.panelFill

            ColumnLayout {
                id: playbackControls
                anchors.fill: parent
                anchors.margins: Tokens.spaceSm
                anchors.leftMargin: Tokens.spaceMd
                anchors.rightMargin: Tokens.spaceMd
                spacing: Tokens.spaceXs

                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: 0
                    visible: Media.hasPlayer

                    Item {
                        id: seekHitArea
                        objectName: "player-seek"
                        property real presentationProgress: root.displayedProgress
                        Behavior on presentationProgress {
                            enabled: seekHitArea.visible && !root.seeking && !Tokens.reduceMotion
                            onEnabledChanged: if (!enabled && animation?.running)
                                seekHitArea.presentationProgress = Qt.binding(() => root.displayedProgress)
                            NumberAnimation { duration: Tokens.fastMotion; easing.type: Easing.OutCubic }
                        }
                        activeFocusOnTab: playerSeekArea.enabled
                        readonly property real value: Math.max(0, Math.min(Media.length, Media.position))
                        readonly property real minimumValue: 0
                        readonly property real maximumValue: Math.max(0, Media.length)
                        readonly property real stepSize: 5
                        Accessible.focusable: playerSeekArea.enabled
                        Accessible.focused: activeFocus
                        Accessible.onIncreaseAction: if (playerSeekArea.enabled) Media.setPosition(Math.min(Media.length, Media.position + stepSize))
                        Accessible.onDecreaseAction: if (playerSeekArea.enabled) Media.setPosition(Math.max(0, Media.position - stepSize))
                        Accessible.role: Accessible.Slider
                        Accessible.name: qsTr("Playback position")
                        Accessible.description: Media.formatTime(root.displayedPosition)
                        Keys.onPressed: event => {
                            if (!playerSeekArea.enabled) return;
                            if (event.key === Qt.Key_Left) Media.setPosition(Math.max(0, Media.position - 5));
                            else if (event.key === Qt.Key_Right) Media.setPosition(Math.min(Media.length, Media.position + 5));
                            else if (event.key === Qt.Key_Home) Media.setPosition(0);
                            else if (event.key === Qt.Key_End) Media.setPosition(Media.length);
                            else return;
                            event.accepted = true;
                        }
                        Layout.fillWidth: true
                        Layout.preferredHeight: 18

                        Rectangle {
                            id: seekTrack
                            anchors.verticalCenter: parent.verticalCenter
                            width: parent.width
                            height: seekHitArea.activeFocus ? 7 : 5
                            radius: 3
                            color: Tokens.hoverFill
                            opacity: Media.activePlayer && Media.activePlayer.canSeek && Media.length > 0 ? 1 : 0.55

                            Rectangle {
                                height: parent.height
                                objectName: "player-seek-fill"
                                width: parent.width * seekHitArea.presentationProgress
                                radius: parent.radius
                                color: Tokens.accent
                            }
                        }

                        Rectangle {
                            objectName: "player-seek-knob"
                            visible: playerSeekArea.enabled
                            anchors.verticalCenter: parent.verticalCenter
                            x: (parent.width - width) * seekHitArea.presentationProgress
                            width: 9
                            height: width
                            radius: width / 2
                            color: Tokens.accent
                        }

                        MouseArea {
                            id: playerSeekArea
                            anchors.fill: parent
                            enabled: Media.hasPlayer && Media.activePlayer !== null
                                && Media.activePlayer.canSeek && Media.length > 0
                            cursorShape: enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
                            onPressed: (mouse) => root.beginSeek(mouse.x, width)
                            onPositionChanged: (mouse) => {
                                if (pressed) root.updateSeek(mouse.x, width);
                            }
                            onReleased: (mouse) => {
                                root.updateSeek(mouse.x, width);
                                root.finishSeek(true);
                            }
                            onCanceled: root.finishSeek(false)
                            onEnabledChanged: if (!enabled) root.finishSeek(false)
                        }
                    }
                    RowLayout {
                        Layout.fillWidth: true

                        Text {
                            text: Media.formatTime(root.displayedPosition)
                            font.family: Tokens.fontFamily
                            font.features: ({ "tnum": 1 })
                            font.pixelSize: Tokens.textSmall - 1
                            color: Tokens.text_secondary
                        }

                        Item { Layout.fillWidth: true }

                        Text {
                            text: Media.length > 0 ? Media.formatTime(Media.length) : qsTr("Live")
                            font.family: Tokens.fontFamily
                            font.features: ({ "tnum": 1 })
                            font.pixelSize: Tokens.textSmall - 1
                            color: Tokens.text_secondary
                        }
                    }
                }

                RowLayout {
                    objectName: "playerTransport"
                    readonly property bool canShuffle: !!Media.activePlayer?.canControl && Media.activePlayer.shuffleSupported
                    readonly property bool canRepeat: !!Media.activePlayer?.canControl && Media.activePlayer.loopSupported
                    id: transport
                    Layout.alignment: Qt.AlignHCenter
                    visible: Media.hasPlayer && (Media.canPrev || Media.canToggle || Media.canNext
                        || transport.canShuffle || transport.canRepeat)
                    spacing: root.width >= 360 ? Tokens.spaceLg : Tokens.spaceSm

                    Island.IslandButton {
                        themeColors: Tokens
                        visible: transport.canShuffle
                        Layout.preferredWidth: 36
                        Layout.preferredHeight: 36
                        text: qsTr("Shuffle")
                        glyph: "󰒝"
                        font.pixelSize: 18
                        highlighted: !!Media.activePlayer?.shuffle
                        Accessible.checkable: true
                        Accessible.checked: highlighted
                        onClicked: {
                            const player = Media.activePlayer;
                            if (player?.canControl && player.shuffleSupported) player.shuffle = !player.shuffle;
                        }
                    }

                    Island.IslandButton {
                        themeColors: Tokens
                        objectName: "player-previous"
                        Layout.preferredWidth: 40
                        Layout.preferredHeight: 40
                        text: qsTr("Previous track")
                        glyph: "󰒮"
                        font.pixelSize: 20
                        visible: Media.canPrev
                        enabled: visible
                        onClicked: Media.previous()
                    }

                    Island.IslandButton {
                        themeColors: Tokens
                        objectName: "player-toggle"
                        Layout.preferredWidth: 46
                        Layout.preferredHeight: 46
                        text: Media.isPlaying ? qsTr("Pause") : qsTr("Play")
                        glyph: Media.isPlaying ? "󰏤" : "󰐊"
                        font.pixelSize: 22
                        prominent: true
                        visible: Media.canToggle
                        enabled: visible
                        onClicked: Media.togglePlaying()
                    }

                    Island.IslandButton {
                        themeColors: Tokens
                        objectName: "player-next"
                        Layout.preferredWidth: 40
                        Layout.preferredHeight: 40
                        text: qsTr("Next track")
                        glyph: "󰒭"
                        font.pixelSize: 20
                        visible: Media.canNext
                        enabled: visible
                        onClicked: Media.next()
                    }

                    Island.IslandButton {
                        themeColors: Tokens
                        visible: transport.canRepeat
                        Layout.preferredWidth: 36
                        Layout.preferredHeight: 36
                        text: qsTr("Repeat")
                        glyph: Media.activePlayer?.loopState === Media.loopTrack ? "󰑘" : "󰑖"
                        highlighted: transport.canRepeat && Media.activePlayer.loopState !== Media.loopNone
                        font.pixelSize: 18
                        Accessible.description: !highlighted ? qsTr("Off")
                            : Media.activePlayer.loopState === Media.loopTrack ? qsTr("Track") : qsTr("Playlist")
                        onClicked: Media.cycleLoop()
                    }
                }
            }
        }
    }
}
