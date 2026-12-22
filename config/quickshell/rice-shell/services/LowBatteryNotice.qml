pragma ComponentBehavior: Bound

import QtQuick
import QtCore
import Quickshell
import Quickshell.Services.UPower

Scope {
    id: root

    readonly property var battery: SystemTelemetry.battery
    enum BatteryCondition { Unavailable, PluggedIn, OnBattery, Low }

    readonly property int condition: batteryCondition(battery.ready && battery.isPresent && battery.isLaptopBattery,
        SystemTelemetry.usingBattery, battery.state, battery.percentage)
    property bool loaded: false

    Settings {
        id: retained
        location: "file://" + Quickshell.stateDir + "/battery-notice.ini"
        property bool warned: false

        Component.onCompleted: {
            root.loaded = true;
            root.updateNotice();
        }
    }

    onConditionChanged: Qt.callLater(updateNotice)
    readonly property real level: battery.percentage
    onLevelChanged: Qt.callLater(updateNotice)

    function batteryCondition(available: bool, onBattery: bool, state: int, percentage: real): int {
        if (!available)
            return LowBatteryNotice.Unavailable;
        if (!onBattery)
            return LowBatteryNotice.PluggedIn;
        // shortcut: fixed 20% shell warning, use UPower WarningLevel if system policy must set the threshold.
        return (state === UPowerDeviceState.Discharging || state === UPowerDeviceState.Empty)
            && percentage <= 0.20 ? LowBatteryNotice.Low : LowBatteryNotice.OnBattery;
    }

    function updateNotice(): void {
        if (!loaded)
            return;
        // A charge above 25% re-arms the 20% warning with 5% hysteresis.
        if (condition === LowBatteryNotice.PluggedIn
                || (condition === LowBatteryNotice.OnBattery && battery.percentage > 0.25)) {
            retained.warned = false;
        } else if (condition === LowBatteryNotice.Low && !retained.warned) {
            retained.warned = true;
            retained.sync();
            Quickshell.execDetached(["notify-send", "--app-name=Power", "--icon=battery-caution",
                "--urgency=critical", qsTr("Low battery"),
                qsTr("%1% remaining. Connect power.").arg(Math.round(battery.percentage * 100))]);
        }
    }
}
