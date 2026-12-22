pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import "../services"
import "../theme" as ShellTheme
import "material"

FocusScope {
    id: root
    signal closeRequested()
    function initialFocus(): void { durations.itemAt(0)?.forceActiveFocus(Qt.PopupFocusReason); }

    ShellTheme.GlassSurface {
        anchors.fill: parent
        radius: Tokens.panelRadius
        tint: Tokens.panelFill
        tintOpacity: 1
    }

    ColumnLayout {
        anchors.fill: parent
        anchors.margins: Tokens.spaceLg
        spacing: Tokens.spaceMd
        DrawerHeader {
            Layout.fillWidth: true
            title: qsTr("Awake")
            icon: "󰅶"
            onCloseRequested: root.closeRequested()
        }

        Text {
            Layout.fillWidth: true
            wrapMode: Text.Wrap
            font.family: Tokens.fontFamily
            font.pixelSize: Tokens.textBody
            color: Tokens.text_secondary
            textFormat: Text.PlainText
            text: {
                const seconds = DesktopControls.caffeineRemainingSeconds;
                if (DesktopControls.caffeineError) return DesktopControls.caffeineError;
                if (!DesktopControls.caffeineActive)
                    return DesktopControls.caffeineRequested ? qsTr("Acquiring inhibitor…") : qsTr("Off");
                if (seconds < 0) return qsTr("On until turned off");
                return qsTr("%1 remaining").arg(Math.floor(seconds / 60) + ":" + String(seconds % 60).padStart(2, "0"));
            }
        }

        Flow {
            Layout.fillWidth: true
            spacing: 8

            Repeater {
                id: durations
                model: DesktopControls.timedAwake ? [15, 30, 60, 0] : [0]

                delegate: AlertButton {
                    required property int modelData
                    Accessible.name: modelData ? qsTr("Stay awake for %1 minutes").arg(modelData) : qsTr("Stay awake indefinitely")
                    text: modelData ? qsTr("%1 min").arg(modelData) : qsTr("Indefinite")
                    onClicked: DesktopControls.setCaffeineFor(modelData)
                }
            }

            AlertButton {
                text: qsTr("Turn off")
                enabled: DesktopControls.caffeineRequested
                onClicked: DesktopControls.cancelCaffeine()
            }
        }

        Item { Layout.fillHeight: true }
    }
}
