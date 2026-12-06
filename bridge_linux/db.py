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
