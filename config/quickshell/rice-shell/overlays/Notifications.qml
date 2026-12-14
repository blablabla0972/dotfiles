pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import Quickshell.Wayland
import Quickshell.Services.Notifications
import "../services"
import "../launcher/LaunchCommand.js" as LaunchCommand

Item {
    id: root

    property var liveNotifications: ({})
    signal notificationReceived(int notificationId, string summary, string body,
                                string appName, string appIcon, string actionsJson)
    signal notificationRetired(int notificationId)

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
            invokedActions: ({})
        };
    }

    function unregisterNotification(notificationId: int): void {
        if (!liveNotifications[notificationId]) return;
        delete liveNotifications[notificationId];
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

    function publishNotification(notif): void {
        DesktopControls.lastSummary = notif.summary || "Notification";
        DesktopControls.lastBody = notif.body || "";
        DesktopControls.recordNotification(notif.id, DesktopControls.lastSummary,
            DesktopControls.lastBody, notif.appName || "", notif.appIcon || "",
            notif.lastGeneration, root.actionMetadata(notif), notif.desktopEntry);
        if (!notif.lastGeneration && DesktopControls.allowsNotification(notif.urgency === NotificationUrgency.Critical))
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

            function restartTimer(): void {
                timer.stop();
                if (disposed || !notification || notification.expireTimeout === 0)
                    return;
                timer.interval = notification.expireTimeout < 0 ? 5000 : notification.expireTimeout;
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
                restartTimer();
                root.publishNotification(notification);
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
                restartTimer();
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
            root.publishNotification(notif);
        }
    }
}
