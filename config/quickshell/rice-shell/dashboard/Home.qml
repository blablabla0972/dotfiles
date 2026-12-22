pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import QtQuick.Window
import "material"
import "WidgetRegistry.js" as Cards

Item {
    id: root

    property var layout: null
    readonly property var slots: layout?.cardOrder ?? Cards.defaults
    readonly property var visibleCards: slots.filter(key => !layout?.hiddenCards?.includes(key))
    readonly property var parts: ({
        profile: profileCard, clock: clockCard, calendar: calendarCard, power: powerCard,
        player: mediaCard, system: systemCard, controls: controlCard
    })
    function slotIds(start, end) {
        return slots.slice(start, end).filter(key => visibleCards.includes(key));
    }
    Component { id: profileCard; ProfileCard {} }
    Component { id: clockCard; ClockCard {} }
    Component { id: calendarCard; CalendarCard {} }
    Component { id: powerCard; PowerSummary { onDetailsRequested: root.requestTab("Power") } }
    Component { id: systemCard; SystemSummary { onDetailsRequested: root.requestTab("System") } }
    Component {
        id: mediaCard
        PlayerCard { onRequestSideDrawer: type => root.requestSideDrawer(type) }
    }
    Component {
        id: controlCard
        QuickSettings {
            layout: root.layout
            onRequestSideDrawer: type => root.requestSideDrawer(type)
            onRequestRecording: root.requestRecording()
        }
    }
    component CardSlot: Loader {
        required property string modelData
        objectName: "home-" + modelData
        sourceComponent: root.parts[modelData]
        Layout.fillWidth: true
        Layout.minimumWidth: 0
        Layout.fillHeight: ["player", "calendar", "controls"].includes(modelData)
        // The calendar can tighten its week rows when the agenda is full.
        Layout.minimumHeight: modelData === "calendar" && root.wideLayout
            ? Math.min(implicitHeight, 215) : implicitHeight
    }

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
    signal requestRecording()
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
            height: Math.max(homeViewport.height, root.wideLayout ? Layout.minimumHeight : implicitHeight)
            columns: root.wideLayout ? 3 : root.mediumLayout ? 2 : 1
            rowSpacing: Tokens.spaceMd
            columnSpacing: rowSpacing

            Loader {
                id: lastCard
                active: root.visibleCards.includes(root.slots[6])
                visible: active
                objectName: "home-" + root.slots[6]
                sourceComponent: root.parts[root.slots[6]]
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
            }

            ColumnLayout {
                visible: centerCards.count > 0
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

                Repeater {
                    id: centerCards
                    model: root.slotIds(4, 6)
                    delegate: CardSlot {}
                }
            }

            GridLayout {
                visible: sideCards.count > 0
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
                rowSpacing: root.wideLayout ? Tokens.spaceSm : homeGrid.rowSpacing
                columnSpacing: rowSpacing

                Repeater {
                    id: sideCards
                    model: root.slotIds(0, 4)
                    delegate: CardSlot {
                        Layout.columnSpan: root.mediumLayout && !["profile", "clock"].includes(modelData) ? 2 : 1
                    }
                }
            }
            Text {
                visible: !root.visibleCards.length
                Layout.columnSpan: homeGrid.columns
                Layout.fillWidth: true
                color: Tokens.text_secondary
                text: qsTr("All cards are hidden. Choose Edit Home to show them.")
                wrapMode: Text.Wrap
                horizontalAlignment: Text.AlignHCenter
            }
        }
    }
}
