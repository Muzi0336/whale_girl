from __future__ import annotations

import argparse
import json
import os
import sys
import time
from pathlib import Path

from .app_control import launch_wechat
from .atspi import AtspiWechat
from .db import find_accounts, scan_process_memory
from .daemon import run as run_daemon
from .version_gate import VersionGateError, check_client_version


def main(argv=None) -> int:
    parser = argparse.ArgumentParser(description="鲸鲸 Linux 微信桥")
    parser.add_argument("--self-check", action="store_true")
    parser.add_argument("--launch", action="store_true")
    parser.add_argument("--memory-scan", action="store_true")
    parser.add_argument("--pid", type=int)
    parser.add_argument("--wait-seconds", type=float, default=8.0)
    parser.add_argument("--daemon", action="store_true")
    parser.add_argument("--send", metavar="TEXT")
    parser.add_argument("--db-root", default=str(Path.home() / "文档" / "xwechat_files"))
    args = parser.parse_args(argv)

    try:
        if args.daemon:
            return run_daemon()
        client = check_client_version()
        accounts = find_accounts(Path(args.db_root))
        pid = launch_wechat(client.executable) if args.launch else args.pid
        memory_keys = 0
        if args.memory_scan:
            if not pid:
                raise RuntimeError("内存扫描需要 --pid，或与 --launch 一起使用")
            if not accounts:
                raise RuntimeError("没有找到微信账号目录")
            if args.launch and args.wait_seconds > 0:
                time.sleep(min(30.0, args.wait_seconds))
            memory_keys = len(scan_process_memory(
                pid,
                accounts[0],
                marker_only=os.environ.get("WHALE_MEMORY_SCAN_FULL") != "1",
            ))
        if args.send is not None:
            AtspiWechat().send_text(args.send)
        result = {
            "ok": True,
            "supported": True,
            "clientVersion": client.version,
            "accounts": len(accounts),
            "dbRoot": args.db_root,
            **({"pid": pid} if pid else {}),
            **({"memoryKeys": memory_keys} if args.memory_scan else {}),
        }
        print(json.dumps(result, ensure_ascii=False))
        return 0
    except (VersionGateError, RuntimeError, OSError, ValueError) as exc:
        print(json.dumps({"ok": False, "error": str(exc)}, ensure_ascii=False))
        return 2


if __name__ == "__main__":
    sys.exit(main())
