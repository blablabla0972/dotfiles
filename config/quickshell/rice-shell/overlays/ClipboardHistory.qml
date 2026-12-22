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
    property bool pasteStarted: false
    property bool details: false
    property real reveal: presented ? 1 : 0
    property var target: null
    property string error: ""
    property string confirm: ""
    property string filter: "all"
    property string database: ""
    property string captureState: ""
    property string captureError: ""
    property var entries: []
    property var preview: ({})
    readonly property var previews: new Map()
    readonly property var thumbs: new Map()
    readonly property bool destructivePending: work.running && (work.action === "delete" || work.action === "wipe")
    readonly property bool canPaste: !!target && !!selectedId && fresh && !busy && !pastePending
    readonly property bool busy: work.running && !["list", "version"].includes(work.action)
    readonly property string backend: Quickshell.shellDir + "/../clipboard-history/clipboard.py"
    readonly property string backendDir: Quickshell.env("RICE_BACKEND_DIR") || ((Quickshell.env("HOME") || "") + "/.local/lib/rice-shell/rust-backends")
    readonly property bool nativeBackend: Quickshell.env("RICE_RUST_BACKENDS") !== "0"
        && Quickshell.shellDir.endsWith("/rice-shell")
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
        restoreFocus.stop();
        if (output) screen = output;
        target = address || null;
        // Get the active address before the layer takes keyboard focus.
        if (target === null) destination.start("focus");
        error = ""; details = false; filter = "all"; search.clear();
        resetSelection();
        presented = true;
        search.forceActiveFocus();
        if (!captureRequest.running) captureRequest.start("capture-status");
        if (!fresh || !database || !entries.length) reload.restart();
    }
    function dismiss(): void {
        if (busy || pastePending) return;
        presented = false;
    }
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
        if (!presented || !fresh || work.running || pastePending || (action === "paste" && !target) || (action !== "wipe" && !selectedId)) return;
        if (action === "delete" && !confirm) { confirm = "delete"; return; }
        error = "";
        confirm = "";
        pastePending = action === "paste";
        pasteStarted = false;
        work.start(pastePending ? "copy" : action, action === "wipe" ? "" : selectedId);
    }
    function parse(text: string): var {
        try {
            const data = JSON.parse(text);
            if (data && typeof data === "object" && !Array.isArray(data)) return data;
        } catch (_) {}
        return { error: "Không đọc được dữ liệu clipboard." };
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
        if (pastePending) {
            if (!pasteStarted && !restoreFocus.running) restoreFocus.restart();
        } else if (standalone) Qt.quit();
        else { previews.clear(); preview = ({}); search.clear(); }
    }
    Behavior on reveal {
        enabled: !root.reducedMotion
        onEnabledChanged: if (!enabled && animation?.running)
            root.reveal = Qt.binding(() => root.presented ? 1 : 0)
        NumberAnimation {
            duration: root.presented ? Tokens.popupEnterMotion : Tokens.popupExitMotion
            easing.type: root.presented ? Easing.OutCubic : Easing.InQuad
        }
    }
    // Let keyboard focus return to the captured app before it is checked by the backend.
    Timer {
        id: restoreFocus; interval: 32
        onTriggered: {
            if (!root.pastePending || root.pasteStarted || root.presented) return;
            if (work.running) { restart(); return; }
            root.pasteStarted = true;
            work.start("paste", root.target);

        }
    }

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
        onTriggered: if (!work.running && !root.pastePending) { stop(); work.start("list"); }
    }

    component Request: Process {
        property string action
        property string entry
        signal returned(int code, string data, string errorText)
        command: {
            // Cover the bridge and its subprocesses while preserving the inner deadlines.
            const deadline = { focus: "3s", paste: "5s", copy: "32s", preview: "22s", thumbnail: "25s" };
            const args = action === "focus" ? ["hyprctl", "activewindow", "-j"]
                : action === "list" && !root.standalone ? ["cliphist", "-preview-width", "16384", "list"]
                : ["list", "version"].includes(action) ? ["cliphist", action]
                : (root.nativeBackend ? [root.backendDir + "/rice-clipboard"]
                    : ["python3", "-S", root.backend]).concat([action, ...(entry ? [entry] : [])]);
            return ["/usr/bin/timeout", "--signal=KILL", deadline[action] || "12s"].concat(args);
        }
        stdout: StdioCollector { id: out }
        stderr: StdioCollector { id: err }
        onExited: code => returned(code, out.text, err.text)
        function start(operation: string, argument = ""): void { action = operation; entry = argument; running = true; }
    }
    Request {
        id: captureRequest
        onReturned: (code, text) => {
            const data = root.parse(text);
            if (code === 0 && ["active", "paused", "unavailable"].includes(data.capture)) {
                root.captureState = data.capture;
                root.captureError = "";
            } else {
                root.captureState = "unavailable";
                root.captureError = qsTr("Không thể cập nhật trạng thái ghi clipboard.");
            }
        }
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
            if (code !== 0 || data.ok !== true) {
                root.error = data.error || "Không thể thực hiện thao tác clipboard.";
                root.pastePending = false;
                root.pasteStarted = false;
                if (action === "paste") {
                    root.presented = true;
                    search.forceActiveFocus();
                } else if (action === "delete" || action === "wipe") {
                    root.confirm = "";
                    root.invalidate();
                }
            } else if (action === "copy") root.presented = false;
            else if (action === "paste") {
                root.pastePending = false;
                root.pasteStarted = false;
                root.settled();
            } else {
                root.confirm = "";
                root.invalidate();
                if (root.presented) search.forceActiveFocus();
            }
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

    Item {
        id: surface
        anchors.fill: parent
        TapHandler {
            acceptedButtons: Qt.AllButtons
            onTapped: point => {
                if (!card.contains(card.mapFromItem(surface, point.position))) root.dismiss();
            }
        }
        Pane {
            id: card
            Accessible.role: Accessible.Dialog
            Accessible.name: qsTr("Lịch sử clipboard")
            readonly property bool compact: width < 440
            anchors.horizontalCenter: parent.horizontalCenter
            width: Math.max(1, Math.min(520, parent.width - 24))
            height: Math.max(1, Math.min(parent.height - 20, contentItem.implicitHeight + topPadding + bottomPadding))
            y: Math.min(52, Math.max(8, parent.height - height - 12))
            enabled: root.presented
            opacity: root.reveal
            transformOrigin: Item.Top
            scale: 0.98 + 0.02 * root.reveal
            transform: Translate { y: -14 * (1 - root.reveal) }
            padding: Tokens.spaceMd
            background: GlassSurface { radius: Tokens.panelRadius }

            contentItem: ColumnLayout {
                spacing: Tokens.spaceSm
                RowLayout {
                    Layout.fillWidth: true
                    TextLabel {
                        text: "󰅇"; font.family: Tokens.iconFamily; font.pixelSize: 16
                        color: Tokens.text_secondary; Accessible.ignored: true
                    }
                    TextLabel {
                        text: "Lịch sử clipboard"; elide: Text.ElideRight; Layout.fillWidth: true
                        font.pixelSize: 16; font.weight: Font.DemiBold; Accessible.role: Accessible.Heading
                    }
                    Hint {
                        visible: card.width >= 360
                        text: (history.count < root.entries.length ? history.count + " / " : "") + root.entries.length + " mục"
                    }
                    Trash { ToolTip.text: "Xóa lịch sử"; enabled: root.entries.length > 0 && root.fresh && !root.busy; onClicked: root.confirm = "wipe" }
                    ButtonFace {
                        text: "×"; font.pixelSize: 19; padding: 0
                        implicitWidth: 30; implicitHeight: 30
                        Accessible.name: qsTr("Đóng lịch sử clipboard")
                        ToolTip.text: "Đóng · Esc"; onClicked: root.dismiss()
                    }
                }

                TextField {
                    id: search
                    Layout.fillWidth: true; implicitHeight: 40; leftPadding: 36
                    rightPadding: side.visible ? side.width + 12 : 8
                    font.family: Tokens.fontFamily; font.pixelSize: Tokens.textSection
                    placeholderText: "Tìm trong lịch sử…"; selectByMouse: true
                    color: Tokens.text_primary; placeholderTextColor: Tokens.text_secondary
                    Accessible.name: "Tìm kiếm clipboard"
                    background: Rectangle {
                        radius: 12; color: Tokens.cardFill
                        border.color: search.activeFocus ? Qt.alpha(Tokens.focus_ring, 0.38) : Qt.alpha(Tokens.panelLine, 0.65)
                        TextLabel {
                            x: 12; anchors.verticalCenter: parent.verticalCenter
                            text: "󰍉"; font.family: Tokens.iconFamily; font.pixelSize: 14
                            color: Tokens.text_secondary; Accessible.ignored: true
                        }
                    }
                    ButtonFace {
                        id: side
                        anchors { right: parent.right; rightMargin: 6; verticalCenter: parent.verticalCenter }
                        visible: !!search.text || search.width >= 185
                        enabled: !!search.text; text: enabled ? "×" : "Ctrl+F"
                        implicitHeight: 26; font.pixelSize: enabled ? 16 : 10
                        Accessible.name: enabled ? "Xóa tìm kiếm" : text
                        onClicked: { search.clear(); search.forceActiveFocus(); }
                    }
                    onTextChanged: root.resetSelection()
                    onAccepted: if (!inputMethodComposing && !root.confirm) root.choose("paste")
                    Keys.onPressed: event => {
                        if (search.inputMethodComposing) return;
                        if (event.key === Qt.Key_Up || event.key === Qt.Key_Down) {
                            root.move(event.key === Qt.Key_Up ? -1 : 1);
                            event.accepted = true;
                        } else if (!event.modifiers && !search.text && [Qt.Key_Left, Qt.Key_Right].includes(event.key)) {
                            root.move(event.key === Qt.Key_Left ? -1 : 1);
                            event.accepted = true;
                        } else if (event.key === Qt.Key_Delete && event.modifiers === Qt.ShiftModifier) {
                            if (root.selectedId && !root.confirm && root.fresh && !root.busy) root.confirm = "delete";
                            event.accepted = true;
                        }
                    }
                }
                RowLayout {
                    Layout.fillWidth: true
                    spacing: 3
                    Repeater {
                        model: ["all", "text", "image"]
                        ButtonFace {
                            required property string modelData
                            text: ({all: "Tất cả", text: "Văn bản", image: "Ảnh"})[modelData]
                            implicitHeight: 27; leftPadding: 10; rightPadding: 10
                            font.pixelSize: 12; chosen: root.filter === modelData
                            Accessible.checkable: true; Accessible.checked: chosen
                            onClicked: { root.filter = modelData; root.resetSelection(); search.forceActiveFocus(); }
                        }
                    }
                    Item { Layout.fillWidth: true }
                    ButtonFace {
                        objectName: "clipboard-capture"
                        visible: root.captureState !== ""
                        enabled: !captureRequest.running
                        text: captureRequest.running ? qsTr("Đang kiểm tra…")
                            : root.captureState === "paused" ? qsTr("Đã dừng ghi")
                            : root.captureState === "active" ? qsTr("Đang ghi") : qsTr("Kiểm tra lại")
                        ToolTip.text: root.captureState === "paused" ? qsTr("Tiếp tục ghi clipboard")
                            : root.captureState === "active" ? qsTr("Tạm dừng ghi clipboard")
                            : qsTr("Chưa xác nhận được trạng thái ghi. Có thể cần đăng nhập lại để dùng chức năng tạm dừng.")
                        Accessible.name: text
                        Accessible.description: ToolTip.text
                        implicitHeight: 27
                        font.pixelSize: 12
                        onClicked: captureRequest.start(root.captureState === "paused" ? "capture-resume"
                            : root.captureState === "active" ? "capture-pause" : "capture-status")
                    }
                }

                ListView {
                    id: history
                    Accessible.name: qsTr("Các mục clipboard")
                    readonly property int rowHeight: 44
                    readonly property bool scrollable: count * (rowHeight + spacing) - spacing > height
                    Layout.fillWidth: true; Layout.fillHeight: true; visible: !root.details
                    Layout.preferredHeight: Math.max(84, Math.min(6, count) * (rowHeight + spacing) - spacing)
                    clip: true; spacing: 2; cacheBuffer: 0; activeFocusOnTab: count > 0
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
                        readonly property string subtitle: modelData.detail || (swatch ? "Màu sắc"
                            : modelData.kind === "link" ? "Liên kết" : "")
                        width: Math.max(1, history.width - (history.scrollable ? 8 : 0))
                        height: history.rowHeight; padding: 6; leftPadding: 10; hoverEnabled: true
                        highlighted: history.currentIndex === index
                        Accessible.selected: ListView.isCurrentItem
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
                            radius: 9
                            color: row.highlighted ? Tokens.selectedFill : row.hovered ? Tokens.hoverFill : "transparent"
                            border.width: row.visualFocus ? 1 : 0
                            border.color: Tokens.focus_ring
                            Rectangle {
                                anchors { left: parent.left; leftMargin: 3; verticalCenter: parent.verticalCenter }
                                width: 2; height: 16; radius: 1
                                color: Tokens.accent; visible: row.highlighted
                            }
                        }
                        contentItem: RowLayout {
                            Rectangle {
                                implicitWidth: 32; implicitHeight: 32; radius: 7
                                color: row.swatch ? row.modelData.raw : row.image ? Tokens.background : Tokens.cardFill
                                Image { id: thumbImage; anchors.fill: parent; anchors.margins: 2; source: row.thumb; fillMode: Image.PreserveAspectFit; asynchronous: true; cache: false }
                                TextLabel {
                                    anchors.centerIn: parent; font.family: Tokens.iconFamily; font.pixelSize: 15
                                    color: Tokens.text_secondary; Accessible.ignored: true
                                    visible: !row.swatch && thumbImage.status !== Image.Ready
                                    text: ({image: "󰋩", link: "󰌹", binary: "󰈙", text: "󰉿"})[row.modelData.kind]
                                }
                            }
                            ColumnLayout {
                                Layout.fillWidth: true; spacing: 1
                                TextLabel {
                                    Layout.fillWidth: true; elide: Text.ElideRight; font.pixelSize: 13
                                    font.weight: row.highlighted ? Font.Medium : Font.Normal
                                    text: row.image ? "Ảnh" : row.modelData.kind === "binary" ? "Dữ liệu" : row.modelData.raw.replace(/\s+/g, " ").trim()
                                }
                                Hint {
                                    Layout.fillWidth: true; elide: Text.ElideRight
                                    visible: !!row.subtitle; text: row.subtitle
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
                        visible: !history.count; color: Tokens.text_secondary
                        text: !root.fresh && !root.error ? "Đang tải…" : root.entries.length ? "Không tìm thấy mục phù hợp" : "Chưa có nội dung đã sao chép"
                    }
                }

                ColumnLayout {
                    visible: root.details; Layout.fillWidth: true; Layout.fillHeight: true
                    Layout.preferredHeight: 274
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
                TextLabel { id: warning; objectName: "clipboard-action-status"; Layout.fillWidth: true; visible: !!text; color: root.error || root.captureError ? Tokens.danger : Tokens.text_secondary; wrapMode: Text.Wrap
                    text: root.destructivePending ? "Đang xóa…" : root.error || root.captureError || (root.target === "" ? "Không có cửa sổ đích. Bạn vẫn có thể sao chép." : "") }
                Rectangle { Layout.fillWidth: true; implicitHeight: 1; color: Tokens.panelLine }
                RowLayout {
                    visible: !root.confirm; Layout.fillWidth: true
                    Hint {
                        visible: !card.compact && history.count > 1
                        Layout.fillWidth: true
                        text: "↑ ↓  Chọn mục"
                    }
                    Item { Layout.fillWidth: true; visible: !card.compact && history.count <= 1 }
                    GridLayout {
                        columns: card.compact ? 2 : 4
                        Layout.fillWidth: card.compact; Layout.alignment: Qt.AlignRight
                        Repeater {
                            model: ["preview", "delete", "copy", "paste"]
                            ButtonFace {
                                required property string modelData
                                Layout.fillWidth: card.compact
                                leftPadding: 9; rightPadding: 9
                                implicitHeight: 32; font.pixelSize: 12
                                text: ({preview: root.details ? "Ẩn xem trước" : "Xem trước", delete: "Xóa mục", copy: "Sao chép", paste: card.compact ? "Dán" : "Dán   ↵"})[modelData]
                                objectName: "clipboard-action-" + modelData
                                primary: modelData === "paste"; danger: modelData === "delete"; chosen: modelData === "preview" && root.details
                                enabled: primary ? root.canPaste : chosen || (!!root.selectedId && root.fresh && !root.busy)
                                ToolTip.text: primary ? (root.target ? "Dán · Enter" : "Không có cửa sổ đích để dán") : ""
                                Accessible.description: primary && !root.target ? "Không có cửa sổ đích để dán" : ""
                                onClicked: root.choose(modelData)
                            }
                        }
                    }
                }
                RowLayout {
                    Layout.fillWidth: true; visible: !!root.confirm
                    TextLabel { Layout.fillWidth: true; wrapMode: Text.Wrap; color: Tokens.danger; text: root.confirm === "wipe" ? "Xóa toàn bộ lịch sử clipboard?" : "Xóa mục này khỏi lịch sử?" }
                    ButtonFace { objectName: "clipboard-confirm-cancel"; text: "Hủy"; onClicked: root.confirm = "" }
                    ButtonFace { objectName: "clipboard-confirm-submit"; text: root.confirm === "wipe" ? "Xóa tất cả" : "Xóa"; danger: true; enabled: root.fresh && !root.busy; onClicked: root.choose(root.confirm) }
                }
            }
        }
    }

    Shortcut {
        sequence: "Escape"; enabled: root.presented && !root.destructivePending && !search.inputMethodComposing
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
        enabled: root.presented && !root.busy && root.fresh && !!root.selectedId && !search.activeFocus && !root.confirm
        onActivated: root.confirm = "delete"
    }
}
