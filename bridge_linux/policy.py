"""Security policy for the Linux WeChat bridge.

The Linux bridge may use AT-SPI, read database files, and read ``/proc/<pid>/mem``
for SQLCipher key discovery. It must never write process memory, attach a
debugger, inject code, stop a user-owned WeChat process, or import the Windows
UIA stack. It may stop only the isolated process group created for its managed
WeChat child.
"""

from __future__ import annotations

import ast
from pathlib import Path

FORBIDDEN_MODULES = {
    "ctypes",
    "pywin32",
    "win32api",
    "win32con",
    "win32gui",
    "win32process",
    "uiautomation",
    "wechatauto",
}
FORBIDDEN_CALLS = {
    "ReadProcessMemory",
    "WriteProcessMemory",
    "OpenProcess",
    "VirtualQueryEx",
    "CreateRemoteThread",
    "ptrace",
    "process_vm_readv",
    "process_vm_writev",
    "kill",
    "pkill",
}


def scan_source(root: str | Path) -> list[str]:
    root = Path(root)
    violations: list[str] = []
    for file in sorted(root.glob("*.py")):
        if file.name == "policy.py":
            continue
        rel = file.name
        try:
            tree = ast.parse(file.read_text("utf-8"), filename=str(file))
        except SyntaxError as exc:
            violations.append(f"{rel}: syntax error: {exc.msg}")
            continue
        for node in ast.walk(tree):
            if isinstance(node, ast.Import):
                for alias in node.names:
                    if alias.name.split(".", 1)[0] in FORBIDDEN_MODULES:
                        violations.append(f"{rel}:{node.lineno}: forbidden import {alias.name}")
            elif isinstance(node, ast.ImportFrom):
                module = node.module or ""
                if module.split(".", 1)[0] in FORBIDDEN_MODULES:
                    violations.append(f"{rel}:{node.lineno}: forbidden import from {module}")
            elif isinstance(node, ast.Call):
                name = ""
                if isinstance(node.func, ast.Name):
                    name = node.func.id
                elif isinstance(node.func, ast.Attribute):
                    name = node.func.attr
                if name in FORBIDDEN_CALLS:
                    violations.append(f"{rel}:{node.lineno}: forbidden call {name}")
                elif name == "killpg":
                    owned_group = (
                        len(node.args) == 2
                        and isinstance(node.args[0], ast.Attribute)
                        and node.args[0].attr == "pid"
                        and isinstance(node.args[0].value, ast.Name)
                        and node.args[0].value.id == "process"
                        and isinstance(node.args[1], ast.Attribute)
                        and node.args[1].attr in {"SIGTERM", "SIGKILL"}
                    )
                    if not owned_group:
                        violations.append(f"{rel}:{node.lineno}: killpg must target the managed process handle")
    return violations


def assert_safe(root: str | Path) -> None:
    violations = scan_source(root)
    if violations:
        raise RuntimeError("Linux bridge policy violation: " + "; ".join(violations))
