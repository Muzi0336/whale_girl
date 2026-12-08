import json
import os
import tempfile
import unittest
from pathlib import Path
from unittest import mock

from linux.whale_gtk.paths import Paths, core_environment, resolve_paths
from linux.whale_gtk.service import BridgeController, ServiceController


class LinuxGtkTests(unittest.TestCase):
    def test_xdg_overrides(self):
        with tempfile.TemporaryDirectory() as tmp:
            paths = resolve_paths({
                "WHALE_APP_ROOT": tmp,
                "WHALE_CONFIG_HOME": os.path.join(tmp, "cfg"),
                "WHALE_DATA_HOME": os.path.join(tmp, "data"),
            })
            self.assertEqual(paths.config_file, Path(tmp) / "cfg" / "config.json")
            self.assertEqual(paths.data_home, Path(tmp) / "data")

    def test_core_environment_reads_package_version(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            (root / "linux").mkdir()
            (root / "linux" / "package.json").write_text(json.dumps({"version": "1.2.3"}), "utf-8")
            paths = Paths(root, root / "cfg", root / "data")
            env = core_environment(paths, {})
            self.assertEqual(env["WHALE_PACKAGE_VERSION"], "1.2.3")

    def test_installed_deb_uses_systemd_by_default(self):
        paths = Paths(Path("/opt/whale-girl"), Path("/tmp/cfg"), Path("/tmp/data"))
        with mock.patch("linux.whale_gtk.service.shutil.which", return_value="/usr/bin/systemctl"), \
             mock.patch.dict(os.environ, {}, clear=True):
            self.assertTrue(ServiceController(paths)._systemd_available())

    def test_bridge_start_detects_early_exit_during_startup_window(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            runtime_python = root / "runtime" / "python" / "python"
            runtime_python.parent.mkdir(parents=True)
            runtime_python.touch()
            paths = Paths(root, root / "cfg", root / "data")
            process = mock.Mock()
            process.poll.side_effect = [None, 1]
            with mock.patch("linux.whale_gtk.service.subprocess.Popen", return_value=process), \
                 mock.patch("linux.whale_gtk.service.time.sleep"):
                with self.assertRaisesRegex(RuntimeError, "linux-bridge.log"):
                    BridgeController(paths).start()
            (root / "data" / "linux-bridge.log").unlink()

    def test_bridge_stop_confirms_child_exit(self):
        paths = Paths(Path("/app"), Path("/cfg"), Path("/data"))
        controller = BridgeController(paths)
        process = mock.Mock()
        process.poll.return_value = None
        process.wait.return_value = 0
        controller.process = process

        self.assertEqual(controller.stop(), "微信桥已停止")
        process.send_signal.assert_called_once()
        process.wait.assert_called_once_with(timeout=8)
        self.assertIsNone(controller.process)

    def test_bridge_stop_escalates_and_confirms_forced_exit(self):
        paths = Paths(Path("/app"), Path("/cfg"), Path("/data"))
        controller = BridgeController(paths)
        process = mock.Mock(pid=456)
        process.poll.return_value = None
        process.wait.side_effect = [__import__("subprocess").TimeoutExpired("bridge", 8), 0]
        with mock.patch("linux.whale_gtk.service.os.killpg") as killpg:
            controller.process = process
            self.assertEqual(controller.stop(), "微信桥已停止")

        killpg.assert_called_once_with(456, __import__("signal").SIGTERM)
        self.assertIsNone(controller.process)


if __name__ == "__main__":
    unittest.main()
