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
