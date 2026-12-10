pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import "../theme"

PanelWindow {
    id: root
    property bool standalone: false
    property bool reducedMotion: false
    property bool presented: false
    property bool fresh: false
    property bool pastePending: false
    property bool details: false
    property real reveal: presented ? 1 : 0
    property var target: null
    property string error: ""
    property string confirm: ""
    property string filter: "all"
    property string database: ""
    property var entries: []
    property var preview: ({})
    readonly property var previews: new Map()
    readonly property var thumbs: new Map()
    readonly property bool busy: work.running && !["list", "version"].includes(work.action)
    readonly property string backend: Quickshell.shellDir + "/../clipboard-history/clipboard.py"
    readonly property var results: {
        const query = search.text.trim().toLocaleLowerCase();
        return !query && filter === "all" ? entries : entries.filter(item =>
            (filter === "all" || filter === item.group) && (!query || item.search.includes(query)));
    }
    readonly property var selected: results[history.currentIndex]
    readonly property string selectedId: selected?.id || ""

    visible: presented || reveal > 0
    anchors { top: true; bottom: true; left: true; right: true }
    color: "transparent"; exclusionMode: ExclusionMode.Ignore
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.namespace: "clipboard-history"
    WlrLayershell.keyboardFocus: presented && target !== null ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None
    mask: Region { item: root.presented ? surface : null }

    function showOn(output: var, address = ""): void {
        if (busy || pastePending || destination.running) return;
        if (output) screen = output;
        target = address || null;
        // Get the active address before the layer takes keyboard focus.
        if (target === null) destination.start("focus");
        error = ""; details = false; filter = "all"; search.clear();
        resetSelection();
        presented = true;
        search.forceActiveFocus();
        if (!fresh || !database || !entries.length) reload.restart();
    }
    function dismiss(): void { if (!busy) presented = false; }
    function resetSelection(): void {
        confirm = "";
        history.currentIndex = results.length ? 0 : -1;
        history.positionViewAtBeginning();
    }
    function move(step: int): void {
        if (history.count && !confirm) history.currentIndex = Math.max(0, Math.min(history.count - 1, history.currentIndex + step));
    }
    function choose(action: string): void {
        if (action === "preview") { details = !details; search.forceActiveFocus(); return; }
        if (action === "delete" && !confirm) { confirm = "delete"; return; }
        if (!presented || !fresh || busy || (action === "paste" && target === null) || (action !== "wipe" && !selectedId)) return;
        error = "";
        pastePending = action === "paste";
        work.start(pastePending ? "copy" : action, action === "wipe" ? "" : selectedId);
    }
    function parse(text: string): var {
        try { return JSON.parse(text); }
        catch (_) { return { error: "Không đọc được dữ liệu clipboard." }; }
    }
    function remember(cache: var, id: string, value: var, limit: int): void {
        if (cache.size >= limit && !cache.has(id)) cache.delete(cache.keys().next().value);
        cache.set(id, value);
    }
    function requestPreview(): void {
        if (presented && fresh && details && selectedId && !preview.kind && !reader.running) reader.start("preview", selectedId);
    }
    function invalidate(): void {
        fresh = false; previews.clear(); thumbs.clear(); preview = ({});
        reload.restart();
    }

    onSelectedIdChanged: { preview = previews.get(selectedId) || ({}); confirm = ""; requestPreview(); }
    onDetailsChanged: requestPreview()
    onPresentedChanged: if (!presented && !reveal) settled()
    onRevealChanged: if (!reveal) settled()
    function settled(): void {
        if (presented) return;
        if (pastePending) restoreFocus.restart();
        else if (standalone) Qt.quit();
        else { previews.clear(); preview = ({}); search.clear(); }
    }
    Behavior on reveal {
        enabled: !root.reducedMotion
        onEnabledChanged: if (!enabled && animation.running)
            root.reveal = Qt.binding(() => root.presented ? 1 : 0)
        NumberAnimation {
            duration: root.presented ? Tokens.popupEnterMotion : 105
            easing.type: root.presented ? Easing.OutQuint : Easing.InCubic
        }
    }
    // Let keyboard focus return to the captured app before it is checked by the backend.
    Timer { id: restoreFocus; interval: 32; onTriggered: work.start("paste", root.target) }

    Component.onCompleted: {
        if (standalone) showOn(screen, Quickshell.env("CLIPBOARD_FOCUS_ADDRESS"));
        else work.start("version");
    }
    FileView {
        path: root.database; watchChanges: !root.standalone
        preload: false; printErrors: false
        onFileChanged: root.invalidate()
    }
    Timer {
        id: reload; interval: 20; repeat: true
        onTriggered: if (!work.running) { stop(); work.start("list"); }
    }

    component Request: Process {
        property string action
        property string entry
        signal returned(int code, string data, string errorText)
        command: action === "focus" ? ["hyprctl", "activewindow", "-j"]
            : action === "list" && !root.standalone ? ["cliphist", "-preview-width", "16384", "list"]
            : ["list", "version"].includes(action) ? ["cliphist", action]
            : ["python3", "-S", root.backend, action, ...(entry ? [entry] : [])]
        stdout: StdioCollector { id: out }
        stderr: StdioCollector { id: err }
        onExited: code => returned(code, out.text, err.text)
        function start(operation: string, argument = ""): void { action = operation; entry = argument; running = true; }
    }
    Request {
        id: work
        onReturned: (code, text, stderr) => {
            if (action === "version") {
                root.database = /^db-path\t(.+)$/m.exec(text + stderr)?.[1] || "";
                reload.restart();
                return;
            }
            if (action === "list") {
                if (reload.running) return;
                if (code && stderr.trim() !== "opening db: please store something first") {
                    root.error = "Không đọc được dữ liệu clipboard."; return;
                }
                const index = history.currentIndex, previous = root.selectedId, entries = [];
                const known = root.entries.length ? Object.create(null) : null;
                for (const item of root.entries) known[item.id] = item;
                for (const line of text.split(/\r\n|[\n\r\v\f\x1c-\x1e\x85\u2028\u2029]/)) {
                    const tab = line.indexOf("\t"), id = line.slice(0, tab), full = line.slice(tab + 1);
                    if (tab < 1 || !/^\d+$/.test(id)) continue;
                    const cached = known && known[id];
                    if (cached?.full === full) {
                        entries.push(cached);
                        continue;
                    }
                    const binary = full.startsWith("[[ binary data ");
                    const raw = binary || full.length <= 100 ? full : full.slice(0, 100) + "…";
                    const image = binary && /\b(png|jpe?g|webp|gif|bmp|svg|tiff?)\b/i.test(raw);
                    const kind = image ? "image" : binary ? "binary" : /^\s*https?:\/\//i.test(raw) ? "link" : "text";
                    const detail = binary ? raw.slice(15, -2).trim().replace(/(\d)x(\d)/, "$1×$2") : "";
                    entries.push({ id, raw, full, detail, kind, group: binary ? kind : "text",
                        search: ((image ? "Ảnh Hình ảnh " : "") + raw + " " + detail).toLocaleLowerCase() });
                }
                root.entries = entries;
                const retained = previous ? root.results.findIndex(item => item.id === previous) : -1;
                history.currentIndex = retained >= 0 ? retained : Math.min(Math.max(0, index), root.results.length - 1);
                root.fresh = true; root.requestPreview();
                return;
            }
            const data = root.parse(text);
            if (data.error) {
                root.error = data.error; root.pastePending = false;
                if (action === "paste") { root.presented = true; search.forceActiveFocus(); }
            } else if (action === "copy") root.presented = false;
            else if (action === "paste") { root.pastePending = false; root.settled(); }
            else if (data.ok) { root.confirm = ""; root.invalidate(); search.forceActiveFocus(); }
        }
    }
    Request {
        id: destination
        onReturned: (_, text) => {
            if (!root.presented) return;
            const active = root.parse(text);
            root.target = active.address || "";
            if (active.error) root.error = active.error;
            search.forceActiveFocus();
        }
    }
    Request {
        id: reader
        onReturned: (_, text) => {
            if (!root.presented || !root.fresh || entry !== root.selectedId) { Qt.callLater(root.requestPreview); return; }
            root.preview = root.parse(text);
            if (root.preview.id === entry && root.preview.kind !== "image") root.remember(root.previews, entry, root.preview, 12);
        }
    }

    component TextLabel: Label { color: Tokens.text_primary; font.family: Tokens.fontFamily; textFormat: Text.PlainText }
    component ButtonFace: Button {
        id: button
        property bool primary: false
        property bool danger: false
        property bool chosen: false
        implicitHeight: 34
        font.family: Tokens.fontFamily
        palette.buttonText: !enabled ? Tokens.text_secondary : primary ? Tokens.on_accent
            : danger ? Tokens.danger : chosen ? Tokens.accent : Tokens.text_primary
        Accessible.name: ToolTip.text || text
        ToolTip.visible: hovered && !!ToolTip.text
        ToolTip.delay: 600
        Keys.onReturnPressed: event => { if (!event.isAutoRepeat) click(); }
        Keys.onEnterPressed: event => { if (!event.isAutoRepeat) click(); }
        background: Rectangle {
            radius: Tokens.controlRadius
            color: button.primary && button.enabled ? Tokens.accent : button.down ? Tokens.pressedFill
                : button.chosen ? Tokens.selectedFill : button.hovered ? Tokens.hoverFill : "transparent"
            border.width: button.visualFocus ? 2 : 0
            border.color: button.primary ? Tokens.on_accent : Tokens.focus_ring
        }
    }
    component Trash: ButtonFace {
        text: "󰆴"; font.family: Tokens.iconFamily; font.pixelSize: 16
        padding: 0; implicitWidth: 30; implicitHeight: 30
    }
    component Hint: TextLabel { font.pixelSize: 11; color: Tokens.text_secondary }

    Variants {
        model: root.presented ? Quickshell.screens.filter(screen => screen !== root.screen) : []
        PanelWindow {
            required property var modelData
            screen: modelData; color: "transparent"; exclusionMode: ExclusionMode.Ignore
            anchors { top: true; bottom: true; left: true; right: true }
            WlrLayershell.layer: WlrLayer.Top
            WlrLayershell.namespace: "clipboard-history-dismiss"
            MouseArea { anchors.fill: parent; acceptedButtons: Qt.AllButtons; onPressed: root.dismiss() }
        }
    }

    Rectangle {
        id: surface
        anchors.fill: parent; color: Qt.alpha(Tokens.scrim, 0.18 * root.reveal)
        TapHandler { acceptedButtons: Qt.AllButtons; onTapped: point => { if (!card.contains(card.mapFromItem(surface, point.position))) root.dismiss(); } }
        Pane {
            id: card
            readonly property bool compact: width < 460
            anchors.horizontalCenter: parent.horizontalCenter
            width: Math.max(1, Math.min(536, parent.width - 24))
            height: Math.min(parent.height - 30, (compact ? 444 : 424) + (root.details ? 174 : 0) + (root.error ? warning.implicitHeight : 0))
            y: Math.min(48, Math.max(8, parent.height - height - 12)) - 10 * (1 - root.reveal)
            enabled: root.presented; opacity: root.presented ? 1 : Math.min(1, root.reveal * 1.6)
            scale: 0.97 + 0.03 * root.reveal; transformOrigin: Item.Top
            padding: Tokens.spaceLg
            background: GlassSurface { radius: Tokens.panelRadius + 5 }

            contentItem: ColumnLayout {
                spacing: Tokens.spaceSm
                RowLayout {
                    Layout.fillWidth: true
                    TextLabel {
                        text: "Lịch sử clipboard"; elide: Text.ElideRight; Layout.fillWidth: true
                        font.pixelSize: 17; font.weight: Font.DemiBold; Accessible.role: Accessible.Heading
                    }
                    Hint {
                        visible: card.width >= 360
                        text: (history.count < root.entries.length ? history.count + " / " : "") + root.entries.length + " mục"
                    }
                    Trash { ToolTip.text: "Xóa lịch sử"; enabled: root.entries.length > 0 && root.fresh && !root.busy; onClicked: root.confirm = "wipe" }
                    ButtonFace { text: "×"; font.pixelSize: 20; ToolTip.text: "Đóng · Esc"; onClicked: root.dismiss() }
                }

                TextField {
                    id: search
                    Layout.fillWidth: true; implicitHeight: 44; leftPadding: 37
                    rightPadding: side.visible ? side.width + 12 : 8
                    font.family: Tokens.fontFamily; font.pixelSize: Tokens.textSection
                    placeholderText: "Tìm trong lịch sử…"; selectByMouse: true
                    color: Tokens.text_primary; placeholderTextColor: Tokens.text_secondary
                    Accessible.name: "Tìm kiếm clipboard"
                    background: Rectangle {
                        radius: 12; color: Tokens.cardFill
                        border.color: search.activeFocus ? Qt.alpha(Tokens.focus_ring, 0.65) : Tokens.panelLine
                        TextLabel { x: 12; anchors.verticalCenter: parent.verticalCenter; text: "󰍉"; font.family: Tokens.iconFamily; Accessible.ignored: true }
                    }
                    ButtonFace {
                        id: side
                        anchors { right: parent.right; rightMargin: 6; verticalCenter: parent.verticalCenter }
                        visible: !!search.text || search.width >= 185
                        enabled: !!search.text; text: enabled ? "×" : "Ctrl+F"
                        Accessible.name: enabled ? "Xóa tìm kiếm" : text
                        onClicked: { search.clear(); search.forceActiveFocus(); }
                    }
                    onTextChanged: root.resetSelection()
                    onAccepted: if (!root.confirm) root.choose("paste")
                    Keys.onDownPressed: root.move(1)
                    Keys.onUpPressed: root.move(-1)
                    Keys.onPressed: event => {
                        if (!event.modifiers && !search.text && [Qt.Key_Left, Qt.Key_Right].includes(event.key)) {
                            root.move(event.key === Qt.Key_Left ? -1 : 1);
                            event.accepted = true;
                        } else if (event.key === Qt.Key_Delete && event.modifiers === Qt.ShiftModifier) {
                            if (root.selectedId && !root.confirm && root.fresh && !root.busy) root.confirm = "delete";
                            event.accepted = true;
                        }
                    }
                }
                Row {
                    spacing: 3
                    Repeater {
                        model: ["all", "text", "image"]
                        ButtonFace {
                            required property string modelData
                            text: ({all: "Tất cả", text: "Văn bản", image: "Ảnh"})[modelData]
                            implicitHeight: 29; chosen: root.filter === modelData
                            Accessible.checkable: true; Accessible.checked: chosen
                            onClicked: { root.filter = modelData; root.resetSelection(); search.forceActiveFocus(); }
                        }
                    }
                }

                ListView {
                    id: history
                    Layout.fillWidth: true; Layout.fillHeight: true; visible: !root.details
                    clip: true; spacing: 4; cacheBuffer: 0; activeFocusOnTab: count > 0
                    model: root.results; currentIndex: -1; boundsBehavior: Flickable.StopAtBounds
                    ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }
                    onCurrentIndexChanged: if (currentIndex >= 0) positionViewAtIndex(currentIndex, ListView.Contain)
                    Keys.onReturnPressed: event => { if (!event.isAutoRepeat && !root.confirm) root.choose("paste"); }
                    Keys.onEnterPressed: event => { if (!event.isAutoRepeat && !root.confirm) root.choose("paste"); }
                    delegate: ItemDelegate {
                        id: row
                        required property var modelData
                        required property int index
                        readonly property bool image: modelData.kind === "image"
                        readonly property bool swatch: /^#[0-9a-fA-F]{6}$/.test(modelData.raw)
                        property string thumb: root.thumbs.get(modelData.id) || ""
                        width: Math.max(1, history.width - 8); height: 54; padding: 8; hoverEnabled: true
                        highlighted: history.currentIndex === index
                        Accessible.name: image ? "Ảnh · " + modelData.detail : modelData.raw
                        onClicked: history.currentIndex = index
                        onDoubleClicked: if (!root.confirm) root.choose("paste")
                        Request {
                            action: "thumbnail"; entry: row.modelData.id
                            running: root.presented && root.fresh && row.image && !root.thumbs.has(entry)
                            onReturned: (_, text) => {
                                row.thumb = root.parse(text).source || "";
                                root.remember(root.thumbs, entry, row.thumb, 48);
                            }
                        }
                        background: Rectangle {
                            radius: Tokens.cardRadius
                            color: row.highlighted ? Tokens.selectedFill : row.hovered ? Tokens.hoverFill : Tokens.cardFill
                            border.color: row.highlighted || row.visualFocus ? Tokens.accent : Tokens.panelLine
                        }
                        contentItem: RowLayout {
                            Rectangle {
                                implicitWidth: 34; implicitHeight: 34; radius: 8
                                color: row.swatch ? row.modelData.raw : Tokens.background
                                Image { id: thumbImage; anchors.fill: parent; anchors.margins: 2; source: row.thumb; fillMode: Image.PreserveAspectFit; asynchronous: true; cache: false }
                                TextLabel {
                                    anchors.centerIn: parent; font.family: Tokens.iconFamily; Accessible.ignored: true
                                    visible: !row.swatch && thumbImage.status !== Image.Ready
                                    text: ({image: "󰋩", link: "󰌹", binary: "󰈙", text: "󰉿"})[row.modelData.kind]
                                }
                            }
                            ColumnLayout {
                                Layout.fillWidth: true; spacing: 1
                                TextLabel {
                                    Layout.fillWidth: true; elide: Text.ElideRight
                                    text: row.image ? "Ảnh" : row.modelData.kind === "binary" ? "Dữ liệu" : row.modelData.raw.replace(/\s+/g, " ").trim()
                                }
                                TextLabel {
                                    Layout.fillWidth: true; elide: Text.ElideRight; color: Tokens.text_secondary; font.pixelSize: 11
                                    text: row.modelData.detail || (row.swatch ? "Màu sắc" : row.modelData.kind === "link" ? "Liên kết" : "Văn bản")
                                }
                            }
                            Trash {
                                opacity: row.hovered || hovered || activeFocus ? 1 : 0
                                enabled: opacity > 0 && root.fresh && !root.busy && !root.confirm
                                ToolTip.text: "Xóa mục"; danger: true
                                onClicked: { history.currentIndex = row.index; root.confirm = "delete"; }
                            }
                        }
                    }
                    TextLabel {
                        anchors.centerIn: parent; width: parent.width - 24; horizontalAlignment: Text.AlignHCenter; wrapMode: Text.Wrap
                        visible: !history.count
                        text: !root.fresh && !root.error ? "Đang tải…" : root.entries.length ? "Không tìm thấy mục phù hợp" : "Chưa có nội dung đã sao chép"
                    }
                }

                ColumnLayout {
                    visible: root.details; Layout.fillWidth: true; Layout.fillHeight: true
                    RowLayout {
                        TextLabel { Layout.fillWidth: true; text: "Xem trước"; font.weight: Font.DemiBold }
                        Hint { visible: !!root.preview.truncated; text: "Đã cắt bớt" }
                    }
                    Pane {
                        Layout.fillWidth: true; Layout.fillHeight: true
                        background: Rectangle { radius: 12; color: Tokens.background }
                        contentItem: StackLayout {
                            currentIndex: root.preview.kind === "image" ? (image.status === Image.Error ? 2 : 0)
                                : root.preview.kind ? 1 : 2
                            Image {
                                id: image
                                source: root.details ? root.preview.source || "" : ""
                                sourceSize: Qt.size(800, 800); fillMode: Image.PreserveAspectFit; asynchronous: true; cache: false
                            }
                            ScrollView {
                                clip: true
                                TextArea {
                                    text: root.preview.text || ""; textFormat: TextEdit.PlainText; readOnly: true; selectByMouse: true
                                    wrapMode: TextEdit.WrapAnywhere; background: null; font.family: Tokens.fontFamily
                                    color: root.selected?.kind === "link" ? Tokens.accent : Tokens.text_primary
                                    selectionColor: Tokens.accent; selectedTextColor: Tokens.on_accent
                                    Accessible.name: "Xem trước nội dung clipboard"
                                }
                            }
                            TextLabel {
                                verticalAlignment: Text.AlignVCenter; horizontalAlignment: Text.AlignHCenter; wrapMode: Text.Wrap
                                color: root.preview.error || image.status === Image.Error ? Tokens.danger : Tokens.text_secondary
                                text: root.preview.error || (image.status === Image.Error ? "Không thể hiển thị ảnh xem trước."
                                    : root.selectedId ? "Đang tải xem trước…" : "Chọn nội dung để xem trước")
                            }
                        }
                    }
                }
                TextLabel { id: warning; Layout.fillWidth: true; visible: !!root.error; color: Tokens.danger; wrapMode: Text.Wrap; text: root.error }
                Rectangle { Layout.fillWidth: true; implicitHeight: 1; color: Tokens.panelLine }
                GridLayout {
                    visible: !root.confirm; columns: card.compact ? 2 : 4
                    Layout.fillWidth: card.compact; Layout.alignment: Qt.AlignRight
                    Repeater {
                        model: ["preview", "delete", "copy", "paste"]
                        ButtonFace {
                            required property string modelData
                            Layout.fillWidth: card.compact
                            text: ({preview: root.details ? "Ẩn xem trước" : "Xem trước", delete: "Xóa mục", copy: "Sao chép", paste: card.compact ? "Dán" : "Dán   ↵"})[modelData]
                            primary: modelData === "paste"; danger: modelData === "delete"; chosen: modelData === "preview" && root.details
                            enabled: chosen || (!!root.selectedId && root.fresh && !root.busy)
                            ToolTip.text: primary ? "Dán · Enter" : ""
                            onClicked: root.choose(modelData)
                        }
                    }
                }
                RowLayout {
                    Layout.fillWidth: true; visible: !!root.confirm
                    TextLabel { Layout.fillWidth: true; wrapMode: Text.Wrap; color: Tokens.danger; text: root.confirm === "wipe" ? "Xóa toàn bộ lịch sử clipboard?" : "Xóa mục này khỏi lịch sử?" }
                    ButtonFace { text: "Hủy"; onClicked: root.confirm = "" }
                    ButtonFace { text: root.confirm === "wipe" ? "Xóa tất cả" : "Xóa"; danger: true; enabled: root.fresh && !root.busy; onClicked: root.choose(root.confirm) }
                }
            }
        }
    }

    Shortcut {
        sequence: "Escape"; enabled: root.presented
        onActivated: {
            if (root.confirm) root.confirm = "";
            else if (root.details) root.details = false;
            else { root.dismiss(); return; }
            search.forceActiveFocus();
        }
    }
    Shortcut { sequence: "Ctrl+F"; enabled: root.presented; onActivated: search.forceActiveFocus() }
    Shortcut {
        sequences: ["Delete", "Shift+Delete"]
        enabled: root.presented && !!root.selectedId && !search.activeFocus && !root.confirm
        onActivated: root.confirm = "delete"
    }
}
