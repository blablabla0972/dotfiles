pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import "../theme"
import "Registry.js" as Registry

Label {
    Layout.fillWidth: true
    font.pixelSize: Tokens.textSection
    font.weight: Font.DemiBold
    color: Registry.readable(Tokens.text_secondary, Tokens.background, 4.5)
    wrapMode: Text.Wrap
    Accessible.role: Accessible.Heading
}
