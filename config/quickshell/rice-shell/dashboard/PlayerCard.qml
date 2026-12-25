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
    radius: Tokens.cardRadius + 4
    color: Tokens.dashboardCard
    border.width: 1
    border.color: Tokens.cardLine
    clip: true
    gradient: Gradient {
        GradientStop { position: 0; color: Qt.tint(Tokens.dashboardCard, Tokens.light ? "#183f79ad" : "#804d626f") }
        GradientStop { position: 1; color: Qt.tint(Tokens.surface, Tokens.light ? "#0c617989" : "#500e2539") }
    }

    readonly property bool hasArtwork: Media.hasPlayer && Media.trackArtUrl.length > 0
        && artImage.status === Image.Ready
    readonly property bool twoColumnMedia: Media.hasPlayer && width >= 400
    readonly property int artworkSize: !Media.hasPlayer ? 48
        : twoColumnMedia ? Math.min(220, Math.floor(root.width * 0.34))
        : Math.min(132, Math.floor(root.width * 0.31))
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

    Connections {
        target: root.seekPlayer
        function onTrackChanged() {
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
                    objectName: "player-source-selector"
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    Accessible.name: qsTr("Media source")
                    implicitHeight: 36
                    leftPadding: 12
                    rightPadding: 38
                    topPadding: 0
                    bottomPadding: 0
                    hoverEnabled: true
                    font.family: Tokens.fontFamily
                    font.pixelSize: Tokens.textSmall
                    model: [qsTr("Automatic")].concat((Media.players ?? []).map(player =>
                        (player.identity || player.desktopEntry || qsTr("Media player"))
                            + (Media.excluded.includes(player) ? qsTr(" · hidden") : "")))
                    currentIndex: (Media.players ?? []).indexOf(Media.pinnedPlayer) + 1
                    onActivated: index => {
                        const player = Media.players[index - 1];
                        if (player) Media.setExcluded(player, false);
                        Media.choose(player);
                    }

                    background: Rectangle {
                        radius: Tokens.controlRadius
                        color: playerChoice.popup.visible || playerChoice.hovered
                            ? Tokens.hoverFill : Qt.alpha(Tokens.surface_high, 0.72)
                        border.width: playerChoice.visualFocus ? 2 : 1
                        border.color: playerChoice.visualFocus ? Tokens.accent : Tokens.panelLine
                        Behavior on color {
                            enabled: !Tokens.reduceMotion
                            ColorAnimation { duration: Tokens.fastMotion }
                        }
                    }

                    contentItem: Text {
                        text: playerChoice.displayText
                        font: playerChoice.font
                        color: Tokens.text_primary
                        verticalAlignment: Text.AlignVCenter
                        elide: Text.ElideRight
                        textFormat: Text.PlainText
                    }

                    indicator: Text {
                        x: playerChoice.width - width - 12
                        anchors.verticalCenter: parent.verticalCenter
                        text: "󰅀"
                        font.family: Tokens.iconFamily
                        font.pixelSize: 15
                        color: playerChoice.popup.visible ? Tokens.accent : Tokens.text_secondary
                        rotation: playerChoice.popup.visible ? 180 : 0
                        Behavior on rotation {
                            enabled: !Tokens.reduceMotion
                            NumberAnimation { duration: Tokens.fastMotion; easing.type: Easing.OutCubic }
                        }
                    }

                    delegate: Controls.ItemDelegate {
                        id: playerOption
                        required property int index
                        width: playerChoice.popup.availableWidth
                        height: 34
                        text: playerChoice.textAt(index)
                        highlighted: playerChoice.highlightedIndex === index
                        hoverEnabled: true
                        background: Rectangle {
                            radius: Tokens.controlRadius
                            color: playerOption.highlighted || playerOption.hovered
                                ? Tokens.hoverFill : playerOption.index === playerChoice.currentIndex
                                    ? Tokens.selectedFill : "transparent"
                        }
                        contentItem: Text {
                            leftPadding: 10
                            rightPadding: 10
                            text: playerOption.text
                            font.family: playerChoice.font.family
                            font.pixelSize: playerChoice.font.pixelSize
                            font.weight: playerOption.index === playerChoice.currentIndex ? Font.DemiBold : Font.Normal
                            color: playerOption.index === playerChoice.currentIndex ? Tokens.accent : Tokens.text_primary
                            verticalAlignment: Text.AlignVCenter
                            elide: Text.ElideRight
                            textFormat: Text.PlainText
                        }
                    }

                    popup: Controls.Popup {
                        x: playerChoice.width - width
                        y: playerChoice.height + Tokens.spaceXs
                        width: Math.max(playerChoice.width, 260)
                        padding: Tokens.spaceXs
                        background: Rectangle {
                            radius: Tokens.cardRadius
                            color: Tokens.cardFill
                            border.width: 1
                            border.color: Tokens.panelLine
                        }
                        contentItem: ListView {
                            clip: true
                            implicitHeight: Math.min(contentHeight, 240)
                            model: playerChoice.popup.visible ? playerChoice.delegateModel : null
                            currentIndex: playerChoice.highlightedIndex
                            boundsBehavior: Flickable.StopAtBounds
                        }
                    }
                }
                Island.IslandButton {
                    themeColors: Tokens
                    objectName: "player-hide"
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
            columns: root.twoColumnMedia ? 2 : 1
            columnSpacing: Tokens.spaceLg
            rowSpacing: Tokens.spaceSm

            Item {
                id: artworkFrame
                objectName: "playerArtwork"
                Layout.alignment: Qt.AlignCenter
                Layout.row: 0
                Layout.column: 0
                Layout.rowSpan: root.twoColumnMedia ? 2 : 1
                implicitWidth: Media.hasPlayer ? Math.ceil(root.artworkSize * 1.32) : root.artworkSize
                implicitHeight: root.artworkSize

                Rectangle {
                    id: vinyl
                    visible: Media.hasPlayer
                    anchors.right: parent.right
                    anchors.verticalCenter: parent.verticalCenter
                    width: Math.round(root.artworkSize * 0.9)
                    height: width
                    radius: width / 2
                    gradient: Gradient {
                        GradientStop { position: 0; color: "#191f26" }
                        GradientStop { position: 1; color: "#06080a" }
                    }
                    border.width: 1
                    border.color: "#35a4b6c8"

                    Repeater {
                        model: 5
                        delegate: Rectangle {
                            required property int index
                            anchors.centerIn: vinyl
                            width: Math.round(vinyl.width * (0.88 - index * 0.105))
                            height: width
                            radius: width / 2
                            color: "transparent"
                            border.color: "#18a4b6c8"
                        }
                    }

                    Rectangle {
                        anchors.centerIn: parent
                        width: Math.round(parent.width * 0.30)
                        height: width
                        radius: width / 2
                        color: "#263d50"
                        border.width: 1
                        border.color: Qt.alpha(Tokens.text_primary, 0.16)
                    }
                }

                Rectangle {
                    id: artworkSurface
                    objectName: "playerArtworkSurface"
                    width: root.artworkSize
                    height: width
                    radius: Media.hasPlayer ? 6 : width / 2
                    color: root.hasArtwork ? Tokens.surface : Tokens.selectedFill
                }

                Image {
                    id: artImage
                    width: root.artworkSize
                    height: width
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
                    width: root.artworkSize
                    height: width
                    radius: 6
                    color: "white"
                    visible: false
                }

                Text {
                    anchors.centerIn: artworkSurface
                    visible: !root.hasArtwork
                    text: "󰎆"
                    font.family: Tokens.iconFamily
                    font.pixelSize: Media.hasPlayer ? 40 : 28
                    color: Tokens.statusAccent
                }

                Rectangle {
                    width: root.artworkSize
                    height: width
                    radius: artworkSurface.radius
                    color: "transparent"
                    border.color: Tokens.panelLine
                    border.width: 1
                }
            }

            ColumnLayout {
                objectName: "playerMetadata"
                Layout.column: root.twoColumnMedia ? 1 : 0
                Layout.row: root.twoColumnMedia ? 0 : 1
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                spacing: Tokens.spaceSm

                RowLayout {
                    Layout.fillWidth: true
                    spacing: Tokens.spaceSm
                    visible: Media.hasPlayer

                    Text {
                        Layout.fillWidth: true
                        text: qsTr("Now playing")
                        font.capitalization: Font.AllUppercase
                        font.family: Tokens.fontFamily
                        font.pixelSize: Math.max(9, Tokens.textSmall - 1)
                        font.letterSpacing: 1.6
                        color: Tokens.text_secondary
                        elide: Text.ElideRight
                        textFormat: Text.PlainText
                    }

                    Island.IslandButton {
                        themeColors: Tokens
                        objectName: "player-queue"
                        visible: root.queueAvailable
                        enabled: visible
                        Layout.preferredWidth: 28
                        Layout.preferredHeight: 28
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
                    font.pixelSize: Media.hasPlayer ? Math.max(21, Math.min(40, Math.round(root.width * 0.072))) : Tokens.textTitle
                    font.weight: Font.Bold
                    color: Tokens.text_primary
                    horizontalAlignment: Media.hasPlayer ? Text.AlignLeft : Text.AlignHCenter
                    wrapMode: Text.Wrap
                    maximumLineCount: 2
                    elide: Text.ElideRight
                    textFormat: Text.PlainText
                }

                Text {
                    Layout.fillWidth: true
                    visible: !Media.hasPlayer || Media.trackArtist.length > 0
                    text: Media.hasPlayer ? Media.trackArtist : qsTr("Start playback in a media app")
                    font.family: Tokens.fontFamily
                    font.pixelSize: Media.hasPlayer ? Tokens.textBody + 2 : Tokens.textBody
                    color: Tokens.text_secondary
                    horizontalAlignment: Media.hasPlayer ? Text.AlignLeft : Text.AlignHCenter
                    elide: Text.ElideRight
                    textFormat: Text.PlainText
                }
            }

            ColumnLayout {
                Layout.row: root.twoColumnMedia ? 1 : 2
                Layout.column: root.twoColumnMedia ? 1 : 0
                Layout.columnSpan: 1
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                visible: Media.hasPlayer
                spacing: Tokens.spaceSm

                RowLayout {
                    Layout.fillWidth: true
                    spacing: Tokens.spaceXs

                    Text {
                        Layout.preferredWidth: 40
                        text: Media.formatTime(root.displayedPosition)
                        font.family: Tokens.fontFamily
                        font.features: ({ "tnum": 1 })
                        font.pixelSize: Tokens.textSmall - 1
                        color: Tokens.text_secondary
                    }

                    Item {
                        id: seekHitArea
                        objectName: "player-seek"
                        property real presentationProgress: root.displayedProgress
                        readonly property int barCount: Math.max(1, Math.floor(width / 3))
                        Layout.fillWidth: true
                        Layout.preferredHeight: 28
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

                        Repeater {
                            model: seekHitArea.barCount
                            delegate: Rectangle {
                                required property int index
                                x: index * seekHitArea.width / seekHitArea.barCount
                                width: Math.min(1.5, seekHitArea.width / seekHitArea.barCount)
                                // shortcut: MPRIS provides no audio peaks. Use player-provided peaks if available.
                                height: 4 + 14 * Math.abs(Math.sin(index * 0.73) * Math.cos(index * 1.37))
                                anchors.verticalCenter: parent.verticalCenter
                                radius: width / 2
                                color: index / seekHitArea.barCount < seekHitArea.presentationProgress
                                    ? Tokens.text_primary : Qt.alpha(Tokens.text_secondary, 0.38)
                            }
                        }

                        Rectangle {
                            id: seekTrack
                            anchors.left: parent.left
                            anchors.right: parent.right
                            anchors.verticalCenter: parent.verticalCenter
                            height: seekHitArea.activeFocus ? 2 : 1
                            radius: 1
                            color: Qt.alpha(Tokens.text_primary, 0.08)
                        }

                        Rectangle {
                            objectName: "player-seek-fill"
                            anchors.left: parent.left
                            anchors.verticalCenter: parent.verticalCenter
                            height: seekTrack.height
                            width: parent.width * seekHitArea.presentationProgress
                            radius: seekTrack.radius
                            color: Tokens.text_primary
                        }

                        Rectangle {
                            objectName: "player-seek-knob"
                            visible: playerSeekArea.enabled && (playerSeekArea.containsMouse || seekHitArea.activeFocus || root.seeking)
                            anchors.verticalCenter: parent.verticalCenter
                            x: (parent.width - width) * seekHitArea.presentationProgress
                            width: 9
                            height: width
                            radius: width / 2
                            color: Tokens.text_primary
                        }

                        MouseArea {
                            id: playerSeekArea
                            anchors.fill: parent
                            enabled: Media.hasPlayer && Media.activePlayer !== null
                                && Media.activePlayer.canSeek && Media.length > 0
                            hoverEnabled: true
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

                    Text {
                        id: durationLabel
                        text: Media.length > 0 ? Media.formatTime(Media.length) : qsTr("Live")
                        font.family: Tokens.fontFamily
                        font.features: ({ "tnum": 1 })
                        font.pixelSize: Tokens.textSmall - 1
                        color: Tokens.text_secondary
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
                    spacing: root.twoColumnMedia && root.width < 480 ? Tokens.spaceXs : Tokens.spaceSm

                    Island.IslandButton {
                        themeColors: Tokens
                        visible: transport.canShuffle
                        Layout.preferredWidth: root.twoColumnMedia ? 28 : 36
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
                        Layout.preferredWidth: root.twoColumnMedia ? 28 : 36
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
                        Layout.preferredWidth: 44
                        Layout.preferredHeight: 44
                        text: Media.isPlaying ? qsTr("Pause") : qsTr("Play")
                        glyph: Media.isPlaying ? "󰏤" : "󰐊"
                        font.pixelSize: 22
                        prominent: true
                        accent: Tokens.text_primary
                        visible: Media.canToggle
                        enabled: visible
                        onClicked: Media.togglePlaying()
                    }

                    Island.IslandButton {
                        themeColors: Tokens
                        objectName: "player-next"
                        Layout.preferredWidth: root.twoColumnMedia ? 28 : 36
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
                        Layout.preferredWidth: root.twoColumnMedia ? 28 : 36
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

                Rectangle {
                    Layout.fillWidth: true
                    Layout.preferredHeight: 1
                    color: Qt.alpha(Tokens.text_primary, 0.12)
                }

                RowLayout {
                    Layout.fillWidth: true
                    spacing: Tokens.spaceSm

                    Text {
                        Layout.fillWidth: true
                        Layout.minimumWidth: 0
                        text: root.playerIdentity
                        font.family: Tokens.fontFamily
                        font.pixelSize: Math.max(9, Tokens.textSmall - 2)
                        font.letterSpacing: 1.2
                        color: Tokens.text_secondary
                        elide: Text.ElideRight
                        textFormat: Text.PlainText
                    }

                    Rectangle {
                        implicitWidth: 6
                        implicitHeight: 6
                        radius: width / 2
                        color: Media.isPlaying ? (Tokens.light ? "#a62a2a" : "#ff453a") : Tokens.outline
                        Accessible.ignored: true
                    }

                    Text {
                        text: Media.isPlaying ? qsTr("Playing") : qsTr("Paused")
                        font.capitalization: Font.AllUppercase
                        font.family: Tokens.fontFamily
                        font.pixelSize: Math.max(9, Tokens.textSmall - 2)
                        font.letterSpacing: 1.2
                        color: Media.isPlaying ? Tokens.text_primary : Tokens.text_secondary
                    }
                }
            }
        }
    }
}
