pragma ComponentBehavior: Bound

import QtQml.Models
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
    property string pasteEntry: ""
    property bool details: false
    readonly property bool previewVisible: !card.compact || details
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
        requestPreview();
        if (!captureRequest.running) captureRequest.start("capture-status");
        if (!fresh || !database || !entries.length) invalidate();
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
    function choose(action: string, entry = selectedId): void {
        if (action === "preview") { details = !details; search.forceActiveFocus(); return; }
        if (!presented || !fresh || work.running || pastePending || (action === "paste" && !target)
                || (action !== "wipe" && (!entry || !results.some(item => item.id === entry)))) return;
        if (action === "delete" && !confirm) { confirm = "delete"; return; }
        error = "";
        confirm = "";
        pastePending = action === "paste";
        pasteStarted = false;
        pasteEntry = pastePending ? entry : "";
        work.start(pastePending ? "copy" : action, action === "wipe" ? "" : entry);
    }
    function parse(text: string): var {
        try {
            const data = JSON.parse(text);
            if (data && typeof data === "object" && !Array.isArray(data)) return data;
        } catch (_) {}
        return { error: "Could not read clipboard data." };
    }
    function remember(cache: var, id: string, value: var, limit: int): void {
        if (cache.size >= limit && !cache.has(id)) cache.delete(cache.keys().next().value);
        cache.set(id, value);
    }
    function requestPreview(): void {
        if (presented && fresh && previewVisible && selectedId && !preview.kind && !reader.running) reader.start("preview", selectedId);
    }
    function invalidate(): void {
        fresh = false; previews.clear(); thumbs.clear(); preview = ({});
        reload.pending = true;
    }

    onSelectedIdChanged: { preview = previews.get(selectedId) || ({}); confirm = ""; requestPreview(); }
    onPreviewVisibleChanged: requestPreview()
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
            if (!root.pasteEntry) { root.pastePending = false; root.error = qsTr("Clipboard entry is no longer available."); return; }
            work.start("paste", root.target + "|" + root.pasteEntry);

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
        id: reload; interval: 20
        property bool pending: false
        running: pending && !work.running && !root.pastePending
        onTriggered: {
            pending = false;
            work.start("list");
        }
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
                root.captureError = qsTr("Could not update clipboard capture status.");
            }
        }
    }
    Request {
        id: work
        onReturned: (code, text, stderr) => {
            if (action === "version") {
                root.database = /^db-path\t(.+)$/m.exec(text + stderr)?.[1] || "";
                reload.pending = true;
                return;
            }
            if (action === "list") {
                if (reload.pending) return;
                if (code && stderr.trim() !== "opening db: please store something first") {
                    root.error = "Could not read clipboard data."; return;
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
                root.error = data.error || "Clipboard action failed.";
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

    readonly property color accent: Tokens.dark ? "#a990fa" : "#5943ac"
    readonly property color accentText: Tokens.dark ? "#191028" : "#ffffff"
    readonly property color panelFill: Qt.alpha(Qt.tint(Tokens.surface, Qt.alpha(accent, Tokens.dark ? 0.08 : 0.04)), Tokens.panelOpacity)
    readonly property color fieldFill: Qt.tint(Tokens.surface_high, Qt.alpha(accent, Tokens.dark ? 0.11 : 0.06))
    readonly property color previewFill: Qt.tint(Tokens.surface, Qt.alpha(accent, Tokens.dark ? 0.14 : 0.06))
    readonly property color hairline: Qt.alpha(accent, Tokens.dark ? 0.24 : 0.20)
    readonly property color selectedFill: Qt.alpha(accent, Tokens.dark ? 0.16 : 0.12)
    readonly property color hoverFill: Qt.alpha(accent, 0.09)

    component TextLabel: Label { color: Tokens.text_primary; font.family: Tokens.fontFamily; textFormat: Text.PlainText }
    component ButtonFace: Button {
        id: button
        property bool primary: false
        property bool danger: false
        property bool chosen: false
        implicitHeight: 34
        font.family: Tokens.fontFamily
        palette.buttonText: !enabled ? Tokens.text_secondary : primary ? root.accentText
            : danger && (hovered || visualFocus || root.confirm) ? Tokens.danger
            : chosen ? root.accent : Tokens.text_primary
        Accessible.name: ToolTip.text || text
        ToolTip.visible: hovered && !!ToolTip.text
        ToolTip.delay: 600
        Keys.onReturnPressed: event => { if (!event.isAutoRepeat) click(); }
        Keys.onEnterPressed: event => { if (!event.isAutoRepeat) click(); }
        background: Rectangle {
            radius: 7
            color: button.primary
                ? (button.enabled ? root.accent : root.fieldFill)
                : button.down || button.chosen ? root.selectedFill : button.hovered ? root.hoverFill : "transparent"
            border.width: button.visualFocus ? 2 : 0
            border.color: button.primary ? root.accentText : root.accent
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
            readonly property bool compact: width < 600
            anchors.centerIn: parent
            width: Math.max(1, Math.min(800, parent.width - 24))
            height: Math.max(1, Math.min(564, parent.height - 32))
            enabled: root.presented
            opacity: root.reveal
            transformOrigin: Item.Top
            scale: 0.98 + 0.02 * root.reveal
            transform: Translate { y: -14 * (1 - root.reveal) }
            padding: compact ? 12 : 18
            background: Item {
                Repeater {
                    model: 5
                    Rectangle {
                        required property int index
                        anchors.fill: parent
                        anchors.margins: -index * 2
                        anchors.topMargin: 4 - index * 2
                        anchors.bottomMargin: -4 - index * 2
                        radius: 24 + index * 2
                        color: Qt.alpha(Tokens.scrim, Tokens.dark ? 0.055 : 0.04)
                    }
                }
                Rectangle {
                    anchors.fill: parent
                    radius: 24
                    color: root.panelFill
                    border.width: 1
                    border.color: root.hairline
                }
            }

            contentItem: GridLayout {
                columns: 2
                columnSpacing: 12
                rowSpacing: 12
                TextField {
                    id: search
                    Layout.row: 0; Layout.column: 0
                    Layout.columnSpan: card.compact ? 2 : 1
                    Layout.fillWidth: true; implicitHeight: 44; leftPadding: 36
                    rightPadding: search.text ? side.width + 12 : 8
                    font.family: Tokens.fontFamily; font.pixelSize: 15
                    placeholderText: qsTr("Search what you copied"); selectByMouse: true
                    color: Tokens.text_primary; placeholderTextColor: Tokens.text_secondary
                    selectionColor: root.accent; selectedTextColor: root.accentText
                    Accessible.name: "Search clipboard history"
                    background: Rectangle {
                        radius: 12
                        color: root.fieldFill
                        border.width: search.activeFocus ? 1 : 0
                        border.color: Qt.alpha(root.accent, 0.65)
                        TextLabel {
                            x: 12; anchors.verticalCenter: parent.verticalCenter
                            text: "󰍉"; font.family: Tokens.iconFamily; font.pixelSize: 14
                            color: Tokens.text_secondary; Accessible.ignored: true
                        }
                    }
                    ButtonFace {
                        id: side
                        anchors { right: parent.right; rightMargin: 6; verticalCenter: parent.verticalCenter }
                        visible: !!search.text
                        text: "×"
                        implicitHeight: 26; font.pixelSize: 16
                        Accessible.name: qsTr("Clear search")
                        onClicked: { search.clear(); search.forceActiveFocus(); }
                    }
                    onTextChanged: root.resetSelection()
                    onAccepted: if (!inputMethodComposing && !root.confirm) root.choose("paste")
                    Keys.onPressed: event => {
                        if (search.inputMethodComposing) return;
                        const previous = event.key === Qt.Key_Up || (event.modifiers === Qt.ControlModifier && event.key === Qt.Key_K);
                        const next = event.key === Qt.Key_Down || (event.modifiers === Qt.ControlModifier && event.key === Qt.Key_J);
                        if (previous || next) {
                            root.move(previous ? -1 : 1);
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
                Pane {
                    Layout.row: card.compact ? 1 : 0
                    Layout.column: card.compact ? 0 : 1
                    Layout.columnSpan: card.compact ? 2 : 1
                    Layout.fillWidth: true; Layout.preferredHeight: 44
                    padding: 4
                    background: Rectangle { radius: 12; color: root.fieldFill }
                    contentItem: RowLayout {
                        spacing: 3
                        Repeater {
                            model: [
                                { key: "all", name: qsTr("All") },
                                { key: "image", name: qsTr("Pictures") },
                                { key: "text", name: qsTr("Texts") },
                                { key: "binary", name: qsTr("Data") }
                            ]
                            ButtonFace {
                                required property var modelData
                                Layout.fillWidth: true
                                implicitHeight: 36; leftPadding: 6; rightPadding: 6
                                font.pixelSize: 12
                                text: modelData.name
                                chosen: root.filter === modelData.key
                                Accessible.checkable: true; Accessible.checked: chosen
                                onClicked: {
                                    root.filter = modelData.key;
                                    root.resetSelection();
                                    search.forceActiveFocus();
                                }
                            }
                        }
                    }
                }

                ListView {
                    id: history
                    Accessible.name: qsTr("Clipboard entries")
                    readonly property int rowHeight: card.compact ? 46 : 54
                    readonly property bool scrollable: count * (rowHeight + spacing) - spacing > height
                    Layout.row: 2; Layout.column: 0
                    Layout.columnSpan: card.compact ? 2 : 1
                    Layout.fillWidth: true; Layout.fillHeight: true
                    Layout.preferredWidth: 430
                    visible: !card.compact || !root.details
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
                        readonly property string subtitle: modelData.detail || (swatch ? "Colour"
                            : modelData.kind === "link" ? "Link" : "")
                        width: Math.max(1, history.width - (history.scrollable ? 8 : 0))
                        height: history.rowHeight; padding: 5; leftPadding: 10; rightPadding: 10; hoverEnabled: true
                        highlighted: history.currentIndex === index
                        Accessible.selected: ListView.isCurrentItem
                        Accessible.name: image ? "Image · " + modelData.detail : modelData.raw
                        onClicked: {
                            if (root.confirm || root.results[index]?.id !== row.modelData.id) return;
                            history.currentIndex = index;
                            if (root.canPaste) root.choose("paste", row.modelData.id);
                        }
                        Request {
                            action: "thumbnail"; entry: row.modelData.id
                            running: root.presented && root.fresh && row.image && !root.thumbs.has(entry)
                            onReturned: (_, text) => {
                                row.thumb = root.parse(text).source || "";
                                root.remember(root.thumbs, entry, row.thumb, 48);
                            }
                        }
                        background: Rectangle {
                            radius: 10
                            color: row.highlighted ? root.selectedFill : row.hovered ? root.hoverFill : "transparent"
                            border.width: row.visualFocus ? 2 : row.highlighted ? 1 : 0
                            border.color: row.visualFocus ? root.accent : Qt.alpha(root.accent, 0.72)
                        }
                        contentItem: RowLayout {
                            spacing: 8
                            Rectangle {
                                implicitWidth: card.compact ? 32 : 42; implicitHeight: implicitWidth; radius: 10
                                color: row.swatch ? row.modelData.raw : root.fieldFill
                                Image { id: thumbImage; anchors.fill: parent; anchors.margins: 2; source: row.thumb; fillMode: Image.PreserveAspectFit; asynchronous: true; cache: false }
                                TextLabel {
                                    anchors.centerIn: parent; font.family: Tokens.iconFamily; font.pixelSize: 16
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
                                    text: row.image ? "Image" : row.modelData.kind === "binary" ? "Data" : row.modelData.raw.replace(/\s+/g, " ").trim()
                                }
                                Hint {
                                    Layout.fillWidth: true; elide: Text.ElideRight
                                    visible: !!row.subtitle; text: row.subtitle
                                }
                            }
                            Rectangle {
                                visible: row.index < 9 && root.canPaste && !root.confirm
                                implicitWidth: 44; implicitHeight: 24; radius: 7
                                color: row.highlighted ? root.hoverFill : "transparent"
                                border.width: 1
                                border.color: root.hairline
                                Hint {
                                    anchors.centerIn: parent
                                    text: "Alt+" + (row.index + 1)
                                    color: row.highlighted ? root.accent : Tokens.text_secondary
                                    Accessible.ignored: true
                                }
                            }
                        }
                    }
                    TextLabel {
                        anchors.centerIn: parent; width: parent.width - 24; horizontalAlignment: Text.AlignHCenter; wrapMode: Text.Wrap
                        visible: !history.count; color: Tokens.text_secondary; font.pixelSize: 12
                        text: !root.fresh && !root.error ? "Loading…" : root.entries.length ? "No matching clips" : "Nothing copied yet"
                    }
                }

                Pane {
                    Layout.row: card.compact ? 3 : 2
                    Layout.column: card.compact ? 0 : 1
                    Layout.columnSpan: card.compact ? 2 : 1
                    Layout.fillWidth: true; Layout.fillHeight: root.previewVisible
                    Layout.preferredWidth: 318
                    visible: root.previewVisible || !root.confirm
                    padding: 12
                    background: Rectangle { radius: 16; color: root.previewFill }
                    contentItem: ColumnLayout {
                        spacing: 8
                        StackLayout {
                            visible: root.previewVisible
                            Layout.fillWidth: true; Layout.fillHeight: true
                            currentIndex: root.preview.kind === "image" ? (previewImage.status === Image.Error ? 2 : 0)
                                : root.preview.kind ? 1 : 2
                            Image {
                                id: previewImage
                                source: root.previewVisible ? root.preview.source || "" : ""
                                sourceSize: Qt.size(800, 800); fillMode: Image.PreserveAspectFit; asynchronous: true; cache: false
                            }
                            ScrollView {
                                clip: true
                                TextArea {
                                    id: previewText
                                    readonly property bool shortText: text.length <= 90
                                    horizontalAlignment: shortText ? TextEdit.AlignHCenter : TextEdit.AlignLeft
                                    verticalAlignment: shortText ? TextEdit.AlignVCenter : TextEdit.AlignTop
                                    font.pixelSize: shortText ? 17 : 13
                                    text: root.preview.text || ""; textFormat: TextEdit.PlainText; readOnly: true; selectByMouse: true
                                    wrapMode: TextEdit.WrapAnywhere; background: null; font.family: Tokens.fontFamily
                                    color: root.selected?.kind === "link" ? root.accent : Tokens.text_primary
                                    selectionColor: root.accent; selectedTextColor: root.accentText
                                    Accessible.name: "Clipboard content preview"
                                }
                            }
                            TextLabel {
                                verticalAlignment: Text.AlignVCenter; horizontalAlignment: Text.AlignHCenter; wrapMode: Text.Wrap
                                color: root.preview.error || previewImage.status === Image.Error ? Tokens.danger : Tokens.text_secondary
                                text: root.preview.error || (previewImage.status === Image.Error ? "Could not preview image."
                                    : root.selectedId ? "Loading preview…" : "Select a clip to preview")
                            }
                        }
                        Hint {
                            Layout.fillWidth: true
                            horizontalAlignment: Text.AlignHCenter
                            elide: Text.ElideRight
                            visible: root.previewVisible && !!text
                            text: root.preview.truncated ? qsTr("Truncated preview") : root.selected?.detail || ""
                        }
                        RowLayout {
                            Layout.fillWidth: true
                            visible: !root.confirm
                            ButtonFace {
                                visible: card.compact
                                objectName: "clipboard-action-preview"
                                text: root.details ? qsTr("History") : qsTr("Preview")
                                enabled: root.details || (!!root.selectedId && root.fresh && !root.busy)
                                onClicked: root.choose("preview")
                            }
                            Repeater {
                                model: ["paste", "copy", "delete"]
                                ButtonFace {
                                    required property string modelData
                                    objectName: "clipboard-action-" + modelData
                                    Layout.fillWidth: primary
                                    implicitHeight: 36
                                    primary: modelData === "paste"
                                    danger: modelData === "delete"
                                    text: primary ? qsTr("Paste") : danger ? "󰆴" : "󰆏"
                                    font.family: primary ? Tokens.fontFamily : Tokens.iconFamily
                                    font.pixelSize: primary ? 13 : 17
                                    enabled: primary ? root.canPaste : !!root.selectedId && root.fresh && !root.busy && !root.pastePending
                                    ToolTip.text: primary ? (root.target ? qsTr("Paste · Enter") : qsTr("No target window for paste"))
                                        : danger ? qsTr("Delete item · Shift+Del") : qsTr("Copy · Ctrl+Enter")
                                    onClicked: root.choose(modelData)
                                }
                            }
                        }
                    }
                }
                TextLabel { id: warning; objectName: "clipboard-action-status";
                    Layout.row: 4; Layout.column: 0; Layout.columnSpan: 2; Layout.fillWidth: true; visible: !!text; color: root.error || root.captureError ? Tokens.danger : Tokens.text_secondary; wrapMode: Text.Wrap
                    text: root.destructivePending ? "Deleting…" : root.error || root.captureError || (root.target === "" ? "No target window. Copy is still available." : "") }
                RowLayout {
                    Layout.row: 5; Layout.column: 0; Layout.columnSpan: 2
                    Layout.fillWidth: true; visible: !!root.confirm
                    TextLabel { Layout.fillWidth: true; wrapMode: Text.Wrap; color: Tokens.danger; text: root.confirm === "wipe" ? "Clear all clipboard history?" : "Delete this clip from history?" }
                    ButtonFace { objectName: "clipboard-confirm-cancel"; text: "Cancel"; onClicked: root.confirm = "" }
                    ButtonFace { objectName: "clipboard-confirm-submit"; text: root.confirm === "wipe" ? "Clear all" : "Delete"; danger: true; enabled: root.fresh && !root.busy; onClicked: root.choose(root.confirm) }
                }
                RowLayout {
                    Layout.row: 6; Layout.column: 0; Layout.columnSpan: 2
                    Layout.fillWidth: true
                    spacing: 5
                    RowLayout {
                        visible: card.width >= 690
                        spacing: 12
                        Repeater {
                            model: [
                                { key: "Enter", name: qsTr("Paste") },
                                { key: "Ctrl+Enter", name: qsTr("Copy") },
                                { key: "Shift+Del", name: qsTr("Delete") },
                                { key: "Esc", name: qsTr("Close") }
                            ]
                            RowLayout {
                                id: hint
                                required property var modelData
                                spacing: 5
                                Rectangle {
                                    implicitWidth: keyLabel.implicitWidth + 10
                                    implicitHeight: 20
                                    radius: 5; color: root.fieldFill
                                    Hint { id: keyLabel; anchors.centerIn: parent; text: hint.modelData.key }
                                }
                                Hint { text: hint.modelData.name }
                            }
                        }
                    }
                    Item { Layout.fillWidth: true }
                    Hint { text: history.count === 1 ? qsTr("1 item") : qsTr("%1 items").arg(history.count) }
                    Trash { ToolTip.text: "Clear history"; enabled: root.entries.length > 0 && root.fresh && !root.busy; onClicked: root.confirm = "wipe" }
                    ButtonFace {
                        text: "×"; font.pixelSize: 19; padding: 0
                        implicitWidth: 30; implicitHeight: 30
                        Accessible.name: qsTr("Đóng lịch sử clipboard")
                        ToolTip.text: "Close · Esc"; onClicked: root.dismiss()
                    }

                    ButtonFace {
                        objectName: "clipboard-capture"
                        visible: root.captureState !== ""
                        enabled: !captureRequest.running
                        text: captureRequest.running ? qsTr("Checking…")
                            : root.captureState === "paused" ? qsTr("Paused")
                            : root.captureState === "active" ? qsTr("Recording") : qsTr("Retry")
                        ToolTip.text: root.captureState === "paused" ? qsTr("Resume clipboard capture")
                            : root.captureState === "active" ? qsTr("Pause clipboard capture")
                            : qsTr("Clipboard capture status is unavailable")
                        Accessible.name: text
                        Accessible.description: ToolTip.text
                        implicitHeight: 30
                        font.pixelSize: 12
                        onClicked: captureRequest.start(root.captureState === "paused" ? "capture-resume"
                            : root.captureState === "active" ? "capture-pause" : "capture-status")
                    }
                }
            }
        }
    }

    Shortcut {
        sequence: "Escape"; enabled: root.presented && !root.destructivePending && !search.inputMethodComposing
        onActivated: {
            if (root.confirm) root.confirm = "";
            else if (card.compact && root.details) root.details = false;
            else if (search.text) search.clear();
            else { root.dismiss(); return; }
            search.forceActiveFocus();
        }
    }
    Instantiator {
        model: 9
        Shortcut {
            required property int index
            sequence: "Alt+" + (index + 1)
            enabled: root.presented && root.canPaste && !root.confirm && (!card.compact || !root.details)
                && !search.inputMethodComposing && index < history.count
            autoRepeat: false
            onActivated: {
                history.currentIndex = index;
                root.choose("paste");
            }
        }
    }
    Shortcut {
        sequences: ["Ctrl+Return", "Ctrl+Enter"]
        enabled: root.presented && !!root.selectedId && root.fresh && !root.busy
            && !root.confirm && !root.pastePending && !search.inputMethodComposing
        autoRepeat: false
        onActivated: root.choose("copy")
    }
    Shortcut { sequence: "Ctrl+F"; enabled: root.presented; onActivated: search.forceActiveFocus() }
    Shortcut {
        sequences: ["Delete", "Shift+Delete"]
        enabled: root.presented && !root.busy && root.fresh && !!root.selectedId && !search.activeFocus && !root.confirm
        onActivated: root.confirm = "delete"
    }
}
