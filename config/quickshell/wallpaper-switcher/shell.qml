pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls as Controls
import QtQuick.Layouts
import QtQuick.Shapes
import Quickshell
import Quickshell.Io
import Quickshell.Hyprland
import Quickshell.Wayland
import Qt.labs.folderlistmodel
import "theme" as Theme
import "ApplyState.js" as ApplyState

PanelWindow {
    id: root
    visible: true
    color: "transparent"
    property string requestedOutput: Quickshell.env("RICE_WALLPAPER_OUTPUT") || ""
    property string initialOutput: ""
    screen: Quickshell.screens.find(candidate => candidate.name === initialOutput) ?? Quickshell.screens[0] ?? null
    Component.onCompleted: initialOutput = requestedOutput || Hyprland.focusedMonitor?.name || ""
    // The compositor can hide the layer surface before Qt reports output removal.
    function restoreOnOutput(): void {
        if (!closing && !visible && screen?.name) visible = true;
    }
    onScreenChanged: Qt.callLater(restoreOnOutput)

    anchors {
        top: true
        bottom: true
        left: true
        right: true
    }

    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.namespace: "rice-wallpaper-switcher"
    WlrLayershell.keyboardFocus: visible && !closing ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None
    mask: closing ? emptyInput : null
    Region { id: emptyInput }

    Theme.MotionPreference { id: motionPreference }
    readonly property bool reduceMotion: motionPreference.reduceMotion
    onReduceMotionChanged: {
        if (!reduceMotion || !contentContainer) return;
        enterAnimation?.stop();
        exitAnimation?.stop();
        if (closing) {
            finishClose();
        } else {
            contentContainer.opacity = 1;
            contentContainer.scale = 1;
            if (carousel?.count > 0 && !carousel.dragging)
                carousel.positionViewAtIndex(carousel.currentIndex, PathView.SnapPosition);
        }
    }

    property bool closing: false
    property var thumbnailKeys: ({})
    property bool thumbnailsComplete: false
    property var applyState: ApplyState.create(Date.now().toString(36) + "-" + Math.random().toString(36).slice(2))
    readonly property string configHome: Quickshell.env("XDG_CONFIG_HOME") || (Quickshell.env("HOME") + "/.config")
    property string initialWallpaper: ""
    property string libraryRoot: ""
    property bool initialWallpaperLoaded: false
    property bool rebuildingModel: false
    readonly property string themeMode: Theme.Tokens.mode
    property var previewState: ApplyState.createPreview(Date.now().toString(36) + "-preview-" + Math.random().toString(36).slice(2))
    readonly property var previewSwatches: previewState.phase === "ready" ? previewState.swatches
        : [Theme.Tokens.accent_focus.toString(), Theme.Tokens.accent.toString(),
           Theme.Tokens.surface_low.toString(), Theme.Tokens.surface.toString(), Theme.Tokens.text_primary.toString()]
    onThemeModeChanged: schedulePreview()

    readonly property real rowWidth: Math.min(width, 1920)
    readonly property real rowLeft: (width - rowWidth) / 2
    readonly property real selectedWidth: rowWidth * 0.40
    readonly property real sideWidth: rowWidth * 0.22
    readonly property real selectedHeight: Math.min(height * 0.44, 480)
    readonly property real sideHeight: selectedHeight * 0.92

    function transition(event) {
        applyState = ApplyState.reduce(applyState, event);
        if (event.type === "select") schedulePreview();
        Qt.callLater(pumpApply);
    }

    function schedulePreview() {
        if (closing || !previewState) return;
        previewState = ApplyState.selectPreview(previewState, applyState.selection, themeMode);
        previewDebounce.restart();
    }

    function pumpPreview() {
        if (closing || previewDebounce.running || previewState.phase !== "pending"
                || previewProcess.running || previewProcess.requestId === previewState.requestId
                || (previewProcess.requestId && (!previewProcess.outputReady || previewProcess.resultCode < 0))) return;
        previewProcess.requestId = previewState.requestId;
        previewProcess.outputReady = false;
        previewProcess.resultCode = -1;
        previewProcess.didStart = false;
        const native = Quickshell.env("RICE_THEME_PREVIEW_BINARY");
        const backend = native ? [native, "preview"] : ["python3", Quickshell.shellDir + "/preview-palette.py"];
        previewProcess.command = backend.concat(["--request-id", previewState.requestId,
            "--mode", previewState.mode, previewState.wallpaper]);
        previewProcess.running = true;
        previewStartWatch.restart();
    }

    function finishPreview() {
        if (!previewProcess.outputReady || previewProcess.resultCode < 0) return;
        previewState = ApplyState.finishPreview(previewState, previewProcess.requestId,
            previewProcess.output, previewProcess.resultCode, previewProcess.resultStatus);
        Qt.callLater(pumpPreview);
        Qt.callLater(pumpApply);
    }

    Timer {
        id: previewDebounce
        interval: 150
        onTriggered: root.pumpPreview()
    }

    Timer {
        id: previewStartWatch
        interval: 1000
        onTriggered: {
            if (!previewProcess.didStart && !previewProcess.running) {
                previewProcess.output = "";
                previewProcess.outputReady = true;
                previewProcess.resultCode = 127;
                previewProcess.resultStatus = 0;
                root.finishPreview();
            }
        }
    }

    Process {
        id: previewProcess
        property string requestId: ""
        property bool didStart: false
        property bool outputReady: false
        property string output: ""
        property int resultCode: -1
        property int resultStatus: -1
        onStarted: didStart = true
        stdout: StdioCollector {
            onStreamFinished: {
                previewProcess.output = text;
                previewProcess.outputReady = true;
                root.finishPreview();
            }
        }
        stderr: StdioCollector {}
        onExited: (exitCode, exitStatus) => {
            resultCode = exitCode;
            resultStatus = exitStatus;
            root.finishPreview();
        }
    }

    function pumpApply() {
        var active = applyState.active;
        if (!active) {
            ackTimeout.stop();
            startWatch.stop();
            if (applyState.closed && !visible && !previewProcess.running && !thumbnailProcess.running) Qt.quit();
            return;
        }
        if (applyProcess.running || applyProcess.requestId === active.requestId) return;
        applyProcess.requestId = active.requestId;
        applyProcess.didStart = false;
        applyProcess.command = ["bash", Quickshell.shellDir + "/apply-wallpaper.sh",
            "--request-id", active.requestId, active.wallpaper];
        applyProcess.running = true;
        startWatch.restart();
        ackTimeout.restart();
    }

    // Keep this object alive when Esc hides the window: destroying it would kill the transaction.
    Process {
        id: applyProcess
        property string requestId: ""
        property bool didStart: false
        onStarted: didStart = true
        stdout: StdioCollector {
            onStreamFinished: root.transition({type: "stdout", requestId: applyProcess.requestId, text: text})
        }
        stderr: StdioCollector {
            onStreamFinished: { if (text.trim()) console.warn(text.trim()); }
        }
        onExited: (exitCode, exitStatus) => root.transition({type: "exit",
            requestId: requestId, code: exitCode, exitStatus: exitStatus})
        onRunningChanged: { if (!running) Qt.callLater(root.pumpApply); }
    }

    Timer {
        id: startWatch
        interval: 1000
        onTriggered: {
            if (!applyProcess.didStart && !applyProcess.running)
                root.transition({type: "launch_failed", requestId: applyProcess.requestId});
        }
    }

    Timer {
        id: ackTimeout
        interval: 30000
        onTriggered: {
            root.transition({type: "timeout", requestId: applyProcess.requestId});
            if (!root.visible) Quickshell.execDetached(["notify-send", "-a", "Wallpaper Switcher",
                qsTr("Wallpaper change still running"), qsTr("The result is unconfirmed. The current request is still being checked.")]);
        }
    }

    function statusText() {
        var state = applyState;
        if (state.active) {
            return state.phase === "unknown"
                ? "Outcome unknown · still waiting…"
                : (state.queued ? "Applying… (queued next)" : "Applying…");
        }
        if (state.phase === "failed" || state.phase === "rolled_back")
            return (state.phase === "rolled_back" ? "Rolled back: " : "Apply failed: ") + (state.error || "transaction_failed") + " · Enter to retry";
        if (state.phase === "unknown") return "Outcome unknown · Enter to retry · Esc closes";
        if (state.phase === "applied") return qsTr("Wallpaper applied");
        return displayModel.count ? "" : "No wallpapers found";
    }

    // Đóng Quickshell với hoạt ảnh mượt mà
    function closeShell() {
        if (closing) return;
        closing = true;
        previewDebounce.stop();
        transition({type: "close"});
        enterAnimation.stop();
        if (reduceMotion) finishClose();
        else exitAnimation.start();
    }

    function finishClose(): void {
        visible = false;
        pumpApply();
    }

    // Navigation is independent of the active transaction; only explicit applies queue work.
    function applyCurrent() {
        if (closing || displayModel.count === 0) return;
        var item = displayModel.get(carousel.currentIndex);
        if (!item || !item.filePath) return;

        transition({type: "request", wallpaper: item.filePath});
    }

    function localFileUrl(path) {
        return "file://" + path.split("/").map(encodeURIComponent).join("/");
    }

    function finishInitialWallpaper(text) {
        if (initialWallpaperLoaded) return;
        initialWallpaper = text.endsWith("\0") ? text.slice(0, -1) : "";
        initialWallpaperLoaded = true;
        rebuildTimer.restart();
    }

    // A missing or stalled optional lookup must not prevent opening the picker.
    Timer {
        id: initialWallpaperTimeout
        interval: 1000
        running: !root.initialWallpaperLoaded
        onTriggered: root.finishInitialWallpaper("")
    }

    // Resolve once before building the model; NUL preserves whitespace in filenames.
    Process {
        command: ["bash", Quickshell.shellDir + "/wallpaper-library.sh"]
        running: true
        stdout: StdioCollector {
            onStreamFinished: root.libraryRoot = text.split("\0")[0]
        }
    }

    Process {
        id: currentWallpaperQuery
        command: ["find", "-L", root.libraryRoot, "-maxdepth", "1",
            "-type", "f", "!", "-name", ".*", "-regextype", "posix-extended",
            "-iregex", ".*\\.(png|jpg|jpeg|webp)", "-samefile", root.configHome + "/hypr/current_wallpaper",
            "-print0", "-quit"]
        running: root.libraryRoot !== "" && !root.initialWallpaperLoaded
        stdout: StdioCollector {
            onStreamFinished: root.finishInitialWallpaper(text)
        }
    }

    FolderListModel {
        id: folderModel
        folder: root.libraryRoot ? root.localFileUrl(root.libraryRoot) : ""
        nameFilters: ["*.png", "*.jpg", "*.jpeg", "*.webp"]
        caseSensitive: false
        showDirs: false
        showDotAndDotDot: false
        sortField: FolderListModel.Name

        onCountChanged: rebuildTimer.restart()
        onStatusChanged: {
            if (status === FolderListModel.Ready)
                rebuildTimer.restart();
        }
    }

    // Debounce rebuild model tránh giật lag khi đang quét thư mục
    Timer {
        id: rebuildTimer
        interval: displayModel.count === 0 ? 0 : 80
        repeat: false
        onTriggered: root.updateDisplayModel()
    }

    ListModel {
        id: displayModel
    }

    function updateThumbnailKeys(text) {
        var lines = text.split("\n");
        var keys = {};
        for (var i = 0; i < lines.length - 1; ++i) {
            if (/^[0-9a-f]{32}$/.test(lines[i])) keys[lines[i]] = true;
        }
        thumbnailKeys = keys;
    }

    function thumbnailSource(key, thumbnail, original, failed) {
        return thumbnailKeys[key] && !failed ? thumbnail : (thumbnailsComplete ? original : "");
    }

    Process {
        id: thumbnailProcess
        command: ["bash", Quickshell.shellDir + "/generate-thumbs.sh", "--notify"]
        running: true
        stdout: StdioCollector {
            waitForEnd: false
            onTextChanged: root.updateThumbnailKeys(text)
            onStreamFinished: {
                root.updateThumbnailKeys(text);
                root.thumbnailsComplete = true;
            }
        }
        stderr: StdioCollector {}
        onExited: root.pumpApply()
    }

    function updateDisplayModel() {
        if (!libraryRoot || !initialWallpaperLoaded || folderModel.status !== FolderListModel.Ready) return;
        var selectedPath = applyState.selection || initialWallpaper;
        rebuildingModel = true;
        displayModel.clear();
        var n = folderModel.count;
        if (n === 0) {
            rebuildingModel = false;
            transition({type: "select", wallpaper: ""});
            return;
        }

        var requiredItems = 7;
        var repeatCount = n < requiredItems ? Math.ceil(requiredItems / n) : 1;
        var cacheRoot = Quickshell.env("XDG_CACHE_HOME") || (Quickshell.env("HOME") + "/.cache");
        var thumbBase = localFileUrl(cacheRoot + "/wallpaper-switcher-thumbs-v3/");

        for (var r = 0; r < repeatCount; ++r) {
            for (var i = 0; i < n; ++i) {
                var name = folderModel.get(i, "fileName");
                var path = folderModel.get(i, "filePath");
                var key = Qt.md5(path);
                displayModel.append({
                    "fileName": name,
                    "filePath": path,
                    "fileUrl": folderModel.get(i, "fileUrl"),
                    "thumbKey": key,
                    "thumbUrl": thumbBase + key + ".jpg",
                    "originalIndex": i
                });
            }
        }
        for (var index = 0; index < displayModel.count; ++index) {
            if (displayModel.get(index).filePath === selectedPath) {
                carousel.currentIndex = index;
                break;
            }
        }
        rebuildingModel = false;
        syncSelection();
    }

    function syncSelection() {
        if (rebuildingModel) return;
        var item = displayModel.get(carousel.currentIndex);
        transition({type: "select", wallpaper: item ? item.filePath : ""});
    }

    component PickerButton: Controls.Button {
        id: button
        property bool primary: false
        readonly property color fill: Theme.Tokens.accent
        readonly property color fillText: Theme.Tokens.on_accent
        enabled: !root.closing
        hoverEnabled: true
        implicitHeight: Theme.Tokens.rowHeight
        leftPadding: Theme.Tokens.spaceMd
        rightPadding: Theme.Tokens.spaceMd
        font.family: Theme.Tokens.fontFamily
        font.pixelSize: Theme.Tokens.textBody
        font.weight: primary ? Font.DemiBold : Font.Normal
        palette.buttonText: primary ? fillText : Theme.Tokens.text_primary
        Keys.onReturnPressed: event => { if (!event.isAutoRepeat) button.click(); }
        Keys.onEnterPressed: event => { if (!event.isAutoRepeat) button.click(); }

        background: Rectangle {
            radius: Theme.Tokens.controlRadius
            color: button.primary ? Qt.tint(button.fill, Qt.alpha(button.fillText,
                    button.down ? 0.12 : button.hovered ? 0.06 : 0))
                : button.down ? Theme.Tokens.pressedFill
                : button.hovered ? Theme.Tokens.hoverFill : "transparent"
            opacity: button.enabled ? 1 : 0.4
            border.width: button.visualFocus ? 2 : 0
            border.color: button.primary ? button.fillText : (Theme.Tokens.focus_ring)
        }
    }

    // Khung chứa nội dung chính với hiệu ứng hiển thị mượt mà trên Render Thread
    Item {
        id: contentContainer
        anchors.fill: parent
        opacity: root.reduceMotion ? 1 : 0
        scale: root.reduceMotion ? 1 : 0.972
        focus: true
        enabled: !root.closing

        // Khóa input khi đang đóng
        Keys.enabled: !root.closing
        Keys.onLeftPressed: (event) => { carousel.decrementCurrentIndex(); event.accepted = true; }
        Keys.onRightPressed: (event) => { carousel.incrementCurrentIndex(); event.accepted = true; }
        Keys.onReturnPressed: (event) => { root.applyCurrent(); event.accepted = true; }
        Keys.onEnterPressed: (event) => { root.applyCurrent(); event.accepted = true; }
        Keys.onSpacePressed: (event) => { root.applyCurrent(); event.accepted = true; }
        Keys.onEscapePressed: (event) => { root.closeShell(); event.accepted = true; }

        // Hỗ trợ phím tắt Vim (h/l)
        Keys.onPressed: (event) => {
            if (event.key === Qt.Key_H) {
                carousel.decrementCurrentIndex();
                event.accepted = true;
            } else if (event.key === Qt.Key_L) {
                carousel.incrementCurrentIndex();
                event.accepted = true;
            }
        }

        component CarouselWheel: WheelHandler {
            enabled: !root.closing && displayModel.count > 1
            acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
            // Blocking a phase can suppress subsequent pixel-only updates in Qt Quick.
            blocking: false
            property real steps: 0
            onActiveChanged: if (!active) steps = 0
            onWheel: event => {
                const pixels = event.pixelDelta;
                const hasPixels = pixels.x || pixels.y;
                const delta = hasPixels ? pixels : event.angleDelta;
                const horizontal = Math.abs(delta.x) > Math.abs(delta.y);
                if (horizontal !== (orientation === Qt.Horizontal)) {
                    event.accepted = false;
                    return;
                }
                // The ribbon path advances by 13% of its width per side card.
                steps += (horizontal ? delta.x : delta.y) / (hasPixels ? Math.max(1, root.rowWidth * .13) : 120);
                if (Math.abs(steps) < 1) return;
                if (steps < 0) carousel.incrementCurrentIndex();
                else carousel.decrementCurrentIndex();
                steps %= 1;
            }
        }
        CarouselWheel { id: verticalWheel }
        CarouselWheel { id: horizontalWheel; orientation: Qt.Horizontal }
        HoverHandler {
            onHoveredChanged: if (!hovered) {
                verticalWheel.steps = 0;
                horizontalWheel.steps = 0;
            }
        }

        Component.onCompleted: {
            contentContainer.forceActiveFocus();
            if (!root.reduceMotion) enterAnimation.start();
        }

        // A flat slanted ribbon, with a broad selected card like the reference.
        PathView {
            id: carousel
            anchors.fill: parent
            model: displayModel
            pathItemCount: Math.min(7, displayModel.count)
            cacheItemCount: displayModel.count > 7 ? 1 : 0
            snapMode: PathView.SnapOneItem
            maximumFlickVelocity: 1800
            flickDeceleration: 4500
            preferredHighlightBegin: 0.5
            preferredHighlightEnd: 0.5
            highlightRangeMode: PathView.StrictlyEnforceRange
            highlightMoveDuration: root.reduceMotion ? 0 : 240
            interactive: !root.closing
            onCurrentIndexChanged: root.syncSelection()

            // Observe blank taps without taking the carousel's drag or card grabs.
            TapHandler {
                enabled: !root.closing
                gesturePolicy: TapHandler.DragThreshold
                onTapped: (point) => {
                    for (var child of carousel.children)
                        if (child.hitsCard && child.hitsCard(point.position)) return;
                    root.closeShell();
                }
            }

            delegate: Item {
                id: cardDelegate
                required property int index
                required property string thumbKey
                required property string thumbUrl
                required property string fileUrl
                function hitsCard(point) {
                    if (!cardDelegate.PathView.onPath || opacity <= 0) return false;
                    var p = cardItem.mapFromItem(contentContainer, point.x, point.y);
                    var left = cardItem.slant * (1 - p.y / cardItem.height);
                    return p.y >= 0 && p.y <= cardItem.height && p.x >= left
                        && p.x <= left + cardItem.width - cardItem.slant;
                }
                // PathView positions this fixed footprint. Resizing its delegate from
                // interpolated path attributes feeds back into refill() and can hang Qt.
                // These IDs intentionally refer to the enclosing shell component.
                // qmllint disable unqualified
                width: root.selectedWidth
                height: root.selectedHeight
                // qmllint enable unqualified
                z: PathView.itemZ !== undefined ? PathView.itemZ : 0
                opacity: PathView.itemOpacity !== undefined ? PathView.itemOpacity : 1

                Item {
                    id: cardItem
                    readonly property int index: cardDelegate.index
                    readonly property string thumbKey: cardDelegate.thumbKey
                    readonly property string thumbUrl: cardDelegate.thumbUrl
                    readonly property string fileUrl: cardDelegate.fileUrl
                    property bool thumbnailFailed: false
                    onThumbKeyChanged: thumbnailFailed = false
                    anchors.centerIn: parent
                    width: cardDelegate.PathView.itemWidth !== undefined ? cardDelegate.PathView.itemWidth : root.sideWidth
                    height: cardDelegate.PathView.itemHeight !== undefined ? cardDelegate.PathView.itemHeight : root.sideHeight
                    readonly property real slant: height * 0.34
                    readonly property bool selected: cardDelegate.PathView.isCurrentItem
                    readonly property bool effectsActive: root.visible && contentContainer.visible && cardDelegate.PathView.onPath && cardDelegate.opacity > 0

                    Image {
                        id: cardImg
                        anchors.fill: parent
                        source: root.thumbnailSource(cardItem.thumbKey, cardItem.thumbUrl, cardItem.fileUrl, cardItem.thumbnailFailed)
                        sourceSize: Qt.size(Math.ceil(root.selectedWidth * (Screen.devicePixelRatio || 1)),
                                            Math.ceil(root.selectedHeight * (Screen.devicePixelRatio || 1)))
                        fillMode: Image.PreserveAspectCrop
                        asynchronous: true
                        cache: true
                        smooth: true
                        retainWhileLoading: true
                        visible: false
                        // Give ShapePath the cropped image texture, including at fractional DPI.
                        layer.enabled: cardItem.effectsActive
                        layer.smooth: true
                        onStatusChanged: {
                            if (status === Image.Error && source.toString() !== cardItem.fileUrl) cardItem.thumbnailFailed = true;
                        }
                    }

                    // Clip the frame, not the image: straight features stay undistorted.
                    Shape {
                        anchors.fill: parent
                        visible: cardItem.effectsActive
                        ShapePath {
                            strokeWidth: 0
                            fillItem: cardItem.effectsActive ? cardImg : null
                            startX: cardItem.slant; startY: 0
                            PathLine { x: cardItem.width; y: 0 }
                            PathLine { x: cardItem.width - cardItem.slant; y: cardItem.height }
                            PathLine { x: 0; y: cardItem.height }
                            PathLine { x: cardItem.slant; y: 0 }
                        }
                    }

                    Shape {
                        id: cardBorder
                        anchors.fill: parent
                        readonly property real strokeW: cardItem.selected ? 4 : 2
                        readonly property real insetY: strokeW / 2
                        readonly property real diag: Math.sqrt(cardItem.height * cardItem.height + cardItem.slant * cardItem.slant)
                        readonly property real insetObtuse: cardItem.height > 0 ? (insetY * (diag - cardItem.slant) / cardItem.height) : 0
                        readonly property real insetAcute: cardItem.height > 0 ? (insetY * (diag + cardItem.slant) / cardItem.height) : 0

                        ShapePath {
                            strokeWidth: cardBorder.strokeW
                            strokeColor: cardItem.selected ? Theme.Tokens.focus_ring : Theme.Tokens.outline
                            fillColor: cardItem.selected ? "transparent" : Qt.alpha(Theme.Tokens.surface_low, 0.26)
                            joinStyle: ShapePath.MiterJoin
                            startX: cardItem.slant + cardBorder.insetObtuse; startY: cardBorder.insetY
                            PathLine { x: cardItem.width - cardBorder.insetAcute; y: cardBorder.insetY }
                            PathLine { x: cardItem.width - cardItem.slant - cardBorder.insetObtuse; y: cardItem.height - cardBorder.insetY }
                            PathLine { x: cardBorder.insetAcute; y: cardItem.height - cardBorder.insetY }
                            PathLine { x: cardItem.slant + cardBorder.insetObtuse; y: cardBorder.insetY }
                        }
                    }

                    MouseArea {
                        anchors.fill: parent
                        enabled: !root.closing
                        cursorShape: Qt.PointingHandCursor
                        // Let clicks in a card's transparent corners reach cards behind it.
                        onPressed: (mouse) => {
                            var left = cardItem.slant * (1 - mouse.y / cardItem.height);
                            if (mouse.x < left || mouse.x > left + cardItem.width - cardItem.slant)
                                mouse.accepted = false;
                        }
                        onClicked: {
                            contentContainer.forceActiveFocus();
                            if (carousel.currentIndex === cardItem.index) root.applyCurrent();
                            else carousel.currentIndex = cardItem.index;
                        }
                    }
                }
            }

            path: Path {
                startX: root.rowLeft - root.sideWidth
                startY: root.height / 2
                PathAttribute { name: "itemWidth"; value: root.sideWidth }
                PathAttribute { name: "itemHeight"; value: root.sideHeight }
                PathAttribute { name: "itemZ"; value: 0 }
                PathAttribute { name: "itemOpacity"; value: 0 }

                PathLine { x: root.rowLeft + root.rowWidth * 0.04; y: root.height / 2 }
                PathPercent { value: 0.5 - 3 / 7 }
                PathAttribute { name: "itemZ"; value: 1 }
                PathAttribute { name: "itemOpacity"; value: 1 }

                PathLine { x: root.rowLeft + root.rowWidth * 0.17; y: root.height / 2 }
                PathPercent { value: 0.5 - 2 / 7 }
                PathAttribute { name: "itemZ"; value: 4 }

                PathLine { x: root.rowLeft + root.rowWidth * 0.30; y: root.height / 2 }
                PathPercent { value: 0.5 - 1 / 7 }
                PathAttribute { name: "itemZ"; value: 8 }
                PathAttribute { name: "itemWidth"; value: root.sideWidth }
                PathAttribute { name: "itemHeight"; value: root.sideHeight }

                PathLine { x: root.width / 2; y: root.height / 2 }
                PathPercent { value: 0.5 }
                PathAttribute { name: "itemZ"; value: 25 }
                PathAttribute { name: "itemWidth"; value: root.selectedWidth }
                PathAttribute { name: "itemHeight"; value: root.selectedHeight }

                PathLine { x: root.rowLeft + root.rowWidth * 0.70; y: root.height / 2 }
                PathPercent { value: 0.5 + 1 / 7 }
                PathAttribute { name: "itemZ"; value: 8 }
                PathAttribute { name: "itemWidth"; value: root.sideWidth }
                PathAttribute { name: "itemHeight"; value: root.sideHeight }

                PathLine { x: root.rowLeft + root.rowWidth * 0.83; y: root.height / 2 }
                PathPercent { value: 0.5 + 2 / 7 }
                PathAttribute { name: "itemZ"; value: 4 }

                PathLine { x: root.rowLeft + root.rowWidth * 0.96; y: root.height / 2 }
                PathPercent { value: 0.5 + 3 / 7 }
                PathAttribute { name: "itemZ"; value: 1 }
                PathAttribute { name: "itemOpacity"; value: 1 }

                PathLine { x: root.rowLeft + root.rowWidth + root.sideWidth; y: root.height / 2 }
                PathPercent { value: 1 }
                PathAttribute { name: "itemZ"; value: 0 }
                PathAttribute { name: "itemOpacity"; value: 0 }
            }
        }

        Rectangle {
            id: pickerBar
            visible: displayModel.count > 0 || root.statusText() !== ""
            anchors.horizontalCenter: parent.horizontalCenter
            y: Math.max(0, Math.min(parent.height - height - Theme.Tokens.spaceXl,
                parent.height / 2 + root.selectedHeight / 2 + Theme.Tokens.spaceLg))
            width: Math.max(0, Math.min(parent.width - 2 * Theme.Tokens.spaceLg, 480))
            height: pickerContent.implicitHeight + 2 * Theme.Tokens.spaceMd
            radius: Theme.Tokens.cardRadius
            color: Qt.alpha(Theme.Tokens.panelFill, Theme.Tokens.panelOpacity)
            border.width: 1
            border.color: Qt.alpha(Theme.Tokens.panelLine, 0.66)

            ColumnLayout {
                id: pickerContent
                anchors.fill: parent
                anchors.margins: Theme.Tokens.spaceMd
                spacing: Theme.Tokens.spaceSm

                RowLayout {
                    Layout.fillWidth: true
                    spacing: Theme.Tokens.spaceSm

                    Text {
                        id: fileTitle
                        Layout.fillWidth: true
                        Layout.minimumWidth: 0
                        text: carousel.currentIndex >= 0 && carousel.currentIndex < displayModel.count
                            ? displayModel.get(carousel.currentIndex).fileName : "Wallpaper picker"
                        color: Theme.Tokens.text_primary
                        textFormat: Text.PlainText
                        maximumLineCount: 1
                        elide: Text.ElideMiddle
                        font.family: Theme.Tokens.fontFamily
                        font.pixelSize: Theme.Tokens.textSection
                        font.weight: Font.DemiBold
                        Accessible.role: Accessible.Heading
                        Controls.ToolTip.text: fileTitle.text
                        Controls.ToolTip.delay: 600
                        Controls.ToolTip.visible: titleHover.hovered && fileTitle.truncated

                        HoverHandler { id: titleHover }
                    }

                    PickerButton {
                        text: "Close"
                        onClicked: root.closeShell()
                    }

                    PickerButton {
                        text: "Apply"
                        primary: true
                        enabled: !root.closing && !!carousel.currentItem
                        onClicked: root.applyCurrent()
                    }
                }

                RowLayout {
                    Layout.fillWidth: true
                    spacing: Theme.Tokens.spaceMd

                    Row {
                        spacing: Theme.Tokens.spaceXs
                        Repeater {
                            model: root.previewSwatches
                            Rectangle {
                                required property string modelData
                                width: 16
                                height: 16
                                radius: 3
                                color: modelData
                                border.width: 1
                                border.color: Theme.Tokens.panelLine
                            }
                        }
                    }

                    Text {
                        id: statusLabel
                        Layout.fillWidth: true
                        Layout.minimumWidth: 0
                        readonly property string status: root.statusText()
                        text: status || (pickerBar.width >= 320 ? "← → Browse · Enter Apply · Esc Close" : "")
                        color: (root.applyState.phase === "failed" || root.applyState.phase === "rolled_back")
                            ? Theme.Tokens.danger
                            : Theme.Tokens.text_secondary
                        visible: text !== ""
                        textFormat: Text.PlainText
                        elide: Text.ElideRight
                        font.family: Theme.Tokens.fontFamily
                        font.pixelSize: Theme.Tokens.textSmall
                        Controls.ToolTip.text: statusLabel.text
                        Controls.ToolTip.delay: 600
                        Controls.ToolTip.visible: statusHover.hovered && statusLabel.truncated

                        HoverHandler { id: statusHover }
                    }
                }
            }
        }

    }

    // Hoạt ảnh xuất hiện (Entrance)
    ParallelAnimation {
        id: enterAnimation
        NumberAnimation {
            property: "opacity"
            target: contentContainer
            from: 0.0
            to: 1.0
            duration: 180
            easing.type: Easing.OutCubic
        }
        NumberAnimation {
            property: "scale"
            target: contentContainer
            from: 0.972
            to: 1.0
            duration: 200
            easing.type: Easing.OutQuint
        }
    }

    // Hoạt ảnh biến mất (Exit)
    SequentialAnimation {
        id: exitAnimation
        ParallelAnimation {
            NumberAnimation {
                property: "opacity"
                target: contentContainer
                to: 0.0
                duration: 150
                easing.type: Easing.InQuad
            }
            NumberAnimation {
                property: "scale"
                target: contentContainer
                to: 0.972
                duration: 150
                easing.type: Easing.InQuad
            }
        }
        ScriptAction { script: root.finishClose() }
    }
}
