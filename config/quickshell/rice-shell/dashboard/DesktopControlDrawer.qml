pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Basic as Basic
import QtQuick.Layouts
import "material"
import "../services"
import "../theme" as ShellTheme

FocusScope {
    id: root

    required property bool nightLight
    signal closeRequested()
    implicitHeight: drawerContent.implicitHeight + 2 * Tokens.spaceLg

    component TimeField: Basic.TextField {
        id: field
        implicitWidth: 86
        implicitHeight: 40
        padding: Tokens.spaceMd
        placeholderText: "HH:mm"
        maximumLength: 5
        inputMethodHints: Qt.ImhNoPredictiveText | Qt.ImhPreferNumbers
        selectByMouse: true
        font.family: Tokens.fontFamily
        font.pixelSize: 17
        font.features: ({ tnum: 1 })
        color: enabled ? Tokens.text_primary : Tokens.text_secondary
        placeholderTextColor: Tokens.text_secondary
        selectionColor: Tokens.accent
        selectedTextColor: Tokens.on_accent
        background: Rectangle {
            radius: Tokens.controlRadius
            color: field.hovered && field.enabled ? Tokens.surface_high : Tokens.cardFill
            border.color: field.activeFocus ? Tokens.focus_ring : Tokens.panelLine
            border.width: 1
        }
    }

    ShellTheme.GlassSurface {
        anchors.fill: parent
        radius: Tokens.panelRadius
        tint: Tokens.panelFill
        tintOpacity: 1
    }

    Flickable {
        id: scroll
        anchors.fill: parent
        anchors.margins: Tokens.spaceLg
        clip: true
        contentWidth: width
        contentHeight: drawerContent.implicitHeight
        flickableDirection: Flickable.VerticalFlick
        boundsBehavior: Flickable.StopAtBounds
        interactive: contentHeight > height
        ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }

        ColumnLayout {
            id: drawerContent
            width: scroll.width
            spacing: Tokens.spaceMd

            DrawerHeader {
                Layout.fillWidth: true
                title: root.nightLight ? qsTr("Night Light") : qsTr("Do Not Disturb")
                icon: root.nightLight ? "󰖔" : "󰂛"
                onCloseRequested: root.closeRequested()
            }

            ColumnLayout {
                Layout.fillWidth: true
                visible: root.nightLight
                spacing: Tokens.spaceXs

                QuickSettingSlider {
                    Layout.fillWidth: true
                    label: qsTr("Warmth")
                    temperatureScale: true
                    value: (6500 - DesktopControls.nightLightKelvin) / 3500
                    step: 100 / 3500
                    commitOnRelease: true
                    valueText: qsTr("%1 K").arg(DesktopControls.nightLightKelvin)
                    onValueRequested: (value) => DesktopControls.setNightLightKelvin(6500 - Math.round(value * 35) * 100)
                }

                RowLayout {
                    Layout.fillWidth: true
                    Layout.leftMargin: Tokens.spaceSm
                    Layout.rightMargin: Tokens.spaceSm

                    Repeater {
                        model: [qsTr("Cooler"), qsTr("Warmer")]
                        delegate: Label {
                            required property int index
                            required property string modelData
                            Layout.fillWidth: index === 0
                            text: modelData
                            color: Tokens.text_secondary
                            font.family: Tokens.fontFamily
                            font.pixelSize: Tokens.textSmall
                        }
                    }
                }
            }

            ColumnLayout {
                Layout.fillWidth: true
                visible: root.nightLight
                spacing: Tokens.spaceSm

                Rectangle {
                    Layout.fillWidth: true
                    Layout.preferredHeight: 1
                    color: Tokens.panelLine
                }

                Basic.Switch {
                    id: scheduled
                    Layout.fillWidth: true
                    implicitHeight: 36
                    text: qsTr("Schedule")
                    checked: DesktopControls.nightScheduleEnabled
                    padding: 0
                    leftPadding: mirrored ? indicator.width + Tokens.spaceMd : 0
                    rightPadding: mirrored ? 0 : indicator.width + Tokens.spaceMd
                    onToggled: {
                    const saved = DesktopControls.setNightSchedule(checked,
                        DesktopControls.nightStartText, DesktopControls.nightEndText);
                    scheduleError.visible = !saved;
                    if (!saved) {
                        checked = Qt.binding(() => DesktopControls.nightScheduleEnabled);
                        scheduleError.Accessible.announce(scheduleError.text, Accessible.Assertive);
                    } else if (!checked) {
                        startTime.text = Qt.binding(() => DesktopControls.nightStartText);
                        endTime.text = Qt.binding(() => DesktopControls.nightEndText);
                    }
                }

                    indicator: Rectangle {
                        x: scheduled.mirrored ? 0 : scheduled.width - width
                        anchors.verticalCenter: parent.verticalCenter
                        width: 40
                        height: 24
                        radius: height / 2
                        color: scheduled.checked ? Tokens.accent
                            : scheduled.hovered ? Tokens.hoverFill : Tokens.cardFill
                        border.width: 1
                        border.color: scheduled.activeFocus ? Tokens.focus_ring
                            : scheduled.checked ? Tokens.accent : Tokens.outline

                        Rectangle {
                            x: scheduled.checked !== scheduled.mirrored ? parent.width - width - 4 : 4
                            anchors.verticalCenter: parent.verticalCenter
                            width: 16
                            height: width
                            radius: width / 2
                            color: scheduled.checked ? Tokens.on_accent : Tokens.text_secondary
                        }
                    }

                    contentItem: Text {
                        text: scheduled.text
                        color: Tokens.text_primary
                        font.family: Tokens.fontFamily
                        font.pixelSize: Tokens.textSection
                        font.weight: Font.DemiBold
                        verticalAlignment: Text.AlignVCenter
                        elide: Text.ElideRight
                    }
                }

                RowLayout {
                    Layout.fillWidth: true
                    spacing: Tokens.spaceMd
                    visible: scheduled.checked

                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: Tokens.spaceXs
                        Label {
                            text: qsTr("On at")
                            color: Tokens.text_secondary
                            font.family: Tokens.fontFamily
                            font.pixelSize: Tokens.textSmall
                        }
                        TimeField {
                            id: startTime
                            Layout.fillWidth: true
                            text: DesktopControls.nightStartText
                            Accessible.name: qsTr("Turn on at, 24-hour HH:mm")
                            onTextEdited: scheduleError.visible = false
                        }
                    }

                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: Tokens.spaceXs
                        Label {
                            text: qsTr("Off at")
                            color: Tokens.text_secondary
                            font.family: Tokens.fontFamily
                            font.pixelSize: Tokens.textSmall
                        }
                        TimeField {
                            id: endTime
                            Layout.fillWidth: true
                            text: DesktopControls.nightEndText
                            Accessible.name: qsTr("Turn off at, 24-hour HH:mm")
                            onTextEdited: scheduleError.visible = false
                        }
                    }
                }

                Label {
                    id: scheduleError
                    Layout.fillWidth: true
                    visible: false
                    text: qsTr("Enter two different times in HH:mm format.")
                    color: Tokens.danger
                    font.family: Tokens.fontFamily
                    font.pixelSize: Tokens.textSmall
                    wrapMode: Text.Wrap
                }

                RowLayout {
                    Layout.fillWidth: true
                    spacing: Tokens.spaceSm
                    visible: scheduled.checked

                    Label {
                        Layout.fillWidth: true
                        Layout.minimumWidth: 0
                        text: DesktopControls.nightOverrideUntil > 0
                            ? qsTr("Manual override until %1").arg(Qt.formatTime(new Date(DesktopControls.nightOverrideUntil), "hh:mm"))
                            : ""
                        color: Tokens.text_secondary
                        font.family: Tokens.fontFamily
                        font.pixelSize: Tokens.textSmall
                        wrapMode: Text.Wrap
                    }

                    RoundedButton {
                        id: saveSchedule
                        text: qsTr("Save schedule")
                        font.family: Tokens.fontFamily
                        highlighted: enabled
                        enabled: startTime.text !== DesktopControls.nightStartText
                            || endTime.text !== DesktopControls.nightEndText
                        onClicked: {
                            const saved = DesktopControls.setNightSchedule(true, startTime.text, endTime.text);
                            scheduleError.visible = !saved;
                            if (!saved) scheduleError.Accessible.announce(scheduleError.text, Accessible.Assertive);
                            else {
                                startTime.text = Qt.binding(() => DesktopControls.nightStartText);
                                endTime.text = Qt.binding(() => DesktopControls.nightEndText);
                            }
                        }
                    }
                }
            }

            ColumnLayout {
                Layout.fillWidth: true
                visible: !root.nightLight

                Label {
                    Layout.fillWidth: true
                    wrapMode: Text.Wrap
                    text: DesktopControls.dndUntil ? qsTr("On until %1").arg(
                        Qt.formatTime(new Date(DesktopControls.dndUntil), "hh:mm"))
                        : DesktopControls.doNotDisturb ? qsTr("On until turned off") : qsTr("Off")
                }

                Repeater {
                    model: [15, 30, 60, 120]
                    delegate: RoundedButton {
                        required property int modelData
                        Layout.fillWidth: true
                        text: qsTr("Turn on for %n minute(s)", "", modelData)
                        onClicked: DesktopControls.enableTimedDnd(modelData)
                    }
                }

                RoundedButton {
                    Layout.fillWidth: true
                    text: DesktopControls.doNotDisturb ? qsTr("Turn off") : qsTr("Turn on until turned off")
                    onClicked: DesktopControls.setDndEnabled(!DesktopControls.doNotDisturb)
                }
            }
        }
    }
}
