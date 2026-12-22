pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls
import QtQuick.Dialogs as FileDialogs
import QtQuick.Layouts
import Quickshell
import Quickshell.Hyprland
import Quickshell.Io
import Quickshell.Widgets
import Quickshell.Services.UPower
import "../dashboard" as DashboardUi
import "../services"
import "../theme"
import "Registry.js" as Registry

ColumnLayout {
    id: root
    required property var page
    property string detailRoute: ""
    property var launcherState: null
    property ShellPresentation shellPresentation: null
    property SettingsPreferences preferences: null
    property WindowLayoutStore layoutState: null
    readonly property bool compact: !!preferences?.compactRows
    property bool windowActive: false
    property Item headerItem
    readonly property Item heading: headerItem || narrowTitle
    readonly property bool loaded: sections.status === Loader.Ready
    readonly property bool failed: sections.status === Loader.Error
    readonly property string configHome: ThemeCommandQueue.configHome

    property string draftMode: ""
    property string expectedMode: ""
    property int themeRequest: 0
    property string themeMessage: ""

    signal ready()
    signal revealRequested(Item item)
    signal openWallpaper()
    signal requestRoute(string route)

    spacing: compact ? Tokens.spaceMd : Tokens.spaceXl
    readonly property color card: Tokens.cardFill
    readonly property color rule: Tokens.panelLine

    function findItem(name: string): Item {
        function find(item) {
            if ((item.objectName === name || item.connectionDetailsKey === name)
                    && item.visible && item.enabled) return item;
            for (const child of item.children) {
                const match = find(child);
                if (match) return match;
            }
            return null;
        }
        return sections.item ? find(sections.item) : null;
    }

    function openConnectionDetails(key: string): void {
        if (typeof sections.item?.openConnectionDetails === "function") sections.item.openConnectionDetails(key);
    }

    ColumnLayout {
        Layout.fillWidth: true
        visible: !root.headerItem
        spacing: Tokens.spaceXs
        Label {
            id: narrowTitle
            Layout.fillWidth: true
            text: root.page.label
            font.pixelSize: Tokens.textTitle + 6
            font.weight: Font.DemiBold
            wrapMode: Text.Wrap
            Accessible.role: Accessible.Heading
        }
        Label {
            Layout.fillWidth: true
            text: root.page.summary
            font.pixelSize: Tokens.textSection
            color: Registry.readable(Tokens.text_secondary, Tokens.background, 4.5)
            wrapMode: Text.Wrap
        }
    }

    Loader {
        id: sections
        Layout.fillWidth: true
        asynchronous: true
        sourceComponent: ({
            appearance: appearance, desktop: desktop, display: display, shell: shell, sound: sound,
            network: network, bluetooth: bluetooth, notifications: notifications, launcher: launcher,
            "power-input": power, keyboard: keyboardPage, maintenance: maintenance
        })[root.page.id]
        onLoaded: root.ready()
    }

    Connections {
        target: ThemeCommandQueue
        function onThemeModeFinished(requestId: int, outcome: string, actualMode: string): void {
            if (requestId !== root.themeRequest) return;
            root.themeRequest = 0;
            root.themeMessage = ({
                applied: qsTr("Color mode applied."),
                conflict: qsTr("Color mode changed elsewhere. Review your choice before applying."),
                failed: qsTr("Theme generator failed. Current colors were retained where possible."),
                unconfirmed: qsTr("Theme generator finished. The new palette could not be confirmed."),
                superseded: qsTr("A newer theme request replaced this one.")
            })[outcome];
            if (outcome === "applied") root.draftMode = "";
        }
    }

    Component {
        id: appearance
        ColumnLayout {
            spacing: root.compact ? 8 : 12
            ReadCommand {
                id: gtkIcons
                argv: ["gsettings", "get", "org.gnome.desktop.interface", "icon-theme"]
                jsonResponse: false
            }
            FileView {
                id: picker
                path: root.configHome + "/quickshell/wallpaper-switcher/shell.qml"
                printErrors: false
            }
            FileView {
                id: generator
                path: ThemeCommandQueue.themeScript
                printErrors: false
            }
            ReadCommand { id: matugen; argv: ["matugen", "--version"]; jsonResponse: false }
            ReadCommand {
                id: wallpaper
                argv: ["readlink", "-e", root.configHome + "/hypr/current_wallpaper"]
                jsonResponse: false
                textLimit: 4096
            }
            Connections {
                target: Tokens
                function onParsedDataChanged(): void { wallpaper.refresh(); }
            }
            SettingsSectionTitle { text: qsTr("Personalization") }
            SettingsGroup {
                surface: root.card
                rule: root.rule
                SettingRow {
                    id: wallpaperRow
                    objectName: "wallpaper"
                    grouped: true
                    stacked: true
                    showHeading: false
                    Layout.topMargin: root.compact ? 2 : 6
                    Layout.bottomMargin: root.compact ? 2 : 6
                    label: qsTr("Wallpaper")
                    description: typeof wallpaper.value === "string" ? wallpaper.value.split("/").pop()
                        : picker.loaded ? qsTr("Choose a wallpaper for your desktop.") : qsTr("Wallpaper picker is unavailable.")

                    detail: GridLayout {
                        id: wallpaperContent
                        readonly property bool inlineAction: width >= (preview.visible ? 580 : 365)
                        columns: (preview.visible && width >= 398 ? 2 : 1) + (inlineAction ? 1 : 0)
                        columnSpacing: Tokens.spaceLg
                        rowSpacing: Tokens.spaceSm
                        ClippingRectangle {
                            id: preview
                            visible: wallpaperImage.status === Image.Ready
                            Layout.rowSpan: !wallpaperContent.inlineAction && wallpaperContent.columns === 2 ? 2 : 1
                            Layout.preferredWidth: wallpaperContent.width >= 580 ? 204 : 152
                            Layout.preferredHeight: wallpaperContent.width >= 580 ? 108 : 88
                            Layout.alignment: Qt.AlignLeft | Qt.AlignVCenter
                            radius: Tokens.controlRadius
                            color: Tokens.surface

                            Image {
                                id: wallpaperImage
                                // Software rendering has no shader mask, so draw the image directly.
                                parent: preview.GraphicsInfo.api === GraphicsInfo.Software ? preview : preview.contentItem
                                objectName: "wallpaper-preview"
                                anchors.fill: parent
                                asynchronous: true
                                fillMode: Image.PreserveAspectCrop
                                sourceSize.width: 560
                                source: typeof wallpaper.value === "string" && wallpaper.value.startsWith("/")
                                    ? "file://" + encodeURI(wallpaper.value).replace(/#/g, "%23").replace(/\?/g, "%3F")
                                    : ""
                            }
                        }
                        ColumnLayout {
                            Layout.fillWidth: true
                            Layout.minimumWidth: 0
                            spacing: Tokens.spaceXs
                            Label {
                                Layout.fillWidth: true
                                text: wallpaperRow.label
                                font.pixelSize: Tokens.textSection
                                font.weight: Font.DemiBold
                                wrapMode: Text.Wrap
                                color: Registry.readable(Tokens.text_primary, root.card, 4.5)
                            }
                            Label {
                                Layout.fillWidth: true
                                text: wallpaperRow.description
                                textFormat: Text.PlainText
                                wrapMode: Text.Wrap
                                font.pixelSize: Tokens.textBody
                                color: Registry.readable(Tokens.text_secondary, root.card, 4.5)
                            }
                        }
                        SettingsActionButton {
                            objectName: "change-wallpaper"
                            text: qsTr("Change wallpaper")
                            iconName: "image"
                            primary: root.draftMode.length === 0
                            enabled: picker.loaded
                            onClicked: root.openWallpaper()
                        }
                    }
                }
                SettingRow {
                    id: colorModeRow
                    objectName: "color-mode"
                    // Wait for the group to lay out the actions before scrolling a short window.
                    property bool revealActions: false
                    onHeightChanged: {
                        if (!revealActions) return;
                        revealActions = false;
                        Qt.callLater(() => root.revealRequested(modeActions));
                    }
                    grouped: true
                    showDivider: true
                    stacked: width < 500 || (root.draftMode && root.expectedMode !== Tokens.mode && width < 600)
                    label: qsTr("Color mode")
                    description: !generator.loaded ? qsTr("Theme generator is unavailable.")
                        : matugen.error ? qsTr("Matugen is unavailable.")
                        : !Tokens.isValid ? qsTr("Theme state unavailable")
                        : Tokens.mode === "dark" ? qsTr("Current mode: Dark") : qsTr("Current mode: Light")
                    detail: ColumnLayout {
                        spacing: 8
                        RowLayout {
                            Layout.alignment: Qt.AlignRight
                            spacing: Tokens.spaceSm
                            ButtonGroup { id: modes }
                            Repeater {
                                model: [{ id: "light", label: qsTr("Light") }, { id: "dark", label: qsTr("Dark") }]
                                delegate: SettingsModePreview {
                                    required property var modelData
                                    objectName: "color-mode-" + modelData.id
                                    text: modelData.label
                                    scheme: modelData.id
                                    wallpaper: wallpaperImage.status === Image.Ready ? wallpaperImage.source : ""
                                    checked: (root.draftMode || Tokens.mode) === modelData.id
                                    ButtonGroup.group: modes
                                    enabled: root.themeRequest === 0
                                    onClicked: {
                                        if (!root.draftMode) root.expectedMode = Tokens.mode;
                                        root.draftMode = modelData.id === Tokens.mode ? "" : modelData.id;
                                        root.themeMessage = "";
                                        colorModeRow.revealActions = !!root.draftMode;
                                    }
                                }
                            }
                        }
                        Label {
                            Layout.fillWidth: true
                            wrapMode: Text.Wrap
                            visible: text.length > 0
                            text: root.themeRequest ? qsTr("Applying color mode…")
                                : root.draftMode && root.expectedMode !== Tokens.mode
                                    ? qsTr("Color mode changed elsewhere. Review the current mode and confirm your choice.")
                                    : root.themeMessage
                        }
                        RowLayout {
                            id: modeActions
                            Layout.alignment: Qt.AlignRight
                            visible: root.draftMode.length > 0
                            SettingsActionButton {
                                primary: true
                                readonly property bool conflicting: root.expectedMode !== Tokens.mode
                                objectName: "apply-color-mode"
                                text: conflicting ? qsTr("Confirm current mode") : qsTr("Apply")
                                enabled: root.themeRequest === 0 && Tokens.isValid
                                    && generator.loaded && !!matugen.value
                                    && (conflicting || root.draftMode !== Tokens.mode)
                                onClicked: {
                                    if (conflicting) {
                                        root.expectedMode = Tokens.mode;
                                        root.themeMessage = "";
                                        if (root.draftMode === Tokens.mode) root.draftMode = "";
                                        return;
                                    }
                                    const request = ThemeCommandQueue.requestThemeMode(root.draftMode, root.expectedMode);
                                    root.themeRequest = request;
                                    if (!request) root.themeMessage = qsTr("Theme service is busy or the palette changed. Try again.");
                                }
                            }
                            SettingsActionButton {
                                objectName: "cancel-color-mode"
                                text: qsTr("Cancel")
                                enabled: root.themeRequest === 0
                                onClicked: {
                                    root.draftMode = "";
                                    root.themeMessage = "";
                                }
                            }
                        }
                    }
                }
                SettingRow {
                    objectName: "palette"
                    grouped: true
                    showDivider: true
                    label: qsTr("Wallpaper accent")
                    description: Tokens.hasWallpaperAccent ? qsTr("Used on maximized windows and the launcher search outline.")
                        : qsTr("Using the default focus color until a wallpaper accent is ready.")
                    detail: RowLayout {
                        Repeater {
                            model: [
                                { color: Tokens.background, label: qsTr("Background") },
                                { color: root.card, label: qsTr("Surface") },
                                { color: Tokens.text_secondary, label: qsTr("Secondary text") },
                                { color: Tokens.accent_focus, label: qsTr("Wallpaper accent") }
                            ]
                            delegate: Rectangle {
                                required property var modelData
                                implicitWidth: 24
                                implicitHeight: 24
                                radius: 12
                                color: modelData.color
                                border.color: Tokens.outline
                                Accessible.name: modelData.label + " " + color.toString()
                                HoverHandler { id: swatchHover }
                                ToolTip.visible: swatchHover.hovered
                                ToolTip.delay: 350
                                ToolTip.text: Accessible.name
                            }
                        }
                    }
                }
            }
            SettingsSectionTitle { text: qsTr("Interface & accessibility"); Layout.topMargin: root.compact ? Tokens.spaceXs : Tokens.spaceSm }
            SettingsGroup {
                surface: root.card
                rule: root.rule
                Repeater {
                    model: [
                        { id: "reduce-motion", key: "reduceMotion", label: qsTr("Reduce motion"),
                            detail: qsTr("Reduce motion in Rice Shell, its overlays, and wallpaper transitions.") },
                        { id: "compact-rows", key: "compactRows", label: qsTr("Compact layout"),
                            detail: qsTr("Use less space between settings and navigation items.") }
                    ]
                    delegate: SettingRow {
                        id: preferenceRow
                        required property var modelData
                        required property int index
                        grouped: true
                        showDivider: index > 0
                        objectName: modelData.id
                        label: modelData.label
                        description: modelData.detail
                        detail: SettingsToggle {
                            Accessible.name: preferenceRow.label
                            enabled: !!root.preferences?.editable
                            pending: !!root.preferences?.busy
                            checked: (root.preferences?.draft?.[preferenceRow.modelData.key]
                                ?? root.preferences?.values?.[preferenceRow.modelData.key]) === true
                            onToggled: root.preferences?.propose(preferenceRow.modelData.key, checked)
                        }
                    }
                }
                SettingRow {
                    objectName: "fonts"
                    grouped: true
                    showDivider: true
                    label: qsTr("Interface font")
                    description: qsTr("Font in use by Rice Settings.")
                    detail: Label { text: Tokens.fontFamily; horizontalAlignment: Text.AlignRight; wrapMode: Text.Wrap }
                }
                SettingRow {
                    objectName: "icons"
                    grouped: true
                    showDivider: true
                    label: qsTr("GTK icon theme")
                    description: qsTr("Current desktop application icon theme.")
                    detail: Label {
                        horizontalAlignment: Text.AlignRight
                        text: typeof gtkIcons.value === "string" ? gtkIcons.value.replace(/^'|'$/g, "")
                            : gtkIcons.error ? qsTr("Unavailable") : qsTr("Reading…")
                        wrapMode: Text.Wrap
                    }
                }
            }
        }
    }

    Component {
        id: display
        ColumnLayout {
            spacing: 12
            Component.onCompleted: {
                Hyprland.refreshMonitors();
                DesktopControls.refreshBrightness(false);
            }
            ReadCommand { id: gammaTool; argv: ["gammastep", "-V"]; jsonResponse: false }

            SettingsSectionTitle { text: qsTr("Screen configuration") }
            SettingRow {
                objectName: "displays"
                stacked: true
                label: qsTr("Displays")
                description: Hyprland.monitors.values.length ? qsTr("Inspect each output and its supported modes.")
                    : qsTr("No outputs reported by Hyprland.")
                detail: DisplayInventory {
                    monitors: Hyprland.monitors.values.map(monitor => monitor.lastIpcObject)
                    onRefreshRequested: Hyprland.refreshMonitors()
                }
            }
            SettingsSectionTitle { text: qsTr("Brightness & color"); Layout.topMargin: root.compact ? Tokens.spaceXs : Tokens.spaceSm }
            SettingRow {
                objectName: "brightness"
                label: qsTr("Brightness")
                description: DesktopControls.brightnessAvailable ? qsTr("Built-in display backlight")
                    : DesktopControls.brightnessError || qsTr("Checking for an adjustable backlight…")
                detail: ColumnLayout {
                    ValueControl {
                        id: brightness
                        Layout.fillWidth: true
                        controlName: qsTr("Brightness")
                        minimum: 5
                        available: DesktopControls.brightnessAvailable
                        busy: DesktopControls.brightnessPending
                        observed: Math.round(DesktopControls.confirmedBrightness * 100)
                        tolerance: 1
                        onCommit: amount => DesktopControls.setBrightness(amount / 100)
                        Connections {
                            target: DesktopControls
                            function onBrightnessRefreshed(): void {
                                if (brightness.pending >= 0)
                                    brightness.acknowledge(Math.abs(brightness.observed - brightness.pending) <= brightness.tolerance);
                            }
                            function onErrorOccurred(): void {
                                if (DesktopControls.brightnessError) brightness.acknowledge(false);
                            }
                        }
                    }
                    SettingsActionButton {
                        text: qsTr("Refresh brightness")
                        onClicked: DesktopControls.refreshBrightness(false)
                    }
                }
            }
            SettingRow {
                objectName: "night-light"
                label: qsTr("Night Light")
                description: DesktopControls.nightLightError || (gammaTool.error ? qsTr("Night Light service is unavailable.")
                    : qsTr("Use warmer display colors in this session."))
                detail: SettingsToggle {
                    Accessible.name: qsTr("Night Light")
                    enabled: !!gammaTool.value
                    checked: DesktopControls.nightLightRequested
                    onToggled: DesktopControls.toggleNightLight()
                }
            }
        }
    }

    Component {
        id: desktop
        ColumnLayout {
            spacing: 12
            FileView {
                id: sourceRules
                path: root.configHome + "/hypr/config/windowrules.lua"
                preload: false
                printErrors: false
            }

            SettingsSectionTitle { text: qsTr("Window layout") }
            SettingRow {
                objectName: "gaps"
                stacked: true
                label: qsTr("Window spacing")
                description: qsTr("Adjust tiled window gaps and borders in Hyprland.")
                detail: WindowLayoutSettings { store: root.layoutState }
            }
            SettingRow {
                objectName: "window-effects"
                stacked: true
                label: qsTr("Window effects")
                description: qsTr("Values currently reported by Hyprland.")
                detail: GridLayout {
                    columns: width >= 520 ? 4 : 2
                    columnSpacing: 12
                    rowSpacing: 8
                    Repeater {
                        model: [
                            ["rounding", qsTr("Corner radius")], ["blur", qsTr("Blur")],
                            ["shadows", qsTr("Shadows")], ["animation", qsTr("Animations")]
                        ]
                        delegate: ColumnLayout {
                            id: effect
                            required property var modelData
                            readonly property var backendValue: root.layoutState?.snapshot?.effects?.[modelData[0]]
                            Layout.fillWidth: true
                            spacing: 3
                            Label {
                                text: effect.modelData[1]
                                color: Registry.readable(Tokens.text_secondary, root.card, 4.5)
                                wrapMode: Text.Wrap
                            }
                            Label {
                                text: typeof effect.backendValue === "number" ? qsTr("%1 px").arg(effect.backendValue)
                                    : typeof effect.backendValue === "boolean" ? (effect.backendValue ? qsTr("On") : qsTr("Off"))
                                    : qsTr("Unavailable")
                                font.weight: Font.DemiBold
                            }
                        }
                    }
                }
            }
            SettingsSectionTitle { text: qsTr("Workspaces"); Layout.topMargin: root.compact ? Tokens.spaceXs : Tokens.spaceSm }
            SettingRow {
                objectName: "automatic-session-restore"
                label: qsTr("Automatic Session Restore")
                description: qsTr("Save windows and terminal folders after changes. Reopen them at login, or skip once in the power menu.")
                detail: SettingsToggle {
                    Accessible.name: qsTr("Automatic Session Restore")
                    enabled: !!root.preferences?.editable
                    pending: !!root.preferences?.busy
                    checked: (root.preferences?.draft?.automaticSessionRestore
                        ?? root.preferences?.values?.automaticSessionRestore) === true
                    onToggled: root.preferences?.propose("automaticSessionRestore", checked)
                }
            }
            SettingRow {
                objectName: "workspaces"
                stacked: true
                label: qsTr("Workspaces")
                description: Hyprland.focusedWorkspace
                    ? qsTr("Workspace %1 is active").arg(Hyprland.focusedWorkspace.name)
                    : qsTr("No workspace is active.")
                detail: ColumnLayout {
                    spacing: 6
                    Repeater {
                        model: Array.from(Hyprland.workspaces.values).filter(workspace => workspace.id > 0)
                            .sort((a, b) => a.id - b.id)
                        delegate: RowLayout {
                            id: workspaceRow
                            required property var modelData
                            Layout.fillWidth: true
                            Layout.minimumHeight: 44
                            ColumnLayout {
                                Layout.fillWidth: true
                                spacing: 2
                                Label {
                                    Layout.fillWidth: true
                                    text: qsTr("Workspace %1").arg(workspaceRow.modelData.name)
                                    elide: Text.ElideRight
                                    font.weight: Font.DemiBold
                                }
                                Label {
                                    Layout.fillWidth: true
                                    text: qsTr("%1 · %n window(s)", "", workspaceRow.modelData.toplevels.values.length)
                                        .arg(workspaceRow.modelData.monitor?.name || qsTr("No display"))
                                    color: Registry.readable(Tokens.text_secondary, root.card, 4.5)
                                    wrapMode: Text.Wrap
                                }
                            }
                            SettingsActionButton {
                                text: workspaceRow.modelData.focused ? qsTr("Active") : qsTr("Switch")
                                enabled: !workspaceRow.modelData.focused
                                Accessible.name: qsTr("Switch to workspace %1").arg(workspaceRow.modelData.name)
                                onClicked: workspaceRow.modelData.activate()
                            }
                        }
                    }
                }
            }
            SettingsSectionTitle { text: qsTr("Advanced"); Layout.topMargin: root.compact ? Tokens.spaceXs : Tokens.spaceSm }
            SettingRow {
                id: rulesSection
                objectName: "window-rules"
                stacked: true
                label: qsTr("Window rules")
                description: qsTr("Inspect the active Hyprland configuration module.")
                property string rulesText: ""
                detail: ColumnLayout {
                    SettingsActionButton {
                        text: rulesSection.rulesText ? qsTr("Hide configuration") : qsTr("View configuration")
                        onClicked: {
                            if (rulesSection.rulesText) {
                                rulesSection.rulesText = "";
                                return;
                            }
                            rulesSection.rulesText = sourceRules.text().slice(0, 65536) || qsTr("Could not read the rule module.");
                        }
                    }
                    ScrollView {
                        Layout.fillWidth: true
                        Layout.preferredHeight: 300
                        visible: rulesSection.rulesText.length > 0
                        clip: true
                        TextArea {
                            readOnly: true
                            selectByMouse: true
                            Accessible.name: qsTr("Window rules configuration")
                            textFormat: TextEdit.PlainText
                            text: rulesSection.rulesText
                            font.family: "monospace"
                            color: Registry.readable(Tokens.text_primary, Tokens.surface, 4.5)
                            wrapMode: TextEdit.WrapAnywhere
                            background: Rectangle { color: Tokens.surface; radius: 8 }
                        }
                    }
                }
            }
        }
    }

    Component {
        id: shell
        ColumnLayout {
            spacing: root.compact ? Tokens.spaceSm : Tokens.spaceMd

            SettingsSectionTitle { text: qsTr("Control Center") }
            SettingRow {
                objectName: "control-center"
                label: qsTr("Opening tab")
                description: qsTr("Choose what opens when you click the Control Center shortcut.")
                detail: RowLayout {
                    spacing: Tokens.spaceSm
                    SettingsActionButton {
                        objectName: "shell-editHome"
                        visible: root.shellPresentation?.allowHomeLayout !== false
                        text: qsTr("Edit Home")
                        enabled: !!root.preferences?.editable && !!root.shellPresentation
                        onClicked: root.shellPresentation.editHome(root.Window.window?.screen)
                    }
                    SettingsComboBox {
                        readonly property var tabs: ["Home", "Notifications", "System", "Power", "Config"]
                        pending: !!root.preferences?.busy
                        Accessible.name: qsTr("Control Center opening tab")
                        model: [qsTr("Home"), qsTr("Alerts"), qsTr("System"), qsTr("Power"), qsTr("Config")]
                        enabled: !!root.preferences?.editable
                        currentIndex: Math.max(0, tabs.indexOf(root.preferences?.draft?.dashboardTab
                            ?? root.shellPresentation?.dashboardTab))
                        onActivated: index => root.preferences?.propose("dashboardTab", tabs[index])
                    }
                }
            }

            Repeater {
                model: root.page.rows.slice(1)
                delegate: ColumnLayout {
                    id: shellSection
                    required property var modelData
                    Layout.fillWidth: true
                    Layout.topMargin: root.compact ? Tokens.spaceXs : Tokens.spaceSm
                    spacing: root.compact ? Tokens.spaceSm : Tokens.spaceMd

                    SettingsSectionTitle { text: shellSection.modelData[1] }
                    ShellPresentationSettings {
                        objectName: shellSection.modelData[0]
                        Accessible.role: Accessible.Grouping
                        Accessible.name: shellSection.modelData[1]
                        Layout.fillWidth: true
                        compact: root.compact
                        section: shellSection.modelData[0]
                        presentation: root.shellPresentation
                    }
                }
            }
        }
    }

    Component {
        id: notifications
        ColumnLayout {
            spacing: root.compact ? Tokens.spaceSm : Tokens.spaceLg

            SettingsGroup {
                surface: root.card
                rule: root.rule
                SettingRow {
                    grouped: true
                    objectName: "do-not-disturb"
                    label: qsTr("Do Not Disturb")
                    description: DesktopControls.dndStatus
                    detail: SettingsToggle {
                        Accessible.name: qsTr("Do Not Disturb")
                        checked: DesktopControls.doNotDisturb
                        onToggled: DesktopControls.setDndEnabled(checked)
                    }
                }

                Repeater {
                    model: [
                        { key: "autoDndWhileFocusing", row: "auto-dnd-focus", label: qsTr("During Focus Timer"),
                            description: qsTr("Quiet popups while the timer is running.") },
                        { key: "autoDndWhileFullscreen", row: "auto-dnd-fullscreen", label: qsTr("During fullscreen"),
                            description: qsTr("Quiet popups while the focused window is truly fullscreen.") }
                    ]
                    delegate: SettingRow {
                        grouped: true
                        showDivider: true
                        id: autoDndRow
                        required property var modelData
                        objectName: modelData.row
                        label: modelData.label
                        description: modelData.description
                        detail: SettingsToggle {
                            Accessible.name: autoDndRow.label
                            enabled: root.preferences?.editable ?? false
                            pending: !!root.preferences?.busy
                            checked: (root.preferences?.draft?.[autoDndRow.modelData.key]
                                ?? root.preferences?.values?.[autoDndRow.modelData.key]) === true
                            onToggled: root.preferences?.propose(autoDndRow.modelData.key, checked)
                        }
                    }
                }
            }
            SettingsGroup {
                surface: root.card
                rule: root.rule
                SettingRow {
                    grouped: true
                    objectName: "muted-apps"
                    label: qsTr("Muted apps")
                    description: qsTr("Mute a group in Alerts to hide its banners and sound. Its history stays available.")
                }
                Repeater {
                    model: Object.keys(root.preferences?.values?.notificationMutes ?? {}).sort()
                    delegate: SettingRow {
                        grouped: true
                        showDivider: true
                        id: mutedApp
                        required property string modelData
                        label: modelData
                        detail: SettingsActionButton {
                            text: qsTr("Unmute")
                            Accessible.name: qsTr("Unmute %1").arg(mutedApp.modelData)
                            enabled: root.preferences?.editable ?? false
                            pending: !!root.preferences?.busy
                            onClicked: {
                                const next = Object.assign({}, root.preferences.values.notificationMutes);
                                delete next[mutedApp.modelData];
                                root.preferences.propose("notificationMutes", next);
                            }
                        }
                    }
                }
            }
        }
    }

    Component {
        id: launcher
        LauncherSettings {
            objectName: "launcher"
            store: root.launcherState
        }
    }

    Component {
        id: sound
        ColumnLayout {
            spacing: 10

            SettingsSectionTitle { text: qsTr("Output") }

            SettingsGroup {
                surface: root.card
                rule: root.rule
                SettingRow {
                    objectName: "output-volume"
                    grouped: true
                    label: qsTr("Output volume")
                    description: Audio.available ? (Audio.error || qsTr("Above 100% amplifies the signal and may distort sound."))
                        : qsTr("No audio output is available.")
                    detail: ValueControl {
                        controlName: qsTr("Output volume")
                        maximum: 150
                        available: Audio.available
                        busy: Audio.changeBusy
                        identity: Audio.sink
                        observed: Math.round(Audio.volume * 100)
                        onCommit: amount => Audio.requestOutputVolume(amount / 100)
                    }
                }
                SettingRow {
                    objectName: "output-mute"
                    grouped: true
                    showDivider: true
                    label: qsTr("Output mute")
                    description: Audio.available ? (Audio.error || (Audio.changeBusy ? qsTr("Waiting for the audio service…")
                        : Audio.muted ? qsTr("Output is muted.") : qsTr("Output is audible.")))
                        : qsTr("No audio output is available.")
                    detail: SettingsActionButton {
                        text: Audio.muted ? qsTr("Unmute output") : qsTr("Mute output")
                        enabled: Audio.available && !Audio.changeBusy
                        onClicked: Audio.requestOutputMute()
                    }
                }
                SettingRow {
                    objectName: "output-device"
                    grouped: true
                    showDivider: true
                    label: qsTr("Output device")
                    description: Audio.error || (Audio.pendingDevice ? qsTr("Waiting for the device to become default…")
                        : Audio.available ? (Audio.sink.description || Audio.sink.name) : qsTr("No audio output is available."))
                    detail: DeviceChooser { output: true }
                }
            }
            SettingsSectionTitle { text: qsTr("Input"); Layout.topMargin: root.compact ? Tokens.spaceXs : Tokens.spaceSm }
            SettingsGroup {
                surface: root.card
                rule: root.rule
                SettingRow {
                    objectName: "microphone"
                    grouped: true
                    label: qsTr("Microphone")
                    description: Audio.error || (Audio.micAvailable ? (Audio.source.description || Audio.source.name)
                        : qsTr("No microphone is available."))
                    detail: ValueControl {
                        controlName: qsTr("Microphone volume")
                        available: Audio.micAvailable
                        busy: Audio.micBusy
                        identity: Audio.source
                        observed: Math.round(Audio.micVolume * 100)
                        onCommit: amount => Audio.setMicVolume(amount / 100)
                    }
                }
                SettingRow {
                    grouped: true
                    showDivider: true
                    label: qsTr("Microphone mute")
                    detail: SettingsActionButton {
                        text: Audio.micMuted ? qsTr("Unmute microphone") : qsTr("Mute microphone")
                        enabled: Audio.micAvailable && !Audio.micBusy
                        onClicked: Audio.toggleMicMute()
                    }
                }
                SettingRow {
                    grouped: true
                    showDivider: true
                    label: qsTr("Input device")
                    detail: DeviceChooser { output: false }
                }
            }
        }
    }

    Component {
        id: network
        ColumnLayout {
            id: networkPage
            spacing: 16
            readonly property bool showingHotspot: root.detailRoute === "hotspot"

            function openConnectionDetails(key: string): void {
                if (!showingHotspot && networkDrawer.item) networkDrawer.item.openConnectionDetails(key);
            }

            RowLayout {
                Layout.fillWidth: true
                spacing: 18
                Repeater {
                    model: root.page.rows
                    delegate: TabButton {
                        id: networkTab
                        required property var modelData
                        objectName: modelData[0]
                        text: modelData[1]
                        checkable: false
                        checked: (modelData[0] === "hotspot") === networkPage.showingHotspot
                        implicitWidth: Math.max(76, contentItem.implicitWidth + 24)
                        implicitHeight: 39
                        onClicked: root.requestRoute("network#" + modelData[0])

                        contentItem: Label {
                            text: networkTab.text
                            font.pixelSize: 14
                            font.weight: networkTab.checked ? Font.DemiBold : Font.Medium
                            horizontalAlignment: Text.AlignHCenter
                            verticalAlignment: Text.AlignVCenter
                            color: Registry.readable(networkTab.checked ? Tokens.accent : Tokens.text_secondary,
                                Tokens.background, 4.5)
                        }
                        background: Rectangle {
                            radius: 6
                            color: networkTab.hovered ? Tokens.surface_low : "transparent"
                            border.color: Tokens.focus_ring
                            border.width: networkTab.visualFocus ? 2 : 0
                            Rectangle {
                                anchors.bottom: parent.bottom
                                width: parent.width
                                height: 2
                                radius: 1
                                visible: networkTab.checked
                                color: Tokens.accent
                            }
                        }
                    }
                }
                Item { Layout.fillWidth: true }
            }
            Loader {
                id: networkDrawer
                Layout.fillWidth: true
                objectName: "settings-network-manager"
                sourceComponent: networkPage.showingHotspot ? hotspotSettings : wifiSettings
            }
        }
    }

    Component {
        id: wifiSettings
        DashboardUi.WifiDrawer {
            settingsPage: true
            drawerOpen: root.windowActive
            onHotspotPageRequested: root.requestRoute("network#hotspot")
        }
    }

    Component {
        id: hotspotSettings
        DashboardUi.HotspotDrawer { settingsPage: true }
    }

    Component {
        id: bluetooth
        DashboardUi.BluetoothDrawer {
            objectName: "bluetooth"
            settingsPage: true
        }
    }

    Component {
        id: power
        ColumnLayout {
            id: powerPage
            spacing: 12
            readonly property var battery: SystemTelemetry.battery
            readonly property bool hasBattery: SystemTelemetry.hasBattery
            readonly property bool charging: hasBattery && battery.state === UPowerDeviceState.Charging
            readonly property int charge: SystemTelemetry.charge
            property int pendingProfile: -1
            property string profileError: ""
            readonly property var modes: [
                { profile: PowerProfile.PowerSaver, text: qsTr("Power Saver") },
                { profile: PowerProfile.Balanced, text: qsTr("Balanced") },
                { profile: PowerProfile.Performance, text: qsTr("Performance") }
            ].filter(entry => entry.profile !== PowerProfile.Performance || SystemTelemetry.hasPerformanceProfile)

            Connections {
                target: SystemTelemetry
                function onProfileChanged(): void {
                    if (powerPage.pendingProfile !== SystemTelemetry.profile) return;
                    powerPage.pendingProfile = -1;
                    profileTimeout.stop();
                }
            }
            Timer {
                id: profileTimeout
                interval: 5000
                onTriggered: {
                    powerPage.pendingProfile = -1;
                    powerPage.profileError = qsTr("Could not confirm the power mode.");
                }
            }
            readonly property bool profileUnavailable: SystemTelemetry.profileMonitored
                ? SystemTelemetry.profile < 0 : !!profiles.error
            ReadCommand { id: profiles; argv: ["powerprofilesctl", "get"]; jsonResponse: false }
            ReadCommand { id: inhibit; argv: ["systemd-inhibit", "--version"]; jsonResponse: false }
            SettingsSectionTitle { text: qsTr("Battery & performance") }
            SettingRow {
                objectName: "battery"
                label: qsTr("Battery")
                description: !powerPage.hasBattery ? qsTr("No battery detected.")
                    : powerPage.charging ? qsTr("Charging")
                    : SystemTelemetry.usingBattery ? qsTr("On battery") : qsTr("Plugged in")
                detail: RowLayout {
                    visible: powerPage.hasBattery
                    ProgressBar {
                        id: chargeBar
                        Layout.fillWidth: true
                        from: 0
                        to: 100
                        value: powerPage.charge
                        Accessible.name: qsTr("Battery charge")
                        padding: 0
                        background: Rectangle {
                            implicitWidth: 148
                            implicitHeight: 8
                            radius: 4
                            color: Tokens.panelLine
                        }
                        contentItem: Item {
                            Rectangle {
                                width: parent.width * chargeBar.position
                                height: parent.height
                                radius: 4
                                color: Registry.readable(powerPage.charge <= 15 && !powerPage.charging
                                    ? Tokens.warning : Tokens.success, Tokens.cardFill, 3)
                            }
                        }
                    }
                    Label { text: qsTr("%1%").arg(powerPage.charge); font.weight: Font.DemiBold }
                }
            }
            SettingRow {
                objectName: "power-profile"
                label: qsTr("Power mode")
                description: powerPage.profileError || (powerPage.profileUnavailable ? qsTr("Power profile service is unavailable.")
                    : powerPage.pendingProfile >= 0 ? qsTr("Changing power mode…") : qsTr("Balance responsiveness and battery life."))
                detail: SettingsComboBox {
                    Accessible.name: qsTr("Power mode")
                    model: powerPage.modes
                    textRole: "text"
                    valueRole: "profile"
                    currentIndex: indexOfValue(SystemTelemetry.profile)
                    displayText: powerPage.modes.find(entry => entry.profile === SystemTelemetry.profile)?.text || ""
                    enabled: (SystemTelemetry.profileMonitored ? SystemTelemetry.profile >= 0 : !!profiles.value) && powerPage.pendingProfile < 0
                    onActivated: {
                        if (currentValue === SystemTelemetry.profile) return;
                        powerPage.profileError = "";
                        powerPage.pendingProfile = currentValue;
                        profileTimeout.restart();
                        SystemTelemetry.setProfile(currentValue);
                    }
                }
            }
            SettingRow {
                objectName: "adaptive-presentation"
                label: qsTr("Adaptive presentation")
                description: shellPresentation?.adaptivePresentationStatus ?? qsTr("Full quality — power state unavailable.")
                detail: SettingsToggle {
                    Accessible.name: qsTr("Adaptive presentation")
                    enabled: !!root.preferences?.editable
                    pending: !!root.preferences?.busy
                    checked: (root.preferences?.draft?.adaptivePresentation
                        ?? root.preferences?.values?.adaptivePresentation) === true
                    onToggled: root.preferences?.propose("adaptivePresentation", checked)
                }
            }
            SettingsSectionTitle { text: qsTr("Sleep & lock"); Layout.topMargin: root.compact ? Tokens.spaceXs : Tokens.spaceSm }
            SettingRow {
                objectName: "awake"
                label: qsTr("Keep awake")
                description: DesktopControls.caffeineError || (inhibit.error ? qsTr("Idle inhibition is unavailable.")
                    : DesktopControls.caffeineActive && DesktopControls.caffeineRemainingSeconds > 0
                        ? qsTr("Automatic locking paused for %1 more minutes.").arg(Math.ceil(DesktopControls.caffeineRemainingSeconds / 60))
                    : DesktopControls.caffeineRequested && !DesktopControls.caffeineActive ? qsTr("Requesting inhibitor…")
                    : qsTr("Temporarily prevent idle dimming, automatic locking and sleep."))
                detail: SettingsToggle {
                    Accessible.name: qsTr("Keep awake")
                    enabled: !!inhibit.value
                    checked: DesktopControls.caffeineActive
                    onToggled: DesktopControls.toggleCaffeine()
                }
            }
            SettingRow {
                objectName: "lock-idle"
                stacked: width < 640
                label: qsTr("Lock and idle")
                description: qsTr("Inspect the active configuration files.")
                detail: RowLayout {
                    Repeater {
                        model: [{ label: qsTr("Lock configuration"), file: "hyprlock.conf" },
                            { label: qsTr("Idle configuration"), file: "hypridle.conf" }]
                        delegate: SettingsActionButton {
                            id: configButton
                            required property var modelData
                            text: modelData.label
                            enabled: sourceFile.loaded
                            FileView {
                                id: sourceFile
                                path: root.configHome + "/hypr/" + configButton.modelData.file
                                printErrors: false
                            }
                            onClicked: Quickshell.execDetached(["xdg-open", sourceFile.path])
                        }
                    }
                }
            }
        }
    }

    Component {
        id: keyboardPage
        ColumnLayout {
            spacing: 12

            ReadCommand { id: input; argv: ["hyprctl", "-j", "devices"] }
            ReadCommand {
                id: binds
                argv: ["hyprctl", "-j", "binds"]
            }

            SettingRow {
                objectName: "keyboard-layout"
                stacked: true
                label: qsTr("Keyboards")
                description: input.error || (input.running ? qsTr("Reading keyboard devices…")
                    : qsTr("Active layout for each detected keyboard."))
                detail: ColumnLayout {
                    id: keyboards
                    readonly property var devices: Array.isArray(input.value?.keyboards)
                        ? Array.from(input.value.keyboards).filter(item => typeof item?.name === "string")
                            .sort((a, b) => Number(!!b.main) - Number(!!a.main)) : []
                    spacing: 6
                    RowLayout {
                        Layout.fillWidth: true
                        SettingsField {
                            id: keyboardFilter
                            search: true
                            Layout.fillWidth: true
                            placeholderText: qsTr("Filter by name or layout")
                            Accessible.name: placeholderText
                        }
                        SettingsActionButton {
                            text: qsTr("Refresh")
                            enabled: !input.running
                            onClicked: input.refresh()
                        }
                    }
                    ListView {
                        id: keyboardList
                        Layout.fillWidth: true
                        Layout.preferredHeight: Math.min(count, 5) * 55
                        visible: count > 0
                        clip: true
                        model: keyboards.devices.filter(item => Registry.normalize(item.name + " " + (item.active_keymap || ""))
                            .includes(Registry.normalize(keyboardFilter.text)))
                        ScrollBar.vertical: ScrollBar {}
                        delegate: RowLayout {
                            id: keyboard
                            required property var modelData
                            width: ListView.view.width - 10
                            height: 55
                            ColumnLayout {
                                Layout.fillWidth: true
                                spacing: 2
                                Label {
                                    Layout.fillWidth: true
                                    text: keyboard.modelData.name
                                    elide: Text.ElideRight
                                    font.weight: Font.DemiBold
                                }
                                Label {
                                    Layout.fillWidth: true
                                    text: keyboard.modelData.active_keymap || keyboard.modelData.layout || qsTr("Unknown layout")
                                    elide: Text.ElideRight
                                    color: Registry.readable(Tokens.text_secondary, root.card, 4.5)
                                }
                            }
                            Label { visible: !!keyboard.modelData.main; text: qsTr("Primary") }
                        }
                    }
                    Label {
                        Layout.fillWidth: true
                        visible: keyboardList.count === 0 && !input.running && !input.error
                        text: keyboardFilter.text ? qsTr("No matching keyboards.") : qsTr("No keyboard devices reported.")
                        wrapMode: Text.Wrap
                    }
                }
            }
            SettingRow {
                objectName: "shortcuts"
                stacked: true
                label: qsTr("Keyboard shortcuts")
                description: binds.error || (binds.running ? qsTr("Reading shortcut bindings…") : qsTr("Active compositor bindings"))
                detail: ColumnLayout {
                    RowLayout {
                        Layout.fillWidth: true
                        SettingsField {
                            id: keyFilter
                            search: true
                            Layout.fillWidth: true
                            placeholderText: qsTr("Filter shortcuts")
                            Accessible.name: placeholderText
                        }
                        SettingsActionButton {
                            text: qsTr("Refresh shortcuts")
                            enabled: !binds.running
                            onClicked: binds.refresh()
                        }
                    }
                    ListView {
                        id: shortcutList
                        Layout.fillWidth: true
                        Layout.preferredHeight: Math.min(count, 7) * 38
                        visible: count > 0
                        clip: true
                        model: Array.isArray(binds.value) ? binds.value.map(binding => {
                            if (!binding || !Number.isInteger(binding.modmask) || typeof binding.dispatcher !== "string")
                                return null;
                            const keys = ["Shift", "Caps Lock", "Ctrl", "Alt", "Mod2", "Mod3", "Super", "Mod5"]
                                .filter((_, i) => binding.modmask & (1 << i));
                            const key = typeof binding.key === "string" && binding.key ? binding.key
                                : Number.isInteger(binding.keycode) && binding.keycode >= 10 && binding.keycode <= 19
                                    ? String((binding.keycode - 9) % 10) + " (code:" + binding.keycode + ")"
                                    : Number.isInteger(binding.keycode) && binding.keycode > 0 ? "code:" + binding.keycode : "";
                            if (!key) return null;
                            const title = typeof binding.description === "string" && binding.description
                                ? binding.description.slice(0, 160) : binding.dispatcher.slice(0, 100);
                            const combination = keys.concat(key).join("+");
                            return Registry.normalize(combination + " " + title).includes(Registry.normalize(keyFilter.text))
                                ? { combination, title } : null;
                        }).filter(Boolean) : []
                        ScrollBar.vertical: ScrollBar {}
                        delegate: RowLayout {
                            id: shortcut
                            required property var modelData
                            width: ListView.view.width - 10
                            height: 38
                            Label {
                                Layout.fillWidth: true
                                text: shortcut.modelData.title
                                textFormat: Text.PlainText
                                elide: Text.ElideRight
                                HoverHandler { id: titleHover }
                                ToolTip.visible: truncated && titleHover.hovered
                                ToolTip.text: text
                                ToolTip.delay: 400
                            }
                            Label {
                                Layout.maximumWidth: shortcut.width * 0.56
                                text: shortcut.modelData.combination
                                textFormat: Text.PlainText
                                elide: Text.ElideMiddle
                                HoverHandler { id: chordHover }
                                ToolTip.visible: truncated && chordHover.hovered
                                ToolTip.text: text
                                ToolTip.delay: 400
                                font.family: "Iosevka Nerd Font Mono"
                                leftPadding: 8
                                rightPadding: 8
                                topPadding: 4
                                bottomPadding: 4
                                color: Registry.readable(Tokens.text_primary, Tokens.surface, 4.5)
                                background: Rectangle { color: Tokens.surface; radius: 6; border.color: root.rule }
                            }
                        }
                    }
                    Label {
                        visible: shortcutList.count === 0 && !binds.error && !binds.running
                        Layout.fillWidth: true
                        wrapMode: Text.Wrap
                        text: keyFilter.text ? qsTr("No matching shortcuts.") : qsTr("No compositor shortcuts reported.")
                    }
                }
            }
        }
    }

    Component {
        id: maintenance
        ColumnLayout {
            id: maintenancePage
            spacing: 12
            property string copyStatus: ""
            readonly property var actions: [
                { id: "regenerate-theme", label: qsTr("Refresh wallpaper accent"),
                    summary: qsTr("Rebuild colors from the current wallpaper and color mode.") },
                { id: "reload-compositor", label: qsTr("Reload Hyprland"),
                    summary: qsTr("Re-read the current compositor configuration.") },
                { id: "reload-shell", label: qsTr("Reload Rice Shell"),
                    summary: qsTr("Reload the shell after queued theme operations finish.") }
            ]
            function copyDiagnostics(): void {
                const details = [
                    runtime.value || qsTr("Quickshell version unavailable"),
                    typeof compositor.value?.version === "string" ? "Hyprland " + compositor.value.version.slice(0, 64)
                        : qsTr("Hyprland version unavailable"),
                    qsTr("Outputs: %1").arg(Hyprland.monitors.values.length),
                    Audio.ready ? qsTr("Audio connected") : qsTr("Audio unavailable"),
                    Tokens.isValid ? qsTr("Theme state valid") : qsTr("Theme state unavailable"),
                    DesktopControls.brightnessAvailable ? qsTr("Backlight available") : qsTr("Backlight unconfirmed")
                ];
                clipboard.command = ["wl-copy", "--", details.join("\n")];
                clipboard.running = true;
            }
            Process {
                id: clipboard
                onExited: code => maintenancePage.copyStatus = code === 0 ? qsTr("Diagnostics copied.")
                    : qsTr("Clipboard is unavailable.")
            }
            ReadCommand { id: compositor; argv: ["hyprctl", "-j", "version"] }
            ReadCommand { id: runtime; argv: ["quickshell", "--version"]; jsonResponse: false }
            FileView { id: maintenanceGenerator; path: ThemeCommandQueue.themeScript; printErrors: false }
            property FileDialogs.FileDialog importFile: FileDialogs.FileDialog {
                id: importPreferences
                title: qsTr("Choose a Rice Settings preferences file")
                nameFilters: [qsTr("JSON files (*.json)")]
                onAccepted: root.preferences?.inspect(selectedFile.toString())
            }
            property FileDialogs.FileDialog exportFile: FileDialogs.FileDialog {
                id: exportPreferences
                title: qsTr("Save a preferences copy")
                fileMode: FileDialogs.FileDialog.SaveFile
                defaultSuffix: "json"
                nameFilters: [qsTr("JSON files (*.json)")]
                options: FileDialogs.FileDialog.DontConfirmOverwrite
                onAccepted: root.preferences?.exportCopy(selectedFile.toString())
            }
            Binding {
                target: root.shellPresentation
                property: "settingsPickerOpen"
                when: !!root.shellPresentation
                value: importPreferences.visible || exportPreferences.visible
            }
            property SettingsDialog importReview: SettingsDialog {
                id: reviewPreferences
                bodyHeight: Math.min(Math.ceil(reviewRows.implicitHeight), parent
                    ? Math.max(0, parent.height - topPadding - bottomPadding
                        - (header?.visible ? header.implicitHeight : 0)
                        - (footer?.visible ? footer.implicitHeight : 0) - 2 * Tokens.spaceLg)
                    : 350)
                title: qsTr("Review imported preferences")
                standardButtons: Dialog.Apply | Dialog.Cancel
                contentItem: ScrollView {
                    id: reviewScroll
                    objectName: "settings-import-review"
                    clip: true
                    contentWidth: availableWidth
                    contentHeight: reviewRows.implicitHeight
                    ScrollBar.horizontal.policy: ScrollBar.AlwaysOff
                    ColumnLayout {
                        id: reviewRows
                        width: Math.max(0, reviewScroll.availableWidth - reviewScroll.effectiveScrollBarWidth)
                        spacing: Tokens.spaceSm
                        Label {
                            Layout.fillWidth: true
                            wrapMode: Text.Wrap
                            text: qsTr("These values replace the saved Rice preferences. Missing values use their defaults.")
                        }
                        Repeater {
                            model: [
                                { key: "reduceMotion", name: qsTr("Reduce motion") },
                                { key: "compactRows", name: qsTr("Compact layout") },
                                { key: "automaticSessionRestore", name: qsTr("Automatic session restore") },
                                { key: "liveActivities", name: qsTr("Live Activities") },
                                { key: "showFocusActivity", name: qsTr("Focus timer") },
                                { key: "showExternalActivities", name: qsTr("Tracked tasks") },
                                { key: "adaptivePresentation", name: qsTr("Adaptive presentation") },
                                { key: "autoDndWhileFocusing", name: qsTr("DND during Focus Timer") },
                                { key: "autoDndWhileFullscreen", name: qsTr("DND during fullscreen") },
                                { key: "showMediaQueue", name: qsTr("Play queue") },
                                { key: "showDock", name: qsTr("Dock") },
                                { key: "showDesktopWidgets", name: qsTr("Desktop widgets") },
                                { key: "widgetPlacements", name: qsTr("Widget positions") },
                                { key: "dashboardLayout", name: qsTr("Home layout") },
                                { key: "notificationMutes", name: qsTr("Muted apps") },
                                { key: "showTray", name: qsTr("System tray") },
                                { key: "showConnectivity", name: qsTr("Connection status") },
                                { key: "showBattery", name: qsTr("Battery indicator") },
                                { key: "showClockSeconds", name: qsTr("Clock seconds") },
                                { key: "islandShelf", name: qsTr("Island shelf") },
                                { key: "idleIslandAutoHide", name: qsTr("Hide idle Island") },
                                { key: "showMediaPreview", name: qsTr("Media preview") },
                                { key: "volumeOsd", name: qsTr("Volume feedback") },
                                { key: "brightnessOsd", name: qsTr("Brightness feedback") },
                                { key: "microphoneOsd", name: qsTr("Microphone feedback") },
                                { key: "dashboardTab", name: qsTr("Control Center opening tab") }
                            ]
                            delegate: Label {
                                required property var modelData
                                function formatPreference(value): string {
                                    if (modelData.key === "widgetPlacements")
                                        return value?.map(r => qsTr("%1 on %2 (%3, %4) %5 × %6").arg(r.kind)
                                            .arg(r.output || qsTr("primary")).arg(r.x).arg(r.y).arg(r.width).arg(r.height))
                                            .join(", ") || qsTr("Default");
                                    if (modelData.key === "dashboardLayout" && value) {
                                        const labels = (ids, hidden) => ids.map(id => hidden.includes(id)
                                            ? qsTr("%1 (hidden)").arg(id) : id).join(", ");
                                        return qsTr("%1 • Cards %2 • Controls %3").arg(value.homePreset)
                                            .arg(labels(value.cardOrder, value.hiddenCards))
                                            .arg(labels(value.controlOrder, value.hiddenControls));
                                    }
                                    if (modelData.key === "notificationMutes")
                                        return Object.keys(value ?? {}).sort().join(", ") || qsTr("None");
                                    if (modelData.key !== "dashboardTab") return value ? qsTr("on") : qsTr("off");
                                    return ({ Home: qsTr("Home"), Notifications: qsTr("Alerts"), System: qsTr("System"),
                                        Power: qsTr("Power"), Config: qsTr("Config") })[value] ?? qsTr("Home");
                                }
                                readonly property string current: formatPreference(root.preferences?.values?.[modelData.key])
                                readonly property string imported: formatPreference(root.preferences?.importPreview?.values?.[modelData.key])
                                Layout.fillWidth: true
                                wrapMode: Text.Wrap
                                textFormat: Text.PlainText
                                text: current === imported ? qsTr("%1 stays %2").arg(modelData.name)
                                    .arg(current)
                                    : qsTr("%1 changes from %2 to %3").arg(modelData.name)
                                        .arg(current).arg(imported)
                            }
                        }
                    }
                }
                onApplied: {
                    root.preferences?.confirmImport();
                    close();
                }
                onRejected: if (root.preferences) root.preferences.importPreview = null
            }
            Connections {
                target: root.preferences
                function onImportPreviewChanged(): void {
                    if (root.preferences?.importPreview) reviewPreferences.open();
                    else if (reviewPreferences.visible) reviewPreferences.close();
                }
            }
            property SettingsDialog preferencesRecovery: SettingsDialog {
                id: recoverPreferences
                title: qsTr("Restore previous preferences?")
                standardButtons: Dialog.Ok | Dialog.Cancel
                contentItem: Label {
                    text: qsTr("Restore the previous saved preferences for layout, appearance, desktop shell, and notifications.")
                    wrapMode: Text.Wrap
                }
                onAccepted: root.preferences?.restore()
            }
            property SettingsDialog confirmation: SettingsDialog {
                id: confirmOperation
                property var operation: null
                title: operation?.label || ""
                standardButtons: Dialog.Ok | Dialog.Cancel
                contentItem: Label {
                    text: confirmOperation.operation?.summary || ""
                    wrapMode: Text.Wrap
                }
                onAccepted: {
                    switch (operation?.id) {
                    case "regenerate-theme": ThemeCommandQueue.regenerateTheme(); break;
                    case "reload-compositor": ThemeCommandQueue.reloadHyprland(); break;
                    case "reload-shell": ThemeCommandQueue.requestShellReload(); break;
                    }
                }
            }
            SettingsSectionTitle { text: qsTr("System status") }
            SettingRow {
                objectName: "diagnostics"
                stacked: true
                label: qsTr("Diagnostics")
                description: qsTr("Rice Shell instance %1").arg(Quickshell.instanceId)
                detail: ColumnLayout {
                    Label {
                        Layout.fillWidth: true
                        wrapMode: Text.Wrap
                        text: runtime.value || runtime.error || qsTr("Reading Quickshell version…")
                    }
                    Label {
                        text: compositor.value && typeof compositor.value.version === "string"
                            ? qsTr("Hyprland %1").arg(compositor.value.version.slice(0, 64))
                            : compositor.error || qsTr("Reading compositor version…")
                    }
                    Label { text: Audio.ready ? qsTr("Audio service connected") : qsTr("Audio service unavailable") }
                    Label { text: Tokens.isValid ? qsTr("Theme state valid") : qsTr("Theme state unavailable") }
                    Label { text: DesktopControls.brightnessAvailable ? qsTr("Backlight available") : qsTr("No confirmed backlight") }
                    RowLayout {
                        SettingsActionButton {
                            text: qsTr("Copy diagnostics")
                            enabled: !clipboard.running
                            onClicked: maintenancePage.copyDiagnostics()
                        }
                        SettingsActionButton {
                            text: qsTr("Recheck")
                            enabled: !runtime.running && !compositor.running
                            onClicked: {
                                runtime.refresh();
                                compositor.refresh();
                                DesktopControls.refreshBrightness(false);
                                maintenancePage.copyStatus = "";
                            }
                        }
                    }
                    Label {
                        visible: text.length > 0
                        text: maintenancePage.copyStatus
                    }
                }
            }
            SettingsSectionTitle { text: qsTr("Preferences & backups"); Layout.topMargin: root.compact ? Tokens.spaceXs : Tokens.spaceSm }
            SettingRow {
                objectName: "settings-preferences"
                label: qsTr("Settings preferences")
                description: qsTr("Restore the previous saved preferences for layout, appearance, desktop shell, and notifications.")
                detail: RowLayout {
                    SettingsActionButton {
                        text: qsTr("Re-read")
                        enabled: !!root.preferences && !root.preferences.busy
                        onClicked: root.preferences.refresh()
                    }
                    SettingsActionButton {
                        text: qsTr("Restore…")
                        enabled: !!root.preferences?.recoverable && !root.preferences.busy
                        onClicked: recoverPreferences.open()
                    }
                }
            }
            SettingRow {
                objectName: "preference-copies"
                stacked: width < 610 && !!root.preferences?.importPreview
                label: qsTr("Import and export preferences")
                description: qsTr("Save layout and animation options to JSON, or preview changes from a saved copy.")
                detail: RowLayout {
                    SettingsActionButton {
                        text: qsTr("Import…")
                        enabled: !!root.preferences?.editable
                        pending: !!root.preferences?.busy
                        onClicked: importPreferences.open()
                    }
                    SettingsActionButton {
                        text: qsTr("Export…")
                        enabled: !!root.preferences?.writable
                        onClicked: exportPreferences.open()
                    }
                    SettingsActionButton {
                        visible: !!root.preferences?.importPreview
                        text: qsTr("Review")
                        onClicked: reviewPreferences.open()
                    }
                }
            }
            SettingsSectionTitle { text: qsTr("Maintenance actions"); Layout.topMargin: root.compact ? Tokens.spaceXs : Tokens.spaceSm }
            Repeater {
                model: maintenancePage.actions
                delegate: SettingRow {
                    id: operationRow
                    required property var modelData
                    objectName: modelData.id
                    label: modelData.label
                    description: modelData.summary
                    detail: SettingsActionButton {
                        text: operationRow.label + qsTr("…")
                        Accessible.name: operationRow.label
                        enabled: modelData.id !== "regenerate-theme" || maintenanceGenerator.loaded
                        onClicked: {
                            confirmOperation.operation = operationRow.modelData;
                            confirmOperation.open();
                        }
                    }
                }
            }
            Label {
                Layout.fillWidth: true
                wrapMode: Text.Wrap
                visible: text.length > 0
                text: ThemeCommandQueue.running ? qsTr("Applying changes…") : ThemeCommandQueue.result
            }
        }
    }

    component SettingRow: FocusScope {
        id: row
        required property string label
        property string description
        property Item detail
        property bool stacked: false
        property bool showHeading: true
        property bool grouped: false
        property bool showDivider: false
        readonly property bool rowFocused: row.activeFocus && row.Window.window?.activeFocusItem === row && !root.preferences?.busy
        readonly property bool sideBySide: !stacked && !!detail && width >= 470
        Layout.fillWidth: true
        implicitHeight: grouped
            ? Math.max(root.compact ? 46 : 55, body.implicitHeight + (root.compact ? 10 : 14))
            : Math.max(root.compact ? 58 : 68, body.implicitHeight + (root.compact ? 20 : 28))
        Accessible.role: Accessible.Grouping
        Accessible.name: label
        Accessible.description: description

        Rectangle {
            anchors.fill: parent
            color: row.grouped ? "transparent" : root.card
            radius: Tokens.cardRadius
            visible: !row.grouped || row.rowFocused
            border.width: row.rowFocused ? 2 : 1
            border.color: row.rowFocused ? Registry.readable(Tokens.focus_ring, root.card, 3) : root.rule
        }
        Rectangle {
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.leftMargin: Tokens.spaceLg
            anchors.rightMargin: Tokens.spaceLg
            height: 1
            visible: row.showDivider && !row.rowFocused
            color: root.rule
        }
        GridLayout {
            id: body
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            anchors.leftMargin: Tokens.spaceLg
            anchors.rightMargin: Tokens.spaceLg
            columns: row.sideBySide ? 2 : 1
            rowSpacing: root.compact ? Tokens.spaceSm : Tokens.spaceMd
            columnSpacing: Tokens.spaceXl
            ColumnLayout {
                visible: row.showHeading
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                spacing: 4
                Label {
                    Layout.fillWidth: true
                    text: row.label
                    textFormat: Text.PlainText
                    wrapMode: Text.Wrap
                    font.pixelSize: Tokens.textSection
                    font.weight: Font.DemiBold
                    color: Registry.readable(Tokens.text_primary, root.card, 4.5)
                }
                Label {
                    Layout.fillWidth: true
                    visible: text.length > 0
                    text: row.description
                    textFormat: Text.PlainText
                    wrapMode: Text.Wrap
                    font.pixelSize: Tokens.textBody
                    color: Registry.readable(Tokens.text_secondary, root.card, 4.5)
                }
            }
            Item {
                visible: !!row.detail
                Layout.fillWidth: !row.sideBySide
                Layout.minimumWidth: 0
                Layout.preferredWidth: row.sideBySide && row.detail
                    ? Math.min(body.width * 0.54, row.detail.implicitWidth) : -1
                implicitHeight: row.detail ? row.detail.implicitHeight : 0
                onWidthChanged: if (row.detail) row.detail.width = width
                Component.onCompleted: if (row.detail) {
                    row.detail.parent = this;
                    row.detail.width = width;
                }
            }
        }
    }

    component DeviceChooser: SettingsComboBox {
        id: chooser
        required property bool output
        objectName: output ? "output-device-picker" : "input-device-picker"
        readonly property var selected: output ? Audio.sink : Audio.source
        implicitWidth: 280
        enabled: count > 0 && !Audio.pendingDevice && !Audio.changeBusy
        model: Array.from(Audio.devices).filter(device => !!device.isSink === output)
            .map(device => ({ device: device, label: device.description || device.name }))
        textRole: "label"
        currentIndex: model.findIndex(entry => entry.device === selected)
        displayText: currentIndex < 0 ? qsTr("No default device")
            : model[currentIndex].label
        Accessible.name: output ? qsTr("Output device") : qsTr("Input device")
        onActivated: Audio.selectDevice(model[index].device)
    }

    component ValueControl: RowLayout {
        id: valueControl
        required property string controlName
        required property bool available
        required property int observed
        property var identity
        property bool busy: false
        property int minimum: 0
        property int maximum: 100
        property int tolerance: 0
        property int draft: -1
        property int pending: -1
        property string message: ""
        property var targetIdentity

        signal commit(int amount)

        function acknowledge(success: bool): void {
            if (pending < 0) return;
            pending = -1;
            timeout.stop();
            message = success ? "" : qsTr("Change could not be confirmed.");
        }

        function submit(): void {
            if (draft < 0) return;
            const amount = draft;
            draft = -1;
            if (!available || busy || targetIdentity !== identity) return;
            if (Math.abs(observed - amount) <= tolerance) return;
            pending = amount;
            message = "";
            timeout.restart();
            commit(amount);
        }

        function stage(amount: int): void {
            if (draft < 0) targetIdentity = identity;
            draft = Math.max(minimum, Math.min(maximum, amount));
        }

        onIdentityChanged: {
            draft = -1;
            acknowledge(false);
        }
        onObservedChanged: if (pending >= 0 && Math.abs(observed - pending) <= tolerance) acknowledge(true)

        Timer { id: keyboardCommit; interval: 180; onTriggered: valueControl.submit() }
        Timer { id: timeout; interval: 2500; onTriggered: valueControl.acknowledge(false) }

        SettingsSlider {
            Layout.fillWidth: true
            Layout.preferredHeight: 44
            from: valueControl.minimum
            to: valueControl.maximum
            stepSize: 1
            enabled: valueControl.available && !valueControl.busy && valueControl.pending < 0
            value: valueControl.draft >= 0 ? valueControl.draft
                : valueControl.pending >= 0 ? valueControl.pending : valueControl.observed
            Accessible.name: valueControl.controlName
            onMoved: valueControl.stage(Math.round(value))
            Keys.onPressed: event => {
                const current = Math.round(value);
                let next;
                switch (event.key) {
                case Qt.Key_Up: next = current + 1; break;
                case Qt.Key_Down: next = current - 1; break;
                case Qt.Key_Left: next = current + (mirrored ? 1 : -1); break;
                case Qt.Key_Right: next = current + (mirrored ? -1 : 1); break;
                case Qt.Key_Home: next = valueControl.minimum; break;
                case Qt.Key_End: next = valueControl.maximum; break;
                default: return;
                }
                event.accepted = true;
                valueControl.stage(next);
                keyboardCommit.restart();
            }
            onPressedChanged: {
                if (pressed) keyboardCommit.stop();
                else valueControl.submit();
            }
        }
        Label {
            Layout.maximumWidth: 112
            elide: Text.ElideRight
            text: !valueControl.available ? qsTr("Unavailable")
                : valueControl.pending >= 0 ? qsTr("Applying…")
                : valueControl.message || qsTr("%1%").arg(valueControl.draft >= 0 ? valueControl.draft : valueControl.observed)
        }
    }

    component ReadCommand: Process {
        id: commandReader
        required property list<string> argv
        property bool jsonResponse: true
        property int textLimit: 150
        property var value: null
        property string error: ""
        property string buffer: ""
        command: argv
        running: true

        function refresh(): void {
            if (running) return;
            value = null;
            buffer = "";
            error = "";
            running = true;
        }

        property Timer deadline: Timer {
            running: commandReader.running
            interval: 1800
            onTriggered: {
                commandReader.error = qsTr("Request timed out.");
                commandReader.running = false;
            }
        }

        stdout: SplitParser {
            onRead: line => {
                if (commandReader.buffer.length + line.length > 262144) {
                    commandReader.error = qsTr("Response is too large.");
                    commandReader.running = false;
                } else {
                    commandReader.buffer += line + "\n";
                }
            }
        }
        onExited: code => {
            if (error) return;
            try {
                if (code !== 0) throw Error();
                const parsed = jsonResponse ? JSON.parse(buffer) : buffer.trim().slice(0, textLimit);
                if (!parsed || (jsonResponse && typeof parsed !== "object")) throw Error();
                value = parsed;
            } catch (exception) {
                error = qsTr("Diagnostic data is unavailable.");
            }
            buffer = "";
        }
        function reportMissing(): void {
            if (!running && !value && !error) error = qsTr("Diagnostic tool is unavailable.");
        }
        onRunningChanged: if (!running) Qt.callLater(commandReader.reportMissing)
    }
}
