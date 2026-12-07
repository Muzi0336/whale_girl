"""Pure Linux bridge config semantics shared with startup tests.

Keep ``inbound_token`` aligned with ``bridge/runtime_config.py``: a missing
field uses the public localhost default, while an explicitly empty value stays
empty and must be rejected by the daemon.
"""

from __future__ import annotations


def _section(config: dict, name: str) -> dict:
    value = config.get(name)
    if value is None:
        return {}
    if not isinstance(value, dict):
        raise ValueError(f"配置节必须是对象：{name}")
    return value


def inbound_token(config: dict) -> str:
    gateway = _section(_section(config, "gateway"), "wechat")
    return str(gateway.get("inboundToken", "change-me-wechat") or "")
