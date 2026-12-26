"""Exercise the real Notifications.qml handlers in an isolated Qt QML engine."""

import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest


SOURCE = Path(__file__).resolve().parents[1] / "config/quickshell/rice-shell/overlays/Notifications.qml"


def _write_harness(directory):
    source = SOURCE.read_text()
    for dependency in (
        "import Quickshell.Wayland\n",
        "import Quickshell.Services.Notifications\n",
        'import "../services"\n',
    ):
        assert dependency in source, f"Unexpected notification import: {dependency}"
        source = source.replace(dependency, "", 1)

    assert source.count("NotificationServer {") == 1
    assert source.count("expiration.destroy();") == 1
    source = source.replace("NotificationServer {", "MockNotificationServer {", 1)
    source = source.replace("DesktopControls.", "root.mockControls.")
    source = source.replace("NotificationUrgency.Critical", "2")
    source = source.replace("target: DesktopControls", "target: root.mockControls")
    # Observe the actual destruction call, including reentrancy via onClosed.
    source = source.replace("expiration.destroy();", "root.destroyCalls++; expiration.destroy();")
    source = source.replace(
        "    signal notificationReceived(",
        """    property int destroyCalls: 0
    property var mockControls: controls
    property var notificationServer: compatibility.item
    function inject(notification) { notificationServer.deliver(notification); }
    QtObject {
        id: controls
        property string lastSummary: ""
        property string lastBody: ""
        property bool doNotDisturb: false
        function allowsNotification(critical) { return !doNotDisturb; }
        property var notificationHistory: []
        property var notificationMutes: ({})
        signal notificationActionRequested(int notificationId, string actionId)
        signal notificationActivationRequested(int notificationId)
        signal notificationDismissRequested(int notificationId, int generation)
        signal notificationReplyRequested(int notificationId, int generation, string text)
        function deactivateNotification(id) {}
        function recordNotification(id, summary, body, appName, appIcon, lastGeneration, actions, desktopEntry, generation, hasInlineReply) {
            notificationHistory = [{ id: id, summary: summary, body: body, appName: appName }].concat(notificationHistory);
        }
    }

    signal notificationReceived(""",
        1,
    )
    source = source.replace('import "../launcher/LaunchCommand.js"', 'import "./LaunchCommand.js"')
    source = source.replace('import "../services/ActivityState.js"', 'import "./ActivityState.js"')
    shutil.copyfile(SOURCE.parent.parent / "launcher/LaunchCommand.js", directory / "LaunchCommand.js")
    shutil.copyfile(SOURCE.parent.parent / "services/ActivityState.js", directory / "ActivityState.js")
    source = source.replace('import "../services/NotificationPolicy.js"', 'import "./NotificationPolicy.js"')
    shutil.copyfile(SOURCE.parent.parent / "services/NotificationPolicy.js", directory / "NotificationPolicy.js")
    (directory / "Instrumented.qml").write_text(source)
    (directory / "MockState.js").write_text(".pragma library\nvar lastNotification = null;\n")
    (directory / "MockBackend.qml").write_text(
        """import QtQuick
QtObject {
    property bool notifications: true
    property bool fallbackNotifications: false
    property bool sendOk: true
    signal notification(var message)
    signal notificationClosed(int notificationId)
    signal notificationResult(var message)
    signal notificationSnapshot(var message)
    property var sent
    function notificationAction(args) { sent = args; return sendOk; }
}
"""
    )
    (directory / "MockNotificationServer.qml").write_text(
        """import QtQuick
import "MockState.js" as State
QtObject {
    signal notification(var notification)
    property bool keepOnReload: true
    property bool bodySupported: false
    property bool bodyMarkupSupported: false
    property bool bodyImagesSupported: false
    property bool bodyHyperlinksSupported: false
    property bool actionIconsSupported: false
    property bool inlineReplySupported: false
    property bool actionsSupported: false
    function deliver(n) { State.lastNotification = n; notification(n); }
    Component.onCompleted: {
        if (keepOnReload && State.lastNotification)
            Qt.callLater(() => {
                State.lastNotification.lastGeneration = true;
                notification(State.lastNotification);
            });
    }
}
"""
    )
    (directory / "FakeNotification.qml").write_text(
        """import QtQuick
QtObject {
    signal closed()
    property bool tracked: false
    property bool lastGeneration: false
    property int urgency: 1
    property int id: 1
    property real expireTimeout: 1000
    property string summary: "Summary"
    property string body: "Body"
    property string appName: "App"
    property string appIcon: "icon"
    property string desktopEntry: ""
    property bool hasInlineReply: true
    property string inlineReplyPlaceholder: ""
    property string image: ""
    property var hints: ({})
    property int replies: 0
    function sendInlineReply(text) { replies++; }
    property var actions: []
    property int expireCalls: 0
    function expire() { expireCalls++; tracked = false; closed(); }
    function close() { tracked = false; closed(); }
}
"""
    )


@unittest.skipUnless(shutil.which("quickshell"), "Quickshell required")
class NotificationLifecycleTest(unittest.TestCase):
    def _run_qml(self, scenario):
        with tempfile.TemporaryDirectory(prefix="notification-qml-") as tmp:
            directory = Path(tmp)
            _write_harness(directory)
            (directory / "Main.qml").write_text(
                """import QtQuick
Item {
    id: driver
    property var view
    property var notification
    property int received: 0
    Component { id: views; Instrumented {} }
    Component { id: notifications; FakeNotification {} }
    Component { id: backends; MockBackend {} }
    function openView() {
        let v = views.createObject(driver);
        if (!v) fail("could not construct notification view");
        v.notificationReceived.connect(() => received++);
        return v;
    }
    function newNotification(seconds) {
        return notifications.createObject(driver, { expireTimeout: seconds });
    }
    function fail(message) { console.error("LIFECYCLE_FAIL: " + message); Qt.exit(1); throw new Error(message); }
    function check(condition, message) { if (!condition) fail(message); }
    function later(ms, fn) {
        let timer = Qt.createQmlObject('import QtQuick; Timer { repeat: false }', driver);
        timer.interval = ms;
        timer.triggered.connect(() => { fn(); timer.destroy(); });
        timer.start();
    }
    function pass() { Qt.exit(73); }
    Component.onCompleted: later(10, () => {
"""
                + scenario
                + "\n    });\n}\n"
            )
            env = os.environ.copy()
            env.update(QT_QPA_PLATFORM="offscreen", QT_QUICK_BACKEND="software", NO_AT_BRIDGE="1")
            run = subprocess.run(
                [os.environ.get("RICE_TEST_QUICKSHELL", "quickshell"), "--path", str(directory / "Main.qml"), "--no-color"],
                env=env,
                text=True,
                capture_output=True,
                timeout=7,
                check=False,
            )
            self.assertEqual(
                run.returncode, 73,
                f"QML exit {run.returncode}: " + (run.stdout + run.stderr)[-2000:],
            )

    def test_received_notification_is_tracked_and_respects_dnd(self):
        self._run_qml("""
        view = openView();
        notification = newNotification(2000);
        view.inject(notification);
        check(notification.tracked, "notification must be retained");
        check(received === 1, "notification signal must be forwarded");
        check(view.mockControls.lastBody === "Body", "summary/body must be updated");
        check(view.mockControls.notificationHistory.length === 1, "new alert must enter history");
        view.mockControls.doNotDisturb = true;
        view.inject(newNotification(2000));
        check(received === 1, "DND must suppress popup signals");
        check(view.mockControls.notificationHistory.length === 2, "DND must preserve notification history");
        pass();
""")

    def test_expire_timeout_is_milliseconds_and_destroys_timer_once(self):
        self._run_qml("""
        view = openView(); notification = newNotification(1000); view.inject(notification);
        later(400, () => check(notification.expireCalls === 0, "expired before one second"));
        later(1300, () => {
            check(notification.expireCalls === 1, "must expire after one second");
            check(view.destroyCalls === 1, "timer.destroy called more than once");
            pass();
        });
""")

    def test_closed_notification_releases_timer(self):
        self._run_qml("""
        view = openView(); notification = newNotification(1000); view.inject(notification);
        later(100, () => notification.close());
        later(300, () => check(view.destroyCalls === 1, "closed timer not released promptly"));
        later(1300, () => {
            check(notification.expireCalls === 0, "closed notification expired again");
            check(view.destroyCalls === 1, "closed timer must be destroyed once");
            pass();
        });
""")

    def test_reply_draft_lifetime_and_capacity(self):
        self._run_qml("""
        view = openView();
        view.dashboardOpen = true;
        view.safeToPresent = true;
        view.notificationServer.inlineReplySupported = true;
        let generations = [];
        for (let id = 1; id <= 11; id++) {
            const incoming = newNotification(0);
            incoming.id = id;
            view.inject(incoming);
            generations.push(view.liveNotifications[id].generation);
        }
        for (let id = 1; id <= 10; id++) {
            view.openReply(id, generations[id - 1]);
            view.saveDraft("draft " + id);
        }
        view.openReply(11, generations[10]);
        check(!view.editorUsable && view.replyStatus.includes("10 drafts"), "capacity was not shown");
        view.saveDraft("overflow");
        check(Object.keys(view.drafts).length === 10, "draft limit not enforced");
        view.suspendReply();
        check(view.replyOpen, "tab switch stopped monitoring drafts");
        view.openReply(1, generations[0]);
        check(view.editorText === "draft 1", "tab switch discarded text");
        view.cancelReply();
        view.openReply(1, generations[0]);
        check(view.editorText === "", "cancel retained text");
        view.suspendReply();
        view.safeToPresent = false;
        check(Object.keys(view.drafts).length === 9, "fresh lock check discarded unrelated drafts");
        view.safeToPresent = true;
        view.openReply(2, generations[1]);
        check(view.editorText === "draft 2", "fresh unlocked result lost text");
        view.suspendReply();
        view.safeToPresent = false;
        view.revokeDrafts();
        check(Object.keys(view.drafts).length === 0, "lock on another tab retained text");

        view.safeToPresent = true;
        view.openReply(2, generations[1]);
        view.saveDraft("closing Dashboard");
        view.dashboardOpen = false;
        check(Object.keys(view.drafts).length === 0 && !view.replyOpen, "close retained drafts");
        view.dashboardOpen = true;
        view.openReply(2, generations[1]);
        view.saveDraft("reload Dashboard");
        view.destroy();
        later(60, () => {
            view = openView();
            check(Object.keys(view.drafts).length === 0 && !view.replyOpen, "reload retained drafts");
            pass();
        });
""")

    def test_reply_send_failure_keeps_draft_until_delivery_confirmation(self):
        self._run_qml("""
        view = openView();
        const backend = backends.createObject(driver);
        view.desktopBackend = backend;
        view.dashboardOpen = true; view.safeToPresent = true;
        notification = {id: 42, deliveryRevision: 14, actions: [], hasInlineReply: true};
        backend.notification({notification});
        const generation = view.liveNotifications[42].generation;
        view.openReply(42, generation); view.saveDraft("keep me");
        backend.sendOk = false;
        check(!view.replyNotification(42, generation, "keep me"), "failed send must reject");
        check(view.drafts["42:" + generation] === "keep me", "failed send discarded draft");
        check(!view.liveNotifications[42].replied, "failed send marked reply delivered");
        backend.sendOk = true;
        check(view.replyNotification(42, generation, "keep me"), "retry send should queue");
        check(backend.sent.join("|") === "reply|42|14|" + generation + "|keep me", "missing reply identity");
        check(view.drafts["42:" + generation] === "keep me", "pending send should retain draft");
        check(!view.replyNotification(42, generation, "keep me"), "duplicate send while pending");
        const ack = {id: 42, deliveryRevision: 14, generation, operation: "reply", ok: true};
        backend.notificationResult(Object.assign({}, ack, {generation: generation + 1}));
        backend.notificationResult(Object.assign({}, ack, {deliveryRevision: 15}));
        check(!view.liveNotifications[42].replied && view.editorText === "keep me", "stale result accepted");
        backend.notificationResult(Object.assign({}, ack, {ok: false}));
        check(view.editorUsable && view.editorText === "keep me" && view.replyStatus, "failed result lost draft");
        check(view.replyNotification(42, generation, "keep me"), "failed send could not be retried");
        backend.notificationResult(ack);
        check(view.liveNotifications[42].replied, "delivery confirmation missing");
        check(view.drafts["42:" + generation] === undefined, "confirmed send retained draft");
        pass();
""")

    def test_backend_disconnect_keeps_live_reply_draft(self):
        self._run_qml("""
        view = openView();
        const backend = backends.createObject(driver);
        view.desktopBackend = backend;
        view.dashboardOpen = true; view.safeToPresent = true;
        notification = {id: 43, deliveryRevision: 15, actions: [], hasInlineReply: true};
        backend.notification({notification});
        const generation = view.liveNotifications[43].generation;
        view.openReply(43, generation); view.saveDraft("survive reconnect");
        backend.notifications = false;
        check(view.liveNotifications[43] !== undefined, "disconnect retired live notification");
        check(view.drafts["43:" + generation] === "survive reconnect", "disconnect discarded draft");
        pass();
""")

    def test_same_delivery_snapshot_keeps_generation_and_draft(self):
        self._run_qml("""
        view = openView();
        const backend = backends.createObject(driver);
        view.desktopBackend = backend;
        view.dashboardOpen = true; view.safeToPresent = true;
        notification = {id: 44, deliveryRevision: 16, actions: [], hasInlineReply: true};
        backend.notification({notification});
        const generation = view.liveNotifications[44].generation;
        view.openReply(44, generation); view.saveDraft("same delivery");
        backend.notification({notification: {id: 45, deliveryRevision: 17, actions: [], hasInlineReply: true}});
        backend.notificationSnapshot({phase: "begin", epoch: "one"});
        backend.notification({notification, restored: true});
        backend.notificationSnapshot({phase: "end", epoch: "one"});
        check(view.liveNotifications[44].generation === generation, "same delivery changed generation");
        check(view.editorText === "same delivery", "same delivery discarded draft");
        check(!view.liveNotifications[45], "expired delivery survived snapshot");
        check(view.replyNotification(44, generation, "same delivery"), "send did not start");
        check(!view.replyNotification(44, generation, "same delivery"), "pending reply sent twice");
        backend.notificationSnapshot({phase: "begin", epoch: "one"});
        backend.notification({notification, restored: true, replied: true});
        backend.notificationSnapshot({phase: "end", epoch: "one"});
        check(view.liveNotifications[44].replied && !view.editorText, "lost ACK not reconciled");
        check(!view.replyNotification(44, generation, "same delivery"), "confirmed reply sent twice");
        backend.notificationSnapshot({phase: "begin", epoch: "two"});
        backend.notification({notification, restored: true});
        backend.notificationSnapshot({phase: "end", epoch: "two"});
        check(view.liveNotifications[44].generation !== generation && !view.liveNotifications[44].replied, "daemon epoch reused old state");
        pass();
""")

    def test_reload_preserves_old_notification_without_reopening_popup(self):
        self._run_qml("""
        view = openView(); notification = newNotification(1000); view.inject(notification);
        check(received === 1, "initial event missing");
        view.destroy();
        later(100, () => {
            view = openView();
        });
        later(1300, () => {
            check(received === 1, "notification replayed on reload");
            check(view.mockControls.notificationHistory.length === 1, "reload must restore retained alert history");
            check(view.notificationServer.keepOnReload === true, "reload should retain tracked notifications");
            check(notification.expireCalls === 1, "reloaded notification should still expire");
            check(view.destroyCalls === 1, "reloaded timer should be disposed after expiry");
            pass();
        });
""")


if __name__ == "__main__":
    unittest.main()
