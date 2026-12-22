pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls
import QtQuick.Dialogs
import QtQuick.Layouts
import Quickshell
import Quickshell.Widgets
import "material"
import "../services"

FocusScope {
    id: root

    property var tray: FileTray
    property var dragSession: null
    property var presentationState: dragSession?.presentationState ?? null
    property bool dragEnabled: false
    readonly property bool childWindowOpen: picker.visible
    readonly property string pickerOwner: "file-tray-picker:" + Math.random().toString(36).slice(2)
    readonly property var selected: list.currentIndex >= 0 ? tray.items[list.currentIndex] : null
    signal closeRequested()
    signal previewRequested(var rows, int index)

    implicitWidth: 360
    implicitHeight: 552
    clip: true

    function initialFocus(): void { addButton.forceActiveFocus(Qt.PopupFocusReason); }
    function focusPage(): void { initialFocus(); }

    function preview(): void {
        if (selected?.available) previewRequested(tray.items, list.currentIndex);
    }

    function removeSelected(): void {
        if (selected && !tray.busy) tray.remove([selected.id]);
    }

    onEnabledChanged: if (enabled && visible) tray.refresh(); else if (!enabled) picker.close()
    onVisibleChanged: {
        if (visible && enabled) tray.refresh();
        else picker.close();
    }

    FileDialog {
        id: picker
        title: qsTr("Add files to tray")
        fileMode: FileDialog.OpenFiles
        currentFolder: "file://" + Quickshell.env("HOME").split("/").map(encodeURIComponent).join("/")
        onAccepted: if (root.visible && root.enabled) root.tray.addUrls(selectedFiles)
        onVisibleChanged: {
            if (visible) root.presentationState?.acquireHold(root.pickerOwner, "trayEdit");
            else {
                root.presentationState?.releaseOwner(root.pickerOwner);
                if (root.visible && root.enabled) Qt.callLater(root.initialFocus);
            }
        }
    }

    Keys.onEscapePressed: event => {
        event.accepted = true;
        root.closeRequested();
    }

    Component.onCompleted: if (visible && enabled) tray.refresh()
    Component.onDestruction: presentationState?.releaseOwner(pickerOwner)

    Rectangle {
        anchors.fill: parent
        radius: Tokens.panelRadius
        color: Tokens.panelFill
        border.color: Tokens.panelLine
    }

    DropArea {
        anchors.fill: parent
        enabled: root.visible && root.enabled
        onEntered: drag => drag.accepted = drag.hasUrls && !!(drag.supportedActions & Qt.CopyAction)
        onDropped: drop => {
            if (!drop.hasUrls || !(drop.supportedActions & Qt.CopyAction)) return;
            root.tray.addUrls(drop.urls);
            drop.accept(Qt.CopyAction);
        }
    }

    ColumnLayout {
        anchors.fill: parent
        anchors.margins: 16
        spacing: 8

        DrawerHeader {
            Layout.fillWidth: true
            title: qsTr("File tray")
            icon: "󰉋"
            onCloseRequested: root.closeRequested()
        }

        Label {
            Layout.fillWidth: true
            color: root.tray.error ? Tokens.danger : Tokens.text_secondary
            text: root.tray.error || (root.tray.busy ? qsTr("Checking files…")
                : root.tray.items.length ? qsTr("%n reference(s)", "", root.tray.items.length)
                : qsTr("Drop files here or choose Add files."))
            textFormat: Text.PlainText
            wrapMode: Text.Wrap
        }

        RowLayout {
            Layout.fillWidth: true
            AlertButton {
                id: addButton
                highlighted: true
                text: qsTr("Add files")
                onClicked: picker.open()
                Keys.onReturnPressed: picker.open()
                Keys.onEnterPressed: picker.open()
            }
            AlertButton {
                text: qsTr("Refresh")
                enabled: !root.tray.busy
                onClicked: root.tray.refresh()
            }
        }

        ListView {
            id: list
            Layout.fillWidth: true
            Layout.fillHeight: true
            activeFocusOnTab: true
            keyNavigationEnabled: true
            clip: true
            model: root.tray.items
            ScrollBar.vertical: ScrollBar {}
            Keys.onDeletePressed: root.removeSelected()
            Keys.onReturnPressed: root.preview()
            Keys.onEnterPressed: root.preview()
            delegate: ItemDelegate {
                id: row
                required property var modelData
                required property int index
                highlighted: ListView.isCurrentItem
                background: Rectangle {
                    radius: Tokens.controlRadius
                    color: row.highlighted ? Tokens.selectedFill : row.hovered ? Tokens.hoverFill : "transparent"
                    border.color: row.highlighted && list.activeFocus ? Tokens.focus_ring : "transparent"
                }
                width: list.width
                activeFocusOnTab: false
                Accessible.name: modelData.name + (modelData.available ? "" : qsTr(" (unavailable)"))
                onClicked: {
                    list.currentIndex = index;
                    list.forceActiveFocus(Qt.MouseFocusReason);
                }
                TapHandler {
                    acceptedButtons: Qt.LeftButton
                    onTapped: if (tapCount > 1) root.preview()
                }
                contentItem: RowLayout {
                    spacing: 8
                    IconImage {
                        Layout.preferredWidth: 20
                        Layout.preferredHeight: 20
                        source: Quickshell.iconPath(row.modelData.icon, true)
                    }
                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: 0
                        Label {
                            Layout.fillWidth: true
                            text: row.modelData.name
                            textFormat: Text.PlainText
                            elide: Text.ElideMiddle
                            color: Tokens.text_primary
                        }
                        Label {
                            Layout.fillWidth: true
                            visible: !row.modelData.available || row.modelData.pinned
                            text: row.modelData.available ? qsTr("Pinned") : qsTr("Unavailable")
                            color: Tokens.text_secondary
                        }
                    }
                    Label {
                        visible: root.dragEnabled && row.modelData.available
                        text: "⠿"
                        font.pixelSize: 20
                        color: Tokens.text_secondary
                        Accessible.name: qsTr("Drag file")
                    }
                }

                DragHandler {
                    id: pointerDrag
                    enabled: root.dragEnabled && row.modelData.available
                    acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
                    target: null
                    property int revision: 0
                    onActiveChanged: {
                        if (active && !root.dragSession?.busy) revision = root.tray.prepareDrag(row.modelData.id);
                        else revision = 0;
                    }
                }

                Connections {
                    enabled: pointerDrag.revision > 0
                    target: root.tray
                    function onDragPrepared(revision: int, uri: string): void {
                        if (pointerDrag.revision !== revision) return;
                        pointerDrag.revision = 0;
                        if (uri && pointerDrag.active && root.visible && root.enabled)
                            root.dragSession?.begin({"text/uri-list": uri + "\r\n"}, "", "file-tray");
                    }
                }
            }
        }

        Flow {
            Layout.fillWidth: true
            spacing: 6
            AlertButton {
                text: qsTr("Preview")
                enabled: !!root.selected?.available
                onClicked: root.preview()
            }
            AlertButton {
                text: qsTr("Open")
                enabled: !!root.selected?.available && !root.tray.busy
                onClicked: root.tray.open(root.selected.id)
            }
            AlertButton {
                text: qsTr("Reveal")
                enabled: !!root.selected?.available && !root.tray.busy
                onClicked: root.tray.reveal(root.selected.id)
            }
            AlertButton {
                text: qsTr("Copy URI")
                enabled: !!root.selected?.available && !root.tray.busy
                onClicked: root.tray.copyUri(root.selected.id)
            }
            AlertButton {
                text: root.selected?.pinned ? qsTr("Unpin") : qsTr("Pin")
                enabled: !!root.selected && !root.tray.busy
                onClicked: root.tray.setPinned(root.selected.id, !root.selected.pinned)
            }
            AlertButton {
                text: qsTr("Remove reference")
                enabled: !!root.selected && !root.tray.busy
                onClicked: root.removeSelected()
            }
            AlertButton {
                text: qsTr("Clear unpinned")
                enabled: !root.tray.busy && root.tray.items.some(row => !row.pinned)
                onClicked: root.tray.clearUnpinned()
            }
        }
    }
}
