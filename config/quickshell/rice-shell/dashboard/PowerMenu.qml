pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import QtQuick.Shapes
import QtQuick.Templates as T
import Quickshell
import Quickshell.Io
import "../theme"

FocusScope {
    id: powerWindow
    property var desktopBackend: null

    implicitWidth: 464
    implicitHeight: content.implicitHeight + 2 * Tokens.spaceLg
    property bool opened: false
    property bool reduceMotion: Tokens.reduceMotion
    property int windowCount: -1
    signal actionFailed(string message)

    Accessible.role: Accessible.Pane
    Accessible.name: qsTr("Power menu")

    property string pendingAction: ""
    property bool restoreEnabled: false
    property bool restoreReady: true
    property string savingAction: ""
    property bool prepared: false
    property bool cancellingSave: false
    readonly property string restoreScript: (Quickshell.env("XDG_CONFIG_HOME") || (Quickshell.env("HOME") + "/.config"))
        + "/hypr/scripts/session-restore.py"
    readonly property string sessionBackend: Quickshell.env("RICE_SESSION_POWER_BINARY") || ""
    function saveSession(operation: string, useNative: bool): void {
        saver.nativeAttempt = useNative && !!sessionBackend;
        // exec preserves the shell process as the preparation marker's owner.
        saver.exec(saver.nativeAttempt
            ? ["/bin/sh", "-c", "exec \"$@\"", "rice-session", sessionBackend, "session-restore", "--" + operation]
            : ["/usr/bin/python3", restoreScript, "--" + operation]);
    }
    property int confirmationSeconds: 0
    property double armedAt: 0
    readonly property int confirmationLimit: 5
    property string statusMessage: ""
    property var capabilities: ({})
    property string executingAction: ""
    // The five controls share a single 24 × 24 outline language.
    readonly property var actions: [
        { id: "lock", title: qsTr("Lock"), path: "M7 10 V7 a5 5 0 0 1 10 0 V10 M6.5 10 H17.5 Q20 10 20 12.5 V18.5 Q20 21 17.5 21 H6.5 Q4 21 4 18.5 V12.5 Q4 10 6.5 10 Z M12 14.5 V16.5" },
        { id: "sleep", title: qsTr("Sleep"), path: "M20.8 14.2 A9 9 0 0 1 9.8 3.2 A9.2 9.2 0 1 0 20.8 14.2 Z" },
        { id: "logout", title: qsTr("Log out"), path: "M10 3.5 H6 Q3.5 3.5 3.5 6 V18 Q3.5 20.5 6 20.5 H10 M10 12 H21 M16.5 7.5 L21 12 L16.5 16.5" },
        { id: "reboot", title: qsTr("Restart"), path: "M3.5 4 V9 H8.5 M3.8 9 A8.6 8.6 0 1 1 4 15.5" },
        { id: "shutdown", title: qsTr("Shut down"), path: "M12 2.5 V11 M6.5 5.5 A8.7 8.7 0 1 0 17.5 5.5" }
    ]
    property int focusedIndex: -1
    readonly property string selectionReason: focusedIndex < 0 ? "" : capabilityReason(actions[focusedIndex].id)
    onFocusedIndexChanged: {
        cancelConfirmation();
        if (opened && !savingAction) statusMessage = "";
    }
    onActiveFocusChanged: if (!activeFocus) cancelConfirmation()

    function cancelConfirmation(): void {
        confirmationTimer.stop();
        pendingAction = "";
        confirmationSeconds = 0;
        armedAt = 0;
    }

    function selectIndex(index: int): void {
        const item = actionRepeater.itemAt(index);
        if (item) item.forceActiveFocus(Qt.TabFocusReason);
    }

    function moveFocus(delta: int): void {
        selectIndex(focusedIndex < 0 ? (delta > 0 ? 0 : actions.length - 1)
            : (focusedIndex + delta + actions.length) % actions.length);
    }

    function moveRow(delta: int): void {
        if (focusedIndex < 0 || grid.columns === actions.length) {
            moveFocus(delta);
            return;
        }
        const rows = Math.ceil(actions.length / grid.columns);
        const row = (Math.floor(focusedIndex / grid.columns) + delta + rows) % rows;
        selectIndex(Math.min(actions.length - 1, row * grid.columns + focusedIndex % grid.columns));
    }

    function showMenu(message = ""): void {
        cancelConfirmation();
        focusedIndex = -1;
        statusMessage = message;
        capabilities = {};
        if (!powerProbe.running) powerProbe.running = true;
        opened = true;
        keyTarget.focus = true;
        focusMenu();
    }

    function dismissMenu(): void {
        if (!opened) return;
        opened = false;
        savingAction = "";
        cancelConfirmation();
        focus = false;
    }

    function handleEscape(): void {
        if (!pendingAction) {
            dismissMenu();
            return;
        }
        cancelConfirmation();
    }

    // Reopening must never focus a previously armed session action.
    function focusMenu(): void {
        if (opened && visible && enabled) keyTarget.forceActiveFocus(Qt.PopupFocusReason);
    }
    onEnabledChanged: focusMenu()
    onVisibleChanged: focusMenu()
    Item { id: keyTarget }
    Keys.onPressed: event => {
        if (event.modifiers & (Qt.ControlModifier | Qt.AltModifier | Qt.MetaModifier)) return;
        if (event.key >= Qt.Key_1 && event.key <= Qt.Key_5) {
            selectIndex(event.key - Qt.Key_1);
        } else if (event.key === Qt.Key_Left || event.key === Qt.Key_Backtab) {
            moveFocus(-1);
        } else if (event.key === Qt.Key_Right || event.key === Qt.Key_Tab) {
            moveFocus(event.modifiers & Qt.ShiftModifier ? -1 : 1);
        } else if (event.key === Qt.Key_Up || event.key === Qt.Key_Down) {
            moveRow(event.key === Qt.Key_Up ? -1 : 1);
        } else {
            return;
        }
        event.accepted = true;
    }

    function remainingSeconds(): int {
        const elapsed = Date.now() - armedAt;
        return elapsed < 0 ? 0 : Math.max(0, confirmationLimit - Math.floor(elapsed / 1000));
    }

    function activate(actionId: string): void {
        if (!opened || saver.running || actionProcess.running || !actions.some(action => action.id === actionId)) return;
        statusMessage = "";
        if (capabilityReason(actionId)) {
            cancelConfirmation();
            return;
        }
        if (actionId === "lock" || actionId === "sleep") {
            runAction(actionId);
            return;
        }

        // A delayed timer tick must never extend the confirmation window.
        if (pendingAction !== actionId || remainingSeconds() === 0) {
            armedAt = Date.now();
            pendingAction = actionId;
            confirmationSeconds = confirmationLimit;
            confirmationTimer.restart();
            return;
        }

        cancelConfirmation();
        if (restoreEnabled) {
            if (!restoreReady) {
                statusMessage = qsTr("Session settings are busy. Try again in a moment.");
                return;
            }
            savingAction = actionId;
            statusMessage = qsTr("Saving windows…");
            saveSession("prepare", true);
            return;
        }
        runAction(actionId);
    }

    Process {
        id: saver
        property bool nativeAttempt: false
        onExited: (code, status) => {
            if (nativeAttempt && status === 0 && [2, 126, 127].includes(code)) {
                powerWindow.saveSession(powerWindow.cancellingSave ? "cancel" : "prepare", false);
                return;
            }
            if (powerWindow.cancellingSave) {
                powerWindow.cancellingSave = false;
                if (code !== 0 || status !== 0)
                    powerWindow.actionFailed(qsTr("Couldn’t resume automatic session saving."));
                return;
            }
            const action = powerWindow.savingAction;
            powerWindow.savingAction = "";
            if (code !== 0 || status !== 0) {
                powerWindow.statusMessage = qsTr("Couldn’t save the session. Try again in a moment.");
            } else if (action && powerWindow.opened) {
                powerWindow.prepared = true;
                powerWindow.runAction(action);
            } else {
                powerWindow.cancelPreparation();
            }
        }
    }

    function cancelPreparation(): void {
        prepared = false;
        cancellingSave = true;
        saveSession("cancel", true);
    }

    function runAction(actionId: string): void {
        if (actionProcess.running) {
            statusMessage = "Another action is already running.";
            return;
        }

        cancelConfirmation();

        const commands = {
            "lock": [(Quickshell.env("XDG_CONFIG_HOME") || Quickshell.env("HOME") + "/.config")
                     + "/hypr/scripts/start-rice-shell.sh", "lock"],
            "sleep": ["systemctl", "suspend"],
            "logout": ["uwsm", "stop"],
            "reboot": ["systemctl", "reboot"],
            "shutdown": ["systemctl", "poweroff"]
        };

        if (!commands[actionId]) return;
        executingAction = actionId;
        actionProcess.command = powerWindow.desktopBackend?.ready && ["sleep", "reboot", "shutdown"].includes(actionId)
            ? powerWindow.desktopBackend.command("power", [actionId]) : commands[actionId];
        dismissMenu();
        actionProcess.running = true;
    }

    Timer {
        id: confirmationTimer
        interval: 1000
        repeat: true

        onTriggered: {
            powerWindow.confirmationSeconds = powerWindow.remainingSeconds();
            if (powerWindow.confirmationSeconds <= 0) {
                powerWindow.cancelConfirmation();
                powerWindow.statusMessage = qsTr("Confirmation expired. Select the action again.");
            }
        }
    }

    Process {
        id: powerProbe
        command: ["/bin/bash", "-c",
            'for method in CanSuspend CanReboot CanPowerOff; do ' +
            'busctl --system --timeout=1s call org.freedesktop.login1 /org/freedesktop/login1 org.freedesktop.login1.Manager "$method" 2>/dev/null || echo unknown; done']
        stdout: StdioCollector { id: capabilitiesReply }
        onExited: {
            const replies = capabilitiesReply.text.trim().split("\n");
            const next = {};
            ["sleep", "reboot", "shutdown"].forEach((id, index) => {
                const match = /^s "(yes|no|na|challenge|inhibited|inhibitor-blocked|challenge-inhibitor-blocked)"$/.exec(replies[index] || "");
                next[id] = match ? match[1] : "unknown";
            });
            powerWindow.capabilities = next;
        }
    }

    function capabilityReason(id: string): string {
        if (!["sleep", "reboot", "shutdown"].includes(id)) return "";
        const result = capabilities[id];
        if (result === "yes" || result === "challenge") return "";
        const title = actions.find(action => action.id === id).title;
        if (result === "no") return qsTr("%1 is denied by system policy.").arg(title);
        if (result === "na") return qsTr("%1 is unavailable on this system.").arg(title);
        if (result === "inhibited" || result?.endsWith("inhibitor-blocked"))
            return qsTr("An app is blocking %1. Reopen the menu when it finishes.").arg(title);
        return !result ? qsTr("Checking %1 availability…").arg(title)
            : qsTr("Could not check %1. Reopen the menu to retry.").arg(title);
    }

    Process {
        id: actionProcess
        command: []
        stderr: StdioCollector { id: failure }

        onExited: (exitCode, status) => {
            if (exitCode !== 0 || status !== 0) {
                if (powerWindow.prepared) powerWindow.cancelPreparation();
                const title = powerWindow.actions.find(action => action.id === powerWindow.executingAction)?.title || "";
                const reason = failure.text.trim().split("\n").pop().replace(/[\x00-\x1f]/g, " ").slice(0, 180);
                powerWindow.actionFailed(powerWindow.executingAction === "lock"
                    ? qsTr("Couldn’t lock this session. Try again or check the hypridle journal.")
                    : qsTr("%1 failed. %2").arg(title).arg(reason || qsTr("Exit code %1.").arg(exitCode)));
            }
            powerWindow.prepared = false;
        }
    }

    ColumnLayout {
        id: content
        anchors.fill: parent
        anchors.margins: Tokens.spaceLg
        spacing: Tokens.spaceMd

        RowLayout {
            Layout.fillWidth: true
            Layout.leftMargin: Tokens.spaceSm
            Layout.rightMargin: Tokens.spaceSm
            spacing: Tokens.spaceSm
            Text {
                Layout.fillWidth: true
                text: qsTr("Session")
                font.family: Tokens.fontFamily
                font.pixelSize: Tokens.textSection
                font.weight: Font.DemiBold
                color: Tokens.text_primary
                elide: Text.ElideRight
            }
            Text {
                objectName: "sessionWindowCount"
                visible: powerWindow.windowCount >= 0
                text: powerWindow.windowCount === 1 ? qsTr("1 window open")
                    : qsTr("%1 windows open").arg(powerWindow.windowCount)
                font.family: Tokens.fontFamily
                font.pixelSize: Tokens.textSmall
                color: Tokens.text_secondary
            }
        }

        GridLayout {
            id: grid
            readonly property int lastRowCount: powerWindow.actions.length % columns
            Layout.fillWidth: true
            columns: width < 232 ? 2 : width < 392 ? 3 : powerWindow.actions.length
            uniformCellWidths: true
            columnSpacing: Tokens.spaceSm
            rowSpacing: Tokens.spaceSm

            Repeater {
                id: actionRepeater
                model: powerWindow.actions

                delegate: T.AbstractButton {
                    id: action
                    required property var modelData
                    required property int index
                    readonly property bool armed: powerWindow.pendingAction === modelData.id
                    readonly property bool selected: powerWindow.focusedIndex === index
                    readonly property string unavailable: powerWindow.capabilityReason(modelData.id)
                    readonly property color ink: armed ? Tokens.danger
                        : unavailable ? Tokens.text_secondary : Tokens.text_primary
                    Layout.fillWidth: true
                    Layout.preferredWidth: 1
                    Layout.minimumWidth: 0
                    Layout.preferredHeight: 76
                    // A wrapped row is one button short. Center it under the first row.
                    transform: Translate {
                        x: action.index >= powerWindow.actions.length - grid.lastRowCount
                            ? Math.round((action.width + grid.columnSpacing) / 2) : 0
                    }
                    hoverEnabled: true
                    focusPolicy: Qt.StrongFocus
                    text: modelData.title
                    Accessible.name: armed ? qsTr("Confirm %1").arg(text) : text
                    Accessible.description: unavailable || (armed ? qsTr("Press Enter to confirm or Escape to cancel.")
                        : qsTr("Press %1 to select.").arg(index + 1))
                    onActiveFocusChanged: if (activeFocus) powerWindow.focusedIndex = index
                    onClicked: {
                        forceActiveFocus(Qt.MouseFocusReason);
                        powerWindow.activate(modelData.id);
                    }
                    Keys.onPressed: event => {
                        if (event.key !== Qt.Key_Return && event.key !== Qt.Key_Enter && event.key !== Qt.Key_Space)
                            return;
                        event.accepted = true;
                        if (!event.isAutoRepeat && !(event.modifiers & ~Qt.KeypadModifier))
                            powerWindow.activate(modelData.id);
                    }
                    HoverHandler { cursorShape: Qt.PointingHandCursor }

                    background: Rectangle {
                        radius: Tokens.cardRadius
                        color: action.armed ? Qt.alpha(Tokens.danger, 0.14)
                            : action.down ? Tokens.pressedFill
                            : action.selected || action.hovered ? Tokens.hoverFill : "transparent"
                        border.color: action.armed ? Tokens.danger : Tokens.focus_ring
                        border.width: action.selected ? 1 : 0
                    }

                    contentItem: Item {
                        Shape {
                            anchors.horizontalCenter: parent.horizontalCenter
                            y: 12
                            scale: 1.17
                            width: 24
                            height: 24
                            preferredRendererType: Shape.CurveRenderer
                            ShapePath {
                                strokeColor: action.ink
                                strokeWidth: 1.8
                                fillColor: "transparent"
                                capStyle: ShapePath.RoundCap
                                joinStyle: ShapePath.RoundJoin
                                PathSvg { path: action.modelData.path }
                            }
                        }

                        Text {
                            objectName: "powerLabel-" + action.modelData.id
                            anchors.bottom: parent.bottom
                            anchors.bottomMargin: 10
                            width: parent.width
                            horizontalAlignment: Text.AlignHCenter
                            textFormat: Text.PlainText
                            text: action.text
                            elide: Text.ElideRight
                            font.family: Tokens.fontFamily
                            font.pixelSize: Tokens.textBody
                            font.weight: Font.Medium
                            color: action.ink
                            Accessible.ignored: true
                        }
                    }
                }
            }
        }

        Rectangle {
            Layout.fillWidth: true
            Layout.leftMargin: Tokens.spaceSm
            Layout.rightMargin: Tokens.spaceSm
            Layout.preferredHeight: 1
            color: Tokens.menuLine
        }

        Text {
            objectName: "sessionHint"
            readonly property bool compact: powerWindow.width < 368
            Layout.fillWidth: true
            Layout.minimumWidth: 0
            horizontalAlignment: Text.AlignHCenter
            textFormat: Text.PlainText
            text: powerWindow.pendingAction
                ? (compact ? qsTr("%1? (%2s)  ·  Enter confirms  ·  Esc cancels")
                           : qsTr("%1? (%2s)  ·  Enter to confirm  ·  Esc to cancel"))
                    .arg(powerWindow.actions[powerWindow.focusedIndex]?.title ?? "").arg(powerWindow.confirmationSeconds)
                : powerWindow.statusMessage || powerWindow.selectionReason
                    || (compact ? qsTr("1–5 or arrows  ·  Enter selects  ·  Esc closes")
                                : qsTr("1–5 or arrows to select  ·  Enter to choose  ·  Esc to close"))
            color: powerWindow.pendingAction ? Tokens.danger : Tokens.text_secondary
            font.family: Tokens.fontFamily
            font.pixelSize: Tokens.textSmall
            font.weight: powerWindow.pendingAction ? Font.DemiBold : Font.Normal
            font.features: { "tnum": 1 }
            wrapMode: Text.Wrap
        }
    }
}
