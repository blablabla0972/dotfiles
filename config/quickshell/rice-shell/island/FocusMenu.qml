pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import QtQuick.Templates as T
import "../theme"
import "../services/ActivityState.js" as Activities
import "IslandState.js" as IslandState

Item {
    id: root

    required property var activity
    required property var draft
    required property string identity
    property string nextTitle: ""
    property string note: ""
    property color foreground: Tokens.text_primary

    signal draftEdited(var value)
    signal startRequested(int minutes, bool isBreak)
    signal controlRequested(string action)
    signal nextRequested()
    signal dismissed()

    readonly property bool ready: activity?.status === "ready"
    readonly property bool running: activity?.status === "running"
    readonly property bool paused: activity?.status === "paused"
    readonly property bool breakPhase: ready ? draft?.breakSelected === true : activity?.phase === "break"
    readonly property int minutes: ready ? (breakPhase ? draft?.breakMinutes ?? 5 : draft?.focusMinutes ?? 25)
        : Math.max(1, Math.round((activity?.duration ?? 60000) / 60000))
    readonly property int selectedMinutes: ready && tape.currentIndex >= 0 ? tape.currentIndex + ruler.from : minutes
    readonly property bool editingDuration: tape.dragging || tape.flicking
    readonly property bool rulerHovered: ready && rulerHover.hovered
    readonly property int tickSpacing: 7
    readonly property color accent: breakPhase ? (Tokens.dark ? "#8ce5c5" : "#17694e")
        : (Tokens.dark ? "#ffad22" : "#935207")
    readonly property color buttonFill: Qt.alpha(foreground, 0.08)
    readonly property var phaseColors: ({
        fontFamily: Tokens.fontFamily,
        iconFamily: Tokens.iconFamily,
        accent: accent,
        focus_ring: accent,
        text_primary: foreground,
        pressedFill: Qt.alpha(accent, 0.29),
        hoverFill: Qt.alpha(foreground, 0.14),
        selectedFill: Qt.alpha(accent, 0.24)
    })

    function focusPrimaryControl(): void {
        closeButton.forceActiveFocus(Qt.TabFocusReason);
    }

    function editDraft(value: int, isBreak: bool): void {
        const next = Object.assign({}, draft, {breakSelected: isBreak});
        next[breakPhase ? "breakMinutes" : "focusMinutes"] = Math.max(ruler.from, Math.min(ruler.to, value));
        draftEdited(next);
    }

    function choosePhase(isBreak: bool): void {
        if (isBreak === breakPhase) return;
        const value = selectedMinutes;
        tape.cancelFlick();
        editDraft(value, isBreak);
        if (!ready) controlRequested("reset");
    }

    component TimerButton: IslandButton {
        required property string command
        property string pressedIdentity: ""
        property string pressedCommand: ""
        signal activated()

        onPressed: {
            pressedIdentity = root.identity;
            pressedCommand = command;
        }
        onClicked: if (pressedIdentity && pressedIdentity === root.identity && pressedCommand === command) activated()
    }

    ColumnLayout {
        anchors.fill: parent
        anchors.margins: Math.min(20, root.width / 18)
        spacing: 6

        RowLayout {
            Layout.fillWidth: true
            spacing: Tokens.spaceXs

            TimerButton {
                objectName: "islandFocusPhase"
                command: "work"
                text: qsTr("Focus")
                themeColors: root.phaseColors
                highlighted: !root.breakPhase
                restingFill: root.buttonFill
                horizontalPadding: 12
                font.pixelSize: Tokens.textBody
                Accessible.checkable: true
                Accessible.checked: highlighted
                onActivated: root.choosePhase(false)
            }
            TimerButton {
                objectName: "islandBreakPhase"
                command: "break"
                text: qsTr("Break")
                themeColors: root.phaseColors
                highlighted: root.breakPhase
                restingFill: root.buttonFill
                horizontalPadding: 12
                font.pixelSize: Tokens.textBody
                Accessible.checkable: true
                Accessible.checked: highlighted
                onActivated: root.choosePhase(true)
            }
            Item { Layout.fillWidth: true }
            IslandButton {
                visible: root.nextTitle.length > 0
                Layout.maximumWidth: 112
                glyph: root.width >= 340 ? root.nextTitle : qsTr("Next")
                text: qsTr("Next activity: %1").arg(root.nextTitle)
                font.family: Tokens.fontFamily
                font.pixelSize: Tokens.textSmall
                horizontalPadding: 10
                restingFill: root.buttonFill
                onClicked: root.nextRequested()
            }
            IslandButton {
                id: closeButton
                glyph: "󰅖"
                text: qsTr("Dismiss activity")
                restingFill: root.buttonFill
                onClicked: root.dismissed()
            }
        }

        T.Slider {
            id: ruler
            objectName: "islandFocusDuration"
            Layout.fillWidth: true
            Layout.fillHeight: true
            Layout.minimumHeight: 48
            Layout.preferredHeight: 60
            from: 1
            to: 180
            stepSize: 1
            value: root.selectedMinutes
            enabled: root.ready
            Accessible.name: qsTr("Session duration in minutes")
            onMoved: root.editDraft(Math.round(value), root.breakPhase)
            handle: Item {}

            background: Rectangle {
                visible: ruler.visualFocus
                color: "transparent"
                radius: 8
                border.color: Qt.alpha(root.accent, 0.6)
            }

            ListView {
                id: tape
                objectName: "islandFocusRulerTape"
                anchors.fill: parent
                orientation: ListView.Horizontal
                clip: true
                interactive: ruler.enabled
                keyNavigationEnabled: false
                boundsBehavior: Flickable.StopAtBounds
                snapMode: ListView.SnapToItem
                highlightRangeMode: ListView.StrictlyEnforceRange
                preferredHighlightBegin: (width - root.tickSpacing) / 2
                preferredHighlightEnd: preferredHighlightBegin + root.tickSpacing
                highlight: Item {}
                highlightMoveDuration: Tokens.reduceMotion ? 0 : 110
                highlightMoveVelocity: -1
                flickDeceleration: 2000
                maximumFlickVelocity: 500
                model: ruler.to - ruler.from + 1
                currentIndex: root.minutes - ruler.from
                Accessible.ignored: true

                onWidthChanged: Qt.callLater(() => {
                    if (!moving && currentIndex >= 0)
                        positionViewAtIndex(currentIndex, ListView.SnapPosition);
                })
                onMovementEnded: {
                    if (root.ready && root.selectedMinutes !== root.minutes)
                        root.editDraft(root.selectedMinutes, root.breakPhase);
                }

                delegate: Item {
                    id: mark
                    required property int index
                    readonly property int minute: index + ruler.from
                    readonly property bool major: minute === ruler.from || minute % 5 === 0
                    readonly property real distance: Math.abs(x + width / 2 - tape.contentX - tape.width / 2)
                    width: root.tickSpacing
                    height: tape.height
                    opacity: Math.max(0.15, 1 - 2 * distance / tape.width)

                    Text {
                        anchors.horizontalCenter: parent.horizontalCenter
                        visible: mark.major
                        text: mark.minute
                        color: mark.index === tape.currentIndex ? root.foreground : root.accent
                        font.family: Tokens.fontFamily
                        font.pixelSize: Tokens.textSmall
                        font.weight: Font.DemiBold
                    }
                    Rectangle {
                        anchors.horizontalCenter: parent.horizontalCenter
                        anchors.bottom: parent.bottom
                        anchors.bottomMargin: 13
                        width: 2
                        height: mark.major ? 24 : 15
                        radius: 1
                        color: root.accent
                    }
                }
            }

            Text {
                anchors.horizontalCenter: parent.horizontalCenter
                anchors.bottom: parent.bottom
                text: "▴"
                color: root.accent
                font.pixelSize: 13
                Accessible.ignored: true
            }

            HoverHandler {
                id: rulerHover
                cursorShape: tape.dragging ? Qt.ClosedHandCursor : Qt.OpenHandCursor
            }
            TapHandler {
                acceptedButtons: Qt.LeftButton
                onTapped: point => {
                    ruler.forceActiveFocus(Qt.MouseFocusReason);
                    const offset = Math.round((point.position.x - ruler.width / 2) / root.tickSpacing);
                    tape.cancelFlick();
                    root.editDraft(root.selectedMinutes + offset, root.breakPhase);
                }
            }

            MouseArea {
                anchors.fill: parent
                acceptedButtons: Qt.NoButton
                property real delta: 0
                onWheel: event => {
                    if (event.phase === Qt.ScrollBegin || event.phase === Qt.ScrollEnd) delta = 0;
                    const angle = Math.abs(event.angleDelta.x) > Math.abs(event.angleDelta.y)
                        ? event.angleDelta.x : event.angleDelta.y;
                    const pixels = Math.abs(event.pixelDelta.x) > Math.abs(event.pixelDelta.y)
                        ? event.pixelDelta.x : event.pixelDelta.y;
                    delta -= IslandState.wheelSteps(angle, pixels, event.phase === Qt.NoScrollPhase, root.tickSpacing);
                    const steps = Math.trunc(delta);
                    if (!steps) return;
                    delta -= steps;
                    tape.cancelFlick();
                    root.editDraft(root.selectedMinutes + steps, root.breakPhase);
                }
            }
        }

        RowLayout {
            Layout.fillWidth: true
            spacing: Tokens.spaceSm

            TimerButton {
                objectName: "islandFocusPlay"
                command: root.ready ? "start" : root.running ? "pause" : root.paused ? "resume" : ""
                enabled: command.length > 0
                glyph: root.running ? "󰏤" : "󰐊"
                text: root.running ? qsTr("Pause timer") : root.paused ? qsTr("Resume timer") : qsTr("Start timer")
                themeColors: root.phaseColors
                highlighted: true
                implicitWidth: 36
                implicitHeight: 36
                font.pixelSize: 18
                onActivated: {
                    if (root.ready) {
                        const value = root.selectedMinutes;
                        tape.cancelFlick();
                        root.editDraft(value, root.breakPhase);
                        root.startRequested(value, root.breakPhase);
                    } else root.controlRequested(command);
                }
            }
            TimerButton {
                objectName: "islandFocusReset"
                command: "reset"
                enabled: !root.ready
                glyph: "󰑓"
                text: qsTr("Reset timer")
                implicitWidth: 36
                implicitHeight: 36
                font.pixelSize: 18
                onActivated: {
                    root.editDraft(root.minutes, root.breakPhase);
                    root.controlRequested(command);
                }
            }
            Item { Layout.fillWidth: true }
            Text {
                objectName: "islandFocusReadout"
                text: root.ready ? Activities.formatDuration(root.selectedMinutes * 60000, false) : root.activity?.time ?? ""
                font.family: Tokens.fontFamily
                font.pixelSize: 30
                font.weight: Font.DemiBold
                font.features: ({ tnum: 1 })
                color: root.accent
                Accessible.name: qsTr("Time remaining: %1").arg(text)
            }
        }

        Text {
            Layout.fillWidth: true
            visible: text.length > 0
            text: root.note
            textFormat: Text.PlainText
            elide: Text.ElideRight
            font.family: Tokens.fontFamily
            font.pixelSize: Tokens.textSmall
            color: Tokens.text_secondary
        }
    }
}
