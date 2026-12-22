pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import Quickshell.Networking
import "../services"
import "material"

Item {
    id: root
    property bool settingsPage: false

    anchors.fill: settingsPage ? undefined : parent
    implicitWidth: 360
    implicitHeight: settingsPage ? hotspotContent.implicitHeight : 500
    focus: visible && !settingsPage
    activeFocusOnTab: settingsPage

    Accessible.role: Accessible.Pane
    Accessible.name: qsTr("Hotspot settings")

    property string networkName: Hotspot.ssid || "Rice-Hotspot"
    property string passwordText: ""
    property string selectedAdapter: Hotspot.deviceName
    property string selectedBand: Hotspot.band
    property int selectedChannel: Hotspot.channel
    readonly property var adapter: Hotspot.adapters.find(item => item.name === selectedAdapter)
    readonly property bool chooseAdapter: !Hotspot.active && (Hotspot.adapters.length > 1 || (Hotspot.available && !adapter))
    readonly property var channels: Hotspot.channels[selectedAdapter]
    readonly property var channelChoices: channels?.[selectedBand] ?? []
    readonly property bool unavailableRadio: !bandAvailable(selectedBand)
        || (selectedChannel !== 0 && !channelChoices.includes(selectedChannel))
    readonly property bool hasChanges: passwordText.length > 0 || networkName !== Hotspot.ssid
        || selectedAdapter !== Hotspot.profileAdapter || selectedBand !== Hotspot.band || selectedChannel !== Hotspot.channel
    readonly property bool editing: !Hotspot.active && !Hotspot.busy && Hotspot.canConfigure
    readonly property int nameBytes: byteCount(networkName)
    readonly property int passBytes: byteCount(passwordText)
    readonly property string validation: {
        if (!adapter && Hotspot.available) return qsTr("Select an available Wi-Fi adapter.")
        if (nameBytes < 1 || nameBytes > 32) return qsTr("Use 1–32 bytes for the network name.")
        if ((passwordText || !Hotspot.profileConfigured) && (passBytes < 8 || passBytes > 63))
            return qsTr("Use 8–63 bytes for the WPA2 password.")
        if (!bandAvailable(selectedBand)) return qsTr("Band unavailable. Try Auto or 2.4 GHz.")
        if (selectedChannel && !channelChoices.includes(selectedChannel))
            return qsTr("Channel unavailable. Choose Auto or another channel.")
        return ""
    }
    readonly property var clients: Hotspot.stationDetails.clients
    property string qrImage: ""
    property int qrRequest: -1
    property string _inspectionKey: ""

    function byteCount(value: string): int {
        if (value.includes("\0")) return -1;
        try { return encodeURIComponent(value).replace(/%[0-9A-F]{2}/g, "_").length; }
        catch (_) { return -1; }
    }

    function bandAvailable(band: string): bool {
        return !band || (!!adapter && adapter.bands.includes(band) && (!channels || channels[band]?.length > 0));
    }

    function loadProfile(): void {
        networkName = Hotspot.ssid || "Rice-Hotspot";
        selectedAdapter = Hotspot.deviceName;
        selectedBand = Hotspot.band;
        selectedChannel = Hotspot.channel;
        passwordText = "";
        hidePassword();
    }

    function refreshDetails(): void {
        if (!visible || Hotspot.pendingOperation || Hotspot.confirmationRequired) return;
        Hotspot.refresh();
    }

    function hideQr(): void {
        qrRequest = -1;
        qrImage = "";
        if (qrDialog.visible) qrDialog.close();
    }

    function shareQr(): void {
        hidePassword();
        formMessage = "";
        qrRequest = Hotspot.requestQr();
        if (qrRequest < 0) formMessage = qsTr("NetworkManager is busy or unavailable.");
    }

    Timer {
        interval: 30000
        running: root.revealPassword || root.qrImage.length > 0
        onTriggered: { root.hidePassword(); root.hideQr(); }
    }
    readonly property bool canTurnOffWifi: Hotspot.wifiEnabledByAttempt && Hotspot.wifiIdle
                                            && Networking.wifiEnabled && !Hotspot.active
    // A delayed status reply must never apply an old decision.
    Timer { id: radioCheck; interval: 3000 }
    function confirmRadioOff(): void {
        if (visible && canTurnOffWifi && Hotspot.sendRequest("status", {})) radioCheck.start();
    }
    onCanTurnOffWifiChanged: {
        if (!canTurnOffWifi) {
            radioCheck.stop();
            if (conflictDialog.visible && conflictDialog.radioOff) conflictDialog.reject();
        }
    }
    property bool revealPassword: false
    property string savedPassword: ""
    property int passwordRequest: -1
    property string formMessage: ""
    property string _loadedSsid: ""
    property bool draftEdited: false

    onVisibleChanged: {
        if (!visible) {
            radioCheck.stop();
            root.passwordText = "";
            root.hidePassword();
            root.hideQr();
            if (conflictDialog.visible) conflictDialog.reject();
        } else Qt.callLater(root.refreshDetails);
    }

    function hidePassword(): void {
        revealPassword = false;
        savedPassword = "";
        passwordRequest = -1;
    }

    function togglePassword(): void {
        if (revealPassword || passwordRequest >= 0) {
            hidePassword();
        } else if (passwordText.length > 0) {
            revealPassword = true;
        } else if (Hotspot.profileConfigured) {
            formMessage = "";
            passwordRequest = Hotspot.readSavedPassword();
            if (passwordRequest < 0) formMessage = qsTr("NetworkManager is busy or unavailable.");
        }
    }

    function handleEscape(): bool {
        if (qrDialog.visible || qrRequest >= 0) {
            hideQr();
            return true;
        }
        if (revealPassword || passwordRequest >= 0) {
            hidePassword();
            return true;
        }
        if (conflictDialog.visible) {
            conflictDialog.reject();
            return true;
        }
        return false;
    }

    function saveProfile(): void {
        if (!editing || validation) return;
        if (!Hotspot.saveConfiguration(networkName, passwordText, {
            deviceName: selectedAdapter, band: selectedBand, channel: selectedChannel
        })) {
            formMessage = qsTr("NetworkManager is busy or unavailable.");
            return;
        }
        formMessage = qsTr("Saving profile in NetworkManager…");
    }

    Component.onCompleted: {
        _loadedSsid = Hotspot.ssid;
        _inspectionKey = inspectionKey();
        refreshDetails();
        if (Hotspot.confirmationRequired) conflictDialog.open();
    }

    function inspectionKey(): string {
        return JSON.stringify([Hotspot.verifiedActive, Hotspot.deviceName, Hotspot.ssid,
                               Hotspot.wifiEnabled, Hotspot.adapters.map(a => a.name)]);
    }

    Connections {
        target: Hotspot
        function onSnapshotChanged() {
            if (!Hotspot.qrAvailable || root._loadedSsid !== Hotspot.ssid) root.hideQr();
            if (root._loadedSsid !== Hotspot.ssid || !Hotspot.profileConfigured) root.hidePassword();
            if (Hotspot.active) root.draftEdited = false;
            if (!root.draftEdited && (root.networkName !== (Hotspot.ssid || "Rice-Hotspot")
                    || root.selectedAdapter !== Hotspot.deviceName || root.selectedBand !== Hotspot.band
                    || root.selectedChannel !== Hotspot.channel || (Hotspot.active && root.passwordText)))
                root.loadProfile();
            root._loadedSsid = Hotspot.ssid;
            const key = root.inspectionKey();
            if (key !== root._inspectionKey) {
                root.formMessage = "";
                root._inspectionKey = key;
                Qt.callLater(root.refreshDetails);
            }
        }
        function onQrReady(requestId, image, error) {
            if (root.qrRequest !== requestId || !root.visible || !Hotspot.verifiedActive) return;
            root.qrRequest = -1;
            root.qrImage = image;
            root.formMessage = error;
            if (image) qrDialog.open();
        }
        function onSavedPasswordRead(requestId, password, error) {
            if (requestId !== root.passwordRequest || !root.visible) return;
            root.passwordRequest = -1;
            root.savedPassword = password;
            root.revealPassword = password.length > 0;
            root.formMessage = error;
        }
        function onOperationFinished(operation, ok, message) {
            if (operation === "status" && radioCheck.running) {
                radioCheck.stop();
                if (ok && root.visible && root.canTurnOffWifi) {
                    Networking.wifiEnabled = false;
                    Hotspot.wifiEnabledByAttempt = false;
                }
            }
            if (operation === "read-password" && root.passwordRequest >= 0) {
                root.hidePassword();
                root.formMessage = message;
            }
            if (operation === "share-qr") root.hideQr();
            if (operation !== "configure") return;
            root.formMessage = ok
                ? qsTr("Profile saved in NetworkManager.")
                : String(message || qsTr("The profile could not be saved."));
            if (ok) {
                root.draftEdited = false;
                root.loadProfile();
            }
        }
        function onConfirmationRequiredChanged() {
            if (Hotspot.confirmationRequired) conflictDialog.open();
            else if (!conflictDialog.radioOff && conflictDialog.visible) conflictDialog.close();
        }
    }

    ScrollView {
        id: scroll
        anchors.fill: parent
        clip: true
        contentWidth: availableWidth
        ScrollBar.vertical.policy: root.settingsPage ? ScrollBar.AlwaysOff : ScrollBar.AsNeeded

        ColumnLayout {
            id: hotspotContent
            width: scroll.availableWidth
            spacing: 10

            Rectangle {
                Layout.fillWidth: true
                implicitHeight: root.settingsPage ? Math.max(68, stateContent.implicitHeight + 24)
                    : stateContent.implicitHeight + 24
                radius: root.settingsPage ? 9 : 12
                color: root.settingsPage ? Tokens.surface_low : Qt.rgba(Tokens.surface_high.r, Tokens.surface_high.g,
                               Tokens.surface_high.b, 0.78)
                border.color: Qt.rgba(Tokens.outline.r, Tokens.outline.g,
                                      Tokens.outline.b, 0.22)
                border.width: 1

                ColumnLayout {
                    id: stateContent
                    anchors.fill: parent
                    anchors.margins: 12
                    spacing: 8

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 10

                        Rectangle {
                            visible: !root.settingsPage
                            Layout.preferredWidth: 8
                            Layout.preferredHeight: 8
                            radius: 4
                            color: Hotspot.verifiedActive ? Tokens.accent : Tokens.text_secondary
                        }

                        ColumnLayout {
                            Layout.fillWidth: true
                            Layout.minimumWidth: 0
                            spacing: 3

                            Text {
                                visible: root.settingsPage
                                text: qsTr("Share connection")
                                color: Tokens.text_primary
                                font.pixelSize: 15
                                font.weight: Font.DemiBold
                            }

                            Text {
                                Layout.fillWidth: true
                                text: Hotspot.verifiedActive && !Hotspot.busy ? Hotspot.ssid
                                    : root.editing && root.unavailableRadio ? qsTr("Check frequency settings")
                                    : root.editing && root.draftEdited && root.hasChanges ? qsTr("Unsaved changes")
                                    : Hotspot.tileStatus
                                color: root.settingsPage ? Tokens.text_secondary : Tokens.text_primary
                                font.pixelSize: root.settingsPage ? 13 : 14
                                font.weight: root.settingsPage ? Font.Normal : Font.DemiBold
                                wrapMode: Text.Wrap
                                textFormat: Text.PlainText
                            }
                            Text {
                                Layout.fillWidth: true
                                visible: !!Hotspot.deviceName
                                text: {
                                    const info = Hotspot.stationDetails;
                                    const parts = [Hotspot.deviceName];
                                    if (!Hotspot.active || Hotspot.verifiedActive) parts.push(qsTr("WPA2"));
                                    if (Hotspot.verifiedActive && info.channel) {
                                        parts.push(info.frequency < 3000 ? qsTr("2.4 GHz") : qsTr("5 GHz"));
                                        parts.push(qsTr("Ch %1").arg(info.channel));
                                    }
                                    return parts.join("  ·  ");
                                }
                                color: Tokens.text_secondary
                                font.pixelSize: 11
                                wrapMode: Text.Wrap
                                textFormat: Text.PlainText
                            }
                        }

                        BusyIndicator {
                            Layout.preferredWidth: 22
                            Layout.preferredHeight: 22
                            running: Hotspot.busy && !Tokens.reduceMotion
                            visible: Hotspot.busy
                        }

                        Switch {
                            id: activeSwitch
                            objectName: "hotspotToggle"
                            width: 44
                            height: 24
                            implicitWidth: 44
                            implicitHeight: 24
                            checked: Hotspot.active
                            enabled: !Hotspot.pendingOperation && !Hotspot.busy
                                && (Hotspot.active || (Hotspot.canStart && !root.hasChanges && !root.validation))
                            Accessible.name: Hotspot.active
                                ? qsTr("Stop hotspot") : qsTr("Start hotspot")
                            onToggled: {
                                checked = Qt.binding(() => Hotspot.active);
                                root.hidePassword();
                                Hotspot.toggle();
                            }

                            indicator: Rectangle {
                                implicitWidth: 44
                                implicitHeight: 24
                                width: 44
                                height: 24
                                radius: height / 2
                                color: activeSwitch.checked
                                    ? Qt.rgba(Tokens.accent.r, Tokens.accent.g, Tokens.accent.b, 0.85)
                                    : Qt.rgba(Tokens.outline.r, Tokens.outline.g, Tokens.outline.b, 0.35)
                                border.color: activeSwitch.activeFocus ? Tokens.accent : "transparent"
                                border.width: 1
                                Behavior on color {
                                    enabled: !Tokens.reduceMotion
                                    ColorAnimation { duration: Tokens.fastMotion }
                                }

                                Rectangle {
                                    width: 18
                                    height: 18
                                    radius: 9
                                    y: 3
                                    id: switchThumb
                                    readonly property real targetX: activeSwitch.checked ? parent.width - width - 3 : 3
                                    x: targetX
                                    color: activeSwitch.checked ? Tokens.on_accent : Tokens.text_secondary
                                    Behavior on x {
                                        enabled: !Tokens.reduceMotion
                                        onEnabledChanged: if (!enabled && animation?.running)
                                            switchThumb.x = Qt.binding(() => switchThumb.targetX)
                                        NumberAnimation { duration: Tokens.fastMotion; easing.type: Easing.OutCubic }
                                    }
                                }
                            }
                            contentItem: Item {}
                        }
                    }

                    Text {
                        Layout.fillWidth: true
                        visible: Hotspot.available && !!Hotspot.upstreamStatus
                        text: Hotspot.upstreamStatus
                        color: Hotspot.upstreamAvailable ? Tokens.text_secondary : Tokens.warning
                        font.pixelSize: root.settingsPage ? 13 : 12
                        wrapMode: Text.Wrap
                        textFormat: Text.PlainText
                    }
                    Text {
                        Layout.fillWidth: true
                        visible: !Hotspot.active && Hotspot.clientConflict && Hotspot.upstreamAvailable
                        text: qsTr("Starting will disconnect Wi-Fi on %1.").arg(Hotspot.deviceName)
                        color: Tokens.warning
                        font.pixelSize: root.settingsPage ? 13 : 12
                        wrapMode: Text.Wrap
                        textFormat: Text.PlainText
                    }
                    Text {
                        Layout.fillWidth: true
                        visible: Hotspot.errorMessage.length > 0 && Hotspot.errorMessage !== root.formMessage
                        text: Hotspot.errorMessage
                        color: Tokens.danger
                        font.pixelSize: root.settingsPage ? 13 : 11
                        wrapMode: Text.Wrap
                        textFormat: Text.PlainText
                    }
                    RoundedButton {
                        visible: root.canTurnOffWifi
                        enabled: !Hotspot.busy && !Hotspot.pendingOperation
                        text: qsTr("Turn Wi-Fi off…")
                        onClicked: {
                            conflictDialog.radioOff = true;
                            conflictDialog.open();
                        }
                    }

                    Text {
                        Layout.fillWidth: true
                        visible: !Hotspot.profileConfigured && !Hotspot.active && Hotspot.canConfigure
                        text: qsTr("Save a network name and WPA2 password before starting.")
                        color: Tokens.text_secondary
                        font.pixelSize: root.settingsPage ? 13 : 11
                        wrapMode: Text.Wrap
                    }
                }
            }

            Rectangle {
                Layout.fillWidth: true
                implicitHeight: configurationContent.implicitHeight + 24
                radius: root.settingsPage ? 9 : 12
                color: root.settingsPage ? Tokens.surface_low : Qt.rgba(Tokens.surface_high.r, Tokens.surface_high.g,
                               Tokens.surface_high.b, 0.62)
                border.color: Qt.rgba(Tokens.outline.r, Tokens.outline.g,
                                      Tokens.outline.b, 0.18)
                border.width: 1

                ColumnLayout {
                    id: configurationContent
                    anchors.fill: parent
                    anchors.margins: 12
                    spacing: 8

                    Text {
                        text: Hotspot.active ? qsTr("Share Wi-Fi") : root.settingsPage ? qsTr("Hotspot profile") : qsTr("Network settings")
                        color: Tokens.text_primary
                        font.pixelSize: 14
                        font.weight: Font.DemiBold
                    }

                    RowLayout {
                        visible: !Hotspot.active
                        Layout.fillWidth: true
                        Text {
                            Layout.fillWidth: true
                            text: qsTr("Network name")
                            color: Tokens.text_secondary
                            font.pixelSize: root.settingsPage ? 13 : 12
                        }
                        Text {
                            text: qsTr("%1/32 bytes").arg(Math.max(0, root.nameBytes))
                            color: root.nameBytes > 32 || root.nameBytes < 1 ? Tokens.danger : Tokens.text_secondary
                            font.pixelSize: 11
                        }
                    }

                    TextField {
                        id: ssidField
                        objectName: "hotspotNameField"
                        visible: !Hotspot.active
                        Layout.fillWidth: true
                        implicitHeight: 38
                        text: root.networkName
                        placeholderText: qsTr("Network name")
                        placeholderTextColor: Tokens.text_secondary
                        enabled: root.editing
                        Accessible.name: qsTr("Hotspot network name")
                        color: Tokens.text_primary
                        selectionColor: Tokens.accent
                        selectedTextColor: Tokens.on_accent
                        font.pixelSize: Tokens.textBody
                        leftPadding: Tokens.spaceSm
                        onTextEdited: {
                            root.draftEdited = true;
                            root.networkName = text;
                            root.formMessage = "";
                        }
                        background: Rectangle {
                            radius: Tokens.controlRadius
                            color: Tokens.surface
                            border.color: ssidField.activeFocus ? Tokens.focus_ring : Tokens.menuLine
                            border.width: 1
                        }
                    }

                    Text {
                        text: qsTr("WPA2 password")
                        color: Tokens.text_secondary
                        font.pixelSize: root.settingsPage ? 13 : 11
                        font.weight: Font.Medium
                    }

                    TextField {
                        id: passwordField
                        objectName: "hotspotPasswordField"
                        Layout.fillWidth: true
                        implicitHeight: 38
                        leftPadding: Tokens.spaceSm
                        rightPadding: showPassBtn.width + Tokens.spaceSm
                        text: root.savedPassword || root.passwordText
                        placeholderText: Hotspot.profileConfigured
                            ? (Hotspot.active ? qsTr("Saved password") : qsTr("Blank keeps password"))
                            : qsTr("WPA2 password (8–63 bytes)")
                        placeholderTextColor: Tokens.text_secondary
                        echoMode: root.revealPassword ? TextInput.Normal : TextInput.Password
                        passwordMaskDelay: 0
                        inputMethodHints: Qt.ImhSensitiveData | Qt.ImhNoPredictiveText
                        readOnly: !root.editing || root.savedPassword.length > 0
                        Accessible.name: qsTr("Hotspot password")
                        color: Tokens.text_primary
                        selectionColor: Tokens.accent
                        selectedTextColor: Tokens.on_accent
                        font.pixelSize: Tokens.textBody
                        onTextEdited: {
                            root.draftEdited = true;
                            root.passwordText = text;
                            root.formMessage = "";
                        }
                        onAccepted: if (saveProfileBtn.enabled && saveProfileBtn.visible) root.saveProfile()
                        background: Rectangle {
                            radius: Tokens.controlRadius
                            color: Tokens.surface
                            border.color: passwordField.activeFocus ? Tokens.focus_ring : Tokens.menuLine
                            border.width: 1
                        }

                        ToolButton {
                            id: showPassBtn
                            objectName: "hotspotPasswordVisibility"
                            anchors.right: parent.right
                            anchors.rightMargin: Tokens.spaceXs
                            anchors.verticalCenter: parent.verticalCenter
                            width: 34
                            height: 30
                            hoverEnabled: true
                            enabled: root.revealPassword || root.passwordRequest >= 0
                                || (!Hotspot.busy && (root.passwordText.length > 0 || Hotspot.profileConfigured))
                            Accessible.name: root.passwordRequest >= 0 ? qsTr("Cancel showing hotspot password")
                                : root.revealPassword ? qsTr("Hide hotspot password") : qsTr("Show hotspot password")
                            onClicked: root.togglePassword()
                            contentItem: Text {
                                text: root.passwordRequest >= 0 ? "…" : root.revealPassword ? "󰈉" : "󰈈"
                                font.family: Tokens.iconFamily
                                font.pixelSize: 16
                                color: showPassBtn.hovered || showPassBtn.visualFocus ? Tokens.text_primary : Tokens.text_secondary
                                opacity: showPassBtn.enabled ? 1 : 0.48
                                horizontalAlignment: Text.AlignHCenter
                                verticalAlignment: Text.AlignVCenter
                            }
                            background: Rectangle {
                                radius: 6
                                color: showPassBtn.hovered && showPassBtn.enabled ? Tokens.menuHover : "transparent"
                                border.color: Tokens.focus_ring
                                border.width: showPassBtn.visualFocus ? 1 : 0
                            }
                        }
                    }

                    Text {
                        visible: root.chooseAdapter
                        text: qsTr("Hotspot adapter")
                        color: Tokens.text_secondary
                        font.pixelSize: 12
                    }
                    GridLayout {
                        Layout.fillWidth: true
                        visible: root.chooseAdapter
                        columns: 2
                        Repeater {
                            model: Hotspot.adapters
                            delegate: RoundedButton {
                                Layout.fillWidth: true
                                Layout.minimumWidth: 0
                                Layout.preferredWidth: 1
                                horizontalPadding: 3
                                implicitHeight: 32
                                highlighted: checked && enabled
                                Accessible.role: Accessible.RadioButton
                                Accessible.checkable: true
                                Accessible.checked: checked
                                required property var modelData
                                text: modelData.client ? qsTr("%1 · In use").arg(modelData.name) : modelData.name
                                Accessible.name: qsTr("Hotspot adapter %1").arg(text)
                                checked: root.selectedAdapter === modelData.name
                                enabled: root.editing
                                onClicked: {
                                    if (checked) return;
                                    root.draftEdited = true;
                                    root.selectedAdapter = modelData.name;
                                    root.selectedBand = "";
                                    root.selectedChannel = 0;
                                    root.formMessage = "";
                                }
                            }
                        }
                    }

                    Text {
                        visible: !Hotspot.active
                        text: qsTr("Frequency band")
                        color: Tokens.text_secondary
                        font.pixelSize: root.settingsPage ? 13 : 12
                    }
                    RowLayout {
                        Layout.fillWidth: true
                        visible: !Hotspot.active
                        spacing: 5
                        Repeater {
                            model: ["", "bg", "a"]
                            delegate: RoundedButton {
                                Layout.fillWidth: true
                                Layout.minimumWidth: 0
                                Layout.preferredWidth: 1
                                horizontalPadding: 3
                                implicitHeight: 32
                                highlighted: checked && enabled
                                Accessible.role: Accessible.RadioButton
                                Accessible.checkable: true
                                Accessible.checked: checked
                                required property string modelData
                                objectName: "hotspotBand-" + (modelData || "auto")
                                text: modelData === "a" ? qsTr("5 GHz") : modelData === "bg" ? qsTr("2.4 GHz") : qsTr("Auto")
                                Accessible.name: qsTr("Hotspot band %1").arg(text)
                                checked: root.selectedBand === modelData
                                enabled: root.editing && root.bandAvailable(modelData)
                                onClicked: {
                                    if (checked) return;
                                    root.draftEdited = true;
                                    root.selectedBand = modelData;
                                    // Avoid a blocked default channel when the driver reports safer options.
                                    const options = root.channels?.[modelData];
                                    root.selectedChannel = options?.length && !options.includes(modelData === "a" ? 36 : 1)
                                        ? options[0] : 0;
                                    root.formMessage = "";
                                }
                            }
                        }
                    }
                    Text {
                        visible: channelGrid.visible
                        text: qsTr("Channel")
                        color: Tokens.text_secondary
                        font.pixelSize: root.settingsPage ? 13 : 12
                    }
                    GridLayout {
                        id: channelGrid
                        visible: !Hotspot.active && !!root.selectedBand && root.bandAvailable(root.selectedBand)
                            && (root.channelChoices.length > 0 || root.selectedChannel !== 0)
                        Layout.fillWidth: true
                        columns: Math.min(root.channelChoices.length + 1, Math.max(4, Math.floor(width / 48)))
                        columnSpacing: 4
                        rowSpacing: 4
                        Repeater {
                            model: [0].concat(root.channelChoices)
                            delegate: RoundedButton {
                                Layout.fillWidth: true
                                Layout.minimumWidth: 0
                                Layout.preferredWidth: 1
                                horizontalPadding: 3
                                implicitHeight: 32
                                highlighted: checked && enabled
                                Accessible.role: Accessible.RadioButton
                                Accessible.checkable: true
                                Accessible.checked: checked
                                required property int modelData
                                objectName: "hotspotChannel-" + modelData
                                text: modelData ? String(modelData) : qsTr("Auto")
                                Accessible.name: qsTr("Hotspot channel %1").arg(text)
                                checked: root.selectedChannel === modelData
                                enabled: root.editing
                                onClicked: {
                                    root.draftEdited = true;
                                    root.selectedChannel = modelData;
                                    root.formMessage = "";
                                }
                            }
                        }
                    }
                    RowLayout {
                        Layout.fillWidth: true
                        visible: !Hotspot.active || Hotspot.qrAvailable || !!root.formMessage
                        spacing: 8

                        Text {
                            Layout.fillWidth: true
                            Layout.minimumWidth: 0
                            text: !Hotspot.active && root.validation && Hotspot.canConfigure ? root.validation
                                : root.formMessage || (Hotspot.active ? qsTr("Scan to join") :
                                    root.hasChanges && Hotspot.canConfigure ? qsTr("Save before starting")
                                    : root.editing && !root.bandAvailable("a") ? qsTr("5 GHz unavailable") : "")
                            color: root.validation && !Hotspot.active && (root.draftEdited || root.unavailableRadio)
                                ? Tokens.warning : Tokens.text_secondary
                            font.pixelSize: root.settingsPage ? 12 : 11
                            wrapMode: Text.Wrap
                            textFormat: Text.PlainText
                        }

                        RoundedButton {
                            objectName: "hotspotShareQr"
                            visible: Hotspot.verifiedActive && Hotspot.qrAvailable
                            enabled: !Hotspot.pendingOperation
                            text: qsTr("Show QR code")
                            highlighted: true
                            onClicked: root.shareQr()
                        }

                        RoundedButton {
                            id: saveProfileBtn
                            objectName: "hotspotSave"
                            visible: !Hotspot.active
                            implicitHeight: 32
                            implicitWidth: 110
                            text: qsTr("Save settings")
                            enabled: root.editing && !Hotspot.pendingOperation && !root.validation && root.hasChanges
                            Accessible.name: qsTr("Save hotspot profile")
                            onClicked: root.saveProfile()
                            contentItem: Text {
                                text: saveProfileBtn.text
                                font.pixelSize: root.settingsPage ? 13 : 11
                                font.weight: Font.DemiBold
                                color: saveProfileBtn.enabled ? Tokens.on_accent : Tokens.text_secondary
                                horizontalAlignment: Text.AlignHCenter
                                verticalAlignment: Text.AlignVCenter
                            }
                            background: Rectangle {
                                radius: Tokens.controlRadius
                                border.color: saveProfileBtn.visualFocus ? Tokens.focus_ring : "transparent"
                                color: saveProfileBtn.enabled
                                    ? (saveProfileBtn.hovered ? Qt.darker(Tokens.accent, 1.1) : Tokens.accent)
                                    : Qt.rgba(Tokens.surface_high.r, Tokens.surface_high.g, Tokens.surface_high.b, 0.2)
                            }
                        }
                    }
                }
            }

            Rectangle {
                Layout.fillWidth: true
                visible: Hotspot.verifiedActive
                implicitHeight: activeContent.implicitHeight + 24
                radius: root.settingsPage ? 9 : 12
                color: root.settingsPage ? Tokens.surface_low : Qt.rgba(Tokens.surface_high.r, Tokens.surface_high.g,
                               Tokens.surface_high.b, 0.62)
                border.color: Qt.rgba(Tokens.outline.r, Tokens.outline.g,
                                      Tokens.outline.b, 0.18)
                border.width: 1

                ColumnLayout {
                    id: activeContent
                    anchors.fill: parent
                    anchors.margins: 12
                    spacing: 7

                    RowLayout {
                        Layout.fillWidth: true
                        Text {
                            Layout.fillWidth: true
                            Layout.minimumWidth: 0
                            text: root.clients ? qsTr("Connected devices (%1)").arg(root.clients.length) : qsTr("Connected devices")
                            color: Tokens.text_primary
                            font.pixelSize: 13
                            font.weight: Font.DemiBold
                            wrapMode: Text.Wrap
                        }
                        RoundedButton {
                            text: qsTr("Refresh")
                            Accessible.name: qsTr("Refresh connected devices")
                            enabled: !Hotspot.pendingOperation
                            onClicked: root.refreshDetails()
                        }
                    }
                    Text {
                        Layout.fillWidth: true
                        visible: !root.clients?.length
                        text: Hotspot.pendingOperation === "status" ? qsTr("Checking devices…")
                            : root.clients ? qsTr("No devices connected.") : qsTr("Device list unavailable on this adapter.")
                        color: Tokens.text_secondary
                        font.pixelSize: 12
                        wrapMode: Text.Wrap
                    }
                    Repeater {
                        model: root.clients ?? []
                        delegate: RowLayout {
                            required property var modelData
                            Layout.fillWidth: true
                            ColumnLayout {
                                Layout.fillWidth: true
                                spacing: 2
                                Text {
                                    text: modelData.ip || qsTr("IP unavailable")
                                    color: Tokens.text_primary
                                    font.pixelSize: 12
                                    textFormat: Text.PlainText
                                }
                                Text {
                                    text: modelData.mac
                                    color: Tokens.text_secondary
                                    font.pixelSize: 11
                                    textFormat: Text.PlainText
                                }
                            }
                            Text {
                                Layout.fillWidth: true
                                horizontalAlignment: Text.AlignRight
                                text: modelData.signal == null ? "" : qsTr("%1 dBm").arg(modelData.signal)
                                color: Tokens.text_secondary
                                font.pixelSize: 11
                            }
                        }
                    }
                }
            }
        }
    }

    Dialog {
        id: qrDialog
        parent: root
        anchors.centerIn: parent
        width: Math.max(0, Math.min(280, parent.width - 16, parent.height - 104))
        padding: 14
        modal: true
        onClosed: {
            root.hideQr();
            if (root.visible && Hotspot.verifiedActive) Qt.callLater(root.refreshDetails);
        }
        background: Rectangle { color: Tokens.surface; radius: 14; border.color: Tokens.menuLine }
        contentItem: ColumnLayout {
            spacing: 10
            Text {
                Layout.fillWidth: true
                text: Hotspot.ssid
                font.pixelSize: 14
                font.weight: Font.DemiBold
                color: Tokens.text_primary
                horizontalAlignment: Text.AlignHCenter
                elide: Text.ElideRight
                textFormat: Text.PlainText
            }
            Image {
                Layout.fillWidth: true
                Layout.preferredHeight: qrDialog.availableWidth
                Layout.minimumWidth: 0
                source: root.qrImage
                cache: false
                smooth: false
                fillMode: Image.PreserveAspectFit
                Accessible.name: qsTr("Scan to join the hotspot")
            }
            RoundedButton {
                Layout.alignment: Qt.AlignHCenter
                text: qsTr("Hide QR code")
                onClicked: root.hideQr()
            }
        }
    }

    Dialog {
        id: conflictDialog
        parent: root
        anchors.centerIn: parent
        width: Math.min(312, parent.width - 16)
        modal: true
        property bool radioOff: false
        readonly property bool enableRadio: !radioOff && Hotspot.confirmationReason === "enable-radio"
        onAboutToShow: restoreWifi.checked = false
        title: radioOff ? qsTr("Turn Wi-Fi off?") : enableRadio ? qsTr("Turn Wi-Fi on?") : qsTr("Disconnect Wi-Fi?")
        standardButtons: Dialog.NoButton
        padding: 16

        background: Rectangle {
            radius: 14
            color: Tokens.surface
            border.color: Qt.rgba(Tokens.outline.r, Tokens.outline.g, Tokens.outline.b, 0.35)
            border.width: 1
        }

        header: Item {
            implicitHeight: 40
            Text {
                anchors.left: parent.left
                anchors.leftMargin: 16
                anchors.verticalCenter: parent.verticalCenter
                text: conflictDialog.title
                color: Tokens.text_primary
                font.pixelSize: 13
                font.weight: Font.DemiBold
            }
        }

        contentItem: ColumnLayout {
            spacing: 8
            Text {
                Layout.fillWidth: true
                text: conflictDialog.radioOff
                    ? qsTr("Wi-Fi is on. Turn it off for all adapters? This stops automatic connections until you turn Wi-Fi back on.")
                    : conflictDialog.enableRadio
                    ? qsTr("Starting the hotspot turns on Wi-Fi for all adapters. If startup fails, Wi-Fi stays on by default.")
                    : Hotspot.upstreamAvailable
                    ? qsTr("Starting the hotspot will disconnect Wi-Fi on %1. Another network currently provides an Internet route.").arg(Hotspot.deviceName)
                    : qsTr("Starting the hotspot will disconnect Wi-Fi on %1. Devices can connect locally but will have no Internet access.").arg(Hotspot.deviceName)
                color: Tokens.text_secondary
                font.pixelSize: 11
                lineHeight: 1.25
                wrapMode: Text.Wrap
                textFormat: Text.PlainText
            }

            CheckBox {
                id: restoreWifi
                Layout.fillWidth: true
                visible: conflictDialog.enableRadio
                text: qsTr("Turn Wi-Fi back off if startup fails and every Wi-Fi adapter is idle.")
                contentItem: Text {
                    text: restoreWifi.text
                    leftPadding: restoreWifi.indicator.width + restoreWifi.spacing
                    verticalAlignment: Text.AlignVCenter
                    color: Tokens.text_primary
                    font.pixelSize: 11
                    wrapMode: Text.Wrap
                    textFormat: Text.PlainText
                }
            }
        }

        footer: Item {
            implicitHeight: 46
            RowLayout {
                anchors.right: parent.right
                anchors.rightMargin: 16
                anchors.verticalCenter: parent.verticalCenter
                spacing: 8

                RoundedButton {
                    id: cancelConflictBtn
                    implicitHeight: 30
                    implicitWidth: 68
                    text: qsTr("Cancel")
                    Accessible.name: conflictDialog.radioOff ? qsTr("Keep Wi-Fi on") : qsTr("Cancel starting hotspot")
                    onClicked: conflictDialog.reject()
                    contentItem: Text {
                        text: cancelConflictBtn.text
                        font.pixelSize: 11
                        font.weight: Font.Medium
                        color: cancelConflictBtn.hovered ? Tokens.text_primary : Tokens.text_secondary
                        horizontalAlignment: Text.AlignHCenter
                        verticalAlignment: Text.AlignVCenter
                    }
                    background: Rectangle {
                        radius: 14
                        color: cancelConflictBtn.hovered
                            ? Qt.rgba(Tokens.surface_high.r, Tokens.surface_high.g, Tokens.surface_high.b, 0.75)
                            : Qt.rgba(Tokens.surface_high.r, Tokens.surface_high.g, Tokens.surface_high.b, 0.40)
                        border.color: Qt.rgba(Tokens.outline.r, Tokens.outline.g, Tokens.outline.b, 0.25)
                        border.width: 1
                    }
                }

                RoundedButton {
                    id: confirmConflictBtn
                    implicitHeight: 30
                    implicitWidth: 96
                    text: conflictDialog.radioOff ? qsTr("Turn off") : qsTr("Start Hotspot")
                    Accessible.name: conflictDialog.radioOff ? qsTr("Confirm turning Wi-Fi off") : qsTr("Confirm and start hotspot")
                    onClicked: conflictDialog.accept()
                    contentItem: Text {
                        text: confirmConflictBtn.text
                        font.pixelSize: 11
                        font.weight: Font.DemiBold
                        color: Tokens.on_accent
                        horizontalAlignment: Text.AlignHCenter
                        verticalAlignment: Text.AlignVCenter
                    }
                    background: Rectangle {
                        radius: 14
                        color: confirmConflictBtn.hovered
                            ? Qt.darker(Tokens.accent, 1.1)
                            : Tokens.accent
                    }
                }
            }
        }

        onAccepted: {
            if (radioOff) {
                // Only a new, explicit decision may change the global radio.
                // Recheck every adapter before using the normal Wi-Fi control.
                root.confirmRadioOff();
            } else Hotspot.confirmStart(enableRadio && restoreWifi.checked);
            radioOff = false;
        }
        onRejected: {
            if (!radioOff && Hotspot.confirmationRequired) Hotspot.cancelConfirmation();
            radioOff = false;
        }
    }
}
