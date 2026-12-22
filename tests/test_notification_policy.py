from pathlib import Path
import subprocess
import unittest


POLICY = Path(__file__).resolve().parents[1] / "config/quickshell/rice-shell/services/NotificationPolicy.js"


class NotificationPolicyTest(unittest.TestCase):
    def test_grouping_mute_and_reply_limits(self):
        program = r"""
const assert = require("node:assert/strict");
const fs = require("node:fs");
const vm = require("node:vm");
const policy = {};
vm.runInNewContext(fs.readFileSync(process.argv[1], "utf8"), policy);
const mailbox = {id: 3, generation: 7, desktopEntry: " Org.Mail.desktop ", appName: "Inbox"};
const archived = {id: 1, desktopEntry: "org.mail", appName: "Old name"};
const calendar = {id: 2, appName: "  Lịch  Việt  "};
assert.equal(policy.groupKey(mailbox), "org.mail");
assert.equal(policy.groupKey(calendar), "lịch việt");
assert.equal(policy.groupKey({appName: "CONSTRUCTOR"}), "");
assert.equal(policy.groupKey({desktopEntry: "a\u0001b", appName: "Fallback"}), "fallback");
assert.equal(policy.groupKey({appName: "a".repeat(257)}), "");
assert.equal(policy.isMuted({"org.mail": true}, mailbox), true);
assert.equal(policy.isMuted({"org.mail": 1}, mailbox), false);
const groups = policy.groups([mailbox, calendar, archived]);
const flat = policy.groups([mailbox, calendar, archived], false);
assert.equal(JSON.stringify(flat.map(group => [group.key, group.entries[0].id])), '[["",3],["",2],["",1]]');
assert.equal(JSON.stringify(groups.map(group => [group.key, group.entries.map(item => item.id)])),
             '[["org.mail",[3,1]],["lịch việt",[2]]]');
assert.equal(policy.validReply(" ".repeat(6)), false);
assert.equal(policy.validReply("ệ".repeat(4096)), true);
assert.equal(policy.validReply("🙂".repeat(2049)), false);
"""
        result = subprocess.run(["node", "-e", program, str(POLICY)], capture_output=True, text=True)
        self.assertEqual(result.returncode, 0, result.stderr)
