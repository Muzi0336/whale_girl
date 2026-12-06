from __future__ import annotations

import json
from concurrent.futures import ThreadPoolExecutor

import gi

gi.require_version("Gtk", "4.0")
from gi.repository import GLib, Gtk

from .api import ApiClient, ApiError
from .paths import Paths, resolve_paths
from .service import ServiceController


PAGES = [
    ("status", "状态"),
    ("models", "模型"),
    ("persona", "人设"),
    ("plugins", "插件"),
    ("stickers", "表情包"),
    ("moments", "朋友圈"),
    ("voice", "语音"),
    ("reminders", "提醒"),
    ("bridge", "微信桥"),
    ("diagnostics", "诊断"),
    ("settings", "设置"),
]


class WhaleWindow(Gtk.ApplicationWindow):
    def __init__(self, app, paths: Paths):
        super().__init__(application=app, title="鲸鲸")
        self.set_default_size(1100, 760)
        self.paths = paths
        self.api = ApiClient()
        self.service = ServiceController(paths, self.api)
        self.pool = ThreadPoolExecutor(max_workers=4)
        self.pages = {}
        self.status_labels = {}
        self.editors = {}

        root = Gtk.Box(orientation=Gtk.Orientation.VERTICAL)
        header = Gtk.HeaderBar()
        header.set_title_widget(Gtk.Label(label="鲸鲸 Linux 控制台"))
        refresh = Gtk.Button(label="刷新")
        refresh.connect("clicked", lambda _: self.refresh_all())
        header.pack_end(refresh)
        self.set_titlebar(header)

        body = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=12)
        body.set_margin_top(12)
        body.set_margin_bottom(12)
        body.set_margin_start(12)
        body.set_margin_end(12)
        root.append(body)

        nav = Gtk.ListBox()
        nav.set_size_request(180, -1)
        nav.add_css_class("navigation-sidebar")
        for key, title in PAGES:
            row = Gtk.ListBoxRow()
            row.page_key = key
            row.set_child(Gtk.Label(label=title, xalign=0))
            nav.append(row)
        body.append(nav)

        self.stack = Gtk.Stack()
        self.stack.set_hexpand(True)
        self.stack.set_vexpand(True)
        body.append(self.stack)
        self._build_pages()
        nav.connect("row-selected", self._on_nav)
        nav.select_row(nav.get_row_at_index(0))

        self.set_child(root)
        self.refresh_all()

    def _page_box(self, key, savable=None, endpoint=None):
        outer = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=10)
        outer.set_margin_top(6)
        outer.set_margin_bottom(6)
        outer.set_margin_start(6)
        outer.set_margin_end(6)
        actions = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=8)
        subtitle = Gtk.Label(label="", xalign=0)
        subtitle.add_css_class("dim-label")
        actions.append(subtitle)
        actions.set_hexpand(True)
        outer.append(actions)
        if savable:
            button = Gtk.Button(label="保存")
            button.connect("clicked", lambda _: self._save_json(key, endpoint))
            actions.append(button)
        text = Gtk.TextView()
        text.set_monospace(True)
        text.set_wrap_mode(Gtk.WrapMode.WORD_CHAR)
        self.editors[key] = text
        scroll = Gtk.ScrolledWindow()
        scroll.set_vexpand(True)
        scroll.set_child(text)
        outer.append(scroll)
        self.stack.add_named(outer, key)
        self.pages[key] = outer
        return outer

    def _build_pages(self):
        status = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=12)
        status.set_margin_top(6)
        status.set_margin_bottom(6)
        status.set_margin_start(6)
        status.set_margin_end(6)
        for key, title in [
            ("kernel", "内核"), ("model", "模型"), ("bridge", "微信桥"),
            ("paths", "数据目录"), ("version", "版本"),
        ]:
            row = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=12)
            key_label = Gtk.Label(label=title, width_chars=10, xalign=0)
            value = Gtk.Label(label="—", xalign=0, hexpand=True, selectable=True)
            value.set_wrap(True)
            self.status_labels[key] = value
            row.append(key_label)
            row.append(value)
            status.append(row)
        buttons = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=8)
        for title, action in [
            ("启动内核", self.service.start),
            ("停止内核", self.service.stop),
            ("重启内核", self.service.restart),
        ]:
            button = Gtk.Button(label=title)
            button.connect("clicked", lambda _, fn=action: self._run_action(fn))
            buttons.append(button)
        status.append(buttons)
        self.stack.add_named(status, "status")
        self.pages["status"] = status

        specs = {
            "models": ("/api/settings", True, "/api/settings"),
            "persona": ("/api/persona", True, "/api/persona"),
            "plugins": ("/api/plugins/status", False, None),
            "stickers": ("/api/stickers", False, None),
            "moments": ("/api/moments/settings", True, "/api/moments/settings"),
            "voice": ("/api/settings", True, "/api/settings"),
            "reminders": ("/api/reminders", True, "/api/reminders"),
            "bridge": ("/api/status", False, None),
            "diagnostics": ("/api/debug/state", False, None),
        }
        for key, (_, savable, endpoint) in specs.items():
            self._page_box(key, savable=savable, endpoint=endpoint)

        settings = self._page_box("settings", savable=True, endpoint="/api/config")
        auto = Gtk.CheckButton(label="开机自启（仅 deb + systemd）")
        auto.connect("toggled", self._toggle_autostart)
        self.autostart = auto
        settings.prepend(auto)

    def _on_nav(self, _nav, row):
        if row is not None:
            self.stack.set_visible_child_name(row.page_key)

    def _run_action(self, action):
        def work():
            try:
                message = action()
            except Exception as exc:
                message = str(exc)
            GLib.idle_add(self._set_action_message, message)
            GLib.idle_add(self.refresh_status)
        self.pool.submit(work)

    def _set_action_message(self, message):
        self.status_labels["kernel"].set_text(message)
        return False

    def _toggle_autostart(self, button):
        self._run_action(lambda: self.service.set_autostart(button.get_active()))

    def _load(self, path):
        return self.api.get(path)

    def refresh_all(self):
        self.refresh_status()
        for key, (path, _, _) in {
            "models": ("/api/settings", True, "/api/settings"),
            "persona": ("/api/persona", True, "/api/persona"),
            "plugins": ("/api/plugins/status", False, None),
            "stickers": ("/api/stickers", False, None),
            "moments": ("/api/moments/settings", True, "/api/moments/settings"),
            "voice": ("/api/settings", True, "/api/settings"),
            "reminders": ("/api/reminders", True, "/api/reminders"),
            "bridge": ("/api/status", False, None),
            "diagnostics": ("/api/debug/state", False, None),
            "settings": ("/api/config", True, "/api/config"),
        }.items():
            self._load_into(key, path)

    def refresh_status(self):
        self._load_into("status", "/api/status")

    def _load_into(self, key, path):
        def work():
            try:
                data = self._load(path)
                GLib.idle_add(self._display, key, data, "")
            except Exception as exc:
                GLib.idle_add(self._display, key, None, str(exc))
        self.pool.submit(work)

    def _display(self, key, data, error):
        if key == "status":
            if error or not data:
                text = error or "内核离线"
                for label in self.status_labels.values():
                    label.set_text(text)
                return False
            bridge = data.get("wechatBridge") or {}
            self.status_labels["kernel"].set_text("运行中" if data.get("ok") else "离线")
            self.status_labels["model"].set_text(
                f"{data.get('providerLabel') or data.get('provider') or '—'} / {data.get('model') or '—'}")
            self.status_labels["bridge"].set_text(
                f"{bridge.get('backend', '—')} · {'可用' if bridge.get('supported') else '未认证'}"
                + (f" · {bridge.get('clientVersion')}" if bridge.get("clientVersion") else ""))
            self.status_labels["paths"].set_text(
                f"配置：{self.paths.config_home}\n数据：{self.paths.data_home}")
            self.status_labels["version"].set_text(
                f"Linux {data.get('packageVersion', '—')} / 内核 {data.get('coreVersion') or data.get('version', '—')}")
            return False
        editor = self.editors.get(key)
        if editor is not None:
            body = json.dumps(data if data is not None else {"ok": False, "error": error},
                              ensure_ascii=False, indent=2)
            editor.get_buffer().set_text(body)
        return False

    def _save_json(self, key, endpoint):
        if not endpoint:
            return
        editor = self.editors[key]
        buf = editor.get_buffer()
        body = buf.get_text(buf.get_start_iter(), buf.get_end_iter(), True)
        try:
            value = json.loads(body)
        except Exception as exc:
            self._display(key, None, f"JSON 格式错误：{exc}")
            return
        if key == "settings":
            value = {"patch": value}

        def work():
            try:
                result = self.api.post(endpoint, value)
                message = "已保存" if result.get("ok", True) else result.get("error", "保存失败")
            except Exception as exc:
                message = str(exc)
            GLib.idle_add(self._display, key, {"ok": message == "已保存", "message": message}, "")
            GLib.idle_add(self.refresh_all)
        self.pool.submit(work)


class WhaleApplication(Gtk.Application):
    def __init__(self):
        super().__init__(application_id="cc.zyyc.whalegirl.linux")
        self.window = None

    def do_activate(self):
        if self.window is None:
            self.window = WhaleWindow(self, resolve_paths())
        self.window.present()
