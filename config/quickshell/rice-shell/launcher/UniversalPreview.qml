pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import QtQuick.Controls
import QtQuick.Layouts
import "../theme"
import "../services"

Item {
    id: pane
    readonly property bool extended: Quickshell.env("RICE_EXTENDED_PREVIEW") !== "0"
    property bool active: true
    property var exclusions: []
    property bool canOpen: false
    property var selection: []
    property int selectedIndex: -1
    property int page: 1
    property int pages: 0
    property bool imageFailed: false
    property bool mediaFailed: false
    readonly property bool retryAvailable: previewAllowed && !job.loading && (!!job.result.error || imageFailed || mediaFailed)
    readonly property bool appFallback: previewAllowed && canOpen && protectedFile && !job.loading
        && !job.result.text && !job.result.image && (!job.result.mediaPath || mediaFailed)
    readonly property var result: selection[selectedIndex] ?? null
    readonly property bool protectedFile: !!result?.path
    readonly property bool previewAllowed: active && !!result && (!protectedFile || SessionPrivacy.safeToPresent)
    readonly property var neutral: Tokens.fixedColors(Tokens.mode)
    readonly property bool watchingPreview: active && protectedFile
    signal closed()
    signal openRequested(var row)
    signal fileChanged(var row)
    clip: true

    function setSelection(rows, index): void {
        const list = Array.isArray(rows) ? rows : [];
        const next = list.length ? Math.max(0, Math.min(Math.trunc(index) || 0, list.length - 1)) : -1;
        const old = result, row = list[next];
        if (!old || !row || old.path !== row.path || old.originPath !== row.originPath
                || old.fileVersion !== row.fileVersion || old.identity !== row.identity
                || old.kind !== row.kind || old.key !== row.key) {
            page = 1;
            pages = 0;
        }
        selection = extended || !row ? list : [row];
        selectedIndex = extended || !row ? next : 0;
    }

    function close(): void {
        if (mediaLoader.item) mediaLoader.item.stop();
        setSelection([], -1);
        closed();
    }

    function moveFile(delta): void {
        const next = selectedIndex + delta;
        if (next < 0 || next >= selection.length) return;
        setSelection(selection, next);
        fileChanged(result);
    }

    function movePage(delta): void {
        if (page + delta >= 1 && page + delta <= pages) page += delta;
    }

    function navigateKey(key): bool {
        if (key === Qt.Key_Left) moveFile(-1);
        else if (key === Qt.Key_Right) moveFile(1);
        else if (key === Qt.Key_PageUp) movePage(-1);
        else if (key === Qt.Key_PageDown) movePage(1);
        else return false;
        return true;
    }

    onWatchingPreviewChanged: SessionPrivacy.watchPreview(pane, watchingPreview)
    onPreviewAllowedChanged: if (!previewAllowed) mediaLoader.item?.stop()
    Component.onDestruction: {
        mediaLoader.item?.stop();
        // A parent loader may disappear before active changes. Release the worker's media lease too.
        job.running = false;
        if (watchingPreview && SessionPrivacy) SessionPrivacy.watchPreview(pane, false);
    }

    Keys.onPressed: event => {
        if (event.modifiers !== Qt.NoModifier) return;
        if (event.key === Qt.Key_Escape || event.key === Qt.Key_Space) {
            close();
            event.accepted = true;
        } else if ((event.key === Qt.Key_Return || event.key === Qt.Key_Enter) && canOpen && previewAllowed) {
            openRequested(result);
            event.accepted = true;
        } else event.accepted = navigateKey(event.key);
    }

    QuickLookJob {
        id: job
        request: pane.previewAllowed ? {kind: pane.result.kind, path: pane.result.path,
            originPath: pane.result.originPath, identity: pane.result.identity, fileVersion: pane.result.fileVersion,
            key: pane.result.key, page: pane.page, exclusions: pane.exclusions} : null
        onDiscarding: {
            if (mediaLoader.item) mediaLoader.item.stop();
            pane.imageFailed = false;
            pane.mediaFailed = false;
        }
        onResultChanged: {
            if (pane.extended && result.pages) pane.pages = result.pages;
        }
    }

    component Navigation: RowLayout {
        id: navigation
        property string description
        property string previousName
        property string nextName
        property bool previousEnabled
        property bool nextEnabled
        signal previous()
        signal next()
        ToolButton {
            text: "‹"
            Accessible.name: navigation.previousName
            enabled: navigation.previousEnabled
            onClicked: navigation.previous()
        }
        Label {
            text: navigation.description
            font.pixelSize: Tokens.textSmall
            color: pane.neutral.text_secondary ?? Tokens.text_secondary
        }
        ToolButton {
            text: "›"
            Accessible.name: navigation.nextName
            enabled: navigation.nextEnabled
            onClicked: navigation.next()
        }
    }

    ColumnLayout {
        anchors.fill: parent
        anchors.margins: Tokens.spaceSm
        spacing: Tokens.spaceSm
        RowLayout {
            Layout.fillWidth: true
            Label {
                Layout.fillWidth: true
                text: pane.previewAllowed ? pane.result?.name || qsTr("Quick Look") : qsTr("Quick Look")
                textFormat: Text.PlainText
                elide: Text.ElideRight
                font.pixelSize: Tokens.textSection
                font.weight: Font.DemiBold
                color: pane.neutral.text_primary ?? Tokens.text_primary
                font.family: Tokens.fontFamily
                Accessible.role: Accessible.Heading
            }
            ToolButton {
                Accessible.name: qsTr("Close preview")
                focusPolicy: Qt.NoFocus
                contentItem: Text {
                    text: "󰅖"
                    color: pane.neutral.text_secondary ?? Tokens.text_secondary
                    font.family: Tokens.iconFamily
                    font.pixelSize: 17
                    horizontalAlignment: Text.AlignHCenter
                    verticalAlignment: Text.AlignVCenter
                }
                background: null
                onClicked: pane.close()
            }
        }
        Label {
            Layout.fillWidth: true
            visible: !!text
            text: !pane.previewAllowed ? (pane.protectedFile ? qsTr("Preview hidden until the session is unlocked") : "")
                : job.loading ? qsTr("Loading preview…") : [job.result.truncated ? qsTr("Preview is truncated") : "",
                    job.result.detail, job.result.error, pane.imageFailed ? qsTr("Could not load preview image") : "",
                    pane.mediaFailed ? qsTr("Could not play this file") : ""].filter(Boolean).join("\n")
            textFormat: Text.PlainText
            wrapMode: Text.WrapAnywhere
            maximumLineCount: pane.height < 180 ? 1 : 3
            elide: Text.ElideRight
            color: pane.neutral.text_secondary ?? Tokens.text_secondary
            font.family: Tokens.fontFamily
            font.pixelSize: Tokens.textSmall
        }
        Flow {
            Layout.fillWidth: true
            visible: pane.previewAllowed && (pane.selection.length > 1 || pane.pages > 1 || pane.appFallback || pane.retryAvailable)
            spacing: Tokens.spaceSm

            Navigation {
                visible: pane.selection.length > 1
                description: qsTr("File %1 of %2").arg(pane.selectedIndex + 1).arg(pane.selection.length)
                previousName: qsTr("Previous file")
                nextName: qsTr("Next file")
                previousEnabled: pane.selectedIndex > 0
                nextEnabled: pane.selectedIndex + 1 < pane.selection.length
                onPrevious: pane.moveFile(-1)
                onNext: pane.moveFile(1)
            }
            Navigation {
                visible: pane.pages > 1
                description: qsTr("Page %1 of %2").arg(pane.page).arg(pane.pages)
                previousName: qsTr("Previous page")
                nextName: qsTr("Next page")
                previousEnabled: pane.page > 1
                nextEnabled: pane.page < pane.pages
                onPrevious: pane.movePage(-1)
                onNext: pane.movePage(1)
            }
            Button {
                visible: pane.retryAvailable
                text: qsTr("Retry")
                onClicked: job.retry()
            }
            Button {
                visible: pane.appFallback
                text: qsTr("Open in app")
                onClicked: pane.openRequested(pane.result)
            }
        }
        Loader {
            id: mediaLoader
            objectName: "quickLookMedia"
            Layout.fillWidth: true
            Layout.fillHeight: true
            visible: active
            active: pane.previewAllowed && !!job.result.mediaPath && !pane.mediaFailed
            source: active ? "MediaPreview.qml" : ""
            function unavailable(): void {
                if (!active) return;
                item?.stop();
                pane.mediaFailed = true;
                job.running = false;
            }
            onStatusChanged: if (status === Loader.Error) unavailable()
            onLoaded: {
                item.video = !!job.result.video;
                item.failed.connect(unavailable);
                item.load(job.result.mediaPath);
            }
        }
        Loader {
            Layout.fillWidth: true
            Layout.fillHeight: true
            visible: active
            active: pane.previewAllowed && (!!job.result.image || !!job.result.text)
            sourceComponent: job.result.image ? picture : textPreview
            property Component picture: Image {
                source: job.result.image || ""
                onStatusChanged: if (status === Image.Error) pane.imageFailed = true
                asynchronous: true
                cache: false
                sourceSize: Qt.size(480, 440)
                fillMode: Image.PreserveAspectFit
            }
            property Component textPreview: ScrollView {
                clip: true
                contentWidth: availableWidth
                TextArea {
                    readOnly: true
                    textFormat: TextEdit.PlainText
                    wrapMode: TextEdit.Wrap
                    text: job.result.text || ""
                    focus: false
                    activeFocusOnPress: false
                    font.family: "monospace"
                    font.pixelSize: Tokens.textSmall
                    padding: 0
                    color: pane.neutral.text_primary ?? Tokens.text_primary
                    background: null
                    selectByMouse: true
                }
            }
        }
    }
}
