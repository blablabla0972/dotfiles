pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Wayland
import "../dashboard"
import "../dashboard/material"
import "../dashboard/WidgetRegistry.js" as Cards
import "WidgetPlacement.js" as Placement

PanelWindow {
    id: host
    property ShellScreen targetScreen: null
    property var preferences: null
    property var focusActivity: null
    property bool dialogOpen: false
    property bool editing: false
    property string selected: ""
    property string revision: ""
    property var draft: []
    readonly property bool interactive: editing && !dialogOpen
    readonly property string output: targetScreen?.name ?? ""
    readonly property var outputs: Quickshell.screens.map(screen => screen.name)
    readonly property var saved: preferences?.values?.widgetPlacements ?? []
    readonly property var rows: editing ? draft : saved.length ? saved : Placement.defaults
    readonly property bool conflict: editing && preferences?.revision !== revision
    readonly property int rendered: Number(!!clock.item) + Number(!!calendar.item) + Number(!!focusCard.item)
    signal finished()

    screen: targetScreen
    anchors { left: true; right: true; top: true; bottom: true }
    color: "transparent"
    exclusionMode: ExclusionMode.Normal
    visible: !!targetScreen && (editing || rows.some(row => Placement.owner(row, outputs) === output))
    WlrLayershell.layer: interactive ? WlrLayer.Overlay : WlrLayer.Bottom
    WlrLayershell.namespace: "rice-desktop-widgets"
    WlrLayershell.keyboardFocus: interactive ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None
    mask: Region {
        item: host.interactive ? toolbar : null
        Region { item: host.interactive && clock.visible ? clock : null }
        Region { item: host.interactive && calendar.visible ? calendar : null }
        Region { item: host.interactive && focusCard.visible ? focusCard : null }
    }
    onInteractiveChanged: if (interactive) Qt.callLater(() => { if (host.interactive) surface.forceActiveFocus(); })

    function begin(): bool {
        if (!preferences?.editable || !output || editing || dialogOpen) return false;
        revision = preferences.revision;
        draft = rows.slice();
        selected = draft.find(r => Placement.owner(r, outputs) === output)?.id ?? "";
        editing = true;
        return true;
    }
    function finish(save: bool): void {
        if (!editing || (save && (conflict || !preferences?.editable || !Placement.valid(draft)))) return;
        if (save) preferences.propose("widgetPlacements", draft);
        editing = false;
        draft = [];
        finished();
    }
    function change(row, dx, dy, resize): void {
        if (!interactive || !row) return;
        selected = row.id;
        const patch = resize ? {width:row.width + dx, height:row.height + dy} : {x:row.x + dx, y:row.y + dy};
        const next = Placement.fit(Object.assign({}, row, patch, {output}), surface.width, surface.height);
        draft = draft.map(item => item.id === next.id ? next : item);
    }
    function select(kind): void {
        const row = draft.find(r => r.id === kind);
        if (!row || Placement.owner(row, outputs) !== output) {
            const original = Placement.defaults.find(r => r.id === kind);
            const moved = Placement.fit(Object.assign({}, original, {output}), surface.width, surface.height);
            draft = draft.filter(r => r.id !== kind).concat([moved]);
        }
        selected = kind;
        surface.forceActiveFocus();
    }
    function removeSelected(): void {
        if (draft.length < 2 || !selected) return;
        draft = draft.filter(r => r.id !== selected);
        selected = draft.find(r => Placement.owner(r, outputs) === output)?.id ?? "";
    }

    component Handle: Rectangle {
        id: handle
        required property bool resize
        required property var card
        width: 30
        height: 30
        radius: 12
        color: Tokens.selectedFill
        border.color: Tokens.cardLine
        Text {
            anchors.centerIn: parent
            text: handle.resize ? "↘" : "✥"
            font.pixelSize: 19
            color: Tokens.text_primary
        }
        Accessible.name: (resize ? qsTr("Resize %1") : qsTr("Move %1")).arg(host.label(handle.card.kind))
        HoverHandler { cursorShape: handle.resize ? Qt.SizeFDiagCursor : Qt.SizeAllCursor }
        DragHandler {
            target: null
            property var start: null
            onActiveChanged: if (active) {
                start = handle.card.placement;
                host.select(handle.card.kind);
            }
            onActiveTranslationChanged: if (active && start)
                host.change(start, activeTranslation.x, activeTranslation.y, handle.resize)
        }
    }

    component Widget: Loader {
        id: widget
        required property string kind
        readonly property var row: host.rows.find(r => r.id === kind) ?? null
        readonly property var placement: row ? Placement.fit(row, surface.width, surface.height) : null
        readonly property var context: ({visible:host.visible && !!row && Placement.owner(row, host.outputs) === host.output,
            editing:host.interactive, previewOnly:host.editing, output:host.output})
        active: context.visible
        visible: active
        enabled: context.editing
        x: placement?.x ?? 0
        y: placement?.y ?? 0
        width: placement?.width ?? 0
        height: placement?.height ?? 0
        z: host.selected === kind && context.editing ? 2 : 0
        clip: true
        Accessible.name: host.label(kind)
        Accessible.role: Accessible.Pane
        Rectangle {
            anchors.fill: parent
            z: 1
            visible: widget.context.editing
            radius: Tokens.cardRadius
            color: "transparent"
            border.color: host.selected === widget.kind ? Tokens.focus_ring : Tokens.cardLine
            border.width: 2
            TapHandler { onTapped: host.select(widget.kind) }
            Handle { card: widget; resize: false; anchors.right: parent.right; anchors.top: parent.top; anchors.margins: 4 }
            Handle { card: widget; resize: true; anchors.right: parent.right; anchors.bottom: parent.bottom; anchors.margins: 4 }
        }
    }

    function label(kind: string): string {
        return Cards.entries.find(row => row.id === kind)?.labelKey ?? qsTr("Focus");
    }

    FocusScope {
        id: surface
        anchors.fill: parent
        focus: host.interactive
        Keys.onPressed: event => {
            if (!host.interactive) return;
            if (event.key === Qt.Key_Escape) host.finish(false);
            else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) host.finish(true);
            else if (event.key === Qt.Key_Delete) host.removeSelected();
            else {
                const dx = (event.key === Qt.Key_Left ? -1 : event.key === Qt.Key_Right ? 1 : 0);
                const dy = (event.key === Qt.Key_Up ? -1 : event.key === Qt.Key_Down ? 1 : 0);
                if (!dx && !dy) return;
                const row = host.draft.find(r => r.id === host.selected);
                if (row) host.change(Placement.fit(row, width, height), dx * 8, dy * 8, !!(event.modifiers & Qt.ShiftModifier));
            }
            event.accepted = true;
        }
        Widget { id: clock; kind: "clock"; sourceComponent: ClockCard {} }
        Widget { id: calendar; kind: "calendar"; sourceComponent: CalendarCard { showAgenda: false } }
        Widget {
            id: focusCard
            kind: "focus"
            sourceComponent: Rectangle {
                color: Tokens.dashboardCard
                radius: Tokens.cardRadius
                border.color: Tokens.cardLine
                Column {
                    anchors.left: parent.left
                    anchors.leftMargin: Tokens.spaceLg
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: 4
                    Text {
                        text: qsTr("Focus timer")
                        font.family: Tokens.fontFamily
                        font.pixelSize: Tokens.textSmall
                        color: Tokens.text_secondary
                    }
                    Text {
                        text: host.focusActivity?.time || qsTr("No timer running")
                        textFormat: Text.PlainText
                        font.family: Tokens.fontFamily
                        font.pixelSize: Tokens.textTitle
                        color: Tokens.text_primary
                    }
                }
            }
        }
        Rectangle {
            id: toolbar
            visible: host.interactive
            anchors.horizontalCenter: parent.horizontalCenter
            anchors.bottom: parent.bottom
            anchors.bottomMargin: 12
            width: Math.max(1, Math.min(parent.width - 16, 610))
            height: options.implicitHeight + 24
            radius: Tokens.panelRadius
            color: Tokens.panelFill
            border.color: Tokens.panelLine
            z: 3
            ColumnLayout {
                id: options
                anchors.fill: parent
                anchors.margins: 12
                spacing: 8
                Text {
                    Layout.fillWidth: true
                    text: host.conflict ? qsTr("Settings changed. Cancel and reopen to edit.")
                        : qsTr("Select or add a widget. Arrows move it. Shift + arrows resize it.")
                    wrapMode: Text.Wrap
                    color: host.conflict ? Tokens.warning : Tokens.text_secondary
                    font.family: Tokens.fontFamily
                    font.pixelSize: Tokens.textSmall
                }
                Flow {
                    Layout.fillWidth: true
                    spacing: 6
                    Repeater {
                        model: Placement.defaults
                        delegate: AlertButton {
                            required property var modelData
                            text: host.label(modelData.kind)
                            highlighted: modelData.id === host.selected
                            onClicked: host.select(modelData.kind)
                        }
                    }
                    AlertButton { text: qsTr("Remove"); enabled: !!host.selected && host.draft.length > 1; onClicked: host.removeSelected() }
                    AlertButton { text: qsTr("Cancel"); onClicked: host.finish(false) }
                    AlertButton {
                        text: qsTr("Done")
                        highlighted: true
                        enabled: !host.conflict && !!host.preferences?.editable
                        onClicked: host.finish(true)
                    }
                }
            }
        }
    }
}
