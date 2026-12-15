pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import "../theme"

Item {
    id: pane
    property var result: null
    property var exclusions: []
    signal closed()
    property bool imageFailed: false
    onResultChanged: imageFailed = false
    readonly property var neutral: Tokens.fixedColors(Tokens.mode)
    clip: true
    UniversalJob {
        id: job
        request: pane.result ? {preview: true, kind: pane.result.kind, path: pane.result.path,
            originPath: pane.result.originPath, identity: pane.result.identity,
            key: pane.result.key, exclusions: pane.exclusions} : null
    }

    ColumnLayout {
        anchors.fill: parent
        anchors.margins: Tokens.spaceSm
        spacing: Tokens.spaceSm
        RowLayout {
            Layout.fillWidth: true
            Label {
                Layout.fillWidth: true
                text: pane.result?.name || qsTr("Quick Preview")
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
                onClicked: pane.closed()
            }
        }
        Label {
            Layout.fillWidth: true
            visible: !!text
            text: job.loading ? qsTr("Loading preview…") : [job.result.truncated
                ? qsTr("Showing the first 16 KiB") : "", job.result.detail, job.result.error,
                    pane.imageFailed ? qsTr("Could not load preview image") : ""].filter(Boolean).join("\n")
            textFormat: Text.PlainText
            wrapMode: Text.WrapAnywhere
            maximumLineCount: job.result.truncated ? 5 : 4
            elide: Text.ElideRight
            color: pane.neutral.text_secondary ?? Tokens.text_secondary
            font.family: Tokens.fontFamily
            font.pixelSize: Tokens.textSmall
        }
        Button {
            visible: !job.loading && (!!job.result.error || pane.imageFailed)
            text: qsTr("Retry preview")
            onClicked: {
                pane.imageFailed = false;
                job.result = ({});
                job.queued = true;
                job.send();
            }
        }
        Loader {
            Layout.fillWidth: true
            Layout.fillHeight: true
            sourceComponent: job.result.image ? picture : job.result.text ? textPreview : null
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
