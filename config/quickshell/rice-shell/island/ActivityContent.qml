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
    property var focusDraft: null
    readonly property bool editingFocusDuration: focusMenu.item?.editingDuration ?? false
    readonly property bool focusRulerHovered: focusMenu.item?.rulerHovered ?? false

    signal opened()
    signal dismissed()
    signal nextRequested()
    signal controlRequested(string action)
    signal focusDraftEdited(var value)
    signal focusStartRequested(int minutes, bool isBreak)

    readonly property bool focusTimer: activity?.kind === "focus"
    readonly property bool stopwatch: activity?.kind === "stopwatch"
    readonly property bool stopwatchReady: stopwatch && activity.status === "ready"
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
        default:
            if (stopwatch) return qsTr("Running");
            if (focusTimer) return activity?.phase === "break" ? qsTr("On break") : qsTr("Focusing");
            return qsTr("In progress");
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
        if (focusTimer) focusMenu.item?.focusPrimaryControl();
        else closeButton.forceActiveFocus(Qt.TabFocusReason);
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
        restingFill: Qt.alpha(root.foreground, 0.08)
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

    Loader {
        id: focusMenu
        anchors.fill: parent
        active: root.expanded && root.focusTimer
        sourceComponent: FocusMenu {
            activity: root.activity
            draft: root.focusDraft
            identity: root.identity
            nextTitle: root.nextTitle
            foreground: root.foreground
            note: root.inlineFeedback || root.activity?.subtitle
                || (["completed", "cancelled", "expired"].includes(root.activity?.status) ? root.status : "")
            onDraftEdited: value => root.focusDraftEdited(value)
            onStartRequested: (minutes, isBreak) => root.focusStartRequested(minutes, isBreak)
            onControlRequested: action => root.controlRequested(action)
            onNextRequested: root.nextRequested()
            onDismissed: root.dismissed()
        }
    }

    ColumnLayout {
        anchors.fill: parent
        anchors.margins: Math.min(20, root.width / 18)
        spacing: Tokens.spaceSm
        visible: root.expanded && !root.focusTimer

        RowLayout {
            Layout.fillWidth: true
            Rectangle {
                Layout.preferredWidth: 34
                Layout.preferredHeight: 34
                radius: 11
                color: Qt.alpha(root.foreground, 0.08)
                ActivityIcon { anchors.centerIn: parent }
            }
            ActivityText {
                Layout.fillWidth: true
                text: root.activity?.title ?? ""
                font.pixelSize: 16
                font.weight: Font.DemiBold
                Accessible.role: Accessible.Heading
            }
            IslandButton {
                visible: root.nextTitle.length > 0
                Layout.maximumWidth: 116
                glyph: root.width >= 340 ? root.nextTitle : qsTr("Next")
                text: qsTr("Next activity: %1").arg(root.nextTitle)
                font.family: Tokens.fontFamily
                font.pixelSize: Tokens.textSmall
                horizontalPadding: 10
                restingFill: Qt.alpha(root.foreground, 0.08)
                onClicked: root.nextRequested()
            }
            IslandButton {
                id: closeButton
                glyph: "󰅖"
                text: qsTr("Dismiss activity")
                restingFill: Qt.alpha(root.foreground, 0.08)
                onClicked: root.dismissed()
            }
        }

        Item { visible: root.stopwatch; Layout.fillHeight: true }

        RowLayout {
            visible: root.stopwatch
            Layout.fillWidth: true
            spacing: Tokens.spaceSm

            ActivityText {
                Layout.fillWidth: true
                text: root.stopwatchReady ? "00:00:00" : root.activity?.time ?? ""
                font.pixelSize: 36
                fontSizeMode: Text.HorizontalFit
                minimumPixelSize: Tokens.textSection
                font.weight: Font.Medium
                font.features: ({ tnum: 1 })
                font.letterSpacing: -0.8
                Accessible.name: qsTr("Elapsed time: %1").arg(text)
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
                text: qsTr("End stopwatch")
                glyph: root.width < 300 ? "󰓛" : qsTr("End")
                controlAction: "end"
            }
        }

        RowLayout {
            visible: !root.stopwatch
            Layout.fillWidth: true
            ActivityText {
                Layout.fillWidth: true
                text: root.inlineFeedback || root.status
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
            visible: !root.stopwatch && text.length > 0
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
            visible: root.stopwatch
            Layout.fillWidth: true
            text: root.inlineFeedback || root.status
            font.pixelSize: Tokens.textSmall
            color: Tokens.text_secondary
        }

        Item { Layout.fillHeight: true }
        RowLayout {
            visible: !root.stopwatch
            spacing: 4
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
