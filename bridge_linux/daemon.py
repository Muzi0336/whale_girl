"""Long-running Linux WeChat bridge with read-only database and AT-SPI access."""

from __future__ import annotations

import hashlib
import atexit
import json
import os
import queue
import secrets
import signal
import threading
import time
import urllib.error
import urllib.request
from pathlib import Path

from .app_control import spawn_wechat
from .atspi import AtspiBridgeError, AtspiWechat, is_filehelper_title
from .db import (
    Account,
    bridge_snapshot_keys,
    decrypt_account,
    find_accounts,
    read_messages,
    read_sessions,
    refresh_account,
    scan_process_memory,
    message_database_paths,
)
from .paths import bridge_outbox_file, bridge_state_file, kernel_base_url, secure_dir
from .settings import inbound_token, load_config, sending_enabled
from .version_gate import check_client_version

STOP = False
STATE_VERSION = 2
OUTBOX_VERSION = 1
ATSPI_TEST_CHAT = "文件传输助手"
DB_RETRY_SECONDS = 10
DB_POLL_INTERVAL_SECONDS = 1
DB_SCAN_PRIORITY = 19


class KernelHttpError(RuntimeError):
    def __init__(self, status: int, path: str):
        super().__init__(f"内核接口 HTTP {status}")
        self.status = status
        self.path = path


def failure_diagnostic(exc: Exception) -> tuple[str, str]:
    if isinstance(exc, KernelHttpError):
        return f"http_{int(exc.status)}", str(exc.path)
    code = str(getattr(exc, "code", "") or type(exc).__name__)
    if isinstance(exc, OSError) and exc.errno:
        code = f"{code}:errno_{int(exc.errno)}"
    return code, ""


def _stop(*_args):
    global STOP
    STOP = True


def _database_scan_failure(exc: Exception) -> str:
    message = str(exc)
    if isinstance(exc, PermissionError) or "Permission" in message or "权限" in message:
        return "memory_permission_denied"
    return "database_key_unavailable"


def _scan_database_snapshot(pid: int, account: Account) -> tuple[Path | None, str, int]:
    started = time.monotonic()
    try:
        try:
            os.nice(DB_SCAN_PRIORITY)
        except OSError:
            pass
        keys = bridge_snapshot_keys(scan_process_memory(pid, account, marker_only=True))
        if not keys:
            return None, "database_key_unavailable", int((time.monotonic() - started) * 1000)
        if "session/session.db" not in keys or not message_database_paths(keys):
            return None, "database_key_unavailable", int((time.monotonic() - started) * 1000)
        workdir = decrypt_account(account, keys)
        return workdir, "", int((time.monotonic() - started) * 1000)
    except (RuntimeError, OSError) as exc:
        return None, _database_scan_failure(exc), int((time.monotonic() - started) * 1000)
    except Exception:
        return None, "database_key_unavailable", int((time.monotonic() - started) * 1000)


def _start_database_scan(pid: int, account: Account) -> queue.Queue:
    result: queue.Queue = queue.Queue(maxsize=1)

    def scan() -> None:
        result.put(_scan_database_snapshot(pid, account))

    threading.Thread(target=scan, name="wechat-db-key-scan", daemon=True).start()
    return result


def _stop_managed_wechat(process) -> None:
    if process is None:
        return
    try:
        os.killpg(process.pid, signal.SIGTERM)
        if process.poll() is None:
            process.wait(timeout=8)
    except Exception:
        try:
            os.killpg(process.pid, signal.SIGKILL)
            if process.poll() is None:
                process.wait(timeout=3)
        except Exception:
            pass


def _launch_managed_wechat(executable: str, *, timeout: float = 20.0):
    if _wechat_pids():
        raise RuntimeError(
            "检测到已运行的微信。为确保数据库只读权限，请先退出微信，再从鲸鲸启动微信桥"
        )
    process = spawn_wechat(executable)
    deadline = time.monotonic() + timeout
    while time.monotonic() < deadline and not STOP:
        if process.poll() is not None:
            raise RuntimeError("微信启动后立即退出")
        if process.pid in _wechat_pids():
            return process
        time.sleep(0.1)
    _stop_managed_wechat(process)
    raise RuntimeError("等待受控启动的微信进程超时")


def _load_json(path: Path, fallback):
    try:
        value = json.loads(path.read_text("utf-8"))
        return value if isinstance(value, type(fallback)) else fallback
    except (OSError, ValueError, TypeError, json.JSONDecodeError):
        return fallback


def _state_default() -> dict:
    return {"version": STATE_VERSION, "db": {}, "atspi": {}}


def load_state(path: Path | None = None) -> dict:
    state = _load_json(path or bridge_state_file(), _state_default())
    if not isinstance(state, dict) or state.get("version") != STATE_VERSION:
        return _state_default()
    state.setdefault("db", {})
    state.setdefault("atspi", {})
    if not isinstance(state["db"], dict) or not isinstance(state["atspi"], dict):
        return _state_default()
    return state


def _write_private_json(target: Path, payload: dict) -> None:
    target = Path(target)
    secure_dir(target.parent)
    serialized = json.dumps(payload, ensure_ascii=False, indent=2, sort_keys=True)
    flags = os.O_WRONLY | os.O_CREAT | os.O_EXCL | getattr(os, "O_NOFOLLOW", 0)
    descriptor = None
    temporary = None
    for _attempt in range(5):
        candidate = target.with_name(
            f".{target.name}.{os.getpid()}.{secrets.token_hex(8)}.tmp"
        )
        try:
            descriptor = os.open(candidate, flags, 0o600)
            temporary = candidate
            break
        except FileExistsError:
            continue
    if descriptor is None or temporary is None:
        raise OSError("无法创建唯一临时文件")
    try:
        with os.fdopen(descriptor, "w", encoding="utf-8") as output:
            output.write(serialized)
            output.flush()
            os.fsync(output.fileno())
        os.replace(temporary, target)
    finally:
        try:
            temporary.unlink()
        except OSError:
            pass


def write_state(state: dict, path: Path | None = None) -> None:
    _write_private_json(Path(path or bridge_state_file()), state)


def _outbox_default() -> dict:
    return {"version": OUTBOX_VERSION, "items": {}}


def load_outbox(path: Path | None = None) -> dict:
    target = Path(path or bridge_outbox_file())
    if not target.exists():
        return _outbox_default()
    try:
        outbox = json.loads(target.read_text("utf-8"))
    except (OSError, ValueError, TypeError, json.JSONDecodeError) as exc:
        raise RuntimeError("outbox 无法读取，拒绝回放或重建") from exc
    if not isinstance(outbox, dict) or outbox.get("version") != OUTBOX_VERSION:
        raise RuntimeError("outbox 版本或结构无效，拒绝回放或重建")
    items = outbox.get("items")
    if not isinstance(items, dict):
        raise RuntimeError("outbox items 结构无效，拒绝回放或重建")
    return {"version": OUTBOX_VERSION, "items": items}


def write_outbox(outbox: dict, path: Path | None = None) -> None:
    _write_private_json(Path(path or bridge_outbox_file()), outbox)


def outbox_key(source: str, msg_id: str) -> str:
    return hashlib.sha256(
        (str(source) + "\0" + str(msg_id)).encode("utf-8")
    ).hexdigest()


def outbox_reply(result: dict) -> dict:
    bubbles = result.get("bubbles")
    if not isinstance(bubbles, list):
        bubbles = [result.get("reply")] if result.get("reply") else []
    return {
        "reply": str(result.get("reply") or ""),
        "bubbles": [str(item) for item in bubbles if isinstance(item, str) and item.strip()],
    }


def put_outbox(
    outbox: dict,
    *,
    source: str,
    msg_id: str,
    target: str,
    result: dict,
    status: str = "pending",
) -> str:
    key = outbox_key(source, msg_id)
    outbox.setdefault("items", {})[key] = {
        "source": str(source),
        "target": str(target or ""),
        "status": str(status),
        "reply": outbox_reply(result),
    }
    return key


def set_outbox_status(outbox: dict, key: str, status: str) -> None:
    item = outbox.setdefault("items", {}).get(key)
    if isinstance(item, dict):
        item["status"] = str(status)


def remove_outbox_item(outbox: dict, key: str) -> None:
    outbox.setdefault("items", {}).pop(str(key), None)


def _post(path: str, body: dict, token: str = "", base_url: str | None = None, timeout: float = 120):
    payload = dict(body)
    payload.setdefault("local", True)
    data = json.dumps(payload, ensure_ascii=False).encode("utf-8")
    headers = {
        "Content-Type": "application/json",
        "x-whale-bridge": "1",
    }
    if token:
        headers["x-bot-token"] = token
    base = str(base_url or kernel_base_url()).rstrip("/")
    request = urllib.request.Request(base + path, data=data, headers=headers, method="POST")
    opener = urllib.request.build_opener(urllib.request.ProxyHandler({}))
    try:
        with opener.open(request, timeout=timeout) as response:
            status = int(getattr(response, "status", 0))
            body_bytes = response.read()
    except urllib.error.HTTPError as exc:
        raise KernelHttpError(int(exc.code), path) from exc
    except (urllib.error.URLError, OSError) as exc:
        raise RuntimeError(f"内核请求失败：{type(exc).__name__}") from exc
    if status < 200 or status >= 300:
        raise KernelHttpError(status, path)
    try:
        result = json.loads(body_bytes.decode("utf-8"))
    except (UnicodeDecodeError, ValueError) as exc:
        raise RuntimeError("内核返回无效 JSON") from exc
    if not isinstance(result, dict):
        raise RuntimeError("内核返回非对象 JSON")
    return result


def _heartbeat(
    account: Account | None,
    pid: int,
    *,
    token: str,
    atspi_ready: bool,
    db_ready: bool,
    state_code: str,
):
    body = {
        "platform": "wechat",
        "uia": atspi_ready,
        "rest": db_ready,
        # Current accessibility snapshots lack sender/direction metadata and
        # never reach the inbound webhook; only the database is a listener.
        "listener": db_ready,
        "ffmpeg": False,
        "account": account.account if account else "",
        "account_wxid": account.account.rsplit("_", 1)[0] if account else "",
        "account_ok": bool(account),
        "account_why": state_code,
        "wechat_pid": pid,
        "window": "atspi" if atspi_ready else "x11_no_accessibility",
        "bridge_elevated": False,
        "local": True,
    }
    return _post("/api/bridge/heartbeat", body, token=token, timeout=8)


def _wechat_pids() -> list[int]:
    out = []
    for entry in Path("/proc").iterdir():
        if not entry.name.isdigit():
            continue
        try:
            comm = (entry / "comm").read_text("utf-8").strip().lower()
        except OSError:
            continue
        if comm in {"wechat", "weixin"}:
            out.append(int(entry.name))
    return sorted(out)


def _pid_is_wechat(pid: int) -> bool:
    try:
        return Path(f"/proc/{int(pid)}/comm").read_text("utf-8").strip().lower() in {"wechat", "weixin"}
    except OSError:
        return False


def _select_account(accounts: list[Account], config: dict) -> Account | None:
    if not accounts:
        return None
    wanted = str(((config.get("wechat") or {}).get("account")) or "").strip()
    if not wanted:
        return accounts[0]
    exact = [item for item in accounts if item.account == wanted]
    if exact:
        return exact[0]
    prefix = [item for item in accounts if item.account.startswith(wanted)]
    return prefix[0] if len(prefix) == 1 else None


def configured_db_root(config: dict) -> Path:
    configured = str(os.environ.get("WHALE_WECHAT_DB_DIR") or "").strip()
    if not configured:
        configured = str(((config.get("wechat") or {}).get("dbDir")) or "").strip()
    if configured:
        return Path(configured).expanduser()
    home = Path.home()
    candidates = [
        home / "文档" / "xwechat_files",
        home / "Documents" / "xwechat_files",
        home / ".local" / "share" / "wechat" / "xwechat_files",
        home / "xwechat_files",
    ]
    for candidate in candidates:
        if find_accounts(candidate):
            return candidate
    return candidates[0]


def _active_accounts(pid: int, accounts: list[Account]) -> list[Account]:
    observed = set()
    for source in (Path(f"/proc/{pid}/fd"), Path(f"/proc/{pid}/maps")):
        try:
            entries = source.iterdir() if source.is_dir() else [source]
        except OSError:
            continue
        for entry in entries:
            try:
                text = str(entry.readlink()) if entry.is_symlink() else entry.read_text("utf-8")
            except OSError:
                continue
            for account in accounts:
                marker = str(account.db_storage)
                if marker in text:
                    observed.add(account.account)
    return [account for account in accounts if account.account in observed]


def select_account_for_process(accounts: list[Account], config: dict, pid: int) -> Account | None:
    wanted = str(((config.get("wechat") or {}).get("account")) or "").strip()
    if wanted:
        selected = _select_account(accounts, config)
        if selected is None:
            return None
        active = _active_accounts(pid, accounts)
        if active and selected.account not in {item.account for item in active}:
            return None
        return selected
    active = _active_accounts(pid, accounts)
    if len(active) == 1:
        return active[0]
    if len(active) > 1:
        return None
    if len(accounts) == 1:
        return accounts[0]
    return None


def _safe_label(value: str) -> str:
    return hashlib.sha256(str(value or "").encode("utf-8")).hexdigest()[:12]


def _accessibility_hashes(messages: tuple[str, ...]) -> list[str]:
    return [
        hashlib.sha256(str(message or "").strip().encode("utf-8")).hexdigest()
        for message in messages
    ]


def plan_accessibility_messages(
    entry: dict | None,
    title: str,
    messages: tuple[str, ...],
) -> tuple[list[dict], dict, bool]:
    """Plan new current-chat messages without persisting their body."""
    hashes = _accessibility_hashes(messages)
    chat_key = _safe_label(title)
    if entry is None:
        return [], {
            "chat_key": chat_key,
            "tail": hashes[-80:],
            "next_seq": 1,
        }, True

    previous = [str(value) for value in entry.get("tail", []) if value]
    overlap = 0
    for size in range(min(len(previous), len(hashes)), 0, -1):
        if previous[-size:] == hashes[:size]:
            overlap = size
            break
    if previous and hashes and overlap == 0:
        return [], {
            **entry,
            "chat_key": chat_key,
            "tail": hashes[-80:],
        }, True

    next_seq = max(1, int(entry.get("next_seq") or 1))
    planned = []
    for offset, text in enumerate(messages[overlap:]):
        planned.append({
            "text": text,
            "fingerprint": hashes[overlap + offset],
            "msg_id": f"atspi:{chat_key}:{next_seq + offset}",
            "index": overlap + offset,
        })
    return planned, dict(entry), False


def commit_accessibility_message(
    entry: dict,
    title: str,
    messages: tuple[str, ...],
    index: int,
) -> dict:
    hashes = _accessibility_hashes(messages)
    return {
        **entry,
        "chat_key": _safe_label(title),
        "tail": hashes[: index + 1][-80:],
        "next_seq": max(1, int(entry.get("next_seq") or 1)) + 1,
    }


def _message_order(message: dict) -> tuple[int, int, int]:
    return (
        int(message.get("sort_seq") or 0),
        int(message.get("create_time") or 0),
        int(message.get("local_id") or 0),
    )


def _db_entry(state: dict, username: str) -> dict | None:
    key = _safe_label(username)
    value = state["db"].get(key)
    return value if isinstance(value, dict) else None


def _commit_db_entry(state: dict, username: str, message: dict) -> None:
    state["db"][_safe_label(username)] = {
        "order": list(_message_order(message)),
        "shard": str(message.get("shard") or ""),
        "msg_id": str(message.get("msg_id") or ""),
    }


def _db_has_newer(entry: dict | None, message: dict) -> bool:
    if not entry:
        return True
    try:
        previous = tuple(int(value) for value in entry.get("order", []))
    except (TypeError, ValueError):
        return True
    current = _message_order(message)
    if current != previous:
        return current > previous
    return str(message.get("shard") or "") > str(entry.get("shard") or "")


def database_message_actionable(message: dict, own_username: str) -> bool:
    sender = str(message.get("sender_username") or "")
    return (
        str(message.get("type") or "") == "文本"
        and bool(sender)
        and sender != str(own_username or "")
        and not sender.startswith("gh_")
    )


def database_message_decision(entry: dict | None, message: dict, own_username: str) -> str:
    if not _db_has_newer(entry, message):
        return "stale"
    if not database_message_actionable(message, own_username):
        return "skip"
    return "process"


def pending_reply_decision(pending, sender_enabled: bool) -> str:
    if pending is None:
        return "commit"
    return "send" if sender_enabled else "defer"


def outbox_record_decision(record, sender_enabled: bool) -> str:
    if not isinstance(record, dict):
        return "new"
    status = str(record.get("status") or "")
    if status == "uncertain":
        return "blocked"
    if status == "sending":
        return "blocked"
    if status == "confirmed":
        return "confirmed"
    if status == "pending":
        return "send" if sender_enabled else "defer"
    return "blocked"


def db_chat_owned_by_atspi(username: str, atspi_owns_filehelper: bool) -> bool:
    return bool(atspi_owns_filehelper and str(username or "") == "filehelper")


def _inbound_payload(title: str, text: str, msg_id: str) -> dict:
    return {
        "chat_id": "filehelper",
        "chat_type": "private",
        "user_id": "filehelper",
        "senderId": "filehelper",
        "sender_id": "filehelper",
        "senderName": title,
        "nickname": title,
        "text": text,
        "msg_id": msg_id,
        "at_me": True,
        "chat_title": "",
        "local": True,
    }


def _send_reply(sender: AtspiWechat, title: str, result: dict) -> str:
    bubbles = result.get("bubbles")
    if not isinstance(bubbles, list):
        bubbles = [result.get("reply")] if result.get("reply") else []
    sent_any = False
    for bubble in bubbles:
        if not isinstance(bubble, str) or not bubble.strip():
            continue
        outcome = sender.send_text(
            bubble,
            title,
            submit_method="auto",
            verify_timeout=3.0,
        )
        if outcome.status == "uncertain":
            return "uncertain"
        if outcome.status not in {"sent"}:
            return "uncertain" if sent_any else outcome.status
        sent_any = True
    return "sent"


def run(*, manage_wechat: bool = False) -> int:
    signal.signal(signal.SIGTERM, _stop)
    signal.signal(signal.SIGINT, _stop)
    client = check_client_version()
    pids = _wechat_pids()
    managed_process = None
    if manage_wechat:
        managed_process = _launch_managed_wechat(client.executable)
        atexit.register(_stop_managed_wechat, managed_process)
        pids = [managed_process.pid]
    if not pids:
        raise RuntimeError("没有检测到已登录的 Linux 微信；请从鲸鲸启动微信桥")
    if len(pids) > 1:
        raise RuntimeError("检测到多个微信主进程，拒绝猜测账号")
    pid = pids[0]
    config = load_config()
    accounts = find_accounts(configured_db_root(config))
    account = select_account_for_process(accounts, config, pid)
    if account is None:
        raise RuntimeError("没有可用的 Linux 微信账号目录，或配置账号无法唯一匹配")
    token = inbound_token(config)
    if not token:
        raise RuntimeError("gateway_wechat_inbound_token_empty：显式空 token，拒绝调用本地 webhook")
    state_path = bridge_state_file()
    state = load_state(state_path)
    outbox_path = bridge_outbox_file()
    outbox = load_outbox(outbox_path)
    atspi = AtspiWechat()
    sender_enabled = sending_enabled(config)
    workdir: Path | None = None
    permission_code = "database_key_unavailable"
    next_key_scan = time.monotonic()
    key_scan_result: queue.Queue | None = None
    key_scan_started = 0.0
    print(
        f"[bridge] started pid={pid} account={_safe_label(account.account)} "
        f"db={'ready' if workdir else permission_code or 'unavailable'} send={'enabled' if sender_enabled else 'disabled'}",
        flush=True,
    )
    outbox_cleanup: list[str] = []
    last_slow_log = 0.0
    while not STOP:
        cycle_started = time.monotonic()
        if not _pid_is_wechat(pid):
            raise RuntimeError("微信进程已退出或 PID 已变化；桥接停止，不会重启微信")
        try:
            sender_enabled = sending_enabled(load_config())
        except (OSError, ValueError, TypeError):
            sender_enabled = False
        if key_scan_result is not None:
            try:
                workdir, permission_code, scan_elapsed_ms = key_scan_result.get_nowait()
            except queue.Empty:
                pass
            else:
                key_scan_result = None
                if workdir:
                    print(f"[bridge] database became ready scan_ms={scan_elapsed_ms}", flush=True)
                else:
                    print(
                        f"[bridge] database key scan failed reason={permission_code} scan_ms={scan_elapsed_ms}",
                        flush=True,
                    )
                next_key_scan = time.monotonic() + DB_RETRY_SECONDS
                key_scan_started = 0.0
        if workdir is None and key_scan_result is None and time.monotonic() >= next_key_scan:
            key_scan_result = _start_database_scan(pid, account)
            key_scan_started = time.monotonic()
        atspi_state = atspi.inspect(ATSPI_TEST_CHAT)
        atspi_ready = bool(atspi_state.get("ok") and atspi_state.get("sendReady"))
        state_code = permission_code or "database_key_unavailable"
        if workdir:
            state_code = "database_ready"
        elif not atspi_ready:
            state_code = str(atspi_state.get("reason") or "atspi_unavailable")
        try:
            _heartbeat(
                account,
                pid,
                token=token,
                atspi_ready=atspi_ready,
                db_ready=bool(workdir),
                state_code=state_code,
            )
        except Exception as exc:
            code, api_path = failure_diagnostic(exc)
            suffix = f" path={api_path}" if api_path else ""
            print(f"[bridge] heartbeat failed code={code}{suffix}", flush=True)

        changed = False
        atspi_owns_filehelper = (
            workdir is None
            and atspi_ready
            and is_filehelper_title(atspi_state.get("currentChat", ""))
        )
        if atspi_owns_filehelper:
            try:
                title, messages = atspi.read_current_messages(ATSPI_TEST_CHAT)
                chat_key = _safe_label(title)
                entry = state["atspi"].get(chat_key)
                planned, next_entry, reset = plan_accessibility_messages(entry, title, messages)
                if reset:
                    state["atspi"][chat_key] = next_entry
                    changed = True
                elif planned:
                    # Accessibility list items have no reliable direction or sender
                    # identity. They are observed for diagnostics only; do not feed
                    # them into the reply pipeline or they can loop on our own sends.
                    state["atspi"][chat_key] = commit_accessibility_message(
                        next_entry, title, messages, int(planned[0]["index"])
                    )
                    changed = True
            except Exception as exc:
                print(
                    f"[bridge] atspi receive failed type={type(exc).__name__} "
                    f"reason={getattr(exc, 'code', 'error')}",
                    flush=True,
                )

        if workdir is not None:
            try:
                if refresh_account(account, keys, workdir):
                    pass
                sessions = read_sessions(workdir, strict=True)
                for session in sessions:
                    username = str(session.get("username") or "")
                    if not username:
                        continue
                    if db_chat_owned_by_atspi(username, atspi_owns_filehelper):
                        continue
                    messages = read_messages(workdir, username, limit=50, strict=True)
                    entry = _db_entry(state, username)
                    if entry is None:
                        if messages:
                            _commit_db_entry(state, username, messages[-1])
                            changed = True
                        continue
                    for message in messages:
                        message_decision = database_message_decision(
                            entry,
                            message,
                            account.account.rsplit("_", 1)[0],
                        )
                        if message_decision == "stale":
                            continue
                        if message_decision == "skip":
                            _commit_db_entry(state, username, message)
                            entry = _db_entry(state, username)
                            changed = True
                            continue
                        msg_id = str(message.get("msg_id") or "")
                        if not msg_id:
                            continue
                        key = outbox_key("db", msg_id)
                        record = outbox.setdefault("items", {}).get(key)
                        record_decision = outbox_record_decision(record, sender_enabled)
                        if record_decision == "blocked":
                            break
                        if record_decision == "confirmed":
                            _commit_db_entry(state, username, message)
                            entry = _db_entry(state, username)
                            outbox_cleanup.append(key)
                            changed = True
                            continue
                        if record_decision == "new":
                            title = ATSPI_TEST_CHAT if username == "filehelper" else ""
                            payload = {
                                "chat_id": username,
                                "chat_type": "group" if username.endswith("@chatroom") else "private",
                                "user_id": str(message.get("sender_username") or "unknown"),
                                "senderId": str(message.get("sender_username") or "unknown"),
                                "sender_id": str(message.get("sender_username") or "unknown"),
                                "senderName": str(message.get("sender_username") or "微信好友"),
                                "nickname": str(message.get("sender_username") or "微信好友"),
                                "text": str(message.get("content") or ""),
                                "msg_id": msg_id,
                                "chat_title": "",
                                "local": True,
                            }
                            result = _post("/webhook/wechat", payload, token=token)
                            if result.get("ok") is not True:
                                raise RuntimeError("webhook business failure")
                            if result.get("action") == "reply" and result.get("reply"):
                                key = put_outbox(
                                    outbox,
                                    source="db",
                                    msg_id=msg_id,
                                    target=title,
                                    result=result,
                                    status="pending",
                                )
                                write_outbox(outbox, outbox_path)
                                record = outbox["items"][key]
                            if not isinstance(record, dict):
                                _commit_db_entry(state, username, message)
                                entry = _db_entry(state, username)
                                changed = True
                                continue
                            record_decision = outbox_record_decision(record, sender_enabled)
                        if record_decision == "defer":
                            break
                        if record_decision == "blocked":
                            break
                        if record_decision == "send":
                            if not is_filehelper_title(str(record.get("target") or "")):
                                break
                            set_outbox_status(outbox, key, "sending")
                            write_outbox(outbox, outbox_path)
                            status = _send_reply(atspi, record["target"], record["reply"])
                            if status == "uncertain":
                                set_outbox_status(outbox, key, "uncertain")
                                write_outbox(outbox, outbox_path)
                                break
                            if status != "sent":
                                set_outbox_status(outbox, key, "pending")
                                write_outbox(outbox, outbox_path)
                                break
                            set_outbox_status(outbox, key, "confirmed")
                            write_outbox(outbox, outbox_path)
                        _commit_db_entry(state, username, message)
                        entry = _db_entry(state, username)
                        outbox_cleanup.append(key)
                        changed = True
            except Exception as exc:
                code, api_path = failure_diagnostic(exc)
                suffix = f" path={api_path}" if api_path else ""
                print(f"[bridge] database poll failed code={code}{suffix}", flush=True)

        if changed:
            try:
                write_state(state, state_path)
                if outbox_cleanup:
                    for key in outbox_cleanup:
                        remove_outbox_item(outbox, key)
                    write_outbox(outbox, outbox_path)
                    outbox_cleanup.clear()
            except OSError as exc:
                code, _api_path = failure_diagnostic(exc)
                print(f"[bridge] state/outbox write failed code={code}", flush=True)
        if key_scan_result is not None and time.monotonic() - key_scan_started >= DB_RETRY_SECONDS:
            try:
                next_key_scan = time.monotonic() + DB_RETRY_SECONDS
                key_scan_result.get_nowait()
                key_scan_result = None
                print("[bridge] database key scan still running; retry deferred", flush=True)
            except queue.Empty:
                pass
        elapsed = time.monotonic() - cycle_started
        if elapsed >= DB_POLL_INTERVAL_SECONDS and time.monotonic() - last_slow_log >= 60:
            print(f"[bridge] poll cycle slow elapsed_ms={int(elapsed * 1000)}", flush=True)
            last_slow_log = time.monotonic()
        time.sleep(max(0.0, DB_POLL_INTERVAL_SECONDS - elapsed))
    return 0
