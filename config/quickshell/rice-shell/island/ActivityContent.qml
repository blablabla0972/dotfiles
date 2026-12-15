pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import QtQuick.Templates as T
import "../theme"

Item {
    id: root

    property var activity: null
    property string identity: ""
    property bool expanded: false
    readonly property bool summaryPressed: summary.pressed
    property int otherCount: 0
    property string nextTitle: ""
    property string inlineFeedback: ""
    property color foreground: Tokens.text_primary

    signal opened()
    signal dismissed()
    signal nextRequested()
    signal controlRequested(string action)

    readonly property bool focusTimer: activity?.kind === "focus"
    readonly property bool stopwatch: activity?.kind === "stopwatch"
    readonly property bool timerMode: focusTimer || stopwatch
    readonly property bool stopwatchReady: stopwatch && activity.status === "ready"
    readonly property bool choosingDuration: focusTimer && activity.status === "ready"
    readonly property string status: {
        if (activity?.kind === "privacy") return qsTr("Live");
        switch (activity?.status) {
        case "ready": return activity.kind === "media" ? qsTr("No active player") : qsTr("Ready");
        case "starting": return qsTr("Starting…");
        case "stopping": return qsTr("Stopping…");
        case "recording": return qsTr("Recording");
        case "connected": return qsTr("Connected");
        case "disconnected": return qsTr("Disconnected");
        case "charging": return qsTr("Charging");
        case "unplugged": return qsTr("Unplugged");
        case "charged": return qsTr("Charged");
        case "paused": return qsTr("Paused");
        case "completed": return qsTr("Completed");
        case "failed": return qsTr("Failed");
        case "cancelled": return qsTr("Ended");
        case "expired": return qsTr("Expired");
        default: return stopwatch ? qsTr("Running") : focusTimer ? qsTr("Focusing") : qsTr("In progress");
        }
    }
    readonly property string glyph: {
        switch (activity?.kind) {
        case "recording": return "󰑋";
        case "focus": return "󰔛";
        case "stopwatch": return !expanded && activity.status === "paused" ? "󰏤" : "󱎫";
        case "privacy":
        case "device": return activity.glyph || "󰄮";
        case "media": return "󰝚";
        case "build": return "󰣪";
        case "download": return "󰇚";
        case "upload": return "󰕒";
        case "transfer": return "󰁔";
        default: return "󰄮";
        }
    }
    readonly property color accent: activity?.kind === "recording" || activity?.status === "failed"
        ? Tokens.danger : Tokens.accent

    function focusPrimaryControl(): void {
        closeButton.forceActiveFocus(Qt.TabFocusReason);
    }

    component ActivityText: Text {
        textFormat: Text.PlainText
        font.family: Tokens.fontFamily
        font.pixelSize: Tokens.textBody
        color: root.foreground
        elide: Text.ElideRight
    }
    component ActivityIcon: Text {
        text: root.glyph
        font.family: Tokens.iconFamily
        font.pixelSize: 16
        color: root.accent
        Accessible.ignored: true
    }

    component ActivityAction: IslandButton {
        required property string controlAction
        property string pressedIdentity: ""
        property string pressedAction: ""
        onPressed: {
            pressedIdentity = root.identity;
            pressedAction = controlAction;
        }
        onClicked: if (pressedIdentity && pressedIdentity === root.identity && pressedAction === controlAction)
            root.controlRequested(controlAction)
    }

    T.AbstractButton {
        id: summary
        objectName: "islandActivitySummary"
        anchors.fill: parent
        visible: !root.expanded
        hoverEnabled: true
        Accessible.name: root.stopwatch && root.activity?.time
            ? qsTr("Open %1, %2, %3").arg(root.activity.title).arg(root.status).arg(root.activity.time)
            : qsTr("Open %1, %2").arg(root.activity?.title ?? "").arg(root.status)
        onClicked: root.opened()
        contentItem: RowLayout {
            anchors.fill: parent
            anchors.leftMargin: 12
            anchors.rightMargin: 12
            spacing: Tokens.spaceSm
            ActivityIcon {}
            ActivityText {
                Layout.fillWidth: true
                text: root.activity?.title ?? ""
                font.weight: Font.DemiBold
            }
            ActivityText {
                text: root.activity?.time || (root.activity?.progress != null && root.activity?.status === "running"
                    ? Math.round(root.activity.progress * 100) + "%" : root.status)
                font.features: ({ tnum: 1 })
                font.pixelSize: Tokens.textSmall
                color: Tokens.text_secondary
            }
            ActivityText {
                visible: root.otherCount > 0
                text: "+" + root.otherCount
                font.pixelSize: Tokens.textSmall
                color: root.accent
                Accessible.name: qsTr("%1 other activities").arg(root.otherCount)
            }
        }
        HoverHandler { cursorShape: Qt.PointingHandCursor }
    }

    ColumnLayout {
        anchors.fill: parent
        anchors.margins: root.timerMode ? Tokens.spaceLg : 14
        spacing: root.timerMode ? Tokens.spaceXs : 5
        visible: root.expanded

        RowLayout {
            Layout.fillWidth: true
            ActivityIcon {}
            ActivityText {
                Layout.fillWidth: true
                text: root.activity?.title ?? ""
                font.pixelSize: Tokens.textSection
                font.weight: Font.DemiBold
                Accessible.role: Accessible.Heading
            }
            IslandButton {
                visible: root.timerMode && root.nextTitle.length > 0
                glyph: "󰒭"
                text: qsTr("Next activity: %1").arg(root.nextTitle)
                onClicked: root.nextRequested()
            }
            IslandButton {
                id: closeButton
                glyph: "󰅖"
                text: qsTr("Dismiss activity")
                onClicked: root.dismissed()
            }
        }

        Item { visible: root.timerMode; Layout.fillHeight: true }

        ActivityText {
            visible: root.choosingDuration
            Layout.fillWidth: true
            text: root.inlineFeedback || root.activity?.subtitle || qsTr("Choose a duration")
            color: Tokens.text_secondary
        }

        Rectangle {
            visible: root.choosingDuration
            Layout.fillWidth: true
            Layout.preferredHeight: 54
            radius: Tokens.cardRadius
            color: Tokens.menuHover

            RowLayout {
                anchors.fill: parent
                anchors.margins: Tokens.spaceXs
                spacing: Tokens.spaceXs

                Repeater {
                    model: root.expanded && root.choosingDuration ? [15, 25, 45, 60] : []
                    ActivityAction {
                        id: duration
                        required property int modelData
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        Layout.preferredWidth: 1
                        objectName: "islandFocusStart" + modelData
                        text: qsTr("Start %1 minutes").arg(modelData)
                        prominent: modelData === 25
                        controlAction: "start-focus:" + modelData

                        contentItem: Column {
                            spacing: 0
                            ActivityText {
                                width: parent.width
                                horizontalAlignment: Text.AlignHCenter
                                text: duration.modelData
                                font.pixelSize: Tokens.textTitle
                                font.weight: Font.DemiBold
                                font.features: ({ tnum: 1 })
                                color: duration.prominent ? Tokens.on_accent : root.foreground
                                Accessible.ignored: true
                            }
                            ActivityText {
                                width: parent.width
                                horizontalAlignment: Text.AlignHCenter
                                text: qsTr("min")
                                font.pixelSize: Tokens.textSmall
                                color: duration.prominent ? Tokens.on_accent : Tokens.text_secondary
                                Accessible.ignored: true
                            }
                        }
                    }
                }
            }
        }

        RowLayout {
            visible: root.timerMode && !root.choosingDuration
            Layout.fillWidth: true
            spacing: Tokens.spaceSm

            ActivityText {
                Layout.fillWidth: true
                text: root.stopwatchReady ? "00:00:00" : root.activity?.time ?? ""
                font.pixelSize: 36
                fontSizeMode: root.stopwatch ? Text.HorizontalFit : Text.FixedSize
                minimumPixelSize: Tokens.textSection
                font.weight: Font.Medium
                font.features: ({ tnum: 1 })
                font.letterSpacing: -0.8
                Accessible.name: root.stopwatch ? qsTr("Elapsed time: %1").arg(text) : qsTr("Time remaining: %1").arg(text)
            }
            ActivityAction {
                visible: root.stopwatchReady
                objectName: "islandStopwatchStart"
                text: qsTr("Start stopwatch")
                glyph: qsTr("Start")
                prominent: true
                controlAction: "start-stopwatch"
            }
            ActivityAction {
                visible: root.activity?.capabilities?.includes("pause") || root.activity?.capabilities?.includes("resume") || false
                readonly property bool paused: root.activity?.status === "paused"
                text: paused ? qsTr("Resume") : qsTr("Pause")
                glyph: root.width < 300 ? (paused ? "󰐊" : "󰏤") : text
                prominent: true
                controlAction: paused ? "resume" : "pause"
            }
            ActivityAction {
                visible: root.activity?.capabilities?.includes("split") || false
                text: qsTr("Mark split")
                glyph: "+"
                controlAction: "split"
            }
            ActivityAction {
                objectName: "islandActivityEnd"
                visible: root.activity?.capabilities?.includes("end") || false
                text: root.stopwatch ? qsTr("End stopwatch") : qsTr("End timer")
                glyph: root.width < 300 ? "󰓛" : qsTr("End")
                controlAction: "end"
            }
        }

        RowLayout {
            visible: !root.timerMode
            Layout.fillWidth: true
            ActivityText {
                Layout.fillWidth: true
                text: root.inlineFeedback || (root.stopwatch && root.activity?.subtitle) || root.status
                color: root.accent
            }
            ActivityText {
                text: root.activity?.time || ""
                font.features: ({ tnum: 1 })
                font.pixelSize: Tokens.textSection
                font.weight: Font.DemiBold
            }
        }
        ActivityText {
            Layout.fillWidth: true
            visible: !root.timerMode && text.length > 0
            text: root.activity?.output ? qsTr("%1 · %2").arg(root.activity.output).arg(root.activity.file)
                : root.activity?.subtitle || root.activity?.source || ""
            elide: root.activity?.output ? Text.ElideMiddle : Text.ElideRight
            font.pixelSize: Tokens.textSmall
            color: Tokens.text_secondary
        }

        Rectangle {
            id: progress
            readonly property bool determinate: Number.isFinite(root.activity?.progress)
            Layout.fillWidth: true
            Layout.preferredHeight: 4
            radius: 2
            visible: determinate
            color: Tokens.surface_high
            Accessible.role: Accessible.ProgressBar
            Accessible.name: determinate ? qsTr("%1%").arg(Math.round(root.activity.progress * 100)) : ""
            Rectangle {
                id: fill
                readonly property real targetFraction: progress.determinate ? root.activity.progress : 0
                property real fraction: targetFraction
                width: progress.width * fraction
                height: progress.height
                radius: progress.radius
                color: root.accent
                Behavior on fraction {
                    enabled: progress.visible && progress.determinate && !Tokens.reduceMotion
                    onEnabledChanged: if (!enabled && animation?.running)
                        fill.fraction = Qt.binding(() => fill.targetFraction)
                    NumberAnimation { duration: Tokens.fastMotion; easing.type: Easing.OutCubic }
                }
            }
        }

        ActivityText {
            visible: root.timerMode && !root.choosingDuration
            Layout.fillWidth: true
            text: root.inlineFeedback || root.status
            font.pixelSize: Tokens.textSmall
            color: Tokens.text_secondary
        }

        Item { Layout.fillHeight: true }
        RowLayout {
            visible: !root.timerMode
            spacing: 4
            IslandButton {
                visible: root.nextTitle.length > 0
                glyph: "󰒭"
                text: qsTr("Next activity: %1").arg(root.nextTitle)
                onClicked: root.nextRequested()
            }
            Item { Layout.fillWidth: true }
            ActivityAction {
                visible: root.activity?.kind === "media" && root.activity.status === "ready"
                text: qsTr("Browse media apps")
                prominent: true
                controlAction: "browse-media"
            }
            ActivityAction {
                visible: root.activity?.capabilities?.includes("stop") || false
                text: qsTr("Stop recording")
                glyph: root.width < 260 ? "󰓛" : text
                highlighted: true
                controlAction: "stop"
            }
        }
    }
}
