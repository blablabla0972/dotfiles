pragma ComponentBehavior: Bound

import QtQuick
import "material"

FocusScope {
    id: root

    property string icon: ""
    property string label: ""
    property string sublabel: ""
    property string accessibleSublabel: sublabel
    property bool active: false
    property bool available: true
    property bool pending: false
    property bool hasDetails: false
    property bool compact: false

    readonly property bool canActivate: available && !pending

    signal activated()
    signal detailsRequested()

    implicitWidth: 120
    implicitHeight: compact ? 54 : 56

    Accessible.ignored: true

    Keys.onPressed: event => {
        if (!root.hasDetails || (event.key !== Qt.Key_Menu
                && !(event.key === Qt.Key_F10 && event.modifiers === Qt.ShiftModifier))) return;
        event.accepted = true;
        if (!event.isAutoRepeat) root.detailsRequested();
    }

    Rectangle {
        id: tileBackground
        anchors.fill: parent
        radius: Tokens.cardRadius
        color: root.active ? Qt.tint(Tokens.panelFill, Qt.alpha(Tokens.statusAccent, 0.22)) : Tokens.panelFill
        border.color: root.active ? Qt.tint(Tokens.panelFill, Qt.alpha(Tokens.statusAccent, 0.42))
            : Tokens.cardLine
        border.width: 1
    }

    TapHandler {
        acceptedButtons: Qt.RightButton
        enabled: root.hasDetails
        onTapped: {
            primaryAction.forceActiveFocus();
            root.detailsRequested();
        }
    }

    QuickSettingAction {
        id: primaryAction
        anchors.fill: parent
        cornerRadius: tileBackground.radius - 3
        enabled: root.hasDetails || root.canActivate
        onInvoked: if (root.canActivate) root.activated()

        Accessible.role: Accessible.Switch
        Accessible.name: root.label
        Accessible.checkable: true
        Accessible.checked: root.active
        Accessible.description: {
            const status = root.accessibleSublabel || (root.available ? "" : qsTr("Unavailable"));
            if (!root.hasDetails) return status;
            const hint = qsTr("Open details with right-click or Shift+F10");
            return status ? status + ". " + hint : hint;
        }
        Accessible.onToggleAction: if (enabled) invoked()

        Row {
            anchors.fill: parent
            anchors.leftMargin: Tokens.spaceSm
            anchors.rightMargin: Tokens.spaceSm
            spacing: Tokens.spaceXs + 2

            Rectangle {
                id: iconBadge
                width: 26
                height: width
                radius: Tokens.controlRadius
                anchors.verticalCenter: parent.verticalCenter
                color: root.active ? Tokens.accent
                    : Qt.tint(Tokens.panelFill, Qt.alpha(Tokens.text_primary, 0.09))

                Text {
                    anchors.centerIn: parent
                    text: root.pending ? "󰔟" : root.icon
                    font.family: Tokens.iconFamily
                    font.pixelSize: 15
                    color: root.active ? Tokens.on_accent : Tokens.text_secondary
                }
            }

            Column {
                anchors.verticalCenter: parent.verticalCenter
                width: Math.max(0, parent.width - iconBadge.width - parent.spacing)
                spacing: 1

                Text {
                    width: parent.width
                    text: root.label
                    font.family: Tokens.fontFamily
                    font.pixelSize: Tokens.textSmall
                    wrapMode: Text.WordWrap
                    maximumLineCount: 2
                    font.weight: Font.DemiBold
                    color: root.available ? Tokens.text_primary : Tokens.text_secondary
                    elide: Text.ElideRight
                    textFormat: Text.PlainText
                }

                Text {
                    width: parent.width
                    text: root.sublabel || (root.available ? "" : qsTr("Unavailable"))
                    visible: text.length > 0
                    font.family: Tokens.fontFamily
                    font.pixelSize: Tokens.textSmall - 1
                    fontSizeMode: root.compact ? Text.HorizontalFit : Text.FixedSize
                    minimumPixelSize: 10
                    color: Tokens.text_secondary
                    elide: Text.ElideRight
                    textFormat: Text.PlainText
                }
            }
        }
    }
}
