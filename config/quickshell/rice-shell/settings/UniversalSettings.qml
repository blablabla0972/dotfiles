pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import "../theme"
import "../launcher/UniversalSearch.js" as Search

ColumnLayout {
    id: root
    property var store: null
    readonly property bool writable: !!store?.ready && store.writable
    Layout.fillWidth: true
    spacing: Tokens.spaceMd

    Label {
        text: qsTr("Search sources")
        color: Tokens.text_primary
        font.weight: Font.DemiBold
        font.pixelSize: Tokens.textSection
    }
    Label {
        Layout.fillWidth: true
        text: qsTr("Choose which sources appear in Universal Search. Clipboard and web search use their own categories.")
        color: Tokens.text_secondary
        wrapMode: Text.Wrap
    }
    GridLayout {
        Layout.fillWidth: true
        columns: width > 550 ? 2 : 1
        columnSpacing: Tokens.spaceLg
        Repeater {
            model: Search.sources
            delegate: RowLayout {
                id: source
                required property var modelData
                Layout.fillWidth: true
                Label {
                    Layout.fillWidth: true
                    text: source.modelData[1]
                    color: Tokens.text_primary
                }
                SettingsToggle {
                    objectName: source.modelData[0] === "apps" ? "launcher-sources"
                        : "launcher-source-" + source.modelData[0]
                    Accessible.name: source.modelData[1]
                    enabled: root.writable
                    checked: root.store?.disabledSources?.[source.modelData[0]] !== true
                    onToggled: root.store.setSource(source.modelData[0], checked)
                }
            }
        }
    }

    Label {
        text: qsTr("Excluded folders")
        color: Tokens.text_primary
        font.weight: Font.DemiBold
        font.pixelSize: Tokens.textSection
    }
    RowLayout {
        Layout.fillWidth: true
        TextField {
            id: exclusion
            objectName: "launcher-exclusions"
            Layout.fillWidth: true
            placeholderText: "~/Documents/Private"
            Accessible.name: qsTr("Folder path to exclude")
            enabled: root.writable
            onAccepted: exclude.click()
        }
        SettingsActionButton {
            id: exclude
            text: qsTr("Exclude")
            enabled: root.writable && /^(?:\/|~\/)/.test(exclusion.text.trim())
            onClicked: {
                root.store.setExclusions((root.store.excludedPaths || []).concat(exclusion.text.trim()));
                exclusion.clear();
            }
        }
    }
    Repeater {
        model: root.store?.excludedPaths || []
        delegate: RowLayout {
            id: blocked
            required property string modelData
            Layout.fillWidth: true
            Label {
                Layout.fillWidth: true
                text: blocked.modelData
                textFormat: Text.PlainText
                color: Tokens.text_primary
                elide: Text.ElideMiddle
            }
            SettingsActionButton {
                text: qsTr("Remove")
                enabled: root.writable
                Accessible.name: qsTr("Remove exclusion")
                onClicked: root.store.setExclusions(root.store.excludedPaths.filter(path => path !== blocked.modelData))
            }
        }
    }

    Label {
        text: qsTr("Quicklinks")
        color: Tokens.text_primary
        font.weight: Font.DemiBold
        font.pixelSize: Tokens.textSection
    }
    RowLayout {
        Layout.fillWidth: true
        TextField {
            id: linkName
            objectName: "launcher-quicklinks"
            Layout.preferredWidth: 133
            placeholderText: qsTr("Name")
            Accessible.name: qsTr("Quicklink name")
            maximumLength: 96
            enabled: root.writable
        }
        TextField {
            id: linkTarget
            Layout.fillWidth: true
            placeholderText: qsTr("https:// or absolute path")
            Accessible.name: qsTr("Quicklink address")
            maximumLength: 2048
            enabled: root.writable
            onAccepted: addLink.click()
        }
        SettingsActionButton {
            id: addLink
            text: qsTr("Save")
            enabled: root.writable && !!linkName.text.trim()
                && (!!Search.url(linkTarget.text) || /^\/[^\x00-\x1f\x7f]+$/.test(linkTarget.text.trim()))
            onClicked: {
                root.store.saveQuicklink(linkName.text, linkTarget.text.trim());
                linkName.clear();
                linkTarget.clear();
            }
        }
    }
    Repeater {
        model: root.store?.quicklinks || []
        delegate: RowLayout {
            id: link
            required property var modelData
            Layout.fillWidth: true
            Label {
                Layout.fillWidth: true
                text: link.modelData.name
                textFormat: Text.PlainText
                color: Tokens.text_primary
                elide: Text.ElideRight
            }
            SettingsActionButton {
                text: qsTr("Edit")
                enabled: root.writable
                onClicked: {
                    linkName.text = link.modelData.name;
                    linkTarget.text = link.modelData.target;
                    linkName.forceActiveFocus();
                }
            }
            SettingsActionButton {
                text: qsTr("Remove")
                enabled: root.writable
                Accessible.name: qsTr("Remove %1").arg(link.modelData.name)
                onClicked: root.store.removeQuicklink(link.modelData.target)
            }
        }
    }
}
