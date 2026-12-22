pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import QtQuick.Controls
import "material"
import "ControlRegistry.js" as Controls
import "WidgetRegistry.js" as Cards

FocusScope {
    id: gallery
    property var preferences: null
    property var draft: Cards.preset("balanced")
    property string revision: ""
    property bool saved: false
    property bool cards: false
    readonly property bool conflict: !!preferences && revision !== preferences.revision
    readonly property var sections: Controls.grouped(draft.controlOrder)
    readonly property var order: cards ? draft.cardOrder : sections.sliders.concat(sections.tiles)
    readonly property var hidden: cards ? draft.hiddenCards : draft.hiddenControls
    signal closeRequested()

    function begin(): void {
        if (!preferences) return;
        revision = preferences.revision;
        draft = Cards.normalize(preferences.values.dashboardLayout);
        saved = false;
        list.forceActiveFocus(Qt.PopupFocusReason);
    }
    function preset(name): void { draft = Cards.preset(name); }
    function moveEntry(card: bool, from: int, to: int): void {
        const key = card ? "cardOrder" : "controlOrder";
        const rows = card ? draft.cardOrder.slice() : sections.sliders.concat(sections.tiles);
        if (from === to || from < 0 || to < 0 || from >= rows.length || to >= rows.length) return;
        if (!card) {
            const split = sections.sliders.length;
            to = from < split ? Math.min(to, split - 1) : Math.max(to, split);
            if (from === to) return;
        }
        rows.splice(to, 0, rows.splice(from, 1)[0]);
        draft = Object.assign({}, draft, { [key]: rows });
        list.currentIndex = to;
        list.positionViewAtIndex(to, ListView.Contain);
    }
    function toggleEntry(card: bool, id: string): void {
        const key = card ? "hiddenCards" : "hiddenControls";
        const ids = draft[key];
        if (!(card ? Cards.defaults : Controls.defaults).includes(id)) return;
        draft = Object.assign({}, draft, { [key]: ids.includes(id) ? ids.filter(i => i !== id) : ids.concat(id) });
    }
    function done(): void {
        if (saved || conflict || !preferences?.editable || !Cards.valid(draft)) return;
        saved = true;
        preferences.propose("dashboardLayout", Cards.normalize(draft));
        closeRequested();
    }
    function cancel(): void {
        if (preferences) draft = Cards.normalize(preferences.values.dashboardLayout);
        closeRequested();
    }

    Rectangle {
        anchors.fill: parent
        radius: Tokens.panelRadius
        color: Tokens.panelFill
        border.color: Tokens.panelLine
    }
    ColumnLayout {
        anchors.fill: parent
        anchors.margins: Tokens.spaceMd
        spacing: Tokens.spaceSm
        DrawerHeader {
            title: qsTr("Edit Home")
            icon: "󰒓"
            Layout.fillWidth: true
            onCloseRequested: gallery.cancel()
        }
        RowLayout {
            Layout.fillWidth: true
            AlertButton {
                Layout.fillWidth: true
                text: qsTr("Controls")
                highlighted: !gallery.cards
                onClicked: gallery.cards = false
            }
            AlertButton {
                Layout.fillWidth: true
                text: qsTr("Home cards")
                highlighted: gallery.cards
                onClicked: gallery.cards = true
            }
        }
        Flow {
            Layout.fillWidth: true
            spacing: Tokens.spaceXs
            Repeater {
                model: Cards.presets
                delegate: AlertButton {
                    required property string modelData
                    text: modelData === "balanced" ? qsTr("Balanced") : modelData === "compact" ? qsTr("Compact") : qsTr("Media")
                    highlighted: gallery.draft.homePreset === modelData
                    onClicked: gallery.preset(modelData)
                }
            }
        }
        Text {
            Layout.fillWidth: true
            text: gallery.conflict ? qsTr("Settings changed elsewhere. Reload the saved layout to continue.")
                : qsTr("Drag the handle or use Ctrl + ↑ / ↓. Space shows or hides the selection.")
            font.family: Tokens.fontFamily
            font.pixelSize: Tokens.textSmall
            color: gallery.conflict ? Tokens.warning : Tokens.text_secondary
            wrapMode: Text.Wrap
        }
        ListView {
            id: list
            objectName: "layoutRows"
            Layout.fillWidth: true
            Layout.fillHeight: true
            model: gallery.order
            clip: true
            boundsBehavior: Flickable.StopAtBounds
            activeFocusOnTab: true
            highlightMoveDuration: 0
            ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }
            Keys.onPressed: event => {
                if (event.key === Qt.Key_Space && currentIndex >= 0)
                    gallery.toggleEntry(gallery.cards, gallery.order[currentIndex]);
                else if (event.modifiers === Qt.ControlModifier && [Qt.Key_Up, Qt.Key_Down].includes(event.key))
                    gallery.moveEntry(gallery.cards, currentIndex, currentIndex + (event.key === Qt.Key_Up ? -1 : 1));
                else return;
                event.accepted = true;
            }
            delegate: Rectangle {
                id: row
                required property int index
                required property string modelData
                readonly property var meta: (gallery.cards ? Cards.entries : Controls.entries).find(entry => entry.id === modelData)
                readonly property bool shown: !gallery.hidden.includes(modelData)
                width: list.width - 10
                height: 46
                color: reorder.active ? Tokens.selectedFill : ListView.isCurrentItem ? Tokens.hoverFill : "transparent"
                radius: Tokens.controlRadius
                border.color: ListView.isCurrentItem && list.activeFocus ? Tokens.focus_ring : Tokens.cardLine
                z: reorder.active ? 2 : 0
                transform: Translate { y: reorder.active ? reorder.activeTranslation.y : 0 }
                Accessible.role: Accessible.CheckBox
                Accessible.name: meta?.labelKey ?? ""
                Accessible.checkable: true
                Accessible.checked: shown
                Accessible.onToggleAction: gallery.toggleEntry(gallery.cards, modelData)
                RowLayout {
                    anchors.fill: parent
                    anchors.leftMargin: Tokens.spaceXs
                    anchors.rightMargin: Tokens.spaceXs
                    spacing: 5
                    Text {
                        text: "󰇙"
                        font.family: Tokens.iconFamily
                        font.pixelSize: 20
                        horizontalAlignment: Text.AlignHCenter
                        Layout.preferredWidth: 26
                        Layout.fillHeight: true
                        verticalAlignment: Text.AlignVCenter
                        color: Tokens.text_secondary
                        HoverHandler { cursorShape: Qt.OpenHandCursor }
                        DragHandler {
                            id: reorder
                            target: null
                            xAxis.enabled: false
                            property int destination: -1
                            onActiveTranslationChanged: if (active)
                                destination = Math.max(0, Math.min(list.count - 1, row.index + Math.round(activeTranslation.y / row.height)))
                            onActiveChanged: {
                                if (active) { list.currentIndex = row.index; destination = row.index; }
                                else if (destination >= 0) gallery.moveEntry(gallery.cards, row.index, destination);
                            }
                            onCanceled: destination = -1
                        }
                    }
                    Text {
                        text: row.meta?.icon ?? ""
                        font.family: Tokens.iconFamily
                        font.pixelSize: 16
                        color: row.shown ? Tokens.accent : Tokens.text_secondary
                    }
                    Text {
                        Layout.fillWidth: true
                        text: row.meta?.labelKey ?? ""
                        font.family: Tokens.fontFamily
                        font.pixelSize: Tokens.textSmall
                        color: row.shown ? Tokens.text_primary : Tokens.text_secondary
                        elide: Text.ElideRight
                        maximumLineCount: 2
                        wrapMode: Text.Wrap
                        TapHandler { onTapped: { list.currentIndex = row.index; list.forceActiveFocus(); } }
                    }
                    AlertButton {
                        text: row.shown ? qsTr("Hide") : qsTr("Show")
                        Accessible.name: qsTr("%1 %2").arg(text).arg(row.meta?.labelKey ?? "")
                        onActiveFocusChanged: if (activeFocus) list.currentIndex = row.index
                        onClicked: gallery.toggleEntry(gallery.cards, row.modelData)
                    }
                }
            }
        }
        RowLayout {
            Layout.fillWidth: true
            AlertButton {
                text: gallery.conflict ? qsTr("Reload") : qsTr("Reset")
                onClicked: gallery.conflict ? gallery.begin() : gallery.preset("balanced")
            }
            Item { Layout.fillWidth: true }
            AlertButton { text: qsTr("Cancel"); onClicked: gallery.cancel() }
            AlertButton {
                text: qsTr("Done")
                highlighted: true
                enabled: !gallery.saved && !gallery.conflict && !!gallery.preferences?.editable
                onClicked: gallery.done()
            }
        }
    }
}
