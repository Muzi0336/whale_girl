from __future__ import annotations

import json
import os
from dataclasses import dataclass
from pathlib import Path


@dataclass(frozen=True)
class Paths:
    app_root: Path
    config_home: Path
    data_home: Path

    @property
    def config_file(self) -> Path:
        return self.config_home / "config.json"

    @property
    def launcher_log(self) -> Path:
        return self.data_home / "linux-launcher.log"


def _expand(value: str) -> Path:
    return Path(os.path.expanduser(value)).resolve()


def resolve_paths(env=None) -> Paths:
    env = os.environ if env is None else env
    app_root = _expand(env.get("WHALE_APP_ROOT", "/opt/whale-girl"))
    if not app_root.exists():
        app_root = Path(__file__).resolve().parents[2]
    config_home = Path(env.get("WHALE_CONFIG_HOME") or Path(env.get("XDG_CONFIG_HOME") or Path.home() / ".config") / "whale-girl")
    data_home = Path(env.get("WHALE_DATA_HOME") or Path(env.get("XDG_DATA_HOME") or Path.home() / ".local" / "share") / "whale-girl")
    return Paths(app_root, config_home, data_home)


def core_environment(paths: Paths, env=None) -> dict[str, str]:
    env = os.environ if env is None else env
    out = dict(env)
    out["WHALE_CONFIG_HOME"] = str(paths.config_home)
    out["WHALE_DATA_HOME"] = str(paths.data_home)
    version = str(env.get("WHALE_PACKAGE_VERSION", "")).strip()
    if not version:
        try:
            version = str(json.loads((paths.app_root / "linux" / "package.json").read_text("utf-8"))["version"])
        except Exception:
            version = "0.1.0"
    out["WHALE_PACKAGE_VERSION"] = version
    return out
