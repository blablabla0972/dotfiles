pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import Quickshell.Services.Notifications
import "../services"
import "../services/ActivityState.js" as ActivityState
import "../services/NotificationPolicy.js" as Policy
import "../launcher/LaunchCommand.js" as LaunchCommand

Item {
    id: root
    property var desktopBackend: null
    readonly property bool inlineReplySupported: root.desktopBackend?.notifications === true
        || compatibility.item?.inlineReplySupported === true

    property var liveNotifications: ({})
    property int nextGeneration: 0
    property bool dashboardOpen: false
    property bool safeToPresent: false
    property var drafts: ({})
    property var pendingReplies: ({})
    property bool reconciling: false
    property var snapshotSeen: ({})
    property string daemonEpoch: ""
    property var editor: null
    property string replyStatus: ""
    readonly property bool replyOpen: dashboardOpen && (!!editor || Object.keys(drafts).length > 0)
    readonly property bool editorUsable: !!editor && safeToPresent
        && canReply(editor.id, editor.generation) && (drafts[editor.key] !== undefined || Object.keys(drafts).length < 10)
    readonly property string editorText: editor ? drafts[editor.key] ?? "" : ""

    onDashboardOpenChanged: if (!dashboardOpen) {
        drafts = {};
        suspendReply();
    }
    // A second private surface requests a fresh check even while drafts are watched.
    // Freeze editing during that check. A lock, failure or timeout revokes all drafts.
    function revokeDrafts(): void {
        drafts = {};
        if (editor) replyStatus = qsTr("Reply unavailable while the session is locked or its state is unknown.");
    }
    onSafeToPresentChanged: if (editorUsable) replyStatus = ""

    function canReply(notificationId: int, generation: int): bool {
        const live = liveNotifications[notificationId];
        return root.inlineReplySupported && !!live && live.generation === generation
            && live.delivery === live.notification["deliveryRevision"]
            && !live.replied && live.notification.tracked && live.notification.hasInlineReply;
    }

    function openReply(notificationId: int, generation: int): void {
        if (!dashboardOpen) return;
        const key = notificationId + ":" + generation;
        editor = { id: notificationId, generation, key };
        if (!canReply(notificationId, generation)) replyStatus = qsTr("This notification changed or is unavailable.");
        else if (drafts[key] === undefined && Object.keys(drafts).length >= 10)
            replyStatus = qsTr("You have 10 drafts. Cancel or send one to start another.");
        else replyStatus = "";
    }

    function suspendReply(): void {
        editor = null;
        replyStatus = "";
    }

    function saveDraft(text: string): void {
        if (!editorUsable || text.length > 4096) return;
        drafts = Object.assign({}, drafts, { [editor.key]: text });
    }

    function removeDraft(notificationId: int, generation: int): void {
        const key = notificationId + ":" + generation;
        if (drafts[key] === undefined) return;
        const remaining = Object.assign({}, drafts);
        delete remaining[key];
        drafts = remaining;
    }

    function cancelReply(): void {
        if (editor) removeDraft(editor.id, editor.generation);
        suspendReply();
    }

    function invalidateReply(notificationId: int, generation: int): void {
        const key = notificationId + ":" + generation;
        if (pendingReplies[key] !== undefined) {
            const remaining = Object.assign({}, pendingReplies);
            delete remaining[key];
            pendingReplies = remaining;
        }
        removeDraft(notificationId, generation);
        if (editor?.id === notificationId && editor.generation === generation)
            replyStatus = qsTr("This notification changed or is unavailable.");
    }

    function replyNotification(notificationId: int, generation: int, text: string): bool {
        if (!dashboardOpen || !safeToPresent || !Policy.validReply(text) || !canReply(notificationId, generation))
            return false;
        const live = liveNotifications[notificationId];
        const key = notificationId + ":" + generation;
        if (pendingReplies[key]) return false;
        const sent = live.notification.sendInlineReply(text);
        if (live.native) {
            if (sent !== true) return false;
            pendingReplies = Object.assign({}, pendingReplies, { [key]: true });
            return true;
        }
        live.replied = true;
        removeDraft(notificationId, generation);
        if (editor?.id === notificationId && editor.generation === generation) suspendReply();
        if (liveNotifications[notificationId] === live) publishNotification(live.notification, true);
        return true;
    }

    Connections {
        target: DesktopControls
        function onNotificationMutesChanged() {
            for (const [id, live] of Object.entries(root.liveNotifications))
                if (Policy.isMuted(DesktopControls.notificationMutes, live.notification))
                    root.notificationRetired(Number(id));
        }
    }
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
            if (!action || !action.identifier || action.identifier === "inline-reply" || !action.text) continue;
            result.push({
                id: action.identifier,
                text: action.text,
                isDefault: action.identifier === "default"
            });
        }
        return result;
    }

    function registerNotification(notification, native = false, replied = false): void {
        const previous = liveNotifications[notification.id];
        const same = native && previous?.native && previous.delivery === notification["deliveryRevision"];
        liveNotifications = Object.assign({}, liveNotifications, {
            [notification.id]: { notification, native,
                invokedActions: same ? previous.invokedActions : Object.create(null),
                generation: same ? previous.generation : ++nextGeneration,
                delivery: notification["deliveryRevision"], replied: replied || (same && previous.replied) }
        });
        if (native && reconciling) snapshotSeen[notification.id] = notification["deliveryRevision"];
    }

    function unregisterNotification(notificationId: int): void {
        const live = liveNotifications[notificationId];
        if (!live) return;
        const remaining = Object.assign({}, liveNotifications);
        delete remaining[notificationId];
        liveNotifications = remaining;
        invalidateReply(notificationId, live.generation);
        deadlineFor(notificationId, 0, false);
        DesktopControls.deactivateNotification(notificationId, live.generation);
        root.notificationRetired(notificationId);
    }

    function invokeNotificationAction(notificationId: int, actionId: string): bool {
        if (actionId === "inline-reply") return false;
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
        function onNotificationDismissRequested(notificationId, generation) {
            const live = root.liveNotifications[notificationId];
            if (live?.notification.tracked && live.generation === generation)
                live.notification.dismiss();
        }
        function onNotificationReplyRequested(notificationId, generation, text) {
            if (!root.replyNotification(notificationId, generation, text)
                    && root.editor?.id === notificationId && root.editor.generation === generation)
                root.replyStatus = qsTr("Reply unavailable.");
        }
    }

    function publishNotification(notif, restored: bool): void {
        DesktopControls.lastSummary = notif.summary || "Notification";
        DesktopControls.lastBody = notif.body || "";
        const generation = liveNotifications[notif.id].generation;
        const reply = canReply(notif.id, generation);
        const actions = root.actionMetadata(notif);
        DesktopControls.recordNotification(notif.id, DesktopControls.lastSummary,
            DesktopControls.lastBody, notif.appName || "", notif.appIcon || "",
            restored, actions, notif.desktopEntry, generation, reply);
        if (restored) return;
        if (!DesktopControls.allowsNotification(notif.urgency === NotificationUrgency.Critical)
                || Policy.isMuted(DesktopControls.notificationMutes, notif)) {
            root.notificationRetired(notif.id);
            return;
        }
        const bannerActions = reply ? actions.concat({ id: "inline-reply", text: qsTr("Reply"), isReply: true, generation })
            : actions;
        root.notificationReceived(notif.id, DesktopControls.lastSummary,
            DesktopControls.lastBody, notif.appName || "", notif.appIcon || "", JSON.stringify(bannerActions));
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
            onActionDataChanged: scheduleUpdate()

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
                const live = root.liveNotifications[notificationId];
                if (disposed || !live) return;
                if (root.inlineReplySupported && notification["deliveryRevision"] !== undefined) {
                    if (live.delivery === notification["deliveryRevision"]) return;
                } else if (updateQueued) return;
                updateQueued = true;
                root.invalidateReply(notificationId, live.generation);
                root.registerNotification(notification);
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
                ignoreUnknownSignals: true
                function onDeliveryRevisionChanged() { expiration.scheduleUpdate(); }
                function onClosed() {
                    expiration.dispose();
                }
                function onSummaryChanged() { expiration.scheduleUpdate(); }
                function onBodyChanged() { expiration.scheduleUpdate(); }
                function onAppNameChanged() { expiration.scheduleUpdate(); }
                function onAppIconChanged() { expiration.scheduleUpdate(); }
                function onExpireTimeoutChanged() { expiration.scheduleUpdate(); }
                function onUrgencyChanged() { expiration.scheduleUpdate(); }
                function onHintsChanged() { expiration.scheduleUpdate(); }
                function onImageChanged() { expiration.scheduleUpdate(); }
                function onDesktopEntryChanged() { expiration.scheduleUpdate(); }
                function onHasInlineReplyChanged() { expiration.scheduleUpdate(); }
                function onInlineReplyPlaceholderChanged() { expiration.scheduleUpdate(); }
            }
        }
    }

    Connections {
        target: root.desktopBackend
        ignoreUnknownSignals: true
        function onNotification(message): void {
            const notice = message.notification;
            if (!notice || !Array.isArray(notice.actions)) return;
            const previous = root.liveNotifications[notice.id];
            const sameDelivery = previous?.native && previous.delivery === notice["deliveryRevision"];
            if (previous && !sameDelivery) root.invalidateReply(notice.id, previous.generation);
            const send = (op, args) => root.desktopBackend.notificationAction(
                [op, String(notice.id), String(notice.deliveryRevision), String(root.liveNotifications[notice.id]?.generation ?? 0)].concat(args));
            notice.tracked = true;
            notice.dismiss = () => send("dismiss", []);
            notice.sendInlineReply = value => send("reply", [value]);
            notice.actions = notice.actions.map(action => ({
                identifier: action.identifier,
                text: action.text,
                invoke: () => send("action", [action.identifier])
            }));
            root.registerNotification(notice, true, message.replied === true);
            const live = root.liveNotifications[notice.id];
            if (live.replied) {
                root.removeDraft(notice.id, live.generation);
                if (root.editor?.id === notice.id && root.editor.generation === live.generation)
                    root.suspendReply();
            }
            root.publishNotification(notice, message.restored === true);
        }

        function onNotificationSnapshot(message): void {
            const epoch = String(message.epoch || "");
            if (message.phase === "begin") {
                const changed = root.daemonEpoch && root.daemonEpoch !== epoch;
                if (changed) {
                    for (const [id, live] of Object.entries(root.liveNotifications))
                        if (live.native) root.unregisterNotification(Number(id));
                }
                // An ACK can be lost with the transport. Snapshot state decides whether to
                // keep the draft and whether the operation was already applied.
                root.daemonEpoch = epoch;
                root.reconciling = true;
                root.snapshotSeen = {};
            } else if (message.phase === "end" && root.reconciling && root.daemonEpoch === epoch) {
                root.reconciling = false;
                for (const [id, live] of Object.entries(root.liveNotifications))
                    if (live.native && root.snapshotSeen[id] !== live.delivery) root.unregisterNotification(Number(id));
                root.pendingReplies = {};
                root.snapshotSeen = {};
            }
        }

        function onNotificationClosed(notificationId: int): void {
            root.unregisterNotification(notificationId);
        }

        function onNotificationResult(message): void {
            const id = Number(message.id);
            const live = root.liveNotifications[id];
            const generation = Number(message.generation);
            const key = id + ":" + generation;
            if (!live || live.generation !== generation || live.delivery !== message.deliveryRevision
                    || message.operation !== "reply" || root.pendingReplies[key] === undefined) return;
            const pending = Object.assign({}, root.pendingReplies);
            delete pending[key];
            root.pendingReplies = pending;
            if (message.ok !== true) {
                // Keep the draft, but allow a retry after the backend rejects delivery.
                root.replyStatus = qsTr("Reply delivery failed. Try again.");
                return;
            }
            live.replied = true;
            root.removeDraft(id, generation);
            if (root.editor?.id === id && root.editor.generation === generation) root.suspendReply();
            if (root.liveNotifications[id] === live) root.publishNotification(live.notification, true);
        }

    }

    Loader {
        id: compatibility
        active: root.desktopBackend?.fallbackNotifications ?? true
        sourceComponent: NotificationServer {
            id: server
            keepOnReload: true
            bodySupported: true
            bodyMarkupSupported: false
            bodyImagesSupported: false
            bodyHyperlinksSupported: false
            actionIconsSupported: false
            // Vanilla 0.3.2 cannot distinguish two identical deliveries to the same object.
            inlineReplySupported: server["notificationRevisions"] === true
            actionsSupported: true

            onNotification: (notif) => {
                notif.tracked = true;
                root.registerNotification(notif);
                expirationTimer.createObject(root, { notification: notif });
                root.publishNotification(notif, notif.lastGeneration);
            }
        }
    }
}
