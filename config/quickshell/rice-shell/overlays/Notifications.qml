pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import Quickshell.Services.Notifications
import "../services"
import "../services/ActivityState.js" as ActivityState
import "../launcher/LaunchCommand.js" as LaunchCommand

Item {
    id: root

    property var liveNotifications: ({})
    signal notificationReceived(int notificationId, string summary, string body,
                                string appName, string appIcon, string actionsJson)
    signal notificationRetired(int notificationId)

    property QtObject expiryState: QtObject { property string deadlinesJson: "{}" }

    FileView {
        id: bootClock
        path: "/proc/uptime"
        preload: false
        printErrors: false
        blockAllReads: true
    }

    function bootTime(): double {
        bootClock.reload();
        return ActivityState.bootTime(bootClock.text());
    }

    function deadlineFor(notificationId: int, duration: real, keep: bool): double {
        const deadlines = JSON.parse(expiryState.deadlinesJson);
        if (keep && deadlines[notificationId] !== undefined) return deadlines[notificationId];
        const now = duration > 0 ? bootTime() : -1;
        if (now >= 0) deadlines[notificationId] = now + duration;
        else delete deadlines[notificationId];
        expiryState.deadlinesJson = JSON.stringify(deadlines);
        return deadlines[notificationId] ?? -1;
    }

    function actionMetadata(notification): var {
        var result = [];
        var actions = notification.actions || [];
        for (var i = 0; i < actions.length; i++) {
            var action = actions[i];
            if (!action || !action.identifier || !action.text) continue;
            result.push({
                id: action.identifier,
                text: action.text,
                isDefault: action.identifier === "default"
            });
        }
        return result;
    }

    function registerNotification(notification): void {
        liveNotifications[notification.id] = {
            notification: notification,
            invokedActions: Object.create(null)
        };
    }

    function unregisterNotification(notificationId: int): void {
        if (!liveNotifications[notificationId]) return;
        delete liveNotifications[notificationId];
        deadlineFor(notificationId, 0, false);
        DesktopControls.deactivateNotification(notificationId);
        root.notificationRetired(notificationId);
    }

    function invokeNotificationAction(notificationId: int, actionId: string): bool {
        var live = liveNotifications[notificationId];
        if (!live || !live.notification || !live.notification.tracked) return false;
        if (live.invokedActions[actionId]) return true;
        var actions = live.notification.actions || [];
        for (var i = 0; i < actions.length; i++) {
            var action = actions[i];
            if (!action || action.identifier !== actionId) continue;
            live.invokedActions[actionId] = true;
            action.invoke();
            return true;
        }
        return false;
    }

    function activateNotification(notificationId: int): void {
        const invokedDefault = invokeNotificationAction(notificationId, "default");

        const entry = DesktopControls.notificationHistory.find(item => item.id === notificationId);
        if (!entry) return;
        const desktopId = (entry.desktopEntry || "").trim().replace(/\.desktop$/i, "");
        const appName = (entry.appName || "").trim().toLowerCase();
        if (!desktopId && !appName) return;
        const apps = DesktopEntries.applications.values;
        const app = DesktopEntries.byId(desktopId)
            ?? apps.find(item => item.id.toLowerCase() === desktopId.toLowerCase())
            ?? apps.find(item => appName && (item.id.toLowerCase() === appName
                || item.name.toLowerCase() === appName || item.startupClass.toLowerCase() === appName));
        const appIds = app ? [app.id.toLowerCase(), app.startupClass.toLowerCase()]
            : [desktopId.toLowerCase(), appName];
        const window = ToplevelManager.toplevels.values.find(item => item.appId && appIds.includes(item.appId.toLowerCase()));
        if (window) {
            window.activate();
        } else if (app && !invokedDefault) {
            const context = LaunchCommand.launchContext(app, Quickshell.env("TERMINAL"), Quickshell.env("HOME"));
            if (context) Quickshell.execDetached(context);
            else app.execute();
        }
    }

    Connections {
        target: DesktopControls
        function onNotificationActionRequested(notificationId, actionId) {
            if (actionId === "default") root.activateNotification(notificationId);
            else root.invokeNotificationAction(notificationId, actionId);
        }
        function onNotificationActivationRequested(notificationId) {
            root.activateNotification(notificationId);
        }
        function onNotificationDismissRequested(notificationId) {
            var live = root.liveNotifications[notificationId];
            if (live && live.notification && live.notification.tracked)
                live.notification.dismiss();
        }
    }

    function publishNotification(notif, restored: bool): void {
        DesktopControls.lastSummary = notif.summary || "Notification";
        DesktopControls.lastBody = notif.body || "";
        DesktopControls.recordNotification(notif.id, DesktopControls.lastSummary,
            DesktopControls.lastBody, notif.appName || "", notif.appIcon || "",
            restored, root.actionMetadata(notif), notif.desktopEntry);
        if (!restored && DesktopControls.allowsNotification(notif.urgency === NotificationUrgency.Critical))
            root.notificationReceived(notif.id, DesktopControls.lastSummary,
                DesktopControls.lastBody, notif.appName || "", notif.appIcon || "",
                JSON.stringify(root.actionMetadata(notif)));
    }

    Component {
        id: expirationTimer

        Item {
            id: expiration
            required property var notification
            property int notificationId: -1
            property bool disposed: false
            property bool updateQueued: false
            readonly property var actionData: notification ? root.actionMetadata(notification) : []
            onActionDataChanged: {
                const live = root.liveNotifications[notificationId];
                if (!live) return;
                live.invokedActions = Object.create(null);
                scheduleUpdate();
            }

            function restartTimer(keepDeadline: bool): void {
                timer.stop();
                if (disposed || !notification) return;
                const duration = notification.expireTimeout < 0 ? 5000 : notification.expireTimeout;
                const deadline = root.deadlineFor(notification.id, duration, keepDeadline);
                if (!duration) return;
                const now = keepDeadline ? root.bootTime() : -1;
                timer.interval = deadline >= 0 && now >= 0 ? Math.max(0, deadline - now) : duration;
                timer.start();
            }

            function scheduleUpdate(): void {
                if (updateQueued) return;
                updateQueued = true;
                updateTimer.restart();
            }

            function publishUpdate(): void {
                updateQueued = false;
                if (disposed || !notification) return;
                restartTimer(false);
                root.publishNotification(notification, false);
            }

            function dispose() {
                if (disposed)
                    return;
                disposed = true;
                timer.stop();
                updateTimer.stop();
                if (notificationId >= 0)
                    root.unregisterNotification(notificationId);
                expiration.destroy();
            }

            Component.onCompleted: {
                notificationId = notification.id;
                if (notification.lastGeneration) Qt.callLater(() => expiration.restartTimer(true));
                else restartTimer(false);
            }

            Timer {
                id: timer
                // Quickshell 0.3.2 exposes the raw D-Bus timeout in milliseconds.
                repeat: false
                onTriggered: {
                    if (expiration.disposed)
                        return;
                    timer.stop();
                    if (expiration.notification && expiration.notification.tracked) {
                        root.unregisterNotification(expiration.notification.id);
                        expiration.notification.expire();
                    }
                    expiration.dispose();
                }
            }

            Timer {
                id: updateTimer
                interval: 0
                repeat: false
                onTriggered: expiration.publishUpdate()
            }

            Connections {
                target: expiration.notification
                function onClosed() {
                    expiration.dispose();
                }
                function onSummaryChanged() { expiration.scheduleUpdate(); }
                function onBodyChanged() { expiration.scheduleUpdate(); }
                function onAppNameChanged() { expiration.scheduleUpdate(); }
                function onAppIconChanged() { expiration.scheduleUpdate(); }
                function onExpireTimeoutChanged() { expiration.scheduleUpdate(); }
                function onUrgencyChanged() { expiration.scheduleUpdate(); }
            }
        }
    }

    NotificationServer {
        id: server
        keepOnReload: true
        bodySupported: true
        bodyMarkupSupported: false
        bodyImagesSupported: false
        bodyHyperlinksSupported: false
        actionIconsSupported: false
        inlineReplySupported: false
        actionsSupported: true

        onNotification: (notif) => {
            notif.tracked = true;
            root.registerNotification(notif);
            expirationTimer.createObject(root, { notification: notif });
            root.publishNotification(notif, notif.lastGeneration);
        }
    }
}
