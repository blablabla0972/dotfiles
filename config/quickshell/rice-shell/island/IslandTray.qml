pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import QtQuick.Templates as T
import Quickshell
import Quickshell.Widgets
import "../theme"
import "../services"
import "IslandState.js" as IslandState

FocusScope {
    id: tray

    property var dragSession: null
    property bool dragEnabled: false
    property var selection: null
    property string returnId: ""
    readonly property bool previewing: !!selection
    readonly property var current: files.currentItem?.modelData ?? null
    readonly property bool safe: SessionPrivacy.safeToPresent
    property int dragRevision: 0
    property var dragging: null
    signal manageRequested()
    signal capturesRequested()
    signal dismissed()

    function initialFocus(): void {
        if (!enabled || !safe || previewing) return;
        if (files.count) {
            const index = returnId ? FileTray.items.findIndex(row => row.id === returnId) : -1;
            if (index >= 0) files.currentIndex = index;
            returnId = "";
            files.forceActiveFocus(Qt.PopupFocusReason);
        } else manage.forceActiveFocus(Qt.PopupFocusReason);
    }
    function preview(index: int): void {
        const row = FileTray.items[index];
        if (!safe || FileTray.busy || !row?.available) return;
        returnId = row.id;
        selection = {rows: FileTray.items.slice(), index};
    }
    function closePreview(): void {
        selection = null;
        Qt.callLater(initialFocus);
    }
    function detail(row): string {
        if (!row.available) return qsTr("Unavailable");
        const size = row.directory ? qsTr("Folder") : Qt.locale().formattedDataSize(row.size ?? 0, 1);
        return row.pinned ? qsTr("Pinned · %1").arg(size) : size;
    }

    onSafeChanged: if (safe) Qt.callLater(initialFocus)
    Component.onCompleted: {
        SessionPrivacy.watchPreview(tray, true);
        FileTray.refresh();
        Qt.callLater(initialFocus);
    }
    Component.onDestruction: if (SessionPrivacy) SessionPrivacy.watchPreview(tray, false)
    Connections {
        target: SessionPrivacy
        function onAccessRevoked(): void { tray.dismissed(); }
    }
    Connections {
        target: FileTray
        enabled: tray.dragRevision > 0
        function onDragPrepared(revision: int, uri: string): void {
            if (revision !== tray.dragRevision) return;
            tray.dragRevision = 0;
            if (uri && tray.dragging?.active && tray.enabled && tray.safe && !tray.previewing)
                tray.dragSession?.begin({"text/uri-list": uri + "\r\n"}, "", "island-tray");
        }
    }

    clip: true
    ColumnLayout {
        anchors.fill: parent
        anchors.margins: Math.min(22, tray.width / 18)
        visible: !tray.previewing && tray.safe
        enabled: visible
        spacing: 5

        RowLayout {
            Layout.fillWidth: true
            Text {
                Layout.fillWidth: true
                text: FileTray.error || qsTr("File tray")
                textFormat: Text.PlainText
                font.family: Tokens.fontFamily
                font.pixelSize: 16
                font.weight: Font.DemiBold
                color: FileTray.error ? Tokens.danger : Tokens.text_primary
                elide: Text.ElideRight
                Accessible.role: Accessible.Heading
            }
            IslandButton {
                objectName: "islandTrayPin"
                visible: files.count > 0
                enabled: !!tray.current?.available && !FileTray.busy
                text: tray.current?.pinned ? qsTr("Unpin") : qsTr("Pin")
                glyph: "󰐃"
                highlighted: !!tray.current?.pinned
                onClicked: if (tray.current) FileTray.setPinned(tray.current.id, !tray.current.pinned)
            }
            IslandButton {
                objectName: "islandTrayPreview"
                visible: files.count > 0
                enabled: !!tray.current?.available && !FileTray.busy
                text: qsTr("Quick Look")
                glyph: "󰈈"
                onClicked: tray.preview(files.currentIndex)
            }
            IslandButton {
                visible: CaptureResults.items.length > 0
                text: qsTr("Captures")
                font.pixelSize: Tokens.textSmall
                horizontalPadding: 10
                restingFill: Qt.alpha(Tokens.text_primary, 0.08)
                onClicked: tray.capturesRequested()
            }
            IslandButton {
                id: manage
                objectName: "islandTrayManage"
                text: qsTr("Add and manage files")
                glyph: "󰝰"
                onClicked: tray.manageRequested()
            }
            IslandButton {
                objectName: "islandTrayClose"
                text: qsTr("Close file tray")
                glyph: "󰅖"
                restingFill: Qt.alpha(Tokens.text_primary, 0.08)
                onClicked: tray.dismissed()
            }
        }

        Item {
            Layout.fillWidth: true
            Layout.fillHeight: true
            Text {
                anchors.centerIn: parent
                width: parent.width
                visible: !files.count
                text: FileTray.busy ? qsTr("Checking files…")
                    : tray.dragEnabled ? qsTr("Drop files here") : qsTr("Open File Tray to add files")
                font.family: Tokens.fontFamily
                font.pixelSize: Tokens.textBody
                color: Tokens.text_secondary
                horizontalAlignment: Text.AlignHCenter
                wrapMode: Text.Wrap
            }
            Rectangle {
                visible: files.contentWidth > files.width && files.width > 0
                width: Math.max(12, files.visibleArea.widthRatio * files.width)
                height: 3
                radius: 1.5
                y: parent.height + 6
                x: Math.max(0, Math.min(files.width - width, files.visibleArea.xPosition * files.width))
                color: Qt.alpha(Tokens.text_secondary, 0.45)
            }
            MouseArea {
                anchors.fill: parent
                z: 1
                acceptedButtons: Qt.NoButton
                onWheel: event => {
                    const extent = (files.currentItem?.width ?? 150) + files.spacing;
                    const step = extent * IslandState.wheelSteps(event.angleDelta.y, event.pixelDelta.y,
                        event.phase === Qt.NoScrollPhase, extent);
                    if (!step || files.contentWidth <= files.width) {
                        event.accepted = false;
                        return;
                    }
                    files.contentX = Math.max(files.originX, Math.min(files.originX
                        + files.contentWidth - files.width, files.contentX - step));
                    event.accepted = true;
                }
            }
            ListView {
                id: files

                objectName: "islandFiles"
                anchors.fill: parent
                orientation: ListView.Horizontal
                clip: true
                spacing: 6
                keyNavigationEnabled: true
                visible: count > 0
                activeFocusOnTab: true
                boundsBehavior: Flickable.StopAtBounds
                model: tray.safe ? FileTray.items : []
                onCountChanged: if (count && currentIndex < 0) currentIndex = 0
                Keys.onDeletePressed: if (tray.current && !FileTray.busy) FileTray.remove([tray.current.id])

                delegate: T.AbstractButton {
                    id: tile
                    required property var modelData
                    required property int index
                    width: Math.min(150, Math.max(96, (files.width - 6) / 2))
                    height: files.height
                    hoverEnabled: true
                    focusPolicy: Qt.NoFocus
                    Accessible.name: modelData.name + ", " + tray.detail(modelData)
                    onClicked: {
                        files.currentIndex = index;
                        files.forceActiveFocus(Qt.MouseFocusReason);
                    }
                    onDoubleClicked: tray.preview(index)
                    Keys.onSpacePressed: tray.preview(index)
                    Keys.onReturnPressed: tray.preview(index)
                    Keys.onEnterPressed: tray.preview(index)
                    background: Rectangle {
                        color: tile.hovered || tile.ListView.isCurrentItem ? Tokens.hoverFill : "transparent"
                        radius: Tokens.cardRadius
                        border.color: tile.ListView.isCurrentItem && files.activeFocus ? Tokens.focus_ring : "transparent"
                    }
                    contentItem: ColumnLayout {
                        spacing: 2
                        Item { Layout.fillHeight: true }
                        IconImage {
                            id: fileIcon
                            Layout.alignment: Qt.AlignHCenter
                            Layout.preferredWidth: Math.max(20, Math.min(66, tile.height - 54))
                            Layout.preferredHeight: Layout.preferredWidth
                            source: Quickshell.iconPath(tile.modelData.icon, true)
                            opacity: tile.modelData.available ? 1 : 0.45
                            Text {
                                anchors.centerIn: parent
                                visible: !fileIcon.source.toString() || fileIcon.status === Image.Error
                                text: ({"folder": "󰉋", "image-x-generic": "󰋩", "audio-x-generic": "󰎆",
                                    "video-x-generic": "󰕧", "application-pdf": "󰈦"})[tile.modelData.icon] || "󰈙"
                                font.family: Tokens.iconFamily
                                font.pixelSize: Math.max(16, fileIcon.width * 0.82)
                                color: Tokens.accent
                                Accessible.ignored: true
                            }
                        }
                        Text {
                            Layout.fillWidth: true
                            Layout.leftMargin: 7
                            Layout.rightMargin: 7
                            horizontalAlignment: Text.AlignHCenter
                            text: tile.modelData.name
                            textFormat: Text.PlainText
                            elide: Text.ElideMiddle
                            font.family: Tokens.fontFamily
                            font.weight: Font.Medium
                            font.pixelSize: Tokens.textBody
                            color: Tokens.text_primary
                        }
                        Text {
                            Layout.fillWidth: true
                            horizontalAlignment: Text.AlignHCenter
                            text: tray.detail(tile.modelData)
                            elide: Text.ElideRight
                            font.family: Tokens.fontFamily
                            font.pixelSize: Tokens.textSmall
                            color: Tokens.text_secondary
                        }
                        Item { Layout.fillHeight: true }
                    }
                    DragHandler {
                        id: drag
                        target: null
                        enabled: tray.dragEnabled && tile.modelData.available
                        acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
                        onActiveChanged: {
                            if (active && !tray.dragSession?.busy) {
                                tray.dragging = drag;
                                tray.dragRevision = FileTray.prepareDrag(tile.modelData.id);
                            } else if (tray.dragging === drag) {
                                tray.dragging = null;
                                tray.dragRevision = 0;
                            }
                        }
                    }
                }
            }
        }
    }

    Loader {
        id: look
        anchors.fill: parent
        anchors.margins: 15
        active: tray.previewing && tray.safe
        focus: active
        source: active ? "../overlays/QuickLook.qml" : ""
        onLoaded: {
            item.exclusions = Qt.binding(() => FileTray.exclusions);
            item.canOpen = Qt.binding(() => !FileTray.busy);
            item.openRequested.connect(row => FileTray.openReference(row));
            item.active = Qt.binding(() => look.active);
            item.fileChanged.connect(row => tray.returnId = row?.id ?? "");
            item.closed.connect(tray.closePreview);
            item.setSelection(tray.selection.rows, tray.selection.index);
            item.forceActiveFocus(Qt.PopupFocusReason);
        }
    }
}
