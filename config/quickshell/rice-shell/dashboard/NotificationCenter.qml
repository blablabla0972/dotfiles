pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import QtQuick.Controls
import QtQuick.Layouts
import QtQuick.Templates as T
import "../island" as Island
import "../services"
import "../settings/Registry.js" as Registry
import "material"

Item {
    id: root
    signal openRequested(int notificationId)
    readonly property int notificationCount: DesktopControls.notificationHistory.length
    readonly property bool hasNotifications: notificationCount > 0
    readonly property bool dndActive: DesktopControls.doNotDisturb
    property var expandedNotificationId: null

    ColumnLayout {
        anchors.fill: parent
        spacing: 11

        RowLayout {
            Layout.fillWidth: true
            Layout.rightMargin: 10
            spacing: 12

            ColumnLayout {
                spacing: 3
                Text {
                    text: qsTr("Notifications")
                    font.family: Tokens.fontFamily
                    font.pixelSize: Tokens.textTitle
                    font.weight: Font.DemiBold
                    color: Tokens.text_primary
                }
                Text {
                    visible: root.hasNotifications
                    text: root.notificationCount === 1 ? qsTr("1 notification")
                        : qsTr("%1 notifications").arg(root.notificationCount)
                    font.family: Tokens.fontFamily
                    font.pixelSize: Tokens.textSmall
                    color: Tokens.text_secondary
                }
            }

            Item { Layout.fillWidth: true }

            RowLayout {
                Layout.alignment: Qt.AlignVCenter
                spacing: 8

                AlertButton {
                    objectName: "notifications-dnd"
                    text: qsTr("Do Not Disturb")
                    labelText: root.dndActive ? DesktopControls.dndReason : qsTr("DND off")
                    symbol: "󰖔"
                    checkable: true
                    checked: root.dndActive
                    highlighted: root.dndActive
                    onClicked: DesktopControls.setDndEnabled(!DesktopControls.doNotDisturb)
                }

                AlertButton {
                    objectName: "notifications-clear"
                    text: qsTr("Clear all")
                    symbol: "󰆴"
                    enabled: root.hasNotifications
                    onClicked: {
                        root.expandedNotificationId = null;
                        DesktopControls.clearNotificationHistory();
                    }
                }
            }
        }

        Rectangle {
            Layout.fillWidth: true
            Layout.rightMargin: 10
            Layout.preferredHeight: 1
            color: Tokens.cardLine
        }

        Item {
            Layout.fillWidth: true
            Layout.fillHeight: true

            ListView {
                id: notificationList
                anchors.fill: parent
                visible: root.hasNotifications
                clip: true
                spacing: 8
                boundsBehavior: Flickable.StopAtBounds
                keyNavigationEnabled: false
                model: DesktopControls.notificationHistory
                ScrollBar.vertical: ScrollBar {
                    policy: ScrollBar.AsNeeded
                    parent: notificationList.parent
                    anchors.top: notificationList.top
                    anchors.bottom: notificationList.bottom
                    anchors.right: notificationList.right
                }
                add: Transition {
                    enabled: !Tokens.reduceMotion
                    NumberAnimation { property: "opacity"; from: 0; to: 1; duration: Tokens.popupEnterMotion; easing.type: Easing.OutCubic }
                }
                remove: Transition {
                    enabled: !Tokens.reduceMotion
                    NumberAnimation { property: "opacity"; to: 0; duration: Tokens.popupExitMotion; easing.type: Easing.OutQuad }
                }
                removeDisplaced: Transition {
                    enabled: !Tokens.reduceMotion
                    NumberAnimation { property: "y"; duration: 180; easing.type: Easing.OutCubic }
                }

                function focusAdjacent(delta: int): void {
                    if (!count) return;
                    currentIndex = Math.max(0, Math.min(count - 1, currentIndex + delta));
                    positionViewAtIndex(currentIndex, ListView.Contain);
                    if (currentItem) currentItem.focusOpen();
                }

                Keys.onUpPressed: focusAdjacent(-1)
                Keys.onDownPressed: focusAdjacent(1)

                delegate: Rectangle {
                    id: entry
                    required property var modelData
                    required property int index
                    readonly property bool expanded: root.expandedNotificationId === modelData.id
                    readonly property bool hasDetails: expanded || summaryPreview.truncated || bodyPreview.truncated

                    width: Math.max(0, ListView.view.width - 10)
                    height: entryContent.implicitHeight + 24
                    radius: Tokens.cardRadius
                    color: openButton.down ? Tokens.pressedFill
                        : openButton.hovered ? Qt.tint(Tokens.dashboardCard, Qt.alpha(Tokens.text_primary, 0.07))
                        : Tokens.dashboardCard
                    border.width: 1
                    border.color: openButton.visualFocus ? Tokens.focus_ring
                        : Tokens.cardLine

                    function resolveAppIcon(): string {
                        const raw = modelData.appIcon || "";
                        if (raw.indexOf("/") >= 0 || raw.indexOf(":") >= 0) return raw;
                        const desktop = (modelData.desktopEntry || "").replace(/\.desktop$/, "");
                        const name = (modelData.appName || "").toLowerCase().trim().replace(/\s+/g, "-");
                        return (raw && Quickshell.iconPath(raw, true)) ||
                            (desktop && Quickshell.iconPath(desktop, true)) ||
                            (name && Quickshell.iconPath(name, true)) || "";
                    }

                    Behavior on color {
                        enabled: !Tokens.reduceMotion
                        ColorAnimation { duration: openButton.down ? Tokens.pressMotion : Tokens.fastMotion }
                    }

                    function focusOpen(): void {
                        openButton.forceActiveFocus(Qt.TabFocusReason);
                    }

                    function reveal(item: Item): void {
                        const list = entry.ListView.view;
                        if (!list) return;
                        const top = item.mapToItem(list.contentItem, 0, 0).y;
                        const bottom = top + item.height;
                        if (bottom <= list.contentY + list.height && top >= list.contentY) return;
                        const wanted = top < list.contentY || item.height >= list.height
                            ? top : bottom - list.height;
                        list.contentY = Math.max(list.originY,
                            Math.min(wanted, list.originY + list.contentHeight - list.height));
                    }

                    T.AbstractButton {
                        id: openButton
                        objectName: "notification-open-" + entry.modelData.id
                        anchors.fill: parent
                        focusPolicy: Qt.StrongFocus
                        hoverEnabled: true
                        onVisualFocusChanged: if (visualFocus) {
                            notificationList.currentIndex = entry.index;
                            entry.reveal(openButton);
                        }
                        Accessible.name: qsTr("Open notification: %1").arg(entry.modelData.summary || qsTr("Notification"))
                        onClicked: root.openRequested(entry.modelData.id)
                        HoverHandler { cursorShape: Qt.PointingHandCursor }
                    }

                    RowLayout {
                        id: entryContent
                        x: 14
                        y: 12
                        width: Math.max(0, entry.width - 2 * x)
                        spacing: 12

                        Rectangle {
                            Layout.preferredWidth: 34
                            Layout.preferredHeight: 34
                            Layout.alignment: Qt.AlignTop
                            radius: 10
                            color: appImage.visible ? "transparent" : Tokens.selectedFill
                            clip: true

                            Image {
                                id: appImage
                                anchors.centerIn: parent
                                width: 28
                                height: 28
                                source: entry.resolveAppIcon()
                                sourceSize: Qt.size(56, 56)
                                asynchronous: true
                                fillMode: Image.PreserveAspectFit
                                visible: status === Image.Ready
                            }

                            Text {
                                anchors.centerIn: parent
                                text: (entry.modelData.appName || "?").trim().charAt(0).toUpperCase() || "?"
                                font.family: Tokens.fontFamily
                                font.weight: Font.DemiBold
                                font.pixelSize: 15
                                color: Tokens.accent
                                visible: !appImage.visible
                            }
                        }

                        ColumnLayout {
                            Layout.fillWidth: true
                            spacing: 3

                            RowLayout {
                                Layout.fillWidth: true
                                Layout.rightMargin: 34
                                spacing: 10

                                Text {
                                    Layout.fillWidth: true
                                    textFormat: Text.PlainText
                                    text: entry.modelData.appName || qsTr("Unknown app")
                                    font.family: Tokens.fontFamily
                                    font.pixelSize: Tokens.textSmall
                                    font.weight: Font.Medium
                                    color: Tokens.text_secondary
                                    elide: Text.ElideRight
                                }

                                Text {
                                    text: entry.modelData.time || ""
                                    font.family: Tokens.fontFamily
                                    font.pixelSize: Tokens.textSmall
                                    color: Registry.readable(Tokens.text_secondary, entry.color, 4.5)
                                }
                            }

                            Text {
                                id: summaryPreview
                                Layout.fillWidth: true
                                textFormat: Text.PlainText
                                text: entry.modelData.summary || qsTr("Notification")
                                font.family: Tokens.fontFamily
                                font.pixelSize: Tokens.textSection + 1
                                font.weight: Font.DemiBold
                                color: Tokens.text_primary
                                wrapMode: Text.Wrap
                                maximumLineCount: entry.expanded ? 2147483647 : 2
                                elide: Text.ElideRight
                            }

                            Text {
                                id: bodyPreview
                                Layout.fillWidth: true
                                visible: text.length > 0
                                textFormat: Text.PlainText
                                text: entry.modelData.body || ""
                                font.family: Tokens.fontFamily
                                font.pixelSize: Tokens.textBody
                                color: Tokens.text_secondary
                                wrapMode: Text.Wrap
                                maximumLineCount: entry.expanded ? 2147483647 : 2
                                elide: Text.ElideRight
                            }

                            Flow {
                                id: notificationActions
                                Layout.fillWidth: true
                                Layout.topMargin: 4
                                visible: entry.hasDetails || (entry.modelData.actions?.length ?? 0) > 0
                                spacing: Tokens.spaceXs

                                Island.IslandButton {
                                    id: detailsButton
                                    themeColors: Tokens
                                    visible: entry.hasDetails
                                    text: entry.expanded ? qsTr("Show less") : qsTr("Show details")
                                    font.family: Tokens.fontFamily
                                    font.pixelSize: Tokens.textSmall
                                    height: 30
                                    horizontalPadding: 8
                                    onVisualFocusChanged: if (visualFocus) entry.reveal(detailsButton)
                                    onClicked: root.expandedNotificationId =
                                        entry.expanded ? null : entry.modelData.id
                                }

                                Repeater {
                                    model: entry.modelData.actions || []
                                    delegate: AlertButton {
                                        id: notificationAction
                                        required property var modelData
                                        width: Math.min(notificationActions.width, implicitWidth)
                                        height: 30
                                        text: modelData.text
                                        onVisualFocusChanged: if (visualFocus) entry.reveal(notificationAction)
                                        onClicked: {
                                            if (modelData.id === "default") root.openRequested(entry.modelData.id);
                                            else DesktopControls.requestNotificationAction(entry.modelData.id, modelData.id);
                                        }
                                    }
                                }
                            }
                        }
                    }

                    Island.IslandButton {
                        id: dismissButton
                        themeColors: Tokens
                        objectName: "notification-dismiss-" + entry.modelData.id
                        anchors.top: parent.top
                        anchors.right: parent.right
                        anchors.topMargin: 7
                        anchors.rightMargin: 14
                        text: qsTr("Dismiss notification")
                        Accessible.description: entry.modelData.summary || ""
                        glyph: "󰅖"
                        font.pixelSize: 13
                        implicitHeight: 26
                        implicitWidth: 26
                        onVisualFocusChanged: if (visualFocus) entry.reveal(dismissButton)
                        onClicked: {
                            if (entry.expanded) root.expandedNotificationId = null;
                            DesktopControls.dismissNotification(entry.modelData.id);
                        }
                    }
                }
            }

            Item {
                id: emptyState
                anchors.fill: parent
                visible: !root.hasNotifications

                Column {
                    anchors.centerIn: parent
                    spacing: 12

                    Rectangle {
                        anchors.horizontalCenter: parent.horizontalCenter
                        width: 54
                        height: 54
                        radius: 17
                        color: Tokens.selectedFill
                        border.width: 1
                        border.color: Tokens.panelLine
                        Text {
                            anchors.centerIn: parent
                            text: "󰂚"
                            font.family: Tokens.iconFamily
                            font.pixelSize: 23
                            color: Tokens.accent
                        }
                    }
                    Text {
                        anchors.horizontalCenter: parent.horizontalCenter
                        text: qsTr("No notifications")
                        font.family: Tokens.fontFamily
                        font.pixelSize: Tokens.textSection
                        font.weight: Font.DemiBold
                        color: Tokens.text_primary
                    }
                }
            }
        }
    }
}
