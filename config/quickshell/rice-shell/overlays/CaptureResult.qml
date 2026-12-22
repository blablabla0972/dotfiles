pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import "../services"
import "../dashboard"
import "../dashboard/material"

FocusScope {
    id: root

    property bool active: false
    readonly property bool childWindowOpen: CaptureResults.editorOpen
    readonly property bool presenting: active && visible && enabled
    readonly property bool showResults: presenting && CaptureResults.safeToPresent
    readonly property var selected: list.currentItem?.modelData ?? null
    signal closeRequested()
    signal previewRequested(var rows, int index)

    implicitWidth: 360
    implicitHeight: 552
    clip: true

    function initialFocus(): void {
        if (showResults && list.count) list.forceActiveFocus(Qt.PopupFocusReason);
        else closeButton.forceActiveFocus(Qt.PopupFocusReason);
    }

    function request(action: string): void {
        if (showResults && selected?.status === "success") CaptureResults.request(action, selected.captureId);
    }

    onShowResultsChanged: if (showResults && closeButton.activeFocus) Qt.callLater(initialFocus)
    onPresentingChanged: CaptureResults.watchDrawer(root, presenting)
    Component.onCompleted: CaptureResults.watchDrawer(root, presenting)
    Component.onDestruction: CaptureResults.watchDrawer(root, false)
    Keys.onEscapePressed: event => {
        event.accepted = true;
        closeRequested();
    }

    Connections {
        target: CaptureResults
        function onPreviewRequested(rows, index) {
            if (root.showResults) root.previewRequested(rows, index);
        }
    }

    Rectangle {
        anchors.fill: parent
        radius: Tokens.panelRadius
        color: Tokens.panelFill
        border.color: Tokens.panelLine
    }

    ColumnLayout {
        anchors.fill: parent
        anchors.margins: 16
        spacing: 8

        RowLayout {
            Layout.fillWidth: true
            Label {
                Layout.fillWidth: true
                text: qsTr("Capture results")
                font.pixelSize: Tokens.textTitle
                color: Tokens.text_primary
            }
            AlertButton {
                id: closeButton
                text: qsTr("Close")
                onClicked: root.closeRequested()
            }
        }

        Label {
            Layout.fillWidth: true
            visible: root.presenting && (!root.showResults || !list.count || !!CaptureResults.message)
            text: !root.showResults ? qsTr("Capture results are hidden until the session is unlocked.")
                : CaptureResults.message || qsTr("No capture results yet.")
            color: Tokens.text_secondary
            textFormat: Text.PlainText
            wrapMode: Text.Wrap
        }

        ListView {
            id: list
            Layout.fillWidth: true
            Layout.fillHeight: true
            activeFocusOnTab: root.showResults && count > 0
            keyNavigationEnabled: true
            clip: true
            model: root.showResults ? CaptureResults.items : []
            ScrollBar.vertical: ScrollBar {}
            Keys.onReturnPressed: root.request("preview")
            Keys.onEnterPressed: root.request("preview")
            delegate: ItemDelegate {
                id: row
                required property var modelData
                required property int index
                width: list.width
                highlighted: ListView.isCurrentItem
                background: Rectangle {
                    radius: Tokens.controlRadius
                    color: row.highlighted ? Tokens.selectedFill : row.hovered ? Tokens.hoverFill : "transparent"
                    border.color: row.highlighted && list.activeFocus ? Tokens.focus_ring : "transparent"
                }
                activeFocusOnTab: false
                text: row.modelData.status === "success" ? row.modelData.name : qsTr("Recording failed")
                contentItem: Label {
                    text: row.text
                    textFormat: Text.PlainText
                    elide: Text.ElideRight
                    verticalAlignment: Text.AlignVCenter
                    color: Tokens.text_primary
                }
                onClicked: {
                    list.currentIndex = row.index;
                    list.forceActiveFocus(Qt.MouseFocusReason);
                }
            }
        }

        GridLayout {
            Layout.fillWidth: true
            columns: 2
            visible: root.showResults && root.selected?.status === "success"
            enabled: root.showResults && !CaptureResults.busy

            AlertButton {
                Layout.fillWidth: true
                highlighted: true
                text: qsTr("Preview")
                onClicked: root.request("preview")
            }
            AlertButton {
                Layout.fillWidth: true
                visible: FileTray.trayEnabled
                text: qsTr("Add to tray")
                onClicked: root.request("tray")
            }
            AlertButton {
                Layout.fillWidth: true
                enabled: !FileTray.busy
                text: qsTr("Reveal in folder")
                onClicked: root.request("reveal")
            }
            AlertButton {
                Layout.fillWidth: true
                visible: root.selected?.kind === "screenshot"
                text: qsTr("Edit a copy in Satty")
                onClicked: root.request("edit")
            }
            AlertButton {
                Layout.fillWidth: true
                visible: root.selected?.kind === "screenshot"
                text: CaptureResults.pin?.captureId === root.selected?.captureId ? qsTr("Unpin") : qsTr("Pin image")
                onClicked: root.request("pin")
            }
        }
    }
}
