pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import "../services"
import "../dashboard"
import "../dashboard/material"

Scope {
    Loader {
        active: CaptureResults.safeToPresent && CaptureResults.pin !== null
        sourceComponent: PanelWindow {
            anchors.right: true
            anchors.bottom: true
            margins.right: 16
            margins.bottom: 16
            implicitWidth: 384
            implicitHeight: 288
            exclusionMode: ExclusionMode.Ignore
            focusable: false
            color: "transparent"
            mask: Region { item: closeButton }

            Rectangle {
                anchors.fill: parent
                radius: 12
                color: Tokens.surface
                border.color: Tokens.panelLine
            }

            Image {
                anchors.fill: parent
                anchors.margins: 8
                source: CaptureResults.pin?.source ?? ""
                sourceSize.width: 640
                sourceSize.height: 480
                fillMode: Image.PreserveAspectFit
                asynchronous: true
                cache: false
                Accessible.name: CaptureResults.pin?.name ?? ""
                onStatusChanged: if (status === Image.Error) CaptureResults.unpin()
            }

            AlertButton {
                id: closeButton
                anchors.top: parent.top
                anchors.right: parent.right
                anchors.margins: 8
                text: qsTr("Unpin")
                onClicked: CaptureResults.unpin()
            }
        }
    }
}
