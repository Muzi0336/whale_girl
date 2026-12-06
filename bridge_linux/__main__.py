from __future__ import annotations

import argparse
import json
import sys
from pathlib import Path

from .app_control import launch_wechat
from .atspi import AtspiWechat
from .db import find_accounts
from .version_gate import VersionGateError, check_client_version


def main(argv=None) -> int:
    parser = argparse.ArgumentParser(description="鲸鲸 Linux 微信桥")
    parser.add_argument("--self-check", action="store_true")
    parser.add_argument("--launch", action="store_true")
    parser.add_argument("--send", metavar="TEXT")
    parser.add_argument("--db-root", default=str(Path.home() / "文档" / "xwechat_files"))
    args = parser.parse_args(argv)

    try:
        client = check_client_version()
        accounts = find_accounts(Path(args.db_root))
        pid = launch_wechat(client.executable) if args.launch else None
        if args.send is not None:
            AtspiWechat().send_text(args.send)
        result = {
            "ok": True,
            "supported": True,
            "clientVersion": client.version,
            "accounts": len(accounts),
            "dbRoot": args.db_root,
            **({"pid": pid} if pid else {}),
        }
        print(json.dumps(result, ensure_ascii=False))
        return 0
    except (VersionGateError, RuntimeError, OSError, ValueError) as exc:
        print(json.dumps({"ok": False, "error": str(exc)}, ensure_ascii=False))
        return 2


if __name__ == "__main__":
    sys.exit(main())
