pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Wayland
import "../services"
import "../theme"
import "IslandState.js" as IslandState

PanelWindow {
    id: stack
    required property ShellScreen targetScreen
    required property bool reduceMotion
    readonly property int inset: 14
    readonly property int cardHeight: 104
    readonly property int gap: 8
    readonly property int stride: cardHeight + gap
    readonly property int capacity: Math.max(1, Math.min(3,
        Math.floor(((targetScreen?.height ?? 480) - margins.top - inset + gap) / stride)))
    property var cards: []
    readonly property var activeCards: cards.filter(card => !card.closing)
    readonly property var latest: activeCards[0]?.notice ?? null

    screen: targetScreen
    visible: cards.length > 0
    color: "transparent"
    anchors.top: true
    margins.top: 40 + IslandState.barTopInset(targetScreen?.width ?? 1920)
    implicitWidth: Math.max(1, Math.min(402, (targetScreen?.width ?? 402) - 16))
    // Size the layer once for the stack. Each card moves within the buffer.
    implicitHeight: inset + capacity * stride - gap
    exclusionMode: ExclusionMode.Ignore
    WlrLayershell.layer: WlrLayer.Top
    WlrLayershell.namespace: "rice-notifications"
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.None

    mask: Region {
        BannerRegion { slot: 0 }
        BannerRegion { slot: 1 }
        BannerRegion { slot: 2 }
    }

    component BannerRegion: Region {
        required property int slot
        readonly property Item card: stack.activeCards[slot] ?? null
        y: card ? Math.round(card.visualY) : 0
        width: card ? stack.implicitWidth : 0
        height: card ? stack.cardHeight : 0
        radius: 17
    }

    function findCard(notificationId: int): var {
        return notificationId > 0 ? cards.find(card => card.notice.notificationId === notificationId) : null;
    }

    function publish(notice: var): void {
        const existing = findCard(notice.notificationId);
        if (existing && !existing.closing) {
            existing.notice = notice;
            existing.refreshTimeout();
            return;
        }
        const card = existing ?? bannerComponent.createObject(deck, { notice: notice });
        if (!card) return;
        card.notice = notice;
        cards = [card, ...cards.filter(item => item !== card)];
        card.closing = false;
        card.fadeTo(1);
        card.refreshTimeout();
        for (const overflow of activeCards.slice(capacity)) overflow.leave();
        placeCards();
    }

    function placeCards(): void {
        activeCards.forEach((card, slot) => card.place(slot * stride));
    }

    function dismiss(card): void {
        if (!card || card.closing) return;
        card.leave();
        placeCards();
    }

    function dismissAll(): void {
        for (const card of activeCards) card.leave();
    }

    Item {
        id: deck
        anchors.fill: parent
    }

    Component {
        id: bannerComponent

        Rectangle {
            id: card
            required property var notice
            property bool closing: false
            property real presence: 0
            property real offset: 0
            readonly property real visualY: offset + stack.inset * presence
            readonly property string iconSource: {
                const icon = notice.appIcon || "";
                if (icon.startsWith("/") || icon.includes(":/")) return icon;
                return icon ? Quickshell.iconPath(icon, true) : "";
            }

            width: deck.width
            height: stack.cardHeight
            z: stack.cards.length - stack.cards.indexOf(card)
            opacity: presence
            visible: presence > 0
            enabled: !closing
            transformOrigin: Item.Top
            scale: stack.reduceMotion ? 1 : 0.965 + 0.035 * presence
            transform: Translate { y: card.visualY }
            radius: 17
            color: Tokens.surface_high
            border.width: 1
            border.color: Qt.tint(Tokens.surface_high, Qt.alpha(Tokens.text_primary, 0.16))
            // Composite translucent text as a group only while fading.
            layer.enabled: presence > 0 && presence < 1

            function place(destination: real): void {
                if (reflow.running && reflow.to === destination) return;
                reflow.stop();
                if (offset === destination) return;
                reflow.to = destination;
                reflow.start();
            }

            function fadeTo(destination: real): void {
                entrance.stop();
                entrance.to = destination;
                entrance.start();
            }

            function leave(): void {
                closing = true;
                expiry.stop();
                reflow.stop();
                fadeTo(0);
            }

            function refreshTimeout(): void {
                if (!card.closing && !hover.hovered) expiry.restart();
            }

            function invoke(actionId: string): void {
                if (closing) return;
                const notificationId = notice.notificationId;
                stack.dismiss(card);
                if (notificationId <= 0) return;
                if (actionId === "default") DesktopControls.notificationActivationRequested(notificationId);
                else DesktopControls.requestNotificationAction(notificationId, actionId);
            }

            NumberAnimation {
                id: entrance
                target: card
                property: "presence"
                duration: stack.reduceMotion ? 0 : card.closing ? 140 : Tokens.popupEnterMotion
                easing.type: card.closing ? Easing.OutQuad : Easing.OutCubic
                onFinished: if (card.closing) {
                    stack.cards = stack.cards.filter(item => item !== card);
                    card.destroy();
                }
            }

            NumberAnimation {
                id: reflow
                target: card
                property: "offset"
                duration: stack.reduceMotion ? 0 : Tokens.popupEnterMotion
                easing.type: Easing.OutCubic
            }

            Connections {
                target: stack
                function onReduceMotionChanged(): void {
                    if (!stack.reduceMotion) return;
                    if (reflow.running) reflow.complete();
                    if (entrance.running) entrance.complete();
                }
            }

            Timer {
                id: expiry
                interval: 4000
                onTriggered: stack.dismiss(card)
            }

            HoverHandler {
                id: hover
                onHoveredChanged: {
                    if (hovered) expiry.stop();
                    else card.refreshTimeout();
                }
            }

            MouseArea {
                anchors.fill: parent
                cursorShape: Qt.PointingHandCursor
                Accessible.role: Accessible.Button
                Accessible.name: qsTr("Open notification: %1").arg(card.notice.summary)
                Accessible.onPressAction: card.invoke("default")
                onClicked: card.invoke("default")
            }

            RowLayout {
                anchors.fill: parent
                anchors.margins: 10
                anchors.leftMargin: 12
                anchors.rightMargin: 39
                spacing: 11

                Rectangle {
                    Layout.preferredWidth: 34
                    Layout.preferredHeight: 34
                    Layout.alignment: Qt.AlignTop
                    radius: 10
                    color: Tokens.selectedFill

                    Image {
                        id: appIcon
                        anchors.centerIn: parent
                        width: 23
                        height: 23
                        source: card.iconSource
                        sourceSize: Qt.size(48, 48)
                        asynchronous: true
                        fillMode: Image.PreserveAspectFit
                        visible: status === Image.Ready
                    }

                    Text {
                        anchors.centerIn: parent
                        visible: !appIcon.visible
                        text: "󰂚"
                        font.family: Tokens.iconFamily
                        font.pixelSize: 17
                        color: Tokens.accent
                    }
                }

                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: 1

                    Text {
                        Layout.fillWidth: true
                        visible: text.length > 0
                        text: card.notice.appName
                        textFormat: Text.PlainText
                        font.family: Tokens.fontFamily
                        font.pixelSize: Tokens.textSmall
                        font.weight: Font.Medium
                        color: Tokens.text_secondary
                        elide: Text.ElideRight
                    }

                    Text {
                        Layout.fillWidth: true
                        text: card.notice.summary || qsTr("Notification")
                        textFormat: Text.PlainText
                        font.family: Tokens.fontFamily
                        font.pixelSize: Tokens.textSection
                        font.weight: Font.DemiBold
                        color: Tokens.text_primary
                        elide: Text.ElideRight
                    }

                    Text {
                        Layout.fillWidth: true
                        visible: text.length > 0
                        text: card.notice.body
                        textFormat: Text.PlainText
                        font.family: Tokens.fontFamily
                        font.pixelSize: Tokens.textBody
                        color: Tokens.text_secondary
                        wrapMode: Text.Wrap
                        elide: Text.ElideRight
                        maximumLineCount: actions.count > 0 ? 1 : 2
                    }

                    ListView {
                        id: actions
                        Layout.fillWidth: true
                        Layout.preferredHeight: 24
                        Layout.topMargin: 2
                        visible: count > 0
                        model: card.notice.actions
                        orientation: ListView.Horizontal
                        spacing: 6
                        clip: true
                        boundsBehavior: Flickable.StopAtBounds
                        delegate: IslandButton {
                            required property var modelData
                            text: modelData.text
                            highlighted: true
                            height: 24
                            width: Math.min(implicitWidth, actions.width)
                            horizontalPadding: 10
                            font.pixelSize: Tokens.textSmall
                            onClicked: {
                                if (modelData.isReply) {
                                    DesktopControls.notificationReplyEditorRequested(card.notice.notificationId, modelData.generation);
                                    stack.dismiss(card);
                                } else card.invoke(modelData.id);
                            }
                        }
                    }
                }
            }

            IslandButton {
                anchors.top: parent.top
                anchors.right: parent.right
                anchors.margins: 7
                implicitHeight: 28
                implicitWidth: 28
                font.pixelSize: 13
                text: qsTr("Dismiss banner")
                glyph: "󰅖"
                onClicked: stack.dismiss(card)
            }
        }
    }
}
