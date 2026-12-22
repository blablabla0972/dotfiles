pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import "../theme"
import "IslandState.js" as IslandState

Rectangle {
    id: rail

    required property bool active
    required property bool reduceMotion
    required property real maxWidth
    required property string selectedKey
    required property var choices
    required property bool trayEnabled
    required property int trayCount
    required property bool captures
    readonly property bool containsPointer: interactive && hover.hovered
    readonly property bool interactive: active && opacity > 0.85
    signal chosen(string key)

    objectName: "islandNavigation"
    width: Math.min(maxWidth, actions.implicitWidth + 12)
    height: 38
    radius: height / 2
    color: Qt.alpha(Tokens.surface_low, 0.96)
    border.color: Tokens.panelLine
    visible: opacity > 0
    enabled: interactive
    opacity: active ? 1 : 0
    Behavior on opacity {
        enabled: !rail.reduceMotion
        NumberAnimation { duration: Tokens.fastMotion; easing.type: Easing.OutCubic }
    }
    HoverHandler { id: hover; margin: 7 }

    component ShortcutButton: IslandButton {
        required property string key
        objectName: "islandTab-" + key
        Layout.preferredWidth: 32
        Layout.minimumWidth: 22
        Layout.preferredHeight: 30
        highlighted: rail.selectedKey === key
        Accessible.role: Accessible.Button
        Accessible.description: highlighted ? qsTr("Selected") : ""
        property string pressedKey: ""
        onPressed: pressedKey = key
        onClicked: if (pressedKey === key) rail.chosen(key)
    }

    RowLayout {
        id: actions
        anchors.centerIn: parent
        width: Math.min(implicitWidth, rail.width - 10)
        spacing: 3

        Repeater {
            // A ticking activity updates its label without replacing the pressed control.
            model: Math.min(rail.choices.length, Math.max(1, Math.min(5, Math.floor(
                (rail.maxWidth - (rail.trayEnabled ? 64 : 0) - (rail.captures ? 35 : 0) - 52) / 35))))
            ShortcutButton {
                required property int index
                readonly property var choice: rail.choices[index]
                key: choice?.key ?? ""
                text: choice?.title ?? ""
                glyph: choice?.activity?.glyph || IslandState.activityGlyph(choice?.activity?.kind)
            }
        }
        Rectangle {
            visible: rail.choices.length > 0
            Layout.preferredWidth: 1
            Layout.preferredHeight: 15
            Layout.leftMargin: 3
            Layout.rightMargin: 3
            color: Qt.alpha(Tokens.text_primary, 0.18)
        }
        ShortcutButton {
            visible: rail.trayEnabled
            key: "tray"
            text: qsTr("File tray (%1)").arg(rail.trayCount)
            glyph: "󰉋"
            Layout.preferredWidth: rail.trayCount ? 57 : 32
            contentItem: RowLayout {
                spacing: 3
                Text {
                    Layout.alignment: Qt.AlignHCenter
                    text: "󰉋"
                    font.family: Tokens.iconFamily
                    font.pixelSize: 17
                    color: rail.selectedKey === "tray" ? Tokens.accent : Tokens.text_primary
                    Accessible.ignored: true
                }
                Text {
                    visible: rail.trayCount > 0
                    text: rail.trayCount
                    font.family: Tokens.fontFamily
                    font.pixelSize: Tokens.textSmall
                    font.weight: Font.DemiBold
                    color: Tokens.text_secondary
                    Accessible.ignored: true
                }
            }
        }
        ShortcutButton {
            visible: rail.captures
            key: "captures"
            text: qsTr("Capture results")
            glyph: "󰄀"
        }
        ShortcutButton {
            key: "dashboard"
            text: qsTr("Open Control Center")
            glyph: "󰕮"
        }
    }
}
