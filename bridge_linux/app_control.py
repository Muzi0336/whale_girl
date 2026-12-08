"""Launch helpers for the Linux WeChat desktop client."""

from __future__ import annotations

import os
import shutil
import subprocess


def launch_wechat(executable: str | None = None) -> int:
    exe = executable or shutil.which("wechat") or ""
    if not exe:
        raise RuntimeError("未找到 Linux 微信客户端")
    env = dict(os.environ)
    # Qt only exports the accessibility tree when one of these is enabled.
    env["QT_LINUX_ACCESSIBILITY_ALWAYS_ON"] = "1"
    env["QT_ACCESSIBILITY"] = "1"
    proc = subprocess.Popen(
        [exe],
        env=env,
        stdin=subprocess.DEVNULL,
        stdout=subprocess.DEVNULL,
        stderr=subprocess.DEVNULL,
        start_new_session=True,
    )
    return int(proc.pid)
