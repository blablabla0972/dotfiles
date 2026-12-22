pragma ComponentBehavior: Bound

import QtQuick
import "material"

FocusScope {
    id: root

    property string icon: ""
    property string label: ""
    property string valueText: ""
    property real value: 0
    property real maximum: 1
    property var device: null
    property bool commitOnRelease: false
    property bool available: true
    property real step: 0.05
    property bool temperatureScale: false
    property bool compact: false

    readonly property bool previewing: compact && available && (pointer.pressed || pointer.containsMouse)
    readonly property real previewValue: previewing
        ? (pointer.pressed ? pointer.dragValue : pointer.fractionAt(pointer.mouseX)) * maximum : value

    signal valueRequested(real value)

    implicitHeight: root.compact ? 68 : root.temperatureScale ? 50 : 64
    enabled: root.available || root.activeFocus
    activeFocusOnTab: root.available
    onAvailableChanged: {
        if (available || !activeFocus) return;
        const next = nextItemInFocusChain(true);
        if (next && next !== root) next.forceActiveFocus(Qt.TabFocusReason);
        else focus = false;
    }

    readonly property real minimumValue: 0
    readonly property real maximumValue: root.maximum
    readonly property real stepSize: root.step
    Accessible.focusable: root.available
    Accessible.focused: root.activeFocus
    Accessible.onIncreaseAction: root.adjust(root.step)
    Accessible.onDecreaseAction: root.adjust(-root.step)
    Accessible.role: Accessible.Slider
    Accessible.name: root.label
    Accessible.description: root.available ? root.valueText : qsTr("Unavailable")

    Rectangle {
        anchors.fill: parent
        visible: !root.compact && (!root.temperatureScale || root.activeFocus)
        radius: Tokens.cardRadius
        color: Tokens.panelFill
        border.width: 1
        border.color: root.activeFocus ? Tokens.outline
            : Tokens.panelLine
    }

    Item {
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: parent.top
        anchors.leftMargin: root.compact ? Tokens.spaceMd : root.temperatureScale ? Tokens.spaceXs : 12
        anchors.rightMargin: root.compact ? Tokens.spaceMd : root.temperatureScale ? Tokens.spaceXs : 12
        anchors.topMargin: root.compact ? Tokens.spaceMd : 8
        height: 18

        Text {
            id: sliderIcon
            visible: root.compact
            width: visible ? 16 : 0
            anchors.left: parent.left
            anchors.verticalCenter: parent.verticalCenter
            text: root.compact ? root.icon : ""
            font.family: Tokens.iconFamily
            font.pixelSize: 15
            color: root.previewing ? Tokens.statusAccent : Tokens.text_secondary
            Accessible.ignored: true
        }

        Text {
            anchors.left: sliderIcon.right
            anchors.leftMargin: root.compact ? Tokens.spaceSm : 0
            anchors.right: valueBadge.left
            anchors.rightMargin: 8
            anchors.verticalCenter: parent.verticalCenter
            text: root.label
            font.family: Tokens.fontFamily
            font.pixelSize: Tokens.textBody
            font.weight: Font.Medium
            color: root.available ? Tokens.text_primary : Tokens.text_secondary
            elide: Text.ElideRight
        }

        Rectangle {
            id: valueBadge
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            width: Math.min(percentage.implicitWidth + (root.compact ? 12 : 0), parent.width * 0.56)
            height: root.compact ? 20 : parent.height
            radius: Tokens.controlRadius
            color: root.previewing ? Tokens.selectedFill : "transparent"

            Text {
                id: percentage
                anchors.fill: parent
                anchors.leftMargin: root.compact ? 6 : 0
                anchors.rightMargin: anchors.leftMargin
                verticalAlignment: Text.AlignVCenter
                horizontalAlignment: Text.AlignRight
                text: root.previewing ? Math.round(root.previewValue * 100) + "%" : root.valueText
                font.family: Tokens.fontFamily
                font.pixelSize: Tokens.textSmall
                font.weight: Font.DemiBold
                font.features: ({ "tnum": 1 })
                color: root.previewing ? Tokens.text_primary : Tokens.text_secondary
                elide: Text.ElideRight
            }
        }
    }

    Rectangle {
        id: sliderTrack
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.bottom: parent.bottom
        anchors.leftMargin: root.compact ? Tokens.spaceMd : root.temperatureScale ? Tokens.spaceXs : 10
        anchors.rightMargin: anchors.leftMargin
        anchors.bottomMargin: root.compact ? Tokens.spaceLg : 8
        height: root.compact ? 8 : root.temperatureScale ? 10 : 24
        radius: height / 2
        color: Qt.rgba(Tokens.outline.r, Tokens.outline.g, Tokens.outline.b,
            pointer.pressed ? 0.34 : (pointer.containsMouse ? 0.26 : 0.18))
        opacity: root.available ? 1 : 0.6

        Rectangle {
            visible: root.compact && root.activeFocus
            anchors.fill: parent
            anchors.margins: -3
            radius: height / 2
            color: "transparent"
            border.color: Tokens.focus_ring
            border.width: 1
        }

        Behavior on color {
            enabled: !Tokens.reduceMotion
            ColorAnimation { duration: pointer.pressed ? Tokens.pressMotion : Tokens.fastMotion; easing.type: Easing.OutCubic }
        }

        Rectangle {
            width: root.compact ? (parent.width - height) * root.displayedValue + height : thumb.x + thumb.width
            height: parent.height
            radius: height / 2
            color: root.temperatureScale ? (Tokens.light ? "#94633f" : "#d9a474")
                : Qt.tint(Tokens.accent, Qt.alpha(Tokens.text_primary, Tokens.light ? 0.03 : 0.25))
        }

        Rectangle {
            visible: root.maximum > 1
            x: thumb.width / 2 + Math.max(0, parent.width - thumb.width) / root.maximum - width / 2
            anchors.verticalCenter: parent.verticalCenter
            width: 1
            height: root.compact ? 4 : 10
            radius: 1
            color: root.displayedValue >= 1 / root.maximum
                ? Qt.rgba(Tokens.surface.r, Tokens.surface.g, Tokens.surface.b, 0.64)
                : Qt.rgba(Tokens.text_secondary.r, Tokens.text_secondary.g, Tokens.text_secondary.b, 0.7)
        }

        Rectangle {
            id: thumb
            x: Math.max(0, parent.width - width) * root.displayedValue
            anchors.verticalCenter: parent.verticalCenter
            width: root.compact ? 13 : root.temperatureScale ? 16 : 24
            height: width
            radius: width / 2
            color: Tokens.light ? Tokens.segmentTop : Tokens.text_primary
            border.width: 1
            border.color: Tokens.cardLine
            readonly property real targetScale: !Tokens.reduceMotion && pointer.pressed ? 0.92 : 1
            scale: targetScale

            Behavior on scale {
                enabled: !Tokens.reduceMotion
                onEnabledChanged: if (!enabled && animation?.running)
                    thumb.scale = Qt.binding(() => thumb.targetScale)
                NumberAnimation { duration: pointer.pressed ? Tokens.pressMotion : Tokens.fastMotion; easing.type: Easing.OutCubic }
            }
        }

        Text {
            visible: !root.compact
            x: 4
            width: 16
            anchors.verticalCenter: parent.verticalCenter
            // Hidden labels still lay out text and can trigger font fallback.
            text: root.compact ? "" : root.icon
            font.family: Tokens.iconFamily
            font.pixelSize: 14
            horizontalAlignment: Text.AlignHCenter
            color: Tokens.on_accent
        }

        MouseArea {
            id: pointer
            anchors.fill: parent
            anchors.topMargin: root.compact || root.temperatureScale ? -8 : 0
            anchors.bottomMargin: anchors.topMargin
            enabled: root.available
            hoverEnabled: true
            cursorShape: enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
            property real dragValue: 0
            property var pressedDevice: null

            Connections {
                target: root
                function onDeviceChanged(): void { pointer.pressedDevice = undefined; }
            }

            function fractionAt(x: real): real {
                return Math.max(0, Math.min(1, (x - thumb.width / 2) / Math.max(1, width - thumb.width)));
            }

            function setFromX(x: real): void {
                dragValue = fractionAt(x);
                if (!root.commitOnRelease && pressedDevice === root.device)
                    root.valueRequested(dragValue * root.maximum);
            }

            onPressed: (mouse) => {
                pressedDevice = root.device;
                root.forceActiveFocus();
                setFromX(mouse.x);
            }
            onReleased: (mouse) => {
                if (root.commitOnRelease && pressedDevice === root.device) {
                    setFromX(mouse.x);
                    root.valueRequested(dragValue * root.maximum);
                }
            }
            onPositionChanged: (mouse) => {
                if (pressed) setFromX(mouse.x);
            }
        }
    }

    readonly property real normalizedValue: !isFinite(root.value) || root.maximum <= 0
        ? 0 : Math.max(0, Math.min(1, root.value / root.maximum))

    readonly property real displayTarget: pointer.pressed ? pointer.dragValue : normalizedValue
    property real displayedValue: displayTarget
    Behavior on displayedValue {
        enabled: !pointer.pressed && !Tokens.reduceMotion
        // Resubmit the target to stop an animation already in flight.
        onEnabledChanged: if (!enabled && animation?.running)
            root.displayedValue = Qt.binding(() => root.displayTarget)
        NumberAnimation { duration: Tokens.fastMotion; easing.type: Easing.OutCubic }
    }

    function adjust(delta: real): void {
        if (root.available) root.valueRequested(Math.max(0, Math.min(root.maximum, root.value + delta)));
    }

    Keys.onPressed: function(event) {
        if (!root.available) return;
        switch (event.key) {
        case Qt.Key_Left:
        case Qt.Key_Down:
            root.adjust(-root.step);
            break;
        case Qt.Key_Right:
        case Qt.Key_Up:
            root.adjust(root.step);
            break;
        case Qt.Key_Home:
            root.valueRequested(0);
            break;
        case Qt.Key_End:
            root.valueRequested(root.maximum);
            break;
        default:
            return;
        }
        event.accepted = true;
    }
}
