pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import QtQuick.Window
import "material"

Item {
    id: root

    implicitHeight: homeGrid.implicitHeight
    readonly property bool wideLayout: width >= 820
    readonly property bool mediumLayout: width >= 650 && width < 820
    readonly property int layoutColumns: homeGrid.columns
    property real revealProgress: 1
    property real exposedWidth: width
    // Open from the player out to the edges. The layout never changes size.
    readonly property real edgeReveal: {
        const horizontal = (exposedWidth / Math.max(1, width) - 0.8) / 0.2;
        const t = Math.max(0, Math.min(1, horizontal, (revealProgress - 0.25) / 0.58));
        return t * t * (3 - 2 * t);
    }
    readonly property real wideColumnSpace: Math.max(0, width - 2 * homeGrid.columnSpacing)
    readonly property real wideSettingsWidth: Math.max(270, wideColumnSpace * 0.31)

    signal requestSideDrawer(string type)
    signal requestTab(string tab)

    Connections {
        target: root.Window.window
        function onActiveFocusItemChanged(): void {
            if (!homeViewport.interactive) return;
            const item = root.Window.window.activeFocusItem;
            for (let ancestor = item; ancestor; ancestor = ancestor.parent) {
                if (ancestor !== homeGrid) continue;
                const top = item.mapToItem(homeGrid, 0, 0).y;
                const bottom = top + item.height;
                if (top < homeViewport.contentY) homeViewport.contentY = Math.max(0, top - Tokens.spaceXs);
                else if (bottom > homeViewport.contentY + homeViewport.height)
                    homeViewport.contentY = Math.min(homeViewport.contentHeight - homeViewport.height,
                        bottom - homeViewport.height + Tokens.spaceXs);
                return;
            }
        }
    }

    Flickable {
        id: homeViewport
        anchors.fill: parent
        clip: true
        contentWidth: width
        contentHeight: homeGrid.height
        interactive: homeGrid.height > height
        flickableDirection: Flickable.VerticalFlick
        boundsBehavior: Flickable.StopAtBounds
        ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }

        GridLayout {
            id: homeGrid
            width: homeViewport.width
            height: Math.max(homeViewport.height, implicitHeight)
            columns: root.wideLayout ? 3 : root.mediumLayout ? 2 : 1
            rowSpacing: Tokens.spaceMd
            columnSpacing: rowSpacing

            QuickSettings {
                opacity: root.edgeReveal
                transform: Translate {
                    x: (root.wideLayout || root.mediumLayout) ? -16 * (1 - root.edgeReveal) : 0
                    y: -8 * (1 - root.edgeReveal)
                }
                Layout.column: root.wideLayout ? 2 : root.mediumLayout ? 1 : 0
                Layout.row: 0
                Layout.fillWidth: true
                Layout.fillHeight: root.wideLayout || root.mediumLayout
                Layout.minimumWidth: 0
                Layout.minimumHeight: implicitHeight
                Layout.preferredWidth: root.wideLayout
                    ? root.wideSettingsWidth
                    : root.mediumLayout ? (homeGrid.width - homeGrid.columnSpacing) * 0.48 : homeGrid.width
                onRequestSideDrawer: (type) => root.requestSideDrawer(type)
            }

            ColumnLayout {
                Layout.column: root.wideLayout ? 1 : 0
                Layout.row: root.wideLayout || root.mediumLayout ? 0 : 1
                Layout.fillWidth: true
                Layout.fillHeight: root.wideLayout || root.mediumLayout
                Layout.minimumWidth: 0
                Layout.preferredWidth: root.wideLayout
                    ? root.wideColumnSpace * 0.75 - root.wideSettingsWidth
                    : root.mediumLayout
                        ? (homeGrid.width - homeGrid.columnSpacing) * 0.52
                        : homeGrid.width
                spacing: homeGrid.rowSpacing

                PlayerCard {
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    Layout.minimumHeight: implicitHeight
                }

                SystemSummary {
                    Layout.fillWidth: true
                    onDetailsRequested: root.requestTab("System")
                }
            }

            GridLayout {
                opacity: root.edgeReveal
                transform: Translate {
                    x: root.wideLayout ? 16 * (1 - root.edgeReveal) : 0
                    y: -8 * (1 - root.edgeReveal)
                }
                Layout.column: 0
                Layout.row: root.wideLayout ? 0 : root.mediumLayout ? 1 : 2
                Layout.columnSpan: root.mediumLayout ? 2 : 1
                Layout.fillWidth: true
                Layout.fillHeight: root.wideLayout
                Layout.minimumWidth: 0
                Layout.preferredWidth: root.wideLayout
                    ? root.wideColumnSpace * 0.25
                    : homeGrid.width
                columns: root.mediumLayout ? 2 : 1
                rowSpacing: homeGrid.rowSpacing
                columnSpacing: rowSpacing

                ProfileCard {
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    Layout.alignment: Qt.AlignTop
                }

                ClockCard {
                    Layout.fillWidth: true
                }

                CalendarCard {
                    Layout.columnSpan: root.mediumLayout ? 2 : 1
                    Layout.fillWidth: true
                    Layout.fillHeight: root.wideLayout
                    Layout.minimumWidth: 0
                    Layout.minimumHeight: implicitHeight
                }

                PowerSummary {
                    Layout.fillWidth: true
                    Layout.columnSpan: root.mediumLayout ? 2 : 1
                    onDetailsRequested: root.requestTab("Power")
                }
            }
        }
    }
}
