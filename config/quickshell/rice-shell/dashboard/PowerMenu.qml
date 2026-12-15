pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import QtQuick.Templates as T
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import "../theme"
import "../settings" as Settings

PanelWindow {
    id: powerWindow

    required property ShellScreen targetScreen
    screen: targetScreen
    color: "transparent"
    property bool opened: false
    property bool reduceMotion: Tokens.reduceMotion
    property real reveal: 0
    visible: opened || reveal > 0
    signal actionFailed(string message)

    anchors {
        top: true
        bottom: true
        left: true
        right: true
    }

    exclusiveZone: 0
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.namespace: "rice-power-menu"
    WlrLayershell.keyboardFocus: opened ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None

    property string pendingAction: ""
    property bool restoreEnabled: false
    property bool restoreReady: true
    property bool reopen: true
    property string savingAction: ""
    property bool prepared: false
    property bool cancellingSave: false
    readonly property string restoreScript: (Quickshell.env("XDG_CONFIG_HOME") || (Quickshell.env("HOME") + "/.config"))
        + "/hypr/scripts/session-restore.py"
    property int confirmationSeconds: 0
    property string statusMessage: ""
    property var capabilities: ({})
    property string executingAction: ""
    readonly property var actions: [
        { id: "lock", icon: "󰌾", title: qsTr("Lock"), danger: false },
        { id: "sleep", icon: "󰒲", title: qsTr("Sleep"), danger: false },
        { id: "logout", icon: "󰍃", title: qsTr("Log out"), danger: true },
        { id: "reboot", icon: "󰜉", title: qsTr("Restart"), danger: true },
        { id: "shutdown", icon: "󰐥", title: qsTr("Shut down"), danger: true }
    ]
    property int focusedIndex: -1

    function moveFocus(delta: int): void {
        focusedIndex = focusedIndex < 0 ? (delta > 0 ? 0 : actions.length - 1)
            : (focusedIndex + delta + actions.length) % actions.length;
        const item = actionRepeater.itemAt(focusedIndex);
        if (item) item.forceActiveFocus(Qt.TabFocusReason);
    }

    mask: Region {
        item: powerWindow.opened ? overlay : null
    }

    function toggle(): void {
        if (opened) dismissMenu();
        else showMenu();
    }

    function showMenu(message = ""): void {
        confirmationTimer.stop();
        reopen = true;
        pendingAction = "";
        statusMessage = message;
        capabilities = {};
        if (!powerProbe.running) powerProbe.running = true;
        focusedIndex = -1;
        opened = true;
        keyTarget.forceActiveFocus();
        retargetReveal(false);
    }

    function dismissMenu(immediate = false): void {
        savingAction = "";
        if (!opened && (!immediate || reveal === 0)) return;
        confirmationTimer.stop();
        pendingAction = "";
        opened = false;
        keyTarget.focus = false;
        retargetReveal(immediate);
    }

    function retargetReveal(immediate: bool): void {
        revealMotion.stop();
        const target = opened ? 1 : 0;
        if (immediate || reduceMotion) reveal = target;
        else if (reveal !== target) {
            revealMotion.to = target;
            revealMotion.start();
        }
    }

    onReduceMotionChanged: if (reduceMotion) retargetReveal(true)

    NumberAnimation {
        id: revealMotion
        target: powerWindow
        property: "reveal"
        duration: powerWindow.opened ? Tokens.popupEnterMotion : Tokens.popupExitMotion
        easing.type: Easing.OutCubic
    }

    function activate(actionId: string): void {
        if (!opened || saver.running || actionProcess.running || !actions.some(action => action.id === actionId)) return;
        const unavailable = capabilityReason(actionId);
        if (unavailable) {
            pendingAction = "";
            confirmationTimer.stop();
            statusMessage = unavailable;
            return;
        }
        if (actionId === "lock" || actionId === "sleep") {
            runAction(actionId);
            return;
        }

        if (pendingAction !== actionId) {
            pendingAction = actionId;
            confirmationSeconds = 5;
            statusMessage = qsTr("Select %1 again within 5 seconds to confirm.").arg(actions.find(item => item.id === actionId).title);
            confirmationTimer.restart();
            return;
        }

        confirmationTimer.stop();
        pendingAction = "";
        statusMessage = "";
        if (restoreEnabled) {
            if (!restoreReady) {
                statusMessage = qsTr("Session settings are busy. Try again in a moment.");
                return;
            }
            savingAction = actionId;
            statusMessage = reopen ? qsTr("Saving windows…") : qsTr("Preparing a fresh login…");
            saver.exec(["/usr/bin/python3", restoreScript, reopen ? "--prepare" : "--skip"]);
            return;
        }
        runAction(actionId);
    }

    Process {
        id: saver
        onExited: (code, status) => {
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
        saver.exec(["/usr/bin/python3", restoreScript, "--cancel"]);
    }

    function runAction(actionId: string): void {
        if (actionProcess.running) {
            statusMessage = "Another action is already running.";
            return;
        }

        confirmationTimer.stop();
        pendingAction = "";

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
        actionProcess.command = commands[actionId];
        dismissMenu(true);
        actionProcess.running = true;
    }

    Timer {
        id: confirmationTimer
        interval: 1000
        repeat: true

        onTriggered: {
            powerWindow.confirmationSeconds--;
            if (powerWindow.confirmationSeconds <= 0) {
                confirmationTimer.stop();
                powerWindow.pendingAction = "";
                powerWindow.statusMessage = "Confirmation cancelled.";
            } else {
                powerWindow.statusMessage = qsTr("Confirm within %1 s").arg(powerWindow.confirmationSeconds);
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
                const match = /^s "(yes|no|na|challenge)"$/.exec(replies[index] || "");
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

    Item {
        id: overlay
        anchors.fill: parent
        visible: powerWindow.visible
        enabled: powerWindow.opened

        Keys.onEscapePressed: event => {
            event.accepted = true;
            if (powerWindow.pendingAction) {
                confirmationTimer.stop();
                powerWindow.pendingAction = "";
                powerWindow.statusMessage = "";
            } else {
                powerWindow.dismissMenu();
            }
        }

        Rectangle {
            anchors.fill: parent
            color: Qt.alpha(Tokens.scrim, 0.46)
            opacity: panel.opacity
        }

        MouseArea {
            anchors.fill: parent
            onClicked: (mouse) => {
                if (!panel.contains(panel.mapFromItem(overlay, mouse.x, mouse.y)))
                    powerWindow.dismissMenu();
            }
        }

        FocusScope {
            id: keyTarget
            anchors.fill: parent

            Keys.onLeftPressed: event => {
                powerWindow.moveFocus(-1);
                event.accepted = true;
            }
            Keys.onRightPressed: event => {
                powerWindow.moveFocus(1);
                event.accepted = true;
            }

            GlassSurface {
                id: panel
                anchors.centerIn: parent
                width: Math.max(1, Math.min(512, parent.width - 2 * Tokens.spaceLg))
                height: content.implicitHeight + 2 * Tokens.spaceLg
                radius: Tokens.panelRadius

                opacity: powerWindow.reveal
                scale: 0.965 + 0.035 * powerWindow.reveal

                ColumnLayout {
                    id: content
                    anchors.fill: parent
                    anchors.margins: Tokens.spaceLg
                    spacing: Tokens.spaceMd

                    GridLayout {
                        Layout.fillWidth: true
                        columns: width < 360 ? 3 : powerWindow.actions.length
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
                                readonly property bool selected: hovered || visualFocus || armed
                                Layout.fillWidth: true
                                Layout.preferredWidth: 1
                                Layout.minimumWidth: 0
                                Layout.preferredHeight: 72
                                hoverEnabled: true
                                focusPolicy: Qt.StrongFocus
                                text: modelData.title
                                Accessible.name: armed ? qsTr("Confirm %1").arg(text) : text
                                Accessible.description: powerWindow.capabilityReason(modelData.id)
                                opacity: powerWindow.capabilityReason(modelData.id) ? 0.6 : 1
                                onActiveFocusChanged: if (activeFocus) powerWindow.focusedIndex = index
                                onClicked: powerWindow.activate(modelData.id)
                                Keys.onReturnPressed: event => {
                                    event.accepted = true;
                                    if (!event.isAutoRepeat) powerWindow.activate(modelData.id);
                                }
                                Keys.onEnterPressed: event => {
                                    event.accepted = true;
                                    if (!event.isAutoRepeat) powerWindow.activate(modelData.id);
                                }
                                HoverHandler { cursorShape: Qt.PointingHandCursor }

                                background: Rectangle {
                                    radius: Tokens.cardRadius
                                    color: action.armed ? Qt.tint(Tokens.dashboardCard, Qt.alpha(Tokens.danger, 0.15))
                                        : action.down ? Tokens.pressedFill
                                        : action.selected ? Tokens.selectedFill : Tokens.dashboardCard
                                    border.width: action.visualFocus ? 2 : 1
                                    border.color: action.armed ? Tokens.danger
                                        : action.visualFocus ? Tokens.focus_ring : Tokens.panelLine
                                    Behavior on color {
                                        enabled: !powerWindow.reduceMotion
                                        ColorAnimation { duration: action.down ? Tokens.pressMotion : Tokens.fastMotion }
                                    }
                                }

                                contentItem: Item {
                                    Column {
                                        anchors.verticalCenter: parent.verticalCenter
                                        width: parent.width
                                        spacing: Tokens.spaceXs

                                        Text {
                                            width: parent.width
                                            horizontalAlignment: Text.AlignHCenter
                                            text: action.modelData.icon
                                            font.family: Tokens.iconFamily
                                            font.pixelSize: 28
                                            color: action.armed || action.modelData.id === "shutdown" ? Tokens.danger
                                                : action.selected ? Tokens.accent : Tokens.text_primary
                                        }
                                        Text {
                                            width: parent.width
                                            leftPadding: Tokens.spaceXs
                                            rightPadding: Tokens.spaceXs
                                            horizontalAlignment: Text.AlignHCenter
                                            text: action.text
                                            font.family: Tokens.fontFamily
                                            font.pixelSize: Tokens.textSmall
                                            font.weight: Font.Medium
                                            color: Tokens.text_primary
                                            wrapMode: Text.WordWrap
                                            maximumLineCount: 2
                                            elide: Text.ElideRight
                                        }
                                    }
                                }
                            }
                        }
                    }

                    Text {
                        Layout.fillWidth: true
                        visible: powerWindow.pendingAction.length > 0 || powerWindow.statusMessage.length > 0
                        horizontalAlignment: Text.AlignHCenter
                        text: powerWindow.pendingAction
                            ? qsTr("Select %1 again · %2s").arg(powerWindow.actions.find(item => item.id === powerWindow.pendingAction)?.title || "").arg(powerWindow.confirmationSeconds)
                            : powerWindow.statusMessage
                        color: powerWindow.pendingAction ? Tokens.danger : Tokens.text_secondary
                        font.family: Tokens.fontFamily
                        font.pixelSize: Tokens.textSmall
                        wrapMode: Text.Wrap
                    }

                    Settings.SettingsToggle {
                        Layout.alignment: Qt.AlignHCenter
                        Layout.maximumWidth: content.width
                        visible: powerWindow.restoreEnabled
                        enabled: !saver.running && powerWindow.restoreReady
                        checked: powerWindow.reopen
                        text: qsTr("Reopen windows when signing back in")
                        Accessible.name: text
                        onToggled: {
                            powerWindow.reopen = checked;
                            if (powerWindow.pendingAction) powerWindow.confirmationSeconds = 5;
                        }
                    }
                }
            }
        }
    }
}
