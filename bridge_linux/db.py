"""Read-only SQLCipher helpers for Linux WeChat databases.

Key acquisition is deliberately separate from decryption. The bridge only
operates after certification supplies a supported key source and the strict
client-version gate passes.
"""

from __future__ import annotations

import hashlib
import hmac
import os
import shutil
import sqlite3
import struct
import tempfile
from dataclasses import dataclass
from pathlib import Path
from typing import Optional

from cryptography.hazmat.primitives.ciphers import Cipher, algorithms, modes

PAGE_SZ = 4096
RESERVE_SZ = 80
KDF_ITER = 256000
MAX_MEMORY_SCAN_BYTES = 1024 * 1024 * 1024
CIPHER_MARKER = b"com.Tencent.WCDB.Config.Cipher"


def _pbkdf2(passwd: bytes, salt: bytes, iterations: int) -> bytes:
    return hashlib.pbkdf2_hmac("sha512", passwd, salt, iterations, dklen=32)


def verify_key(key: bytes, page1: bytes, salt: Optional[bytes] = None) -> bool:
    if len(page1) < PAGE_SZ:
        return False
    if len(key) == 48 and salt is None:
        key, salt = key[:32], key[32:]
    salt = salt or page1[:16]
    if len(salt) != 16:
        return False
    mac_key = _pbkdf2(key, bytes(byte ^ 0x3A for byte in salt), 2)
    mac_data = page1[16:PAGE_SZ - RESERVE_SZ + 16]
    stored = page1[PAGE_SZ - 64:PAGE_SZ]
    digest = hmac.new(mac_key, mac_data, hashlib.sha512)
    digest.update(struct.pack("<I", 1))
    return hmac.compare_digest(digest.digest(), stored)


def decrypt_page(key: bytes, page: bytes, page_no: int) -> bytes:
    iv = page[PAGE_SZ - RESERVE_SZ:PAGE_SZ - RESERVE_SZ + 16]
    data = page[16:PAGE_SZ - RESERVE_SZ] if page_no == 1 else page[:PAGE_SZ - RESERVE_SZ]
    decryptor = Cipher(algorithms.AES(key[:32]), modes.CBC(iv)).decryptor()
    body = decryptor.update(data) + decryptor.finalize()
    if page_no == 1:
        header = page[:16] if len(key) == 48 else b"SQLite format 3\x00"
        return header + body + b"\x00" * RESERVE_SZ
    return body + b"\x00" * RESERVE_SZ


@dataclass(frozen=True)
class Account:
    db_root: Path
    account: str

    @property
    def db_storage(self) -> Path:
        return self.db_root / self.account / "db_storage"


def find_accounts(users_root: Path) -> list[Account]:
    out: list[Account] = []
    if not users_root.is_dir():
        return out
    for item in users_root.iterdir():
        if (item / "db_storage").is_dir():
            out.append(Account(users_root, item.name))
    return sorted(out, key=lambda value: value.account)


def probable_key(value: bytes) -> bool:
    if len(value) != 32:
        return False
    if value == b"\x00" * 32 or len(set(value)) == 1:
        return False
    printable = sum(1 for byte in value if 32 <= byte < 127)
    if printable >= 28:
        return False
    return len(set(value)) >= 12


def db_page_map(account: Account) -> dict[str, bytes]:
    pages: dict[str, bytes] = {}
    for path in sorted(account.db_storage.rglob("*.db")):
        try:
            page = path.read_bytes()[:PAGE_SZ]
        except OSError:
            continue
        if len(page) == PAGE_SZ:
            pages[str(path.relative_to(account.db_storage))] = page
    return pages


def scan_buffer(buffer: bytes, pages: dict[str, bytes], verifier=verify_key) -> dict[str, bytes]:
    found: dict[str, bytes] = {}
    if not pages:
        return found
    for offset in range(0, max(0, len(buffer) - 31), 4):
        candidate = buffer[offset:offset + 32]
        if not probable_key(candidate):
            continue
        for rel, page1 in pages.items():
            if rel in found:
                continue
            if verifier(candidate, page1):
                found[rel] = candidate
        if len(found) == len(pages):
            break
    return found


def _readable_regions(pid: int) -> list[tuple[int, int]]:
    regions: list[tuple[int, int]] = []
    try:
        lines = Path(f"/proc/{pid}/maps").read_text("utf-8").splitlines()
    except OSError:
        return regions
    for line in lines:
        fields = line.split()
        if len(fields) < 2 or "r" not in fields[1]:
            continue
        start_text, end_text = fields[0].split("-", 1)
        try:
            start, end = int(start_text, 16), int(end_text, 16)
        except ValueError:
            continue
        if end > start:
            regions.append((start, end))
    return regions


def _scan_memory_range(fd: int, start: int, length: int, pages: dict[str, bytes]) -> dict[str, bytes]:
    try:
        chunk = os.pread(fd, length, start)
    except OSError:
        return {}
    return scan_buffer(chunk, pages) if chunk else {}


def scan_process_memory(
    pid: int,
    account: Account,
    *,
    max_bytes: int = MAX_MEMORY_SCAN_BYTES,
    marker_only: bool = True,
) -> dict[str, bytes]:
    """Read /proc/<pid>/mem without ptrace, writing, or injection."""
    pages = db_page_map(account)
    if not pages:
        return {}
    found: dict[str, bytes] = {}
    remaining = max(0, int(max_bytes))
    mem_path = f"/proc/{pid}/mem"
    try:
        fd = os.open(mem_path, os.O_RDONLY)
    except OSError as exc:
        raise RuntimeError(f"无法只读打开微信进程内存：{exc}") from exc
    try:
        chunk_size = 4 * 1024 * 1024
        overlap = 64 * 1024
        for start, end in _readable_regions(pid):
            if remaining <= 0 or len(found) == len(pages):
                break
            cursor = start
            while cursor < end and remaining > 0 and len(found) < len(pages):
                length = min(end - cursor, chunk_size, remaining)
                chunk = os.pread(fd, length, cursor)
                if not chunk:
                    break
                remaining -= len(chunk)
                hit = chunk.find(CIPHER_MARKER)
                while hit >= 0:
                    window_start = max(0, hit - overlap)
                    window_end = min(len(chunk), hit + len(CIPHER_MARKER) + overlap)
                    found.update(scan_buffer(chunk[window_start:window_end], pages))
                    if len(found) == len(pages):
                        break
                    hit = chunk.find(CIPHER_MARKER, hit + 1)
                if not marker_only:
                    found.update(scan_buffer(chunk, pages))
                cursor += max(1, length - overlap)
    finally:
        os.close(fd)
    return found


def decrypt_account(account: Account, keys: dict[str, bytes]) -> Path:
    work = Path(tempfile.mkdtemp(prefix=f"whale-wechat-{account.account[:8]}-"))
    for rel, key in keys.items():
        source = account.db_storage / rel
        target = work / rel
        decrypt_database(source, target, key)
    return work


def _friendly_text(content, mtype: str) -> str:
    if isinstance(content, bytes):
        try:
            text = content.decode("utf-8")
        except UnicodeDecodeError:
            text = ""
        if text:
            if b"\x01\x00" in content:
                text = text.split("\x01", 1)[0]
            return text.strip() or f"[{mtype}]"
        return f"[{mtype}]"
    text = str(content or "").strip()
    return text or f"[{mtype}]"


def read_sessions(workdir: Path, limit: int = 200) -> list[dict]:
    db = workdir / "session" / "session.db"
    if not db.is_file():
        return []
    conn = sqlite3.connect(f"file:{db}?mode=ro", uri=True)
    conn.row_factory = sqlite3.Row
    try:
        rows = conn.execute(
            "SELECT username, unread_count, summary, last_timestamp, "
            "last_msg_sender, last_sender_display_name "
            "FROM SessionTable WHERE is_hidden=0 "
            "ORDER BY sort_timestamp DESC LIMIT ?",
            (max(1, int(limit)),),
        ).fetchall()
    except sqlite3.Error:
        return []
    finally:
        conn.close()
    return [{
        "username": row["username"],
        "unread": int(row["unread_count"] or 0),
        "summary": str(row["summary"] or ""),
        "last_time": int(row["last_timestamp"] or 0),
        "last_sender": str(row["last_sender_display_name"] or row["last_msg_sender"] or ""),
    } for row in rows]


def read_messages(workdir: Path, user: str, limit: int = 100) -> list[dict]:
    import re
    table = "Msg_" + hashlib.md5(user.encode("utf-8")).hexdigest()
    rows: list[dict] = []
    message_dir = workdir / "message"
    if not message_dir.is_dir():
        return rows
    type_names = {1: "文本", 3: "图片", 34: "语音", 43: "视频", 47: "动画表情", 48: "位置", 49: "文件/链接/卡片", 10000: "系统消息", 11000: "动画表情"}
    for db in sorted(message_dir.glob("message_*.db")):
        conn = sqlite3.connect(f"file:{db}?mode=ro", uri=True)
        conn.row_factory = sqlite3.Row
        try:
            exists = conn.execute(
                "SELECT 1 FROM sqlite_master WHERE type='table' AND name=?",
                (table,),
            ).fetchone()
            if not exists:
                continue
            names = {}
            try:
                names = {int(r["rowid"]): str(r["user_name"] or "") for r in conn.execute("SELECT rowid, user_name FROM Name2Id")}
            except sqlite3.Error:
                pass
            selected = conn.execute(
                "SELECT local_id, local_type, real_sender_id, create_time, "
                "message_content, compress_content, sort_seq FROM " + table + " "
                "ORDER BY sort_seq DESC, local_id DESC LIMIT ?",
                (max(1, int(limit)),),
            ).fetchall()
            for row in reversed(selected):
                mtype = type_names.get(int(row["local_type"] or 0), str(row["local_type"] or ""))
                content = _friendly_text(row["message_content"], mtype)
                if content == f"[{mtype}]" and row["compress_content"]:
                    content = _friendly_text(row["compress_content"], mtype)
                sender_id = int(row["real_sender_id"] or 0)
                rows.append({
                    "local_id": int(row["local_id"]),
                    "type": mtype,
                    "sender_id": sender_id,
                    "sender_username": names.get(sender_id, ""),
                    "create_time": int(row["create_time"] or 0),
                    "content": content,
                    "sort_seq": int(row["sort_seq"] or 0),
                    "shard": db.name,
                })
        except sqlite3.Error:
            continue
        finally:
            conn.close()
    rows.sort(key=lambda item: (item["sort_seq"], item["local_id"]))
    return rows[-max(1, int(limit)):]


def decrypt_database(source: Path, destination: Path, key: bytes) -> None:
    first = source.read_bytes()[:PAGE_SZ]
    if not verify_key(key, first):
        raise RuntimeError("SQLCipher 密钥与数据库不匹配")
    destination.parent.mkdir(parents=True, exist_ok=True)
    with source.open("rb") as src, destination.open("wb") as dst:
        page_no = 1
        while True:
            page = src.read(PAGE_SZ)
            if not page:
                break
            if len(page) < PAGE_SZ:
                page = page.ljust(PAGE_SZ, b"\x00")
            dst.write(decrypt_page(key, page, page_no))
            page_no += 1


def open_readonly_copy(source: Path, key: bytes) -> sqlite3.Connection:
    work = Path(tempfile.mkdtemp(prefix="whale-wechat-linux-"))
    target = work / source.name
    decrypt_database(source, target, key)
    conn = sqlite3.connect(f"file:{target}?mode=ro", uri=True)
    conn.row_factory = sqlite3.Row
    return conn


def clean_copy(conn: sqlite3.Connection) -> None:
    try:
        filename = conn.execute("pragma database_list").fetchone()[2]
    except Exception:
        filename = ""
    conn.close()
    if filename:
        shutil.rmtree(Path(filename).parent, ignore_errors=True)
