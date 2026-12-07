"""Minimal long-running Linux WeChat bridge.

It uses read-only process memory for database-key discovery, read-only SQLCipher
copies for message polling, and AT-SPI for text delivery.
"""

from __future__ import annotations

import json
import os
import signal
import time
import urllib.request
from pathlib import Path

from .app_control import launch_wechat
from .atspi import AtspiWechat
from .db import Account, decrypt_account, find_accounts, read_messages, read_sessions, scan_process_memory
from .version_gate import check_client_version

STOP = False


def _stop(*_args):
    global STOP
    STOP = True


def _config_file() -> Path:
    configured = os.environ.get("WHALE_CONFIG_HOME")
    if configured:
        return Path(configured) / "config.json"
    xdg = Path(os.environ.get("XDG_CONFIG_HOME") or Path.home() / ".config")
    return xdg / "whale-girl" / "config.json"


def _state_file() -> Path:
    configured = os.environ.get("WHALE_DATA_HOME")
    base = Path(configured) if configured else Path(os.environ.get("XDG_DATA_HOME") or Path.home() / ".local" / "share") / "whale-girl"
    base.mkdir(parents=True, exist_ok=True)
    return base / "wechat-linux-bridge-state.json"


def _load_json(path: Path, fallback):
    try:
        return json.loads(path.read_text("utf-8"))
    except Exception:
        return fallback


def _post(path: str, body: dict, token: str = ""):
    data = json.dumps(body, ensure_ascii=False).encode("utf-8")
    headers = {"Content-Type": "application/json"}
    if token:
        headers["x-bot-token"] = token
    request = urllib.request.Request("http://127.0.0.1:8787" + path, data=data, headers=headers, method="POST")
    with urllib.request.urlopen(request, timeout=120) as response:
        return json.loads(response.read().decode("utf-8"))


def _heartbeat(account: Account, pid: int):
    try:
        _post("/api/bridge/heartbeat", {
            "platform": "wechat",
            "uia": True,
            "rest": True,
            "listener": True,
            "ffmpeg": False,
            "account": account.account,
            "account_wxid": account.account.rsplit("_", 1)[0],
            "account_ok": True,
            "account_why": "linux-atspi",
            "wechat_pid": pid,
            "window": "atspi",
        })
    except Exception:
        pass


def _find_wechat_pid() -> int:
    for entry in Path("/proc").iterdir():
        if not entry.name.isdigit():
            continue
        try:
            comm = (entry / "comm").read_text("utf-8").strip().lower()
        except OSError:
            continue
        if comm in {"wechat", "weixin"}:
            return int(entry.name)
    return 0


def _can_read_memory(pid: int) -> bool:
    try:
        fd = os.open(f"/proc/{pid}/mem", os.O_RDONLY)
    except OSError:
        return False
    os.close(fd)
    return True


def _stop_wechat(pid: int) -> None:
    try:
        os.kill(pid, signal.SIGTERM)
    except OSError:
        return
    for _ in range(20):
        if _find_wechat_pid() != pid:
            return
        time.sleep(0.2)
    try:
        os.kill(pid, signal.SIGKILL)
    except OSError:
        pass


def run() -> int:
    signal.signal(signal.SIGTERM, _stop)
    signal.signal(signal.SIGINT, _stop)
    client = check_client_version()
    accounts = find_accounts(Path.home() / "文档" / "xwechat_files")
    if not accounts:
        raise RuntimeError("没有找到 Linux 微信账号目录")
    account = accounts[0]
    print(f"[bridge] client={client.version} account={account.account}", flush=True)
    pid = _find_wechat_pid()
    launched = False
    if pid and not _can_read_memory(pid):
        print(f"[bridge] existing wechat pid={pid} is not memory-readable; restarting under bridge", flush=True)
        _stop_wechat(pid)
        pid = 0
    if not pid:
        pid = launch_wechat(client.executable)
        launched = True
        print(f"[bridge] launched wechat pid={pid}", flush=True)
        time.sleep(8)
    else:
        print(f"[bridge] existing wechat pid={pid}", flush=True)
    keys = scan_process_memory(pid, account, marker_only=True)
    if not keys:
        hint = "由桥接启动并保持父进程关系" if launched else "关闭微信后从鲸鲸重新启动"
        raise RuntimeError(f"未找到 SQLCipher 密钥；请确认微信已登录，并{hint}")
    print(f"[bridge] database keys={len(keys)}", flush=True)
    workdir = decrypt_account(account, keys)
    print(f"[bridge] decrypted workspace={workdir}", flush=True)
    state_path = _state_file()
    state = _load_json(state_path, {"last": {}})
    sender = AtspiWechat()
    config = _load_json(_config_file(), {})
    token = str(((config.get("gateway") or {}).get("wechat") or {}).get("inboundToken") or "")
    own = account.account.rsplit("_", 1)[0]
    print("[bridge] polling started", flush=True)
    while not STOP:
        _heartbeat(account, pid)
        sessions = read_sessions(workdir)
        changed = False
        for session in sessions:
            username = session["username"]
            if not username or username == own:
                continue
            last_seen = int((state.get("last") or {}).get(username) or 0)
            messages = read_messages(workdir, username, limit=50)
            for message in messages:
                if message["local_id"] <= last_seen or message["sender_username"] == own:
                    continue
                if message["type"] != "文本":
                    continue
                payload = {
                    "chat_id": username,
                    "chat_type": "group" if username.endswith("@chatroom") else "private",
                    "user_id": message["sender_username"] or "unknown",
                    "senderId": message["sender_username"] or "unknown",
                    "senderName": message["sender_username"] or ("群友" if username.endswith("@chatroom") else "微信好友"),
                    "text": message["content"],
                    "msg_id": f"{username}:{message['shard']}:{message['local_id']}",
                    "chat_title": session.get("summary") if username.endswith("@chatroom") else "",
                }
                try:
                    result = _post("/webhook/wechat", payload, token)
                    for bubble in result.get("bubbles") or ([result["reply"]] if result.get("reply") else []):
                        sender.send_text(str(bubble))
                    print(f"[bridge] handled chat={username} msg={message['local_id']} action={result.get('action')}", flush=True)
                except Exception as exc:
                    print(f"[bridge] send failed chat={username} msg={message['local_id']}: {type(exc).__name__}: {exc}", flush=True)
                state.setdefault("last", {})[username] = message["local_id"]
                changed = True
        if changed:
            state_path.write_text(json.dumps(state, ensure_ascii=False, indent=2), "utf-8")
        time.sleep(2)
    return 0
