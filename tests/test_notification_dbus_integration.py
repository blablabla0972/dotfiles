"""Exercise the real Quickshell NotificationServer on an isolated D-Bus bus.

The test copies Notifications.qml unchanged in behavior, adding only diagnostic
logs to observe real Notification objects. No user session bus or shell is used.
"""

import os
import json
from pathlib import Path
import queue
import re
import shutil
import subprocess
import sys
import tempfile
import threading
import time
import unittest


SOURCE = Path(__file__).resolve().parents[1] / "config/quickshell/rice-shell/overlays/Notifications.qml"
SHELL_SOURCE = SOURCE.parent.parent / "shell.qml"
DESKTOP_CONTROLS = SOURCE.parent.parent / "services/DesktopControls.qml"
REQUIRED_TOOLS = ("dbus-run-session", "quickshell", "gdbus")


def _make_config(directory, enable_reply_probe=False):
    for folder in ("overlays", "services", "theme", "runtime", "config", "cache", "launcher"):
        (directory / folder).mkdir()
    (directory / "runtime").chmod(0o700)

    source = SOURCE.read_text()
    tracked = "notif.tracked = true;"
    expiry = "expiration.notification.expire();"
    if source.count(tracked) != 1 or source.count(expiry) != 1:
        raise AssertionError("Notifications.qml lifecycle hooks changed; update integration probes")
    source = source.replace(
        tracked,
        tracked + '\n            console.log("DBUS_PROBE_TRACKED", notif.summary, notif.tracked, notif.expireTimeout, notif.lastGeneration);'
        + '\n            Qt.callLater(() => console.log("DBUS_PROBE_STILL_TRACKED", notif.summary, notif.tracked));',
        1,
    ).replace(
        expiry,
        """console.log("DBUS_PROBE_EXPIRE", expiration.notification.summary);
                        expiration.notification.expire();""",
        1,
    )
    record_call_end = "restored, actions, notif.desktopEntry, generation, reply);"
    if source.count(record_call_end) != 1:
        raise AssertionError("Notification history call changed; update D-Bus probe")
    source = source.replace(record_call_end, record_call_end +
        '\n        console.log("DBUS_PROBE_HISTORY", JSON.stringify(DesktopControls.notificationHistory));', 1)
    if enable_reply_probe:
        source = source.replace("property bool dashboardOpen: false", "property bool dashboardOpen: true", 1)
        source = source.replace("property bool safeToPresent: false", "property bool safeToPresent: true", 1)
    (directory / "overlays/Notifications.qml").write_text(source)
    (directory / "services/qmldir").write_text("singleton DesktopControls 1.0 DesktopControls.qml\nsingleton SessionPrivacy 1.0 SessionPrivacy.qml\n")
    (directory / "services/SessionPrivacy.qml").write_text("""pragma Singleton
import QtQuick
QtObject {
    property bool known: true
    property bool locked: false
    property bool safeToPresent: true
    property bool replyOpen: false
    signal accessRevoked()
}
""")
    shutil.copyfile(DESKTOP_CONTROLS, directory / "services/DesktopControls.qml")
    shutil.copyfile(DESKTOP_CONTROLS.with_name("DesktopControlTiming.js"), directory / "services/DesktopControlTiming.js")
    shutil.copyfile(DESKTOP_CONTROLS.with_name("ActivityState.js"), directory / "services/ActivityState.js")
    shutil.copyfile(DESKTOP_CONTROLS.with_name("NotificationPolicy.js"), directory / "services/NotificationPolicy.js")
    shutil.copyfile(SOURCE.parent.parent / "launcher/LaunchCommand.js", directory / "launcher/LaunchCommand.js")
    (directory / "theme/Stub.qml").write_text("import QtQuick\nQtObject {}\n")
    shell_source = SHELL_SOURCE.read_text()
    ipc_start = shell_source.index("        function islandNotification(")
    ipc_end = shell_source.index("\n\n        function toggleLauncher", ipc_start)
    island_dispatch = shell_source[ipc_start:ipc_end]
    loader_match = re.search(
        r"^    Loader \{\n        id: notificationLoader\n.*?^    \}",
        shell_source, re.MULTILINE | re.DOTALL,
    )
    if loader_match is None:
        raise AssertionError("Missing production notification Loader wiring")
    notification_loader = loader_match.group(0)
    start = shell_source.index("    Connections {\n        target: SessionPrivacy")
    notification_loader += "\n" + shell_source[start:shell_source.index("    readonly property bool editingReply", start)]
    # The recording proxy replaces Dashboard, SessionPrivacy and settings.
    notification_loader = "\n".join(line for line in notification_loader.splitlines()
        if "item.dashboardOpen =" not in line and "item.safeToPresent =" not in line)
    (directory / "shell.qml").write_text(
        """import QtQuick
import Quickshell
import Quickshell.Io
import "./services"

ShellRoot {
    id: root
    reloadableId: "riceShellRoot"
    PersistentProperties {
        id: retainedNotificationHistory
        reloadableId: "riceNotificationHistory"
        property string entriesJson: "[]"
        property string deadlinesJson: "{}"
    }
    Connections {
        target: retainedNotificationHistory
        function onReloaded() { DesktopControls.restoreNotificationHistory(JSON.parse(retainedNotificationHistory.entriesJson)); }
    }
    Connections {
        target: DesktopControls
        function onNotificationHistoryChanged() { retainedNotificationHistory.entriesJson = JSON.stringify(DesktopControls.notificationHistory); }
    }
    property var islandInstances: [mockIsland]
    property var dismissalSnapshot: []
    function instanceOnScreen(instances: var, requestedScreen: var): var { return instances.length ? instances[0] : null; }
    Item {
        id: mockIsland
        function hasNotification(notificationId): bool { return false; }
        function retireNotification(notificationId): void {}
        function triggerNotification(summary: string, body: string, app: string, icon: string,
                                     notificationId: int, actions): void {
            console.log("DBUS_PROBE_FORWARD", summary);
        }
    }

    IpcHandler {
        id: riceIpc
        target: "notification_regression"
        function reloadShell(): void { Quickshell.reload(false); }
        function clearHistory(): void {
            DesktopControls.clearNotificationHistory();
            console.log("DBUS_PROBE_CLEARED", DesktopControls.notificationHistory.length);
        }
        function setDnd(enabled: bool): void { DesktopControls.setDndEnabled(enabled); }
        function captureGroup(appKey: string): void {
            root.dismissalSnapshot = DesktopControls.notificationHistory.filter(entry => entry.appKey === appKey);
        }
        function dismissGroup(): string {
            DesktopControls.dismissNotifications(root.dismissalSnapshot);
            return JSON.stringify(DesktopControls.notificationHistory);
        }
        function setMute(muted: bool): void {
            DesktopControls.notificationMutes = muted ? { "regressiontest": true } : {};
        }
        function beginReply(notificationId: int, generation: int): void {
            notificationLoader.item.openReply(notificationId, generation);
            notificationLoader.item.saveDraft("draft");
        }
        function setPrivacy(safe: bool): void {
            notificationLoader.item.safeToPresent = safe;
            if (!safe) SessionPrivacy.accessRevoked();
        }
        function readDraft(): string { return notificationLoader.item.editorText; }
        function sendReply(notificationId: int, generation: int, message: string): void {
            DesktopControls.notificationReplyRequested(notificationId, generation, message);
        }
        function setAutomaticDnd(reasons: int): void { DesktopControls.setAutomaticDnd(reasons); }
        function invokeAction(notificationId: int, actionId: string): void {
            DesktopControls.requestNotificationAction(notificationId, actionId);
        }
""" + island_dispatch + "\n    }\n\n" + notification_loader + "\n" + """

    Component.onCompleted: {
        console.log("DBUS_PROBE_READY");
    }
}
"""
    )
    return directory / "shell.qml"


class _LineCapture:
    def __init__(self):
        self.lines = []
        self.pending = queue.Queue()

    def watch(self, process, label):
        def reader():
            for line in process.stdout:
                self.pending.put(label + ": " + line.rstrip())

        threading.Thread(target=reader, daemon=True).start()

    def until(self, predicate, timeout, description, *processes):
        deadline = time.monotonic() + timeout
        while time.monotonic() < deadline:
            if predicate(self.lines):
                return
            for process in processes:
                if process.poll() is not None:
                    raise AssertionError(f"{description}: process exited {process.returncode}; {self.tail()}")
            try:
                self.lines.append(self.pending.get(timeout=0.08))
            except queue.Empty:
                pass
        raise AssertionError(f"Timed out waiting for {description}; {self.tail()}")

    def drain(self, seconds):
        deadline = time.monotonic() + seconds
        while time.monotonic() < deadline:
            try:
                self.lines.append(self.pending.get(timeout=0.06))
            except queue.Empty:
                pass

    def tail(self):
        return "\n".join(self.lines[-28:])


def _call(env, *args):
    result = subprocess.run(args, env=env, text=True, capture_output=True, timeout=4)
    if result.returncode:
        raise AssertionError(f"{' '.join(args)}: {result.stderr[-500:]}")
    return result.stdout.strip()


def _notify(env, summary, timeout_ms, replaces_id=0, body="body", actions="[]", hints="{}"):
    output = _call(
        env, "gdbus", "call", "--session", "--dest", "org.freedesktop.Notifications",
        "--object-path", "/org/freedesktop/Notifications", "--method",
        "org.freedesktop.Notifications.Notify", "RegressionTest", str(replaces_id), "", summary,
        body, actions, hints, f"int32 {timeout_ms}",
    )
    match = re.fullmatch(r"\(uint32 (\d+),\)", output)
    if not match:
        raise AssertionError(f"Unexpected D-Bus Notify reply: {output}")
    return int(match.group(1))


def _history(lines):
    for line in reversed(lines):
        match = re.search(r"DBUS_PROBE_HISTORY (\[.*\])$", line)
        if match:
            return json.loads(match.group(1))
    return []


def _integration_child(enable_reply_probe=False):
    # Called only through dbus-run-session, never via the user's own bus.
    if not os.environ.get("DBUS_SESSION_BUS_ADDRESS"):
        raise AssertionError("No private D-Bus session address")
    with tempfile.TemporaryDirectory(prefix="notification-dbus-e2e-") as tmp:
        directory = Path(tmp)
        shell_path = _make_config(directory, enable_reply_probe)
        env = os.environ.copy()
        for name in ("WAYLAND_DISPLAY", "QT_WAYLAND_DISPLAY", "DISPLAY", "QS_CONFIG_PATH"):
            env.pop(name, None)
        env.update(
            QT_QPA_PLATFORM="offscreen", QT_QUICK_BACKEND="software",
            QSG_RHI_BACKEND="software", NO_AT_BRIDGE="1",
            QS_NO_RELOAD_POPUP="1",
            XDG_RUNTIME_DIR=str(directory / "runtime"),
            XDG_CONFIG_HOME=str(directory / "config"),
            XDG_CACHE_HOME=str(directory / "cache"),
        )
        capture = _LineCapture()
        shell = subprocess.Popen(
            ["quickshell", "--path", str(shell_path), "--no-color"],
            env=env, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True,
        )
        capture.watch(shell, "shell")
        monitor = None
        try:
            capture.until(lambda lines: any("DBUS_PROBE_READY" in line for line in lines),
                          5, "isolated shell startup", shell)
            # Component completion can precede the server's D-Bus registration.
            deadline = time.monotonic() + 3
            while _call(env, "gdbus", "call", "--session", "--dest", "org.freedesktop.DBus",
                        "--object-path", "/org/freedesktop/DBus", "--method",
                        "org.freedesktop.DBus.NameHasOwner", "org.freedesktop.Notifications") != "(true,)":
                if shell.poll() is not None or time.monotonic() >= deadline:
                    raise AssertionError("Notification server did not acquire its bus name")
                time.sleep(.02)
            _call(env, "gdbus", "call", "--session", "--dest", "org.freedesktop.Notifications",
                  "--object-path", "/org/freedesktop/Notifications", "--method",
                  "org.freedesktop.Notifications.GetServerInformation")

            monitor = subprocess.Popen(
                ["gdbus", "monitor", "--session", "--dest", "org.freedesktop.Notifications",
                 "--object-path", "/org/freedesktop/Notifications"],
                env=env, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True,
            )
            capture.watch(monitor, "dbus")
            capture.until(lambda lines: any("Monitoring signals" in line for line in lines),
                          3, "D-Bus signal monitor", shell, monitor)

            def ipc(method, *args):
                return _call(env, "quickshell", "ipc", "--pid", str(shell.pid),
                             "call", "notification_regression", method, *map(str, args))

            if enable_reply_probe:
                def row(notification_id, predicate=lambda row: True):
                    match = lambda: next((item for item in _history(capture.lines)
                                          if item.get("id") == notification_id and predicate(item)), None)
                    capture.until(lambda _: match() is not None, 2, "reply history entry", shell)
                    return match()

                def replies(notification_id):
                    return sum("NotificationReplied" in line and f"uint32 {notification_id}," in line
                               for line in capture.lines)

                inline = "['inline-reply', 'Type a reply']"
                resident = "{'resident': <true>}"
                plain = _notify(env, "no-reply", 0, hints=resident)
                ipc("sendReply", plain, row(plain)["generation"], "blocked")
                if replies(plain):
                    raise AssertionError("An app without inline-reply received a reply")

                supported = _notify(env, "reply-supported", 0, actions=inline, hints=resident)
                generation = row(supported)["generation"]
                capability = _call(env, "gdbus", "call", "--session", "--dest",
                                   "org.freedesktop.Notifications", "--object-path",
                                   "/org/freedesktop/Notifications", "--method",
                                   "org.freedesktop.Notifications.GetCapabilities")
                if "inline-reply" not in capability:
                    if os.environ.get("RICE_EXPECT_REPLY") == "1":
                        raise AssertionError("Expected delivery revisions and inline-reply")
                    ipc("sendReply", supported, generation, "blocked")
                    capture.drain(.15)
                    if row(supported)["hasInlineReply"] or replies(supported):
                        raise AssertionError("Unversioned server accepted reply")
                    return 0
                ipc("beginReply", supported, generation)
                if "draft" not in ipc("readDraft"):
                    raise AssertionError("Draft not retained")
                ipc("setPrivacy", "false")
                ipc("sendReply", supported, generation, "locked")
                if "draft" in ipc("readDraft"):
                    raise AssertionError("Lock did not erase draft")
                ipc("setPrivacy", "true")
                ipc("sendReply", supported, generation, "Tiếng Việt")
                ipc("sendReply", supported, generation, "duplicate")
                capture.until(lambda _: replies(supported) == 1, 2, "real NotificationReplied signal", monitor)
                capture.drain(.1)
                if replies(supported) != 1 or not any("Tiếng Việt" in line for line in capture.lines):
                    raise AssertionError("Unexpected D-Bus reply payload or duplicate callback")

                changed = _notify(env, "before", 0, actions=inline, hints=resident)
                generation = row(changed)["generation"]
                ipc("beginReply", changed, generation)
                _notify(env, "after", 0, replaces_id=changed, actions=inline, hints=resident)
                row(changed, lambda item: item["generation"] != generation)
                ipc("sendReply", changed, generation, "stale")
                if "draft" in ipc("readDraft"):
                    raise AssertionError("Replacement did not erase draft")
                _call(env, "gdbus", "call", "--session", "--dest", "org.freedesktop.Notifications",
                      "--object-path", "/org/freedesktop/Notifications", "--method",
                      "org.freedesktop.Notifications.CloseNotification", str(changed))
                ipc("sendReply", changed, generation, "closed")
                capture.drain(.1)
                if replies(changed):
                    raise AssertionError("A changed or closed ID received a stale reply")

                identical = _notify(env, "identical", 0, actions=inline, hints=resident)
                generation = row(identical)["generation"]
                _notify(env, "identical", 0, replaces_id=identical, actions=inline, hints=resident)
                ipc("sendReply", identical, generation, "identical replacement")
                again = row(identical, lambda item: item["generation"] != generation)
                _notify(env, "identical", 0, replaces_id=identical, actions="[]", hints=resident)
                removed = row(identical, lambda item: item["generation"] != again["generation"])
                ipc("sendReply", identical, removed["generation"], "action removed")
                capture.drain(.15)
                if removed["hasInlineReply"] or replies(identical):
                    raise AssertionError("Identical replacement or withdrawn action accepted stale reply")
                return 0

            capabilities = _call(env, "gdbus", "call", "--session", "--dest",
                                 "org.freedesktop.Notifications", "--object-path",
                                 "/org/freedesktop/Notifications", "--method",
                                 "org.freedesktop.Notifications.GetCapabilities")
            if os.environ.get("RICE_EXPECT_REPLY") == "1" and "inline-reply" not in capabilities:
                raise AssertionError("Patched runtime did not advertise inline replies")
            ipc("setMute", "true")
            muted_id = _notify(env, "muted-history-probe", 0, hints="{'urgency': <byte 2>}")
            capture.until(lambda lines: any(item.get("id") == muted_id for item in _history(lines)),
                          3, "muted critical notification remains in history", shell)
            if any("DBUS_PROBE_FORWARD muted-history-probe" in line for line in capture.lines):
                raise AssertionError("Muted critical notification was forwarded")
            ipc("setMute", "false")
            group_hints = "{'desktop-entry': <'org.rice.example'>}"
            dismissed = _notify(env, "group-captured", 0, hints=group_hints)
            replaced = _notify(env, "group-old", 0, hints=group_hints)
            capture.until(lambda lines: any(item.get("id") == replaced for item in _history(lines)),
                          3, "group present before click", shell)
            ipc("captureGroup", "org.rice.example")
            _notify(env, "group-replaced", 0, replaces_id=replaced, hints=group_hints)
            arrived = _notify(env, "group-arrived", 0, hints=group_hints)
            capture.until(lambda lines: any(item.get("id") == arrived for item in _history(lines)),
                          3, "group arrival after snapshot", shell)
            remaining = {item["id"] for item in json.loads(ipc("dismissGroup"))}
            if dismissed in remaining or not {arrived, replaced}.issubset(remaining):
                raise AssertionError("Group dismissal did not preserve post-click arrival and replacement")
            capture.until(lambda lines: any("NotificationClosed" in line and
                          f"uint32 {dismissed}, uint32 2" in line for line in lines),
                          3, "captured live notification dismissed", shell, monitor)

            started = time.monotonic()
            expiry_id = _notify(env, "expiry-probe", 1000)
            capture.until(lambda lines: any("DBUS_PROBE_TRACKED expiry-probe true" in line for line in lines),
                          3, "notification tracked by real server", shell)
            tracked_line = next(line for line in capture.lines
                                 if "DBUS_PROBE_TRACKED expiry-probe true" in line)
            if not re.search(r"DBUS_PROBE_TRACKED expiry-probe true 1000(?:\.0)?(?:\s|$)", tracked_line):
                raise AssertionError(f"Quickshell 0.3.2 should expose the 1000ms D-Bus timeout; got: {tracked_line}")
            capture.until(lambda lines: any("DBUS_PROBE_STILL_TRACKED expiry-probe true" in line for line in lines),
                          3, "notification remains tracked on the next event-loop tick", shell)
            capture.until(lambda lines: any("DBUS_PROBE_EXPIRE expiry-probe" in line for line in lines),
                          3, "one-second notification timeout", shell)
            capture.until(
                lambda lines: any("NotificationClosed" in line and
                                  f"uint32 {expiry_id}, uint32 1" in line for line in lines),
                3, "D-Bus NotificationClosed with reason expired", shell, monitor,
            )
            if time.monotonic() - started < 0.75:
                raise AssertionError("Notification expired before the requested one-second timeout")

            never_expiry_id = _notify(env, "never-expiry-probe", 0)
            capture.until(lambda lines: any("DBUS_PROBE_TRACKED never-expiry-probe true" in line for line in lines),
                          3, "non-expiring notification tracked by real server", shell)
            never_expiry_line = next(line for line in capture.lines
                                     if "DBUS_PROBE_TRACKED never-expiry-probe true" in line)
            if not re.search(r"DBUS_PROBE_TRACKED never-expiry-probe true 0(?:\.0)?(?:\s|$)", never_expiry_line):
                raise AssertionError(f"D-Bus timeout 0 must remain zero; got: {never_expiry_line}")

            default_started = time.monotonic()
            default_id = _notify(env, "default-expiry-probe", -1)
            capture.until(lambda lines: any("DBUS_PROBE_TRACKED default-expiry-probe true" in line for line in lines),
                          3, "default-timeout notification tracked", shell)
            default_line = next(line for line in capture.lines
                                if "DBUS_PROBE_TRACKED default-expiry-probe true" in line)
            if not re.search(r"DBUS_PROBE_TRACKED default-expiry-probe true -1(?:\.0)?(?:\s|$)", default_line):
                raise AssertionError(f"D-Bus timeout -1 must remain negative; got: {default_line}")
            capture.drain(5.3)
            if not any("DBUS_PROBE_EXPIRE default-expiry-probe" in line for line in capture.lines):
                raise AssertionError("Default -1 timeout did not expire after five seconds")
            if not any("NotificationClosed" in line and
                       f"uint32 {default_id}, uint32 1" in line for line in capture.lines):
                raise AssertionError("Default -1 timeout did not emit the expired reason")
            if time.monotonic() - default_started < 4.5:
                raise AssertionError("Default -1 notification expired too early")
            if any("DBUS_PROBE_EXPIRE never-expiry-probe" in line for line in capture.lines):
                raise AssertionError("A notification with expire_timeout=0 was expired by the local timer")
            if any("NotificationClosed" in line and
                   f"uint32 {never_expiry_id}, uint32 1" in line for line in capture.lines):
                raise AssertionError("A notification with expire_timeout=0 emitted the expired reason")
            _call(env, "gdbus", "call", "--session", "--dest", "org.freedesktop.Notifications",
                  "--object-path", "/org/freedesktop/Notifications", "--method",
                  "org.freedesktop.Notifications.CloseNotification", str(never_expiry_id))
            capture.until(
                lambda lines: any("NotificationClosed" in line and
                                  f"uint32 {never_expiry_id}, uint32 3" in line for line in lines),
                3, "manual close of a non-expiring notification", shell, monitor,
            )

            action_id = _notify(
                env, "action-probe", 8000,
                actions="['default', 'Open', 'mark-read', 'Mark read']",
            )
            capture.until(
                lambda lines: any(
                    item.get("id") == action_id
                    and [action.get("id") for action in item.get("actions", [])]
                    == ["default", "mark-read"]
                    for item in _history(lines)
                ),
                3, "notification actions enter retained history", shell,
            )
            action_call = ["quickshell", "--path", str(shell_path), "ipc", "--pid", str(shell.pid),
                           "call", "notification_regression", "invokeAction", str(action_id), "mark-read"]
            _call(env, *action_call)
            _call(env, *action_call)
            capture.until(
                lambda lines: sum(
                    "ActionInvoked" in line and f"uint32 {action_id}" in line
                    and ("'mark-read'" in line or 'string "mark-read"' in line)
                    for line in lines
                ) == 1,
                3, "one D-Bus action invocation", shell, monitor,
            )
            if sum(
                "ActionInvoked" in line and f"uint32 {action_id}" in line
                and ("'mark-read'" in line or 'string "mark-read"' in line)
                for line in capture.lines
            ) != 1:
                raise AssertionError("Repeated action clicks must invoke the D-Bus action once")

            replacement_id = _notify(env, "replacement-before", 8000, body="<b>before</b>")
            capture.until(
                lambda lines: any(item.get("summary") == "replacement-before" for item in _history(lines)),
                3, "notification enters retained history", shell,
            )
            returned_id = _notify(env, "replacement-after", 8000, replaces_id=replacement_id,
                                  body="<b>after</b>\nsecond line")
            if returned_id != replacement_id:
                raise AssertionError("D-Bus replacement must retain the notification ID")
            capture.until(
                lambda lines: any(item.get("summary") == "replacement-after" for item in _history(lines)),
                3, "replacement updates retained history", shell,
            )
            replacement_history = [item for item in _history(capture.lines)
                                   if item.get("id") == replacement_id]
            if len(replacement_history) != 1 or replacement_history[0].get("summary") != "replacement-after":
                raise AssertionError("Same-ID replacement must update one history item, not append a duplicate")

            resident = "{'resident': <true>}"
            resident_id = _notify(env, "resident-action", 0, actions="['retry', 'Try']", hints=resident)
            resident_call = ["quickshell", "ipc", "--pid", str(shell.pid), "call",
                             "notification_regression", "invokeAction", str(resident_id), "retry"]

            def resident_invocations(lines):
                return sum("ActionInvoked" in line and f"uint32 {resident_id}," in line and "'retry'" in line
                           for line in lines)

            capture.until(lambda lines: any(item.get("id") == resident_id for item in _history(lines)),
                          3, "resident notification enters history", shell)
            _call(env, *resident_call)
            capture.until(lambda lines: resident_invocations(lines) == 1,
                          3, "resident action invokes once", shell, monitor)
            _notify(env, "resident-action", 0, replaces_id=resident_id,
                    actions="['retry', 'Try again']", hints=resident)
            capture.until(lambda lines: any(item.get("id") == resident_id and
                          item.get("actions") == [{"id": "retry", "text": "Try again", "isDefault": False}]
                          for item in _history(lines)), 3, "action-only replacement updates history", shell)
            _call(env, *resident_call)
            _call(env, *resident_call)
            capture.until(lambda lines: resident_invocations(lines) == 2,
                          3, "resident replacement action invokes once again", shell, monitor)

            prototype_id = _notify(env, "prototype-action", 0, actions="['constructor', 'Open']")
            capture.until(lambda lines: any(item.get("id") == prototype_id for item in _history(lines)),
                          3, "action identifier matching an object property enters history", shell)
            prototype_call = ["quickshell", "ipc", "--pid", str(shell.pid), "call",
                              "notification_regression", "invokeAction", str(prototype_id), "constructor"]
            _call(env, *prototype_call)
            _call(env, *prototype_call)
            capture.until(lambda lines: sum(
                "ActionInvoked" in line and f"uint32 {prototype_id}," in line and "'constructor'" in line
                for line in lines) == 1, 3, "prototype-like action ID invokes once", shell, monitor)

            identical_ids = [
                _notify(env, "identical-text", 8000),
                _notify(env, "identical-text", 8000),
            ]
            capture.until(
                lambda lines: sum(item.get("summary") == "identical-text" for item in _history(lines)) == 2,
                3, "same-text independent notifications enter history separately", shell,
            )
            identical_history = [item for item in _history(capture.lines)
                                 if item.get("summary") == "identical-text"]
            if len({item.get("id") for item in identical_history}) != 2 or set(
                    item.get("id") for item in identical_history) != set(identical_ids):
                raise AssertionError("Distinct notifications with identical text must keep separate IDs")

            timer_id = _notify(env, "timer-before", 1200)
            capture.until(
                lambda lines: any(item.get("summary") == "timer-before" for item in _history(lines)),
                3, "notification timer probe starts", shell,
            )
            time.sleep(0.35)
            _notify(env, "timer-after", 1800, replaces_id=timer_id)
            capture.until(
                lambda lines: any(item.get("summary") == "timer-after" for item in _history(lines)),
                3, "replacement refreshes notification data", shell,
            )
            capture.drain(1.1)
            if any("NotificationClosed" in line and f"uint32 {timer_id}," in line
                   for line in capture.lines):
                raise AssertionError("Replacement did not restart the updated expiration timer")
            capture.until(
                lambda lines: any("NotificationClosed" in line and
                                  f"uint32 {timer_id}, uint32 1" in line for line in lines),
                1.2, "replacement timeout expires from update time", shell, monitor,
            )

            deadline_started = time.monotonic()
            deadline_id = _notify(env, "retained-deadline", 1700)
            reload_id = _notify(env, "reload-probe", 8000)
            capture.until(lambda lines: any("DBUS_PROBE_TRACKED reload-probe true" in line for line in lines),
                          3, "notification tracked before reload", shell)
            history_before_reload = _history(capture.lines)
            capture.drain(.75)
            _call(env, "quickshell", "--path", str(shell_path), "ipc", "--pid", str(shell.pid),
                  "call", "notification_regression", "reloadShell")
            capture.until(lambda lines: sum("DBUS_PROBE_READY" in line for line in lines) >= 2,
                          4, "actual Quickshell reload", shell)
            capture.until(lambda lines: sum("DBUS_PROBE_TRACKED reload-probe" in line for line in lines) >= 2,
                          4, "tracked notification carried over reload", shell)
            carried = [line for line in capture.lines if "DBUS_PROBE_TRACKED reload-probe" in line]
            if len(carried) != 2 or not carried[1].endswith("true"):
                raise AssertionError("Reloaded notification must be marked lastGeneration:\n" + capture.tail())
            if sum("DBUS_PROBE_FORWARD reload-probe" in line for line in capture.lines) != 1:
                raise AssertionError("Reload must not repeat the notification popup:\n" + capture.tail())
            if any("NotificationClosed" in line and f"uint32 {reload_id}," in line
                   for line in capture.lines):
                raise AssertionError("Reload unexpectedly closed an active notification:\n" + capture.tail())
            capture.until(
                lambda lines: any(item.get("id") == reload_id for item in _history(lines)),
                3, "reload retains notification history", shell,
            )
            history_after_reload = _history(capture.lines)
            retained_ids = {item.get("id") for item in history_before_reload}
            if not retained_ids.issubset({item.get("id") for item in history_after_reload}):
                raise AssertionError("Shell reload lost previously retained notification history")
            if sum(item.get("id") == reload_id for item in history_after_reload) != 1:
                raise AssertionError("Reload re-emission duplicated notification history")
            capture.until(lambda lines: any("NotificationClosed" in line and
                          f"uint32 {deadline_id}, uint32 1" in line for line in lines),
                          max(.05, deadline_started + 2.15 - time.monotonic()),
                          "retained notification expires by its original deadline", shell, monitor)

            _notify(env, "post-reload-probe", 3000)
            capture.until(lambda lines: any("DBUS_PROBE_TRACKED post-reload-probe true" in line for line in lines),
                          3, "new D-Bus notification after reload", shell)
            capture.until(lambda lines: any("DBUS_PROBE_FORWARD post-reload-probe" in line for line in lines),
                          3, "production IPC forwards a new notification", shell)
            if sum("DBUS_PROBE_FORWARD reload-probe" in line for line in capture.lines) != 1:
                raise AssertionError("Old notification popup replayed after reload:\n" + capture.tail())
            if sum("DBUS_PROBE_FORWARD post-reload-probe" in line for line in capture.lines) != 1:
                raise AssertionError("Notification forwarded more than once through island IPC:\n" + capture.tail())

            _call(env, "quickshell", "--path", str(shell_path), "ipc", "--pid", str(shell.pid),
                  "call", "notification_regression", "setDnd", "true")
            dnd_id = _notify(env, "dnd-history-probe", 3000)
            capture.until(
                lambda lines: any(item.get("id") == dnd_id for item in _history(lines)),
                3, "DND notification remains in history", shell,
            )
            if any("DBUS_PROBE_FORWARD dnd-history-probe" in line for line in capture.lines):
                raise AssertionError("DND notification was forwarded to the Island")
            critical = "{'urgency': <byte 2>}"
            manual_critical = _notify(env, "manual-critical", 3000, hints=critical)
            capture.until(lambda lines: any(item.get("id") == manual_critical for item in _history(lines)),
                          3, "manual critical history", shell)
            if any("DBUS_PROBE_FORWARD manual-critical" in line for line in capture.lines):
                raise AssertionError("Manual DND must still suppress critical banners")
            _call(env, "quickshell", "ipc", "--pid", str(shell.pid),
                  "call", "notification_regression", "setDnd", "false")
            _call(env, "quickshell", "ipc", "--pid", str(shell.pid),
                  "call", "notification_regression", "setAutomaticDnd", "3")
            auto_id = _notify(env, "auto-normal", 3000)
            capture.until(lambda lines: any(item.get("id") == auto_id for item in _history(lines)),
                          3, "automatic DND history", shell)
            _notify(env, "auto-critical", 3000, hints=critical)
            capture.until(lambda lines: any("DBUS_PROBE_FORWARD auto-critical" in line for line in lines),
                          3, "critical bypass automatic DND", shell)
            if any("DBUS_PROBE_FORWARD auto-normal" in line for line in capture.lines):
                raise AssertionError("Automatic DND forwarded a normal notification")
            _call(env, "quickshell", "ipc", "--pid", str(shell.pid),
                  "call", "notification_regression", "setDnd", "false")
            capture.drain(.15)
            if any("DBUS_PROBE_FORWARD auto-normal" in line for line in capture.lines):
                raise AssertionError("Suppressed notification replayed after override")

            _call(env, "quickshell", "ipc", "--pid", str(shell.pid),
                  "call", "notification_regression", "setDnd", "true")
            overflow = [_notify(env, f"overflow-{index}", 0) for index in range(51)]
            _call(env, "quickshell", "ipc", "--pid", str(shell.pid),
                  "call", "notification_regression", "clearHistory")
            capture.until(lambda lines: any("DBUS_PROBE_CLEARED 0" in line for line in lines),
                          2, "clear removes capped history", shell)
            capture.until(lambda lines: all(any("NotificationClosed" in line and
                          f"uint32 {entry}, uint32 2" in line for line in lines) for entry in overflow),
                          3, "clear and overflow dismiss every live notification", shell, monitor)
            reload_count = sum("DBUS_PROBE_READY" in line for line in capture.lines)
            _call(env, "quickshell", "ipc", "--pid", str(shell.pid),
                  "call", "notification_regression", "reloadShell")
            idx = len(capture.lines)
            capture.until(lambda lines: sum("DBUS_PROBE_READY" in line for line in lines) > reload_count,
                          3, "reload after clearing notification history", shell)
            capture.drain(.1)
            if any("DBUS_PROBE_TRACKED overflow-" in line for line in capture.lines[idx:]):
                raise AssertionError("An overflow notification was replayed after clear and reload")
        except Exception as error:
            print(f"INTEGRATION_ERROR: {error}; trace:\n{capture.tail()}", file=sys.stderr)
            return 1
        finally:
            for process in (monitor, shell):
                if process is not None and process.poll() is None:
                    process.terminate()
                    try:
                        process.wait(timeout=3)
                    except subprocess.TimeoutExpired:
                        process.kill()
                        process.wait(timeout=2)
    return 0


class NotificationDbusIntegrationTest(unittest.TestCase):
    def run_dbus_fixture(self, argument):
        missing = [binary for binary in REQUIRED_TOOLS if shutil.which(binary) is None]
        if missing:
            self.skipTest("Cannot run offscreen D-Bus integration: missing " + ", ".join(missing))
        env = os.environ.copy()
        for key in ("DBUS_SESSION_BUS_ADDRESS", "DBUS_STARTER_ADDRESS", "DBUS_STARTER_BUS_TYPE"):
            env.pop(key, None)
        result = subprocess.run(
            ["dbus-run-session", "--", sys.executable, str(Path(__file__).resolve()), argument],
            env=env, capture_output=True, text=True, timeout=18,
        )
        self.assertEqual(result.returncode, 0, (result.stdout + result.stderr)[-3500:])


    def test_rice_service_selects_only_a_compatible_private_runtime(self):
        script = SOURCE.parents[3] / "hypr/scripts/start-rice-shell.sh"
        with tempfile.TemporaryDirectory() as directory:
            home = Path(directory)
            private = home / ".local/lib/rice-shell/quickshell-reply-0.3.2"
            private.parent.mkdir(parents=True)
            stock = home / "quickshell"
            for program in (stock, private):
                program.write_text("""#!/bin/bash
if [[ $1 == --private-check-compat ]];then
    [[ ${0##*/} == quickshell || $COMPAT == yes ]]
    exit $?
fi
printf '%s\\n' "${0##*/}" "$@"
""")
                program.chmod(0o700)
            for compat, expected in (("yes", private), ("no", stock)):
                env = dict(HOME=directory, PATH=directory + ":/usr/bin:/bin", COMPAT=compat)
                launched = subprocess.check_output(["bash", str(script), "run"], text=True, env=env)
                self.assertEqual(launched.splitlines(), [expected.name, "--no-duplicate", "--no-color",
                    "--path", str(home / ".config/quickshell/rice-shell")])

    def test_real_dbus_server_tracking_expiration_and_reload(self):
        self.run_dbus_fixture("--child")

    def test_real_dbus_reply_capability_and_identical_replacement(self):
        self.run_dbus_fixture("--reply-probe")


if __name__ == "__main__":
    if sys.argv[1:] in (["--child"], ["--reply-probe"]):
        sys.exit(_integration_child(sys.argv[1] == "--reply-probe"))
    unittest.main()
