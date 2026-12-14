pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Templates as T
import "../../island" as Island

Rectangle {
    id: root

    required property var tabs
    required property string currentTab
    property bool showLabels: true
    property real exposedLeft: 0
    property real exposedWidth: width
    property bool reduceMotion: false
    signal requested(string tab)

    readonly property int selectedIndex: Math.max(0, tabs.findIndex(tab => tab.id === currentTab))
    readonly property real cellWidth: Math.max(0, (width - 8) / tabs.length)
    implicitHeight: 36
    radius: height / 2
    color: Tokens.trackFill
    border.width: 1
    border.color: Tokens.cardLine

    function stepTab(from: int, delta: int): void {
        const next = (from + delta + tabs.length) % tabs.length;
        tabRepeater.itemAt(next).forceActiveFocus(Qt.TabFocusReason);
        requested(tabs[next].id);
    }

    Island.IslandSpring {
        id: slide
        target: Qt.vector3d(root.selectedIndex, 0, 0)
        reduceMotion: root.reduceMotion
        openingFrequency: 32
        epsilon: 0.002
    }

    Rectangle {
        readonly property real compression: Math.min(6, Math.abs(slide.velocity.x) * 0.22)
        x: 4 + root.cellWidth * Math.max(0, Math.min(root.tabs.length - 1, slide.position.x)) + compression / 2
        y: 4
        width: Math.max(0, root.cellWidth - compression)
        height: root.height - 8
        radius: height / 2
        antialiasing: true
        border.width: 1
        border.color: Tokens.cardLine
        gradient: Gradient {
            GradientStop { position: 0; color: Tokens.segmentTop }
            GradientStop { position: 1; color: Tokens.segmentFill }
        }
    }

    Row {
        anchors.fill: parent
        anchors.margins: 4

        Repeater {
            id: tabRepeater
            model: root.tabs

            T.AbstractButton {
                id: tab
                required property var modelData
                required property int index
                readonly property bool selected: modelData.id === root.currentTab
                width: root.cellWidth
                height: root.height - 8
                text: modelData.name
                hoverEnabled: true
                focusPolicy: selected || activeFocus ? Qt.StrongFocus : Qt.ClickFocus
                Accessible.role: Accessible.PageTab
                Accessible.name: text
                Accessible.selected: selected
                onClicked: root.requested(modelData.id)
                Keys.onLeftPressed: root.stepTab(index, -1)
                Keys.onRightPressed: root.stepTab(index, 1)

                background: Rectangle {
                    radius: height / 2
                    color: tab.down ? Qt.alpha(Tokens.text_primary, 0.15)
                        : tab.hovered ? Qt.alpha(Tokens.text_primary, 0.075) : "transparent"
                    border.width: tab.visualFocus ? 2 : 0
                    border.color: Tokens.focus_ring
                    Behavior on color {
                        enabled: !root.reduceMotion
                        ColorAnimation { duration: Tokens.fastMotion }
                    }
                }

                contentItem: Item {
                    Row {
                        anchors.centerIn: parent
                        // Fade a label only when both edges fit inside the opening.
                        readonly property real labelLeft: 4 + tab.x + x - root.exposedLeft
                        opacity: Math.max(0, Math.min(1, Math.min(labelLeft, root.exposedWidth - labelLeft - width)
                            / Math.max(1, x)))
                        spacing: 7
                        Text {
                            text: tab.modelData.icon
                            font.family: Tokens.iconFamily
                            font.pixelSize: Tokens.textSection
                            color: tab.selected ? Tokens.text_primary : Tokens.text_secondary
                            Accessible.ignored: true
                        }
                        Text {
                            visible: root.showLabels
                            anchors.verticalCenter: parent.verticalCenter
                            text: tab.text
                            font.family: Tokens.fontFamily
                            font.pixelSize: Tokens.textSmall
                            font.weight: tab.selected ? Font.DemiBold : Font.Medium
                            color: tab.selected ? Tokens.text_primary : Tokens.text_secondary
                            Accessible.ignored: true
                        }
                    }
                }

                HoverHandler { cursorShape: Qt.PointingHandCursor }
            }
        }
    }
}
