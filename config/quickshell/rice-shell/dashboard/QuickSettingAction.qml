pragma ComponentBehavior: Bound

import QtQuick
import "material"

Item {
id: action
signal invoked()
property real cornerRadius: height / 2
property bool keyboardPressed: false

function isActivationKey(key: int): bool {
    return key === Qt.Key_Space || key === Qt.Key_Return || key === Qt.Key_Enter;
}

activeFocusOnTab: visible && (enabled || activeFocus)
Accessible.onPressAction: if (enabled) invoked()
onActiveFocusChanged: if (!activeFocus) keyboardPressed = false

Rectangle {
    anchors.fill: parent
    anchors.margins: 3
    radius: action.cornerRadius
    color: tap.pressed || action.keyboardPressed ? Tokens.pressedFill
        : hover.hovered ? Tokens.hoverFill : "transparent"
    border.color: action.activeFocus ? Tokens.outline : "transparent"
    border.width: 1

    Behavior on color {
        enabled: !Tokens.reduceMotion
        ColorAnimation { duration: tap.pressed || action.keyboardPressed ? Tokens.pressMotion : Tokens.fastMotion }
    }
}

HoverHandler {
    id: hover
    cursorShape: Qt.PointingHandCursor
}

Keys.onPressed: (event) => {
    if (!action.isActivationKey(event.key)) return;
    action.keyboardPressed = true;
    event.accepted = true;
}
Keys.onReleased: (event) => {
    if (!action.isActivationKey(event.key)) return;
    event.accepted = true;
    if (event.isAutoRepeat || !action.keyboardPressed) return;
    action.keyboardPressed = false;
    action.invoked();
}

TapHandler {
    id: tap
    acceptedButtons: Qt.LeftButton
    onTapped: {
        action.forceActiveFocus();
        action.invoked();
    }
}
}
