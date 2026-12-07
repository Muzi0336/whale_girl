import io
import json
import os
import time
import unittest
from pathlib import Path
from unittest import mock

from bridge_linux import daemon


ROOT = Path(__file__).resolve().parents[1]
ARTIFACTS = ROOT / "artifacts" / "bridge-linux-tests"


class FakeResponse:
    status = 200

    def __init__(self, payload):
        self.payload = payload

    def read(self):
        return json.dumps(self.payload).encode("utf-8")

    def __enter__(self):
        return self

    def __exit__(self, *_args):
        return False


class FakeOpener:
    def __init__(self, response):
        self.response = response
        self.request = None

    def open(self, request, timeout):
        self.request = request
        return self.response


class BridgeLinuxDaemonTests(unittest.TestCase):
    def test_first_accessibility_snapshot_is_baseline_only(self):
        planned, entry, reset = daemon.plan_accessibility_messages(None, "文件传输助手", ("old",))
        self.assertEqual(planned, [])
        self.assertTrue(reset)
        self.assertEqual(entry["next_seq"], 1)
        self.assertEqual(len(entry["tail"]), 1)

    def test_repeated_accessibility_text_advances_by_one_suffix_item(self):
        _, entry, _ = daemon.plan_accessibility_messages(None, "文件传输助手", ("same",))
        planned, _next, reset = daemon.plan_accessibility_messages(entry, "文件传输助手", ("same", "same"))
        self.assertFalse(reset)
        self.assertEqual(len(planned), 1)
        self.assertEqual(planned[0]["text"], "same")

    def test_no_overlap_rebaselines_instead_of_replaying(self):
        _, entry, _ = daemon.plan_accessibility_messages(None, "文件传输助手", ("a", "b"))
        planned, next_entry, reset = daemon.plan_accessibility_messages(entry, "文件传输助手", ("c", "d"))
        self.assertTrue(reset)
        self.assertEqual(planned, [])
        self.assertEqual(len(next_entry["tail"]), 2)

    def test_db_cursor_compares_shard_after_integer_fields(self):
        entry = {"order": [10, 20, 30], "shard": "a"}
        self.assertFalse(daemon._db_has_newer(entry, {
            "sort_seq": 10, "create_time": 20, "local_id": 30, "shard": "a",
        }))
        self.assertTrue(daemon._db_has_newer(entry, {
            "sort_seq": 10, "create_time": 20, "local_id": 30, "shard": "b",
        }))

    def test_database_filters_self_non_text_and_system_senders(self):
        self.assertTrue(daemon.database_message_actionable({
            "type": "文本", "sender_username": "peer",
        }, "self"))
        self.assertFalse(daemon.database_message_actionable({
            "type": "文本", "sender_username": "self",
        }, "self"))
        self.assertFalse(daemon.database_message_actionable({
            "type": "图片", "sender_username": "peer",
        }, "self"))
        self.assertFalse(daemon.database_message_actionable({
            "type": "文本", "sender_username": "gh_system",
        }, "self"))

    def test_pending_reply_is_not_consumed_while_send_is_disabled(self):
        self.assertEqual(daemon.pending_reply_decision(("target", {"reply": "x"}), False), "defer")
        self.assertEqual(daemon.pending_reply_decision(None, False), "commit")
        self.assertEqual(daemon.pending_reply_decision(("target", {"reply": "x"}), True), "send")

    def test_filehelper_is_owned_by_only_one_receive_source(self):
        self.assertTrue(daemon.db_chat_owned_by_atspi("filehelper", True))
        self.assertFalse(daemon.db_chat_owned_by_atspi("filehelper", False))
        self.assertFalse(daemon.db_chat_owned_by_atspi("peer", True))

    def test_reply_sender_uses_auto_only_after_pipeline_allows_send(self):
        sender = mock.Mock()
        sender.send_text.return_value = mock.Mock(status="sent")
        self.assertEqual(
            daemon._send_reply(sender, "文件传输助手", {"reply": "x", "bubbles": ["x"]}),
            "sent",
        )
        _, kwargs = sender.send_text.call_args
        self.assertEqual(kwargs["submit_method"], "auto")

    def test_kernel_post_carries_token_and_local_bridge_marker(self):
        opener = FakeOpener(FakeResponse({"ok": True}))
        with mock.patch.object(daemon, "kernel_base_url", return_value="http://127.0.0.1:9999"), \
             mock.patch.object(daemon.urllib.request, "build_opener", return_value=opener):
            result = daemon._post("/webhook/wechat", {"text": "x"}, token="secret")
        self.assertEqual(result, {"ok": True})
        headers = {key.lower(): value for key, value in opener.request.header_items()}
        self.assertEqual(headers["x-bot-token"], "secret")
        self.assertEqual(headers["x-whale-bridge"], "1")
        self.assertTrue(json.loads(opener.request.data.decode("utf-8"))["local"])

    def test_state_file_is_private_and_atomic(self):
        work = ARTIFACTS / f"state-{time.time_ns()}"
        work.mkdir(parents=True)
        path = work / "state.json"
        daemon.write_state({"version": 2, "db": {}, "atspi": {}}, path)
        self.assertEqual(path.stat().st_mode & 0o777, 0o600)

    def test_configured_account_must_match_process_opened_database(self):
        from bridge_linux.db import Account

        accounts = [Account(Path("/data"), "wxid_a_1234"), Account(Path("/data"), "wxid_b_5678")]
        config = {"wechat": {"account": "wxid_a_1234"}}
        with mock.patch.object(daemon, "_active_accounts", return_value=[accounts[1]]):
            self.assertIsNone(daemon.select_account_for_process(accounts, config, 123))

    def test_unconfigured_multi_account_without_process_proof_is_refused(self):
        from bridge_linux.db import Account

        accounts = [Account(Path("/data"), "wxid_a_1234"), Account(Path("/data"), "wxid_b_5678")]
        with mock.patch.object(daemon, "_active_accounts", return_value=[]):
            self.assertIsNone(daemon.select_account_for_process(accounts, {}, 123))


if __name__ == "__main__":
    unittest.main()
