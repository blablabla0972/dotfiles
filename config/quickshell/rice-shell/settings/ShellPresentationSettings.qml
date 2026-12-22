pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import "../services"
import "../theme"
import "Registry.js" as Registry

Rectangle {
    id: root
    required property string section
    required property ShellPresentation presentation
    property bool compact: false
    readonly property var options: ({
        "desktop-tools": [
            ["showMediaQueue", qsTr("Play queue"), qsTr("Show the queue on Home when the current player provides a track list.")],
            ["showDock", qsTr("Dock"), qsTr("Show favorites and running apps at the bottom of the screen.")],
            ["showDesktopWidgets", qsTr("Desktop widgets"), qsTr("Show a clock, monthly calendar and Focus timer behind windows.")]
        ],
        "top-bar": [
            ["showTray", qsTr("System tray"), qsTr("Show background app icons in the bar.")],
            ["showConnectivity", qsTr("Connection status"), qsTr("Show online or offline status and quick access to Wi-Fi.")],
            ["showBattery", qsTr("Battery indicator"), qsTr("Show battery charge on outputs with a system battery.")],
            ["showClockSeconds", qsTr("Clock seconds"), qsTr("Show seconds beside hours and minutes.")]
        ],
        "dynamic-island": [
            ["islandShelf", qsTr("Island shelf"), qsTr("Hover to preview activities. Right-click or drop local files for the tray. Turn off to use the classic layout.")],
            ["idleIslandAutoHide", qsTr("Hide idle Island"), qsTr("Leave a small handle at the top. Hover to reveal, or right-click for File Tray.")],
            ["showMediaPreview", qsTr("Media preview"), qsTr("Show the current track and artwork when media is available.")],
            ["liveActivities", qsTr("Live Activities"), qsTr("Show activities in the Island. Recording and privacy indicators stay in the bar.")],
            ["showFocusActivity", qsTr("Focus timer"), qsTr("Show the focus countdown and timer controls in the Island.")],
            ["showExternalActivities", qsTr("Tracked tasks"), qsTr("Show progress shared by local apps and scripts.")]
        ],
        "osd": [
            ["volumeOsd", qsTr("Volume"), qsTr("Show feedback when output volume or mute changes.")],
            ["brightnessOsd", qsTr("Brightness"), qsTr("Show feedback when a brightness shortcut changes the backlight.")],
            ["microphoneOsd", qsTr("Microphone"), qsTr("Show feedback when the microphone is muted or unmuted.")]
        ]
    })[section] || []
    readonly property color ink: Registry.readable(Tokens.text_primary, Tokens.cardFill, 4.5)
    readonly property color muted: Registry.readable(Tokens.text_secondary, Tokens.cardFill, 4.5)
    readonly property int verticalPadding: compact ? Tokens.spaceSm : Tokens.spaceMd
    implicitHeight: content.implicitHeight + 2 * verticalPadding
    radius: Tokens.cardRadius
    color: Tokens.cardFill
    border.width: activeFocus ? 2 : 1
    border.color: activeFocus ? Registry.readable(Tokens.focus_ring, color, 3) : Tokens.panelLine

    ColumnLayout {
        id: content
        anchors.fill: parent
        anchors.topMargin: root.verticalPadding
        anchors.bottomMargin: root.verticalPadding
        anchors.leftMargin: Tokens.spaceLg
        anchors.rightMargin: Tokens.spaceLg
        spacing: root.compact ? Tokens.spaceXs : Tokens.spaceSm

        Repeater {
            model: root.options
            delegate: ColumnLayout {
                id: option
                required property int index
                required property var modelData
                Layout.fillWidth: true
                spacing: content.spacing
                Rectangle {
                    visible: option.index > 0
                    Layout.fillWidth: true
                    implicitHeight: 1
                    color: Tokens.panelLine
                }
                RowLayout {
                    Layout.fillWidth: true
                    Layout.minimumHeight: root.compact ? Tokens.rowHeight : Tokens.rowHeight + Tokens.spaceSm
                    spacing: Tokens.spaceLg
                    ColumnLayout {
                        Layout.fillWidth: true
                        Layout.minimumWidth: 0
                        spacing: Tokens.spaceXs
                        Label {
                            Layout.fillWidth: true
                            text: option.modelData[1]
                            color: root.ink
                            font.weight: Font.DemiBold
                            wrapMode: Text.Wrap
                        }
                        Label {
                            Layout.fillWidth: true
                            text: option.modelData[2]
                            font.pixelSize: Tokens.textBody
                            color: root.muted
                            wrapMode: Text.Wrap
                        }
                    }
                    SettingsToggle {
                        objectName: "shell-" + option.modelData[0]
                        pending: !!root.presentation?.preferences?.busy
                        Accessible.name: option.modelData[1]
                        enabled: !!root.presentation?.preferences?.editable
                        checked: (root.presentation?.preferences?.draft?.[option.modelData[0]]
                            ?? root.presentation?.preferences?.values?.[option.modelData[0]]
                            ?? root.presentation?.[option.modelData[0]]) === true
                        onToggled: root.presentation.preferences.propose(option.modelData[0], checked)
                    }
                }
            }
        }
        SettingsActionButton {
            objectName: "shell-editDesktopWidgets"
            pending: !!root.presentation?.preferences?.busy
            visible: root.section === "desktop-tools" && !!root.presentation?.showDesktopWidgets
            enabled: !!root.presentation?.preferences?.editable
            text: qsTr("Arrange desktop widgets")
            onClicked: root.presentation.editDesktopWidgets(root.Window.window?.screen)
        }
    }
}
