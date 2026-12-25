pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import "material"

Rectangle {
    id: root

    implicitWidth: 210
    implicitHeight: calendarLayout.implicitHeight + 2 * Tokens.spaceMd
    radius: Tokens.cardRadius
    color: Tokens.dashboardCard
    border.width: 1
    border.color: Tokens.cardLine

    SystemClock {
        id: clock
        precision: SystemClock.Minutes
    }

    readonly property date now: clock.date
    readonly property int currentYear: now.getFullYear()
    readonly property int currentMonth: now.getMonth()
    readonly property int currentDay: now.getDate()
    readonly property string monthName: Qt.locale().toString(now, "MMMM yyyy")

    readonly property bool dense: height < 250 && (totalCells === 42 || agendaEvents.length > 0)
    property bool showAgenda: true
    property string agendaStatus: "loading"
    property var agendaEvents: []
    property bool agendaStale: false

    Timer {
        interval: 60000
        triggeredOnStart: true
        repeat: true
        running: root.visible && root.showAgenda
        onTriggered: if (!agendaReader.running) agendaReader.running = true
    }

    Process {
        id: agendaReader
        readonly property string backend: Quickshell.env("RICE_CALENDAR_BINARY") || ""
        command: backend
            ? ["/usr/bin/timeout", "--kill-after=1s", "5s", backend, "calendar"]
            : ["/usr/bin/timeout", "--kill-after=1s", "5s", "python3", Quickshell.shellDir + "/dashboard/calendar_events.py"]
        stdout: StdioCollector { id: agendaOutput }
        onExited: code => {
            try {
                if (code !== 0) throw new Error();
                const agenda = JSON.parse(agendaOutput.text);
                root.agendaStatus = agenda.status;
                root.agendaEvents = agenda.events ?? [];
                root.agendaStale = false;
            } catch (error) {
                root.agendaStatus = code === 137 || code === 124 ? "timeout" : "error";
                root.agendaStale = root.agendaEvents.length > 0;
            }
        }
    }

    // Calendar date math: Monday = 0, ..., Sunday = 6.
    readonly property int firstDayWeekday: (new Date(root.currentYear, root.currentMonth, 1).getDay() + 6) % 7
    readonly property int daysInMonth: new Date(root.currentYear, root.currentMonth + 1, 0).getDate()
    readonly property int prevMonthDays: new Date(root.currentYear, root.currentMonth, 0).getDate()
    readonly property int totalCells: (root.firstDayWeekday + root.daysInMonth > 35) ? 42 : 35

    ColumnLayout {
        id: calendarLayout
        anchors.fill: parent
        anchors.margins: Tokens.spaceMd
        anchors.topMargin: root.dense ? Tokens.spaceSm : Tokens.spaceMd
        anchors.bottomMargin: anchors.topMargin
        spacing: root.dense ? 2 : Tokens.spaceXs

        Text {
            Layout.fillWidth: true
            text: root.monthName
            font.family: Tokens.fontFamily
            font.pixelSize: Tokens.textBody
            font.weight: Font.DemiBold
            color: Tokens.text_primary
            elide: Text.ElideRight
            maximumLineCount: 1
            textFormat: Text.PlainText
        }

        RowLayout {
            Layout.fillWidth: true
            uniformCellSizes: true
            spacing: 0

            Repeater {
                // Qt's C locale uses digits for narrow day names, indistinguishable from dates.
                model: Qt.locale().name === "C" ? ["M", "T", "W", "T", "F", "S", "S"] : Array.from({length: 7}, (_, i) => Qt.locale().dayName(i + 1, Locale.NarrowFormat))

                Text {
                    required property string modelData
                    Layout.fillWidth: true
                    horizontalAlignment: Text.AlignHCenter
                    text: modelData
                    font.pixelSize: 10
                    font.weight: Font.DemiBold
                    color: Tokens.text_secondary
                }
            }
        }

        GridLayout {
            Layout.fillWidth: true
            Layout.fillHeight: true
            columns: 7
            uniformCellWidths: true
            uniformCellHeights: true
            rowSpacing: root.dense ? 0 : 2
            columnSpacing: 0

            Repeater {
                model: root.totalCells

                Item {
                    id: cellItem
                    required property int index

                    readonly property bool isPrevMonth: index < root.firstDayWeekday
                    readonly property bool isNextMonth: index >= root.firstDayWeekday + root.daysInMonth
                    readonly property bool isCurrentMonth: !isPrevMonth && !isNextMonth
                    readonly property int dayNumber: {
                        if (isPrevMonth)
                            return root.prevMonthDays - (root.firstDayWeekday - 1 - index);
                        if (isNextMonth)
                            return index - (root.firstDayWeekday + root.daysInMonth) + 1;
                        return index - root.firstDayWeekday + 1;
                    }
                    readonly property bool isToday: isCurrentMonth && dayNumber === root.currentDay

                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    Layout.minimumHeight: root.dense ? 18 : 19
                    Layout.preferredHeight: 23
                    Layout.maximumHeight: 30

                    Rectangle {
                        anchors.centerIn: parent
                        width: Math.max(0, Math.min(28, parent.width - 2, parent.height - 2))
                        height: width
                        radius: width / 2
                        color: cellItem.isToday
                            ? Qt.rgba(Tokens.accent.r, Tokens.accent.g, Tokens.accent.b, 0.9)
                            : "transparent"

                        Text {
                            anchors.centerIn: parent
                            text: cellItem.dayNumber.toString()
                            Accessible.name: Qt.formatDate(new Date(root.currentYear, root.currentMonth,
                                cellItem.index - root.firstDayWeekday + 1), "dddd, d MMMM yyyy")
                            Accessible.description: cellItem.isToday ? qsTr("Today") : ""
                            font.pixelSize: Tokens.textSmall
                            font.weight: cellItem.isToday ? Font.DemiBold : Font.Normal
                            color: {
                                if (cellItem.isToday) return Tokens.on_accent;
                                if (cellItem.isCurrentMonth) return Tokens.text_primary;
                                return Tokens.text_secondary;
                            }
                        }
                    }
                }
            }
        }

        Text {
            Layout.fillWidth: true
            visible: root.showAgenda && root.agendaEvents.length > 0 && !root.dense
            text: qsTr("Upcoming events")
            font.family: Tokens.fontFamily
            font.pixelSize: Tokens.textBody
            font.weight: Font.DemiBold
            color: Tokens.text_primary
        }

        Text {
            Layout.fillWidth: true
            visible: root.showAgenda && (root.agendaStatus !== "ok" || root.agendaEvents.length === 0)
            text: root.agendaStatus === "loading" ? qsTr("Loading calendar…")
                : root.agendaStale ? qsTr("Calendar refresh failed; events may be outdated.")
                : root.agendaStatus === "timeout" ? qsTr("Calendar refresh timed out.")
                : root.agendaStatus === "ok" ? qsTr("No upcoming events")
                : root.agendaStatus === "missing" ? qsTr("No calendar configured")
                : root.agendaStatus === "unsupported" ? qsTr("Calendar contains unsupported recurring changes.")
                : qsTr("Calendar events unavailable.")
            wrapMode: Text.Wrap
            font.family: Tokens.fontFamily
            font.pixelSize: Tokens.textSmall
            color: Tokens.text_secondary
            textFormat: Text.PlainText
        }

        Repeater {
            model: root.showAgenda ? root.agendaEvents : []
            delegate: Text {
                required property var modelData
                readonly property string eventDate: modelData.allDay
                    ? Qt.formatDate(new Date(modelData.date + "T12:00:00"), "d MMM")
                    : Qt.formatDateTime(new Date(modelData.date), "d MMM · hh:mm")
                Layout.fillWidth: true
                text: eventDate + "  " + (modelData.title || qsTr("Untitled event"))
                Accessible.name: modelData.allDay ? qsTr("%1, all day").arg(text) : text
                elide: Text.ElideRight
                font.family: Tokens.fontFamily
                font.pixelSize: 11
                color: Tokens.text_primary
                textFormat: Text.PlainText
            }
        }
    }
}
