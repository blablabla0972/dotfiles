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
        "top-bar": [
            ["showTray", qsTr("System tray"), qsTr("Show background app icons in the bar.")],
            ["showConnectivity", qsTr("Connection status"), qsTr("Show online or offline status and quick access to Wi-Fi.")],
            ["showBattery", qsTr("Battery indicator"), qsTr("Show battery charge on outputs with a system battery.")],
            ["showClockSeconds", qsTr("Clock seconds"), qsTr("Show seconds beside hours and minutes.")]
        ],
        "dynamic-island": [
            ["showMediaPreview", qsTr("Media preview"), qsTr("Show the current track and artwork when media is available.")],
            ["liveActivities", qsTr("Live Activities"), qsTr("Show activities in the Island. Recording and privacy indicators stay in the bar."), true],
            ["showFocusActivity", qsTr("Focus timer"), qsTr("Show the focus countdown and timer controls in the Island."), true],
            ["showExternalActivities", qsTr("Tracked tasks"), qsTr("Show progress shared by local apps and scripts."), true]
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
    border.color: Tokens.panelLine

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
            delegate: RowLayout {
                id: option
                required property var modelData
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
                        color: root.muted
                        wrapMode: Text.Wrap
                    }
                }
                SettingsToggle {
                    objectName: "shell-" + option.modelData[0]
                    Accessible.name: option.modelData[1]
                    enabled: option.modelData[3] ? !!root.presentation?.preferences?.writable : !!root.presentation
                    checked: root.presentation?.[option.modelData[0]] === true
                    onToggled: {
                        if (option.modelData[3]) root.presentation.preferences.propose(option.modelData[0], checked);
                        else root.presentation[option.modelData[0]] = checked;
                    }
                }
            }
        }
    }
}
