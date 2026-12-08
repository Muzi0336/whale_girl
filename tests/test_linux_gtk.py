import json
import os
import sys
import tempfile
import unittest
from pathlib import Path
from unittest import mock

from linux.whale_gtk.paths import Paths, core_environment, resolve_paths
from linux.whale_gtk.service import ServiceController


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

    @unittest.skipUnless(sys.platform == "linux", "requires Linux installation paths")
    def test_installed_deb_uses_systemd_by_default(self):
        paths = Paths(Path("/opt/whale-girl"), Path("/tmp/cfg"), Path("/tmp/data"))
        with mock.patch("linux.whale_gtk.service.shutil.which", return_value="/usr/bin/systemctl"), \
             mock.patch.dict(os.environ, {}, clear=True):
            self.assertTrue(ServiceController(paths)._systemd_available())


if __name__ == "__main__":
    unittest.main()
