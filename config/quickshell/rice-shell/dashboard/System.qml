pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import "../services"
import "material"
import "../island" as Island

Item {
    id: root

    implicitWidth: 724
    implicitHeight: width < 700 ? 770 : 444

    Component.onCompleted: SystemTelemetry.processViews++;
    Component.onDestruction: SystemTelemetry.processViews--;

    readonly property var sample: SystemTelemetry.sample
    readonly property var history: SystemTelemetry.history
    readonly property bool memoryChart: SystemTelemetry.memoryChart
    readonly property var chartValues: history.map(point => memoryChart ? point.ram : point.cpu)
    readonly property var validValues: chartValues.filter(value => value !== null)
    readonly property var chartCurrent: memoryChart ? ramPct : cpuPct
    readonly property string chartSummary: validValues.length === 0 ? qsTr("Waiting for samples")
        : qsTr("Avg %1%  ·  Peak %2%  ·  Now %3")
            .arg(Math.round(validValues.reduce((sum, value) => sum + value, 0) / validValues.length))
            .arg(Math.round(Math.max(...validValues)))
            .arg(chartCurrent === null ? "—" : Math.round(chartCurrent) + "%")
    readonly property bool sampleHealthy: SystemTelemetry.sampleHealthy
    readonly property bool hasSample: sample && typeof sample === "object" && Object.keys(sample).length > 0
    readonly property var cpuPct: SystemTelemetry.validPercent(sample.cpu_pct) ? sample.cpu_pct : null
    readonly property var ramPct: SystemTelemetry.validPercent(sample.ram_pct) ? sample.ram_pct : null
    readonly property var diskPct: SystemTelemetry.validPercent(sample.disk_pct) ? sample.disk_pct : null
    readonly property color cpuColor: cpuPct === null ? Tokens.text_secondary
        : cpuPct >= 85 ? Tokens.danger : Tokens.accent
    readonly property color cardColor: Qt.rgba(Tokens.surface_high.r, Tokens.surface_high.g, Tokens.surface_high.b, 0.75)
    readonly property string cpuModel: (sample.cpu_model || "Processor").replace(/\(R\)|\(TM\)/g, "").replace(/ @ .+$/, "")

    function displayText(value): string {
        return value === undefined || value === null || String(value).length === 0 ? "—" : String(value);
    }

    ColumnLayout {
        anchors.fill: parent
        spacing: 10

        Rectangle {
            Layout.fillWidth: true
            Layout.preferredHeight: 52
            radius: 12
            color: root.cardColor
            border.color: Qt.rgba(Tokens.outline.r, Tokens.outline.g, Tokens.outline.b, 0.35)
            border.width: 1

            RowLayout {
                anchors.fill: parent
                anchors.leftMargin: 12
                anchors.rightMargin: 14
                spacing: 10

                Rectangle {
                    Layout.preferredWidth: 30
                    Layout.preferredHeight: 30
                    radius: 9
                    color: Qt.rgba(Tokens.accent.r, Tokens.accent.g, Tokens.accent.b, 0.16)
                    Text {
                        anchors.centerIn: parent
                        text: "󰣇"
                        font.pixelSize: 16
                        color: Tokens.accent
                    }
                }

                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: 1

                    Text {
                        text: root.sample.os_name || qsTr("System")
                        Layout.fillWidth: true
                        elide: Text.ElideRight
                        font.pixelSize: 13
                        font.weight: Font.DemiBold
                        color: Tokens.text_primary
                    }
                    Text {
                        Layout.fillWidth: true
                        text: root.cpuModel + (root.sample.cpu_threads
                            ? qsTr(" · %1 threads").arg(root.sample.cpu_threads) : "")
                        font.pixelSize: 10
                        color: Tokens.text_secondary
                        elide: Text.ElideRight
                    }
                }

                Rectangle {
                    width: 7
                    height: 7
                    radius: 3.5
                    color: root.sampleHealthy ? Tokens.accent : Tokens.text_secondary
                }
                Text {
                    text: root.sampleHealthy ? qsTr("Live · 5s")
                        : root.hasSample ? qsTr("Stale · last sample") : qsTr("Waiting for data")
                    font.pixelSize: 10
                    color: root.sampleHealthy ? Tokens.accent : Tokens.text_secondary
                }
            }
        }

        GridLayout {
            id: metricsGrid
            Layout.fillWidth: true
            Layout.preferredHeight: root.width < 700 ? 322 : 118
            Layout.maximumHeight: Layout.preferredHeight
            columns: root.width < 700 ? 1 : 3
            rowSpacing: 8
            columnSpacing: 8

            Repeater {
                model: 3

                delegate: Rectangle {
                    id: card
                    required property int index

                    readonly property bool processor: index === 0
                    readonly property bool memory: index === 1
                    readonly property string metricName: processor ? "Processor"
                        : memory ? "Memory" : "Root storage"
                    readonly property string metricIcon: processor ? "󰍛"
                        : memory ? "󰘚" : "󰋊"
                    readonly property var percent: processor ? root.cpuPct
                        : memory ? root.ramPct : root.diskPct
                    readonly property color valueColor: percent === null ? Tokens.text_secondary
                        : percent >= (processor ? 85 : 90) ? Tokens.danger : Tokens.accent
                    readonly property string amountText: {
                        if (processor) return "1 min load · " + root.displayText(root.sample.load_1m);
                        const used = memory ? root.sample.ram_used : root.sample.disk_used;
                        const total = memory ? root.sample.ram_total : root.sample.disk_total;
                        const compactUsed = used ? String(used).split(" ")[0] : "—";
                        return compactUsed + " / " + root.displayText(total);
                    }
                    readonly property string detailLeft: {
                        if (processor) return root.displayText(root.sample.cpu_threads) + " threads";
                        const value = memory ? root.sample.ram_available : root.sample.disk_free;
                        return (memory ? "Available · " : "Free · ") + root.displayText(value);
                    }
                    readonly property string detailRight: processor ? "CPU"
                        : memory ? "RAM" : root.displayText(root.sample.filesystem) + " · /"

                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    Layout.minimumWidth: 0
                    Layout.minimumHeight: root.width < 700 ? 102 : 110
                    radius: 12
                    color: root.cardColor
                    border.color: (root.memoryChart ? memory : processor) ? Qt.alpha(Tokens.accent, 0.65)
                        : Qt.alpha(Tokens.outline, 0.35)
                    border.width: 1

                    ColumnLayout {
                        anchors.fill: parent
                        anchors.margins: root.width < 700 ? 10 : 12
                        spacing: 4

                        RowLayout {
                            Layout.fillWidth: true
                            spacing: 7
                            Text {
                                text: card.metricIcon
                                font.pixelSize: 15
                                color: Tokens.accent
                            }
                            Text {
                                text: card.metricName
                                font.pixelSize: 12
                                font.weight: Font.DemiBold
                                color: Tokens.text_primary
                            }
                            Item { Layout.fillWidth: true }
                        }

                        RowLayout {
                            Layout.fillWidth: true
                            Layout.fillHeight: true
                            spacing: 5

                            ColumnLayout {
                                Layout.fillWidth: true
                                spacing: 0

                                RowLayout {
                                    spacing: 2
                                    Text {
                                        text: card.percent === null ? "—" : Math.round(card.percent)
                                        font.pixelSize: root.width < 700 ? 28 : 31
                                        font.weight: Font.DemiBold
                                        font.features: { "tnum": 1 }
                                        color: card.percent !== null && card.valueColor === Tokens.danger ? Tokens.danger : Tokens.text_primary
                                    }
                                    Text {
                                        text: card.percent === null ? "" : "%"
                                        font.pixelSize: 15
                                        color: card.valueColor
                                        Layout.alignment: Qt.AlignBottom
                                        Layout.bottomMargin: 4
                                    }
                                }

                                Text {
                                    Layout.fillWidth: true
                                    text: card.amountText
                                    font.pixelSize: 9
                                    color: Tokens.text_secondary
                                    elide: Text.ElideRight
                                }
                            }

                            Canvas {
                                id: metricGauge
                                Layout.preferredWidth: 40
                                Layout.preferredHeight: 40
                                property real metricValue: card.percent === null ? -1 : card.percent
                                property color activeColor: card.valueColor
                                property color trackColor: Qt.rgba(Tokens.outline.r, Tokens.outline.g, Tokens.outline.b, 0.55)

                                onMetricValueChanged: requestPaint()
                                onActiveColorChanged: requestPaint()
                                onTrackColorChanged: requestPaint()
                                onWidthChanged: requestPaint()
                                onHeightChanged: requestPaint()

                                onPaint: {
                                    const ctx = getContext("2d");
                                    ctx.clearRect(0, 0, width, height);
                                    const center = Math.min(width, height) / 2;
                                    const radius = center - 3;
                                    const start = Math.PI * 0.75;
                                    const sweep = Math.PI * 1.5;
                                    ctx.lineWidth = 3;
                                    ctx.lineCap = "round";
                                    ctx.beginPath();
                                    ctx.strokeStyle = trackColor;
                                    ctx.arc(center, center, radius, start, start + sweep);
                                    ctx.stroke();
                                    if (metricValue < 0) return;
                                    ctx.beginPath();
                                    ctx.strokeStyle = activeColor;
                                    ctx.arc(center, center, radius, start,
                                            start + sweep * Math.max(0, Math.min(100, metricValue)) / 100);
                                    ctx.stroke();
                                }
                            }
                        }

                        Rectangle {
                            Layout.fillWidth: true
                            implicitHeight: 1
                            color: Qt.alpha(Tokens.outline, 0.32)
                        }

                        RowLayout {
                            Layout.fillWidth: true
                            spacing: 4
                            Text {
                                Layout.fillWidth: true
                                text: card.detailLeft
                                font.pixelSize: 9
                                color: Tokens.text_secondary
                                elide: Text.ElideRight
                            }
                            Text {
                                text: card.detailRight
                                font.pixelSize: 9
                                color: Tokens.text_secondary
                                elide: Text.ElideRight
                            }
                        }
                    }
                }
            }
        }

        Rectangle {
            Layout.fillWidth: true
            Layout.fillHeight: true
            Layout.preferredHeight: 134
            Layout.minimumHeight: 124
            radius: 12
            color: root.cardColor
            border.color: Qt.rgba(Tokens.outline.r, Tokens.outline.g, Tokens.outline.b, 0.35)
            border.width: 1

            ColumnLayout {
                anchors.fill: parent
                anchors.margins: 11
                spacing: 5

                RowLayout {
                    Layout.fillWidth: true
                    spacing: 8

                    Rectangle {
                        implicitWidth: chartTabs.implicitWidth + 4
                        implicitHeight: chartTabs.implicitHeight + 4
                        radius: 8
                        color: Tokens.surface_low

                        Row {
                            id: chartTabs
                            anchors.centerIn: parent

                            Island.IslandButton {
                                themeColors: Tokens
                                text: qsTr("CPU")
                                implicitHeight: 26
                                horizontalPadding: 9
                                font.pixelSize: 11
                                prominent: !root.memoryChart
                                Accessible.role: Accessible.PageTab
                                Accessible.selected: prominent
                                onClicked: SystemTelemetry.memoryChart = false
                            }

                            Island.IslandButton {
                                themeColors: Tokens
                                text: qsTr("Memory")
                                implicitHeight: 26
                                horizontalPadding: 9
                                font.pixelSize: 11
                                prominent: root.memoryChart
                                Accessible.role: Accessible.PageTab
                                Accessible.selected: prominent
                                onClicked: SystemTelemetry.memoryChart = true
                            }
                        }
                    }

                    Text {
                        Layout.fillWidth: true
                        visible: root.width >= 450
                        text: qsTr("History · %1/30 samples").arg(root.history.length)
                        font.pixelSize: 11
                        color: Tokens.text_secondary
                        elide: Text.ElideRight
                    }
                    Item { Layout.fillWidth: true; visible: root.width < 450 }
                    Text {
                        visible: root.width >= 350
                        text: root.chartSummary
                        font.pixelSize: 10
                        font.features: { "tnum": 1 }
                        color: Tokens.text_secondary
                    }
                }

                RowLayout {
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    spacing: 7

                    Canvas {
                        id: historyGraph
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        property color graphColor: root.memoryChart ? Tokens.accent : root.cpuColor
                        property var values: root.chartValues
                        onValuesChanged: requestPaint()
                        property color gridColor: Qt.rgba(Tokens.outline.r, Tokens.outline.g, Tokens.outline.b, 0.5)
                        onGraphColorChanged: requestPaint()
                        onGridColorChanged: requestPaint()
                        onWidthChanged: requestPaint()
                        onHeightChanged: requestPaint()

                        onPaint: {
                            const ctx = getContext("2d");
                            ctx.clearRect(0, 0, width, height);
                            const pad = 4;
                            const w = Math.max(1, width - 2 * pad);
                            const h = Math.max(1, height - 2 * pad);
                            ctx.strokeStyle = gridColor;
                            ctx.lineWidth = 1;
                            ctx.beginPath();
                            for (let i = 0; i < 3; i++) {
                                const y = pad + h * i / 2;
                                ctx.moveTo(pad, y);
                                ctx.lineTo(pad + w, y);
                            }
                            ctx.stroke();

                            if (!values.length) return;
                            const dx = w / 29;
                            const start = pad + w - dx * (values.length - 1);
                            const yAt = value => pad + h * (1 - value / 100);
                            ctx.strokeStyle = graphColor;
                            ctx.lineWidth = 1.6;
                            ctx.lineJoin = "round";
                            ctx.lineCap = "round";
                            ctx.beginPath();
                            let segmentOpen = false;
                            for (let i = 0; i < values.length; i++) {
                                if (!SystemTelemetry.validPercent(values[i])) {
                                    segmentOpen = false;
                                    continue;
                                }
                                const x = start + i * dx;
                                const y = yAt(values[i]);
                                if (segmentOpen) ctx.lineTo(x, y);
                                else ctx.moveTo(x, y);
                                segmentOpen = true;
                            }
                            ctx.stroke();

                            const latest = values[values.length - 1];
                            if (SystemTelemetry.validPercent(latest)) {
                                ctx.fillStyle = graphColor;
                                ctx.beginPath();
                                ctx.arc(pad + w, yAt(latest), 4, 0, Math.PI * 2);
                                ctx.globalAlpha = 0.35;
                                ctx.fill();
                                ctx.globalAlpha = 1;
                                ctx.beginPath();
                                ctx.arc(pad + w, yAt(latest), 2.5, 0, Math.PI * 2);
                                ctx.fill();
                            }
                        }
                    }

                    ColumnLayout {
                        Layout.fillHeight: true
                        spacing: 0
                        Text { text: "100"; font.pixelSize: 10; color: Tokens.text_secondary }
                        Item { Layout.fillHeight: true }
                        Text { text: "50"; font.pixelSize: 10; color: Tokens.text_secondary }
                        Item { Layout.fillHeight: true }
                        Text { text: "0"; font.pixelSize: 10; color: Tokens.text_secondary }
                    }
                }
            }
        }

        GridLayout {
            Layout.fillWidth: true
            columns: root.width < 700 ? 1 : 2
            rowSpacing: 10
            columnSpacing: 10

            Rectangle {
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                Layout.preferredWidth: root.width * 0.45
                Layout.preferredHeight: 110
                radius: 12
                color: root.cardColor
                border.color: Qt.alpha(Tokens.outline, 0.35)

                ColumnLayout {
                    anchors.fill: parent
                    anchors.margins: 11
                    spacing: 6

                    Text {
                        text: qsTr("Host & session")
                        font.pixelSize: 12
                        font.weight: Font.DemiBold
                        color: Tokens.text_primary
                    }

                    GridLayout {
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        columns: 2
                        rowSpacing: 3
                        columnSpacing: 8

                        Repeater {
                            model: [
                                { label: qsTr("Uptime"), value: root.sample.uptime },
                                { label: qsTr("Kernel"), value: root.sample.kernel },
                                { label: qsTr("Desktop"), value: root.sample.desktop },
                                { label: qsTr("Hostname"), value: root.sample.hostname }
                            ]

                            delegate: ColumnLayout {
                                required property var modelData
                                Layout.fillWidth: true
                                Layout.minimumWidth: 0
                                spacing: 1

                                Text {
                                    text: modelData.label
                                    font.pixelSize: 10
                                    color: Tokens.text_secondary
                                }
                                Text {
                                    Layout.fillWidth: true
                                    text: root.displayText(modelData.value)
                                    textFormat: Text.PlainText
                                    font.pixelSize: 11
                                    font.weight: Font.DemiBold
                                    color: Tokens.text_primary
                                    elide: Text.ElideRight
                                }
                            }
                        }
                    }
                }
            }

            Rectangle {
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                Layout.preferredWidth: root.width * 0.55
                Layout.preferredHeight: 110
                radius: 12
                color: root.cardColor
                border.color: Qt.alpha(Tokens.outline, 0.35)

                ColumnLayout {
                    anchors.fill: parent
                    anchors.margins: 11
                    spacing: 4

                    RowLayout {
                        Layout.fillWidth: true
                        Text {
                            Layout.fillWidth: true
                            text: qsTr("Top processes")
                            font.pixelSize: 12
                            font.weight: Font.DemiBold
                            color: Tokens.text_primary
                        }
                        Text {
                            text: qsTr("Avg CPU · RAM")
                            font.pixelSize: 10
                            color: Tokens.text_secondary
                        }
                    }

                    Repeater {
                        model: SystemTelemetry.processes

                        delegate: RowLayout {
                            required property var modelData
                            Layout.fillWidth: true
                            Layout.fillHeight: true
                            spacing: 8

                            Text {
                                Layout.fillWidth: true
                                text: qsTr("%1  ·  PID %2").arg(modelData.name).arg(modelData.pid)
                                textFormat: Text.PlainText
                                font.pixelSize: 11
                                color: Tokens.text_primary
                                elide: Text.ElideRight
                            }
                            Text {
                                text: modelData.cpu.toFixed(1) + "%"
                                font.pixelSize: 10
                                font.features: { "tnum": 1 }
                                color: Tokens.accent
                            }
                            Text {
                                Layout.preferredWidth: 66
                                horizontalAlignment: Text.AlignRight
                                text: qsTr("%1 MiB").arg(modelData.mib)
                                font.pixelSize: 10
                                font.features: { "tnum": 1 }
                                color: Tokens.text_secondary
                            }
                        }
                    }
                    Text {
                        Layout.fillHeight: true
                        verticalAlignment: Text.AlignVCenter
                        visible: SystemTelemetry.processes.length === 0
                        text: root.hasSample ? qsTr("Process data unavailable") : qsTr("Waiting for data")
                        font.pixelSize: 11
                        color: Tokens.text_secondary
                    }
                }
            }
        }
    }
}
