import unittest
from unittest import mock

from bridge_linux import key_probe
from bridge_linux.version_gate import ClientInfo


class KeyProbeTests(unittest.TestCase):
    def test_denied_memory_never_runs_scanner_or_logs_account(self):
        with mock.patch.object(key_probe, 'check_client_version', return_value=ClientInfo('wechat', '4.1.13.29')), \
             mock.patch.object(key_probe, '_wechat_pids', return_value=[123]), \
             mock.patch.object(key_probe, 'find_accounts', return_value=[]), \
             mock.patch.object(key_probe, 'select_account_for_process', return_value=object()), \
             mock.patch.object(key_probe, 'db_page_map', return_value={'fixture.db': bytes(4096)}), \
             mock.patch.object(key_probe.os, 'open', side_effect=PermissionError(13, 'denied')), \
             mock.patch.object(key_probe, 'scan_process_memory') as scan:
            result = key_probe.probe()
        self.assertEqual(result['reason'], 'memory_access_denied')
        self.assertEqual(result['errno'], 13)
        self.assertEqual(result['verifiedKeyCount'], 0)
        self.assertNotIn('account', result)
        scan.assert_not_called()

    def test_multiple_processes_are_not_guessed(self):
        with mock.patch.object(key_probe, 'check_client_version', return_value=ClientInfo('wechat', '4.1.13.29')), \
             mock.patch.object(key_probe, '_wechat_pids', return_value=[1, 2]):
            self.assertEqual(key_probe.probe()['reason'], 'wechat_process_not_unique')
