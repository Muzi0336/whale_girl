"""Local key availability probe. Never serializes memory or keys."""

from __future__ import annotations

import os

from .daemon import _wechat_pids, configured_db_root, select_account_for_process
from .db import db_page_map, find_accounts, scan_process_memory
from .version_gate import check_client_version


def probe() -> dict:
    client = check_client_version()
    pids = _wechat_pids()
    if len(pids) != 1:
        return {"ok": False, "reason": "wechat_process_not_unique", "processCount": len(pids)}
    account = select_account_for_process(find_accounts(configured_db_root({})), {}, pids[0])
    if account is None:
        return {"ok": False, "reason": "account_not_unique"}
    result = {"ok": False, "clientVersion": client.version,
              "databaseCount": len(db_page_map(account)), "verifiedKeyCount": 0,
              "keysLogged": False, "memoryReadOnly": True}
    try:
        descriptor = os.open(f"/proc/{pids[0]}/mem", os.O_RDONLY)
        os.close(descriptor)
    except OSError as exc:
        return {**result, "reason": "memory_access_denied", "errno": exc.errno}
    try:
        diagnostics = {}
        keys = scan_process_memory(pids[0], account, diagnostics=diagnostics)
    except (OSError, RuntimeError):
        return {**result, "reason": "memory_scan_failed"}
    reason = "verified_keys_available" if keys else "no_verified_keys"
    if not keys and not diagnostics.get('scanComplete'):
        reason = "scan_incomplete"
    return {**result, "ok": bool(keys), "verifiedKeyCount": len(keys),
            "reason": reason, "scan": diagnostics}


def main() -> int:
    import json

    try:
        result = probe()
    except (RuntimeError, OSError, ValueError):
        result = {"ok": False, "reason": "probe_failed", "keysLogged": False}
    print(json.dumps(result, ensure_ascii=False))
    return 0 if result.get("ok") else 3


if __name__ == "__main__":
    raise SystemExit(main())
