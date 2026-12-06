"""Small AT-SPI adapter used by the Linux WeChat bridge.

The real desktop path uses GObject Introspection. Tests and headless self-checks
can inject a fake tree without importing GTK or starting the accessibility bus.
"""

from __future__ import annotations

from dataclasses import dataclass
from typing import Any, Iterable


@dataclass(frozen=True)
class UiNodes:
    application: Any
    input_node: Any
    send_button: Any


def _walk(node: Any, depth: int = 0) -> Iterable[Any]:
    if node is None or depth > 24:
        return
    yield node
    try:
        count = int(node.get_child_count())
    except Exception:
        return
    for index in range(count):
        try:
            child = node.get_child_at_index(index)
        except Exception:
            continue
        yield from _walk(child, depth + 1)


def _role(node: Any) -> str:
    try:
        return str(node.get_role_name() or "").lower()
    except Exception:
        return ""


def _name(node: Any) -> str:
    try:
        return str(node.get_name() or "")
    except Exception:
        return ""


def find_wechat_nodes(app: Any) -> UiNodes:
    text_roles = {"entry", "text", "document text", "paragraph"}
    input_node = None
    send_button = None
    for node in _walk(app):
        role = _role(node)
        name = _name(node)
        if input_node is None and role in text_roles:
            try:
                if node.get_editable_text_iface() or node.get_text_iface():
                    input_node = node
            except Exception:
                continue
        if send_button is None and role == "push button" and name.strip() in {"发送", "Send"}:
            send_button = node
        if input_node is not None and send_button is not None:
            break
    if input_node is None or send_button is None:
        raise RuntimeError("AT-SPI 找不到微信输入框或发送按钮")
    return UiNodes(application=app, input_node=input_node, send_button=send_button)


class AtspiWechat:
    def __init__(self, desktop: Any = None):
        self._desktop = desktop

    def _desktop(self):
        if self._desktop is not None:
            return self._desktop
        import gi

        gi.require_version("Atspi", "2.0")
        from gi.repository import Atspi

        return Atspi.get_desktop(0)

    def find_application(self):
        desktop = self._desktop()
        for index in range(desktop.get_child_count()):
            app = desktop.get_child_at_index(index)
            name = _name(app).lower()
            if "wechat" in name or "微信" in name or "weixin" in name:
                return app
        raise RuntimeError("AT-SPI 找不到已登录的 Linux 微信主窗口")

    def nodes(self) -> UiNodes:
        return find_wechat_nodes(self.find_application())

    def send_text(self, text: str) -> None:
        nodes = self.nodes()
        payload = str(text or "").strip()
        if not payload:
            raise ValueError("消息正文不能为空")
        editable = nodes.input_node.get_editable_text_iface()
        if editable is None:
            raise RuntimeError("微信输入框不支持 AT-SPI 写入")
        editable.set_text_contents(payload)
        action = nodes.send_button.get_action_iface()
        if action is None:
            raise RuntimeError("微信发送按钮不支持 AT-SPI 动作")
        action.do_action(0)
