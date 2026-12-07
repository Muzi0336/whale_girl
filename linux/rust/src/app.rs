use crate::api::{ApiClient, ApiError};
use crate::gtk_runtime::{
    GTK_ALIGN_FILL, GTK_ALIGN_START, Gtk, GtkApplication, GtkError, GtkWidget,
};
use crate::offline::OfflineSnapshot;
use crate::paths::Paths;
use crate::service::ServiceController;
use crate::settings_schema::{
    FieldKind, FieldSpec, FieldTarget, build_config_patch, dotted, schema, value_text,
};
use serde_json::{Map, Value, json};
use std::cell::{Cell, RefCell};
use std::collections::HashMap;
use std::ffi::c_void;
use std::fs;
use std::path::Path;
use std::process::Command;
use std::rc::{Rc, Weak};
use std::sync::Arc;
use std::sync::mpsc::{self, Receiver, Sender};
use std::thread;
use std::time::{Duration, Instant};

const APP_ID: &str = "cc.zyyc.whalegirl.linux";
const PAGE_NAMES: [&str; 10] = [
    "状态",
    "人设",
    "表情包",
    "语音发送",
    "朋友圈",
    "主动与提醒",
    "微信桥接",
    "诊断",
    "插件市场",
    "设置",
];
const PAGE_KEYS: [&str; 10] = [
    "status",
    "persona",
    "stickers",
    "voice",
    "moments",
    "reminders",
    "bridge",
    "diagnostics",
    "plugins",
    "settings",
];

pub fn run(gtk: Gtk, paths: Paths) -> Result<(), Box<dyn std::error::Error>> {
    let gtk = Arc::new(gtk);
    let builder_gtk = Arc::clone(&gtk);
    let builder_paths = paths.clone();
    gtk.run_with(APP_ID, crate::gtk_runtime::CSS, move |application| {
        let window = builder_gtk.application_window(application)?;
        let mut ui = Ui::new(&builder_gtk, application, window)?;
        build_all_pages(&builder_gtk, &mut ui);
        let root = ui.shell;
        builder_gtk.set_window_child(window, root);
        let app = App::new(Arc::clone(&builder_gtk), builder_paths, Rc::new(ui));
        app.wire();
        app.refresh_initial();
        APP_SLOT.with(|slot| {
            slot.borrow_mut().replace(app);
        });
        Ok(window)
    })?;
    Ok(())
}

thread_local! {
    static APP_SLOT: RefCell<Option<Rc<App>>> = const { RefCell::new(None) };
}

type Widget = *mut GtkWidget;

struct InvokeHandler {
    callback: Box<dyn Fn()>,
}

unsafe extern "C" fn invoke_trampoline(_instance: *mut c_void, data: *mut c_void) {
    if data.is_null() {
        return;
    }
    let handler = unsafe { &*(data as *const InvokeHandler) };
    (handler.callback)();
}

unsafe extern "C" fn invoke_destroy(data: *mut c_void, _closure: *mut c_void) {
    if !data.is_null() {
        drop(unsafe { Box::from_raw(data as *mut InvokeHandler) });
    }
}

fn connect(gtk: &Gtk, widget: Widget, signal: &str, callback: impl Fn() + 'static) {
    let data = Box::into_raw(Box::new(InvokeHandler {
        callback: Box::new(callback),
    })) as *mut c_void;
    gtk.connect(
        widget,
        signal,
        invoke_trampoline as *const () as *const c_void,
        data,
        invoke_destroy as *const () as *const c_void,
    );
}

struct SettingControl {
    field: &'static FieldSpec,
    control: Control,
    secret_status: Option<Widget>,
}

enum Control {
    Entry(Widget),
    Password(Widget),
    TextView(Widget),
    Check(Widget),
    DropDown {
        widget: Widget,
        options: RefCell<DropDownOptions>,
    },
    Spin(Widget),
    Scale(Widget),
    SliderInput {
        scale: Widget,
        spin: Widget,
    },
}

#[derive(Clone, Default)]
struct DropDownOptions {
    values: Vec<String>,
    labels: Vec<String>,
}

struct Ui {
    shell: Widget,
    stack: Widget,
    nav_buttons: Vec<Widget>,
    widgets: HashMap<String, Widget>,
    labels: HashMap<String, Widget>,
    settings: Vec<SettingControl>,
}

impl Ui {
    fn new(gtk: &Gtk, application: *mut GtkApplication, window: Widget) -> Result<Self, GtkError> {
        gtk.set_window_child(window, std::ptr::null_mut());
        let shell = gtk.vbox(0);
        gtk.add_class(shell, "app-shell");
        let top = gtk.hbox(10);
        gtk.add_class(top, "topbar");
        gtk.margins(top, 8, 14, 8, 14);
        gtk.append(top, gtk.styled_label("鲸鲸", "brand", 0.0, false));
        let console_label = gtk.styled_label("Linux 原生控制台", "muted", 0.0, false);
        gtk.label_set_max_width_chars(console_label, 20);
        gtk.label_set_ellipsize_end(console_label);
        gtk.append(top, console_label);
        gtk.append(
            top,
            gtk.styled_label(
                &format!("v{}", env!("CARGO_PKG_VERSION")),
                "muted",
                0.0,
                false,
            ),
        );
        let spacer = gtk.hbox(0);
        gtk.expand(spacer, true, false);
        gtk.append(top, spacer);
        let runtime = gtk.styled_label("内核：检查中", "pill", 0.5, false);
        gtk.label_set_max_width_chars(runtime, 30);
        gtk.label_set_ellipsize_end(runtime);
        gtk.append(top, runtime);
        let start = gtk.button("启动");
        gtk.add_class(start, "primary");
        let stop = gtk.button("停止");
        let restart = gtk.button("重启");
        gtk.set_tooltip(start, "启动内核；由 supervisor 按既定顺序启动内核和桥");
        gtk.set_tooltip(stop, "停止内核与桥；不直接退出、重启或杀死已登录微信");
        gtk.set_tooltip(restart, "重启内核与桥；不直接退出、重启或杀死已登录微信");
        for button in [start, stop, restart] {
            gtk.add_class(button, "top-action");
            gtk.append(top, button);
        }
        gtk.append(shell, top);

        let body = gtk.hbox(0);
        gtk.expand(body, true, true);
        let nav = gtk.vbox(4);
        gtk.add_class(nav, "nav");
        gtk.size(nav, 188, -1);
        gtk.margins(nav, 12, 8, 12, 8);
        gtk.append(nav, gtk.styled_label("工作台", "nav-heading", 0.0, false));
        let mut nav_buttons = Vec::new();
        for (index, page) in PAGE_NAMES.iter().enumerate() {
            let button = gtk.button(&format!("{:02}   {page}", index + 1));
            gtk.add_class(button, if index == 0 { "nav-active" } else { "nav-item" });
            gtk.align(button, GTK_ALIGN_FILL, GTK_ALIGN_START);
            gtk.append(nav, button);
            nav_buttons.push(button);
        }
        let nav_fill = gtk.vbox(0);
        gtk.expand(nav_fill, false, true);
        gtk.append(nav, nav_fill);
        gtk.append(
            nav,
            gtk.styled_label(
                "安全边界\nsupervisor 管理内核与桥\n不直接退出/重启/杀死已登录微信",
                "nav-note",
                0.0,
                true,
            ),
        );
        let nav_scroll = gtk.scrolled(nav);
        gtk.add_class(nav_scroll, "nav-scroll");
        gtk.expand(nav_scroll, false, true);
        gtk.size(nav_scroll, 188, 186);
        gtk.append(body, nav_scroll);

        let stack = gtk.stack();
        gtk.expand(stack, true, true);
        gtk.add_class(stack, "content-stack");
        gtk.append(body, stack);
        gtk.append(shell, body);

        let footer = gtk.hbox(8);
        gtk.add_class(footer, "statusbar");
        gtk.margins(footer, 7, 16, 7, 16);
        let global_status = gtk.styled_label(
            "启动器就绪。正在读取本地配置与内核状态…",
            "status-text",
            0.0,
            true,
        );
        gtk.label_set_max_width_chars(global_status, 120);
        gtk.label_set_ellipsize_end(global_status);
        gtk.expand(global_status, true, false);
        gtk.append(footer, global_status);
        let path_label = gtk.styled_label(
            &format!("配置：{}", paths_label_placeholder()),
            "status-path",
            1.0,
            false,
        );
        gtk.label_set_max_width_chars(path_label, 72);
        gtk.label_set_ellipsize_end(path_label);
        gtk.append(footer, path_label);
        gtk.append(shell, footer);

        let mut ui = Self {
            shell,
            stack,
            nav_buttons,
            widgets: HashMap::new(),
            labels: HashMap::new(),
            settings: Vec::new(),
        };
        ui.labels.insert("runtime.pill".into(), runtime);
        ui.labels.insert("status.global".into(), global_status);
        ui.labels.insert("status.path".into(), path_label);
        ui.widgets.insert("window".into(), window);
        ui.widgets.insert("application".into(), application.cast());
        ui.widgets.insert("kernel.start".into(), start);
        ui.widgets.insert("kernel.stop".into(), stop);
        ui.widgets.insert("kernel.restart".into(), restart);
        Ok(ui)
    }

    fn page(
        &mut self,
        gtk: &Gtk,
        key: &str,
        title: &str,
        subtitle: &str,
    ) -> (*mut GtkWidget, *mut GtkWidget) {
        let page = gtk.vbox(12);
        gtk.add_class(page, "page");
        gtk.margins(page, 22, 26, 22, 24);
        let header = gtk.hbox(10);
        let heading = gtk.vbox(3);
        let title_label = gtk.styled_label(title, "page-title", 0.0, false);
        gtk.label_set_max_width_chars(title_label, 28);
        gtk.label_set_ellipsize_end(title_label);
        gtk.append(heading, title_label);
        let subtitle_label = gtk.styled_label(subtitle, "page-subtitle", 0.0, true);
        gtk.label_set_max_width_chars(subtitle_label, 100);
        gtk.label_set_ellipsize_end(subtitle_label);
        gtk.append(heading, subtitle_label);
        gtk.expand(heading, true, false);
        gtk.append(header, heading);
        let actions = gtk.hbox(7);
        gtk.append(header, actions);
        gtk.append(page, header);
        let body = gtk.vbox(12);
        gtk.add_class(body, "page-body");
        gtk.append(page, body);
        let scroll = gtk.scrolled(page);
        gtk.stack_add(self.stack, scroll, key);
        self.widgets.insert(format!("page:{key}:actions"), actions);
        (page, body)
    }

    fn label(
        &mut self,
        gtk: &Gtk,
        key: &str,
        text: &str,
        css_class: &str,
        xalign: f32,
        wrap: bool,
    ) -> Widget {
        let label = gtk.styled_label(text, css_class, xalign, wrap);
        self.labels.insert(key.to_owned(), label);
        label
    }

    fn entry(&mut self, gtk: &Gtk, key: &str, placeholder: &str) -> Widget {
        let entry = gtk.entry();
        gtk.add_class(entry, "field");
        if !placeholder.is_empty() {
            gtk.set_placeholder(entry, placeholder);
        }
        self.widgets.insert(key.to_owned(), entry);
        entry
    }

    fn text_view(&mut self, gtk: &Gtk, key: &str, initial: &str) -> Widget {
        let view = gtk.text_view(initial);
        gtk.add_class(view, "field-text");
        self.widgets.insert(key.to_owned(), view);
        view
    }

    fn check(&mut self, gtk: &Gtk, key: &str, text: &str) -> Widget {
        let check = gtk.check_button(text);
        gtk.add_class(check, "check");
        self.widgets.insert(key.to_owned(), check);
        check
    }

    fn button(&mut self, gtk: &Gtk, key: &str, text: &str, class: &str) -> Widget {
        let button = gtk.button(text);
        if !class.is_empty() {
            gtk.add_class(button, class);
        }
        self.widgets.insert(key.to_owned(), button);
        button
    }

    fn widget(&self, key: &str) -> Widget {
        self.widgets
            .get(key)
            .copied()
            .unwrap_or(std::ptr::null_mut())
    }

    fn label_widget(&self, key: &str) -> Widget {
        self.labels
            .get(key)
            .copied()
            .unwrap_or(std::ptr::null_mut())
    }

    fn text(&self, gtk: &Gtk, key: &str) -> String {
        let widget = self.widget(key);
        if widget.is_null() {
            String::new()
        } else {
            gtk.text(widget)
        }
    }

    fn view_text(&self, gtk: &Gtk, key: &str) -> String {
        let widget = self.widget(key);
        if widget.is_null() {
            String::new()
        } else {
            gtk.text_view_text(widget)
        }
    }

    fn set_view_text(&self, gtk: &Gtk, key: &str, text: &str) {
        let widget = self.widget(key);
        if !widget.is_null() {
            gtk.text_view_set_text(widget, text);
        }
    }

    fn set_text(&self, gtk: &Gtk, key: &str, text: &str) {
        let widget = self.widget(key);
        if !widget.is_null() {
            gtk.set_text(widget, text);
        }
    }

    fn set_label(&self, gtk: &Gtk, key: &str, text: &str) {
        let widget = self.label_widget(key);
        if !widget.is_null() {
            gtk.set_label(widget, text);
        }
    }

    fn checked(&self, gtk: &Gtk, key: &str) -> bool {
        let widget = self.widget(key);
        !widget.is_null() && gtk.check_active(widget)
    }

    fn set_checked(&self, gtk: &Gtk, key: &str, active: bool) {
        let widget = self.widget(key);
        if !widget.is_null() {
            gtk.set_check_active(widget, active);
        }
    }

    fn set_page(&self, gtk: &Gtk, index: usize) {
        gtk.stack_show(self.stack, PAGE_KEYS[index.min(PAGE_KEYS.len() - 1)]);
        for (item, button) in self.nav_buttons.iter().enumerate() {
            gtk.remove_class(*button, "nav-active");
            gtk.remove_class(*button, "nav-item");
            gtk.add_class(
                *button,
                if item == index {
                    "nav-active"
                } else {
                    "nav-item"
                },
            );
        }
    }
}

fn paths_label_placeholder() -> &'static str {
    "~/.config/whale-girl"
}

fn section_card(gtk: &Gtk, title: &str, note: &str) -> (*mut GtkWidget, *mut GtkWidget) {
    let card = gtk.vbox(8);
    gtk.add_class(card, "card");
    gtk.margins(card, 14, 16, 14, 16);
    gtk.append(card, gtk.styled_label(title, "card-title", 0.0, false));
    if !note.is_empty() {
        gtk.append(card, gtk.styled_label(note, "card-note", 0.0, true));
    }
    (card, card)
}

fn row(gtk: &Gtk, parent: Widget, label: &str, control: Widget, hint: &str) {
    let block = gtk.vbox(3);
    gtk.add_class(block, "field-block");
    gtk.append(block, gtk.styled_label(label, "field-label", 0.0, true));
    gtk.append(block, control);
    if !hint.is_empty() {
        gtk.append(block, gtk.styled_label(hint, "field-hint", 0.0, true));
    }
    gtk.append(parent, block);
}

fn button_row(gtk: &Gtk, parent: Widget) -> Widget {
    let row = gtk.hbox(8);
    gtk.add_class(row, "button-row");
    gtk.append(parent, row);
    row
}

fn build_all_pages(gtk: &Gtk, ui: &mut Ui) {
    build_status(gtk, ui);
    build_persona(gtk, ui);
    build_stickers(gtk, ui);
    build_voice(gtk, ui);
    build_moments(gtk, ui);
    build_reminders(gtk, ui);
    build_bridge(gtk, ui);
    build_diagnostics(gtk, ui);
    build_plugins(gtk, ui);
    build_settings(gtk, ui);
}

fn build_status(gtk: &Gtk, ui: &mut Ui) {
    let (_, body) = ui.page(
        gtk,
        "status",
        "状态",
        "查看内核、桥接、微信、最近动态和本轮用量。刷新只读回环 API 与本地快照。",
    );
    let actions = ui.widget("page:status:actions");
    let refresh = ui.button(gtk, "status.refresh", "⟳ 刷新", "action");
    gtk.append(actions, refresh);

    let cards = gtk.hbox(10);
    gtk.box_homogeneous(cards, true);
    for (key, title) in [("kernel", "内核"), ("bridge", "桥接"), ("wechat", "微信")] {
        let (card, inner) = section_card(gtk, title, "");
        gtk.expand(card, true, false);
        let value = ui.label(
            gtk,
            &format!("status.{key}"),
            "检查中…",
            "metric",
            0.0,
            true,
        );
        gtk.label_set_max_width_chars(value, 24);
        gtk.append(inner, value);
        gtk.append(cards, card);
    }
    gtk.append(body, cards);

    let (_, summary) = section_card(gtk, "运行摘要", "只显示计数、模型和状态，不显示聊天正文。");
    let usage = ui.label(gtk, "status.usage", "—", "body", 0.0, true);
    gtk.append(summary, usage);
    let support = ui.label(
        gtk,
        "status.support",
        "微信桥接认证门禁：检查中",
        "hint",
        0.0,
        true,
    );
    gtk.append(summary, support);
    gtk.append(body, summary);

    let (_, recent_card) = section_card(gtk, "最近动态", "");
    let recent = ui.label(
        gtk,
        "status.recent",
        "内核在线后显示最近 10 条消息的发送者与截断正文。",
        "list",
        0.0,
        true,
    );
    gtk.set_selectable(recent);
    gtk.append(recent_card, recent);
    gtk.append(body, recent_card);

    let (_, safety) = section_card(
        gtk,
        "安全操作",
        "supervisor 同时管理内核与桥；启动器不直接退出、重启或杀死已登录微信。",
    );
    let buttons = button_row(gtk, safety);
    gtk.append(
        buttons,
        ui.button(gtk, "status.start", "▶ 启动内核", "primary"),
    );
    gtk.append(
        buttons,
        ui.button(gtk, "status.stop", "■ 停止内核", "action"),
    );
    gtk.append(
        buttons,
        ui.button(gtk, "status.restart", "↻ 重启内核", "action"),
    );
    gtk.append(body, safety);
}

fn build_persona(gtk: &Gtk, ui: &mut Ui) {
    let (_, body) = ui.page(
        gtk,
        "persona",
        "人设",
        "编辑身份、表达与上下文设置。保存会写回 /api/persona、/api/settings 和 config patch。",
    );
    let actions = ui.widget("page:persona:actions");
    gtk.append(
        actions,
        ui.button(gtk, "persona.reload", "⟳ 重新读取", "action"),
    );
    gtk.append(
        actions,
        ui.button(gtk, "persona.save", "保存人设", "primary"),
    );

    let (_, profile) = section_card(gtk, "身份与内在性格", "名字应与当前微信昵称一致。");
    for (key, label, placeholder) in [
        ("persona.name", "名字", "鲸鲸"),
        ("persona.age", "年龄", "23"),
        ("persona.job", "职业", "自由职业"),
        ("persona.owner", "她怎么叫你", "主人"),
    ] {
        let field = ui.entry(gtk, key, placeholder);
        row(gtk, profile, label, field, "");
    }
    for (key, label, _placeholder) in [
        ("persona.appearance", "外观", "深蓝色长卷发…"),
        ("persona.personality", "性格", "温柔但有点小倔…"),
        ("persona.background", "背景经历", "因为头像和玩偶…"),
        (
            "persona.prompt",
            "自定义补充提示词",
            "说话细节、喜好与补充经历",
        ),
        ("persona.aliases", "别名 / 外号（一行一个）", "鲸鲸\n小鲸娘"),
    ] {
        let field = ui.text_view(gtk, key, "");
        row(gtk, profile, label, field, "");
    }
    ui.check(gtk, "persona.master-roast", "允许她在被主人骂时还嘴");
    let roast = ui.widget("persona.master-roast");
    row(gtk, profile, "主人互动", roast, "");
    gtk.append(body, profile);

    let (_, expression) = section_card(gtk, "表达与记忆", "");
    for (key, label, placeholder) in [
        ("persona.private-chars", "私聊字数上限", "100"),
        ("persona.group-chars", "群聊字数上限", "70"),
        ("persona.bubbles", "最多分几条消息", "2"),
        ("persona.history-turns", "私聊历史条数", "120"),
        ("persona.group-history-turns", "群聊历史条数", "100"),
        ("persona.emoji-chance", "颜文字用量（0–100%）", "35"),
    ] {
        let field = ui.entry(gtk, key, placeholder);
        row(gtk, expression, label, field, "");
    }
    gtk.append(body, expression);

    let (_, presets) = section_card(
        gtk,
        "人设预设",
        "从 /api/persona/presets 读取。应用预设会替换人设内容，但不会改主人账号或密钥。",
    );
    let preset_list = ui.label(gtk, "persona.presets", "尚未读取预设", "list", 0.0, true);
    gtk.set_selectable(preset_list);
    gtk.append(presets, preset_list);
    let preset_id = ui.entry(gtk, "persona.preset-id", "要应用的预设 ID");
    row(gtk, presets, "选中预设 ID", preset_id, "");
    let preset_name = ui.entry(gtk, "persona.preset-name", "自建预设标题");
    row(
        gtk,
        presets,
        "另存标题",
        preset_name,
        "先把当前表单保存为人设，再创建或更新预设。",
    );
    let buttons = button_row(gtk, presets);
    gtk.append(
        buttons,
        ui.button(gtk, "persona.apply-preset", "应用预设", "action"),
    );
    gtk.append(
        buttons,
        ui.button(gtk, "persona.save-preset", "创建自定义预设", "action"),
    );
    gtk.append(body, presets);

    let (_, memory) = section_card(
        gtk,
        "清空指定对话记忆",
        "此操作不会删除微信聊天记录，但不能直接撤销。必须勾选确认。",
    );
    let chats = ui.label(gtk, "persona.chats", "尚未读取对话列表", "list", 0.0, true);
    gtk.set_selectable(chats);
    gtk.append(memory, chats);
    let chat_key = ui.entry(gtk, "persona.chat-key", "会话 key");
    row(gtk, memory, "会话 key", chat_key, "");
    ui.check(gtk, "persona.reset-confirm", "我确认清空该会话的内部分记忆");
    gtk.append(memory, ui.widget("persona.reset-confirm"));
    let buttons = button_row(gtk, memory);
    gtk.append(
        buttons,
        ui.button(gtk, "persona.refresh-chats", "读取对话列表", "action"),
    );
    gtk.append(
        buttons,
        ui.button(gtk, "persona.reset-memory", "清空该对话记忆", "danger"),
    );
    gtk.append(body, memory);

    let status = ui.label(gtk, "persona.status", "尚未加载", "status", 0.0, true);
    gtk.append(body, status);
}

fn build_stickers(gtk: &Gtk, ui: &mut Ui) {
    let (_, body) = ui.page(
        gtk,
        "stickers",
        "表情包",
        "管理真实图库、分类和测试队列。Linux 发送仍受微信桥认证门禁约束。",
    );
    let actions = ui.widget("page:stickers:actions");
    gtk.append(
        actions,
        ui.button(gtk, "stickers.refresh", "⟳ 刷新", "action"),
    );
    gtk.append(
        actions,
        ui.button(gtk, "stickers.open-folder", "打开总目录", "action"),
    );

    let (_, settings) = section_card(gtk, "图库设置", "");
    let enabled = ui.check(gtk, "stickers.enabled", "启用表情包");
    row(
        gtk,
        settings,
        "总开关",
        enabled,
        "关闭后管理 API 停用，并取消未发送任务。",
    );
    let dir = ui.entry(gtk, "stickers.dir", "data/stickers");
    row(gtk, settings, "目录", dir, "相对路径，分类是其下的文件夹。");
    let demand = ui.entry(gtk, "stickers.demand", "0.7");
    row(
        gtk,
        settings,
        "表情包频率（0–1）",
        demand,
        "只决定每轮是否提醒模型带图。",
    );
    let ensure = ui.check(gtk, "stickers.ensure", "命中频率但没写标记也补一张");
    row(gtk, settings, "必发", ensure, "");
    let collect = ui.check(gtk, "stickers.collect", "自动收集收到的表情包");
    row(gtk, settings, "收集", collect, "");
    let test_chat = ui.entry(gtk, "stickers.test-chat", "文件传输助手");
    row(
        gtk,
        settings,
        "真实测试会话",
        test_chat,
        "仅排队；排队不代表送达。",
    );
    let buttons = button_row(gtk, settings);
    gtk.append(
        buttons,
        ui.button(gtk, "stickers.save", "保存设置", "primary"),
    );
    gtk.append(
        buttons,
        ui.button(gtk, "stickers.test", "排队测试发送", "action"),
    );
    gtk.append(
        buttons,
        ui.button(gtk, "stickers.import", "导入预设表情包", "action"),
    );
    gtk.append(body, settings);

    let (_, categories) = section_card(gtk, "分类与图库", "");
    let list = ui.label(
        gtk,
        "stickers.list",
        "启动内核并启用表情包后显示分类、图片数量与最近任务。",
        "list",
        0.0,
        true,
    );
    gtk.set_selectable(list);
    gtk.append(categories, list);
    let new_category = ui.entry(gtk, "stickers.new-category", "新分类名，例如「猫猫」");
    row(
        gtk,
        categories,
        "新分类",
        new_category,
        "删除分类只移出列表，文件夹和图片保留。",
    );
    let remove_category = ui.entry(gtk, "stickers.remove-category", "自定义分类名");
    row(gtk, categories, "移除分类", remove_category, "");
    let buttons = button_row(gtk, categories);
    gtk.append(
        buttons,
        ui.button(gtk, "stickers.add-category", "新增分类", "action"),
    );
    gtk.append(
        buttons,
        ui.button(gtk, "stickers.remove-category-btn", "移除分类", "danger"),
    );
    gtk.append(body, categories);
    let status = ui.label(gtk, "stickers.status", "尚未加载", "status", 0.0, true);
    gtk.append(body, status);
}

fn build_voice(gtk: &Gtk, ui: &mut Ui) {
    let (_, body) = ui.page(
        gtk,
        "voice",
        "语音发送",
        "显示语音识别配置和 Linux 桥接能力。认证未完成时不会伪造发送成功。",
    );
    let actions = ui.widget("page:voice:actions");
    gtk.append(actions, ui.button(gtk, "voice.refresh", "⟳ 刷新", "action"));
    let (_, status) = section_card(gtk, "能力状态", "");
    let support = ui.label(gtk, "voice.support", "检查中…", "metric", 0.0, true);
    gtk.append(status, support);
    let details = ui.label(
        gtk,
        "voice.details",
        "语音发送依赖微信桥；supervisor 管理内核与桥，启动器不直接退出、重启或杀死已登录微信。",
        "body",
        0.0,
        true,
    );
    gtk.append(status, details);
    gtk.append(body, status);

    let (_, config) = section_card(
        gtk,
        "语音识别配置",
        "完整 voice.* 字段在「设置 → 语音（识别）」编辑；本页展示当前服务与认证状态。",
    );
    let summary = ui.label(gtk, "voice.config", "尚未读取", "list", 0.0, true);
    gtk.set_selectable(summary);
    gtk.append(config, summary);
    gtk.append(body, config);
}

fn build_moments(gtk: &Gtk, ui: &mut Ui) {
    let (_, body) = ui.page(
        gtk,
        "moments",
        "朋友圈",
        "读取最近快照、自动点赞策略和定时发表。真实读取/发表受桥接认证与显式确认约束。",
    );
    let actions = ui.widget("page:moments:actions");
    gtk.append(
        actions,
        ui.button(gtk, "moments.refresh", "⟳ 刷新", "action"),
    );
    gtk.append(
        actions,
        ui.button(gtk, "moments.read", "读取朋友圈", "primary"),
    );

    let (_, automation) = section_card(gtk, "自动策略", "");
    let auto_like = ui.check(gtk, "moments.auto-like", "自动点赞符合条件的动态");
    row(gtk, automation, "自动点赞", auto_like, "");
    let auto_hours = ui.entry(gtk, "moments.auto-hours", "0");
    row(
        gtk,
        automation,
        "每几小时自动读取（0=关闭）",
        auto_hours,
        "",
    );
    let keyword = ui.entry(gtk, "moments.keyword", "正文关键词");
    row(gtk, automation, "读取关键词", keyword, "");
    let username = ui.entry(gtk, "moments.username", "发布者昵称");
    row(gtk, automation, "发布者", username, "");
    let buttons = button_row(gtk, automation);
    gtk.append(
        buttons,
        ui.button(gtk, "moments.save-auto", "保存自动策略", "primary"),
    );
    gtk.append(body, automation);

    let (_, publish) = section_card(
        gtk,
        "定时发表",
        "首次开启需要桥接确认微信账号。测试发表是外部副作用，必须勾选确认。",
    );
    for (key, label) in [
        ("moments.publish-feature", "开启朋友圈发表总开关"),
        ("moments.publish-enabled", "开启定时发表"),
        ("moments.publish-image", "按情绪选择配图"),
        ("moments.publish-confirm", "我确认测试发表会真实写入朋友圈"),
    ] {
        let check = ui.check(gtk, key, label);
        gtk.append(publish, check);
    }
    let interval = ui.entry(gtk, "moments.interval", "6");
    row(gtk, publish, "发表间隔（小时）", interval, "可填小数。");
    let max = ui.entry(gtk, "moments.max", "1");
    row(gtk, publish, "每日上限（0=不限）", max, "");
    let buttons = button_row(gtk, publish);
    gtk.append(
        buttons,
        ui.button(gtk, "moments.save-publish", "保存发表设置", "primary"),
    );
    gtk.append(
        buttons,
        ui.button(gtk, "moments.test-publish", "立即生成并发表", "danger"),
    );
    gtk.append(body, publish);

    let (_, latest) = section_card(gtk, "最近读取结果", "");
    let output = ui.label(
        gtk,
        "moments.output",
        "尚无本地快照。读取结果最多展示 100 条并截断长正文。",
        "list",
        0.0,
        true,
    );
    gtk.set_selectable(output);
    gtk.append(latest, output);
    gtk.append(body, latest);
    let status = ui.label(gtk, "moments.status", "尚未加载", "status", 0.0, true);
    gtk.append(body, status);
}

fn build_reminders(gtk: &Gtk, ui: &mut Ui) {
    let (_, body) = ui.page(
        gtk,
        "reminders",
        "主动与提醒",
        "配置主动搭话、日记与提醒规则，查看并取消真实提醒。发送由桥接执行。",
    );
    let actions = ui.widget("page:reminders:actions");
    gtk.append(
        actions,
        ui.button(gtk, "reminders.refresh", "⟳ 刷新", "action"),
    );

    let (_, diary) = section_card(gtk, "日记", "只记录与主人的私聊；当天没有素材时不生成。");
    let diary_enabled = ui.check(gtk, "diary.enabled", "每天自动写");
    gtk.append(diary, diary_enabled);
    let diary_send = ui.check(gtk, "diary.send", "写完发给主人");
    gtk.append(diary, diary_send);
    let diary_time = ui.entry(gtk, "diary.time", "23:00");
    row(gtk, diary, "生成时间", diary_time, "24 小时制。");
    let diary_status = ui.label(gtk, "diary.status", "尚未读取", "list", 0.0, true);
    gtk.append(diary, diary_status);
    let buttons = button_row(gtk, diary);
    gtk.append(
        buttons,
        ui.button(gtk, "diary.save", "保存日记设置", "primary"),
    );
    gtk.append(
        buttons,
        ui.button(gtk, "diary.generate", "立即写一篇", "action"),
    );
    gtk.append(
        buttons,
        ui.button(gtk, "diary.open", "打开数据目录", "action"),
    );
    gtk.append(body, diary);

    let (_, care) = section_card(gtk, "主动搭话", "默认只找主人；群聊需单独允许。");
    for (key, label) in [
        ("care.enabled", "开启主动搭话"),
        ("care.only-master", "只找主人"),
        ("care.groups", "允许在群里主动"),
        ("care.others", "允许主动找别人"),
    ] {
        gtk.append(care, ui.check(gtk, key, label));
    }
    for (key, label, hint) in [
        ("care.every", "平均间隔（分钟）", "5–1440"),
        ("care.jitter", "间隔浮动（分钟）", "0–180"),
        ("care.max", "每天最多几次（0=不限）", "0–50"),
        ("care.quiet", "刚聊过先跳过（分钟）", "0–1440"),
        (
            "care.windows",
            "允许的时间段（一行一个）",
            "例如 09:00-12:00；留空使用默认时间窗",
        ),
        (
            "care.whitelist",
            "主动搭话白名单（一行一个）",
            "留空=主人+文件传输助手",
        ),
        (
            "group.muted-groups",
            "全局发言黑名单（一行一个）",
            "这些群永不主动发言，也不自动回复",
        ),
    ] {
        let control = if key.ends_with("windows")
            || key.ends_with("whitelist")
            || key.ends_with("muted-groups")
        {
            ui.text_view(gtk, key, "")
        } else {
            ui.entry(gtk, key, "")
        };
        row(gtk, care, label, control, hint);
    }
    let whitelist_only = ui.check(gtk, "care.whitelist-only", "微信回复也仅允许白名单会话");
    gtk.append(care, whitelist_only);
    let buttons = button_row(gtk, care);
    gtk.append(
        buttons,
        ui.button(gtk, "care.save", "保存主动搭话", "primary"),
    );
    gtk.append(body, care);

    let (_, rules) = section_card(gtk, "提醒规则", "提醒不限制时间段：到点就发。");
    let reminder_enabled = ui.check(gtk, "reminder.enabled", "开启提醒");
    gtk.append(rules, reminder_enabled);
    let reminder_max = ui.entry(gtk, "reminder.max", "0");
    row(gtk, rules, "每天最多提醒几次（0=不限）", reminder_max, "");
    let reminder_quiet = ui.entry(gtk, "reminder.quiet", "0");
    row(gtk, rules, "刚聊过先跳过（分钟）", reminder_quiet, "");
    let buttons = button_row(gtk, rules);
    gtk.append(
        buttons,
        ui.button(gtk, "reminder.save", "保存提醒规则", "primary"),
    );
    gtk.append(body, rules);

    let (_, list_card) = section_card(gtk, "提醒列表", "取消操作会真实写入提醒服务。");
    let list = ui.label(gtk, "reminders.list", "尚无提醒。", "list", 0.0, true);
    gtk.set_selectable(list);
    gtk.append(list_card, list);
    let cancel_id = ui.entry(gtk, "reminder.cancel-id", "提醒 ID");
    row(gtk, list_card, "取消提醒 ID", cancel_id, "");
    ui.check(gtk, "reminder.cancel-confirm", "我确认取消这条提醒");
    gtk.append(list_card, ui.widget("reminder.cancel-confirm"));
    let buttons = button_row(gtk, list_card);
    gtk.append(
        buttons,
        ui.button(gtk, "reminder.cancel", "取消提醒", "danger"),
    );
    gtk.append(body, list_card);
    let status = ui.label(gtk, "reminders.status", "尚未加载", "status", 0.0, true);
    gtk.append(body, status);
}

fn build_bridge(gtk: &Gtk, ui: &mut Ui) {
    let (_, body) = ui.page(
        gtk,
        "bridge",
        "微信桥接",
        "只读显示桥接认证、账号和权限。supervisor 管理内核与桥，但不直接退出、重启或杀死已登录微信。",
    );
    let actions = ui.widget("page:bridge:actions");
    gtk.append(
        actions,
        ui.button(gtk, "bridge.refresh", "⟳ 刷新状态", "action"),
    );
    gtk.append(
        actions,
        ui.button(gtk, "bridge.scan", "刷新账号缓存", "action"),
    );

    let (_, status) = section_card(gtk, "桥接与账号", "");
    let capability = ui.label(gtk, "bridge.capability", "检查中…", "metric", 0.0, true);
    gtk.append(status, capability);
    let accounts = ui.label(gtk, "bridge.accounts", "尚未读取账号", "list", 0.0, true);
    gtk.set_selectable(accounts);
    gtk.append(status, accounts);
    gtk.append(
        status,
        gtk.styled_label(
            "账号切换仍由原 supervisor/bridge/service 流程管理；启动器不直接退出、重启或杀死已登录微信。",
            "warning",
            0.0,
            true,
        ),
    );
    gtk.append(body, status);

    let (_, safe) = section_card(
        gtk,
        "安全配置",
        "这些字段只写 config.json，不触发进程控制。",
    );
    let guard = ui.check(gtk, "bridge.account-guard", "双开时钉死账号");
    row(gtk, safe, "双开守卫", guard, "");
    let sending = ui.check(gtk, "bridge.send-enabled", "允许发送回复");
    row(gtk, safe, "消息发送", sending, "");
    let pat = ui.check(gtk, "bridge.pat", "启用拍一拍");
    row(gtk, safe, "拍一拍", pat, "");
    let image_fetch = ui.entry(gtk, "bridge.image-fetch", "clear");
    row(gtk, safe, "图片取图方式", image_fetch, "clear 或 window。");
    let db_dir = ui.entry(gtk, "bridge.db-dir", "微信数据根目录");
    row(gtk, safe, "微信数据根目录", db_dir, "留空自动探测。");
    let buttons = button_row(gtk, safe);
    gtk.append(
        buttons,
        ui.button(gtk, "bridge.save", "保存安全配置", "primary"),
    );
    gtk.append(body, safe);
    let status_line = ui.label(gtk, "bridge.status", "尚未加载", "status", 0.0, true);
    gtk.append(body, status_line);
}

fn build_diagnostics(gtk: &Gtk, ui: &mut Ui) {
    let (_, body) = ui.page(
        gtk,
        "diagnostics",
        "诊断",
        "汇总内核、桥接认证、配置目录、运行时与最近启动器日志。不会导出聊天正文。",
    );
    let actions = ui.widget("page:diagnostics:actions");
    gtk.append(
        actions,
        ui.button(gtk, "diagnostics.refresh", "⟳ 重新自检", "action"),
    );
    gtk.append(
        actions,
        ui.button(gtk, "diagnostics.open-data", "打开数据目录", "action"),
    );

    let (_, checks) = section_card(gtk, "自检", "");
    let summary = ui.label(gtk, "diagnostics.checks", "正在检查…", "list", 0.0, true);
    gtk.set_selectable(summary);
    gtk.append(checks, summary);
    gtk.append(body, checks);
    let (_, paths) = section_card(gtk, "路径与运行时", "");
    let path_text = ui.label(gtk, "diagnostics.paths", "—", "list", 0.0, true);
    gtk.set_selectable(path_text);
    gtk.append(paths, path_text);
    gtk.append(body, paths);
    let (_, logs) = section_card(
        gtk,
        "最近启动器日志",
        "只读取 linux-launcher.log，不含聊天正文。",
    );
    let log_text = ui.label(gtk, "diagnostics.logs", "尚无日志", "log", 0.0, true);
    gtk.set_selectable(log_text);
    gtk.append(logs, log_text);
    gtk.append(body, logs);
}

fn build_plugins(gtk: &Gtk, ui: &mut Ui) {
    let (_, body) = ui.page(
        gtk,
        "plugins",
        "插件市场",
        "读取真实插件运行时状态、能力接口与随包官方目录。安装/运行仍由插件运行时控制。",
    );
    let actions = ui.widget("page:plugins:actions");
    gtk.append(
        actions,
        ui.button(gtk, "plugins.refresh", "⟳ 刷新", "action"),
    );

    let (_, state) = section_card(gtk, "运行时", "");
    let enabled = ui.check(gtk, "plugins.enabled", "启用统一协议插件");
    row(gtk, state, "总开关", enabled, "通过 /api/features 写回。");
    let buttons = button_row(gtk, state);
    gtk.append(
        buttons,
        ui.button(gtk, "plugins.save", "保存开关", "primary"),
    );
    gtk.append(body, state);

    let (_, installed) = section_card(gtk, "已安装插件", "");
    let list = ui.label(
        gtk,
        "plugins.installed",
        "尚未读取插件状态",
        "list",
        0.0,
        true,
    );
    gtk.set_selectable(list);
    gtk.append(installed, list);
    gtk.append(body, installed);
    let (_, catalog) = section_card(
        gtk,
        "随包官方插件目录",
        "来自 launcher/Assets/official-plugins.json；只显示元数据，不执行插件。",
    );
    let official = ui.label(gtk, "plugins.official", "尚未读取", "list", 0.0, true);
    gtk.set_selectable(official);
    gtk.append(catalog, official);
    gtk.append(body, catalog);
    let status = ui.label(gtk, "plugins.status", "尚未加载", "status", 0.0, true);
    gtk.append(body, status);
}

fn build_settings(gtk: &Gtk, ui: &mut Ui) {
    let (_, body) = ui.page(
        gtk,
        "settings",
        "设置",
        "由 resources/windows-settings.json 的 76 个字段生成。模型配置属于本页，不另造顶层导航。",
    );
    let actions = ui.widget("page:settings:actions");
    gtk.append(
        actions,
        ui.button(gtk, "settings.reload", "⟳ 重新读取", "action"),
    );
    gtk.append(
        actions,
        ui.button(gtk, "settings.save", "保存所有修改", "primary"),
    );
    gtk.append(
        actions,
        ui.button(gtk, "settings.test-model", "测试模型连接", "action"),
    );

    let schema = schema();
    for group in &schema.groups {
        let (card, group_body) = section_card(gtk, &group.title, &group.note);
        for field in &group.fields {
            add_setting_field(gtk, ui, group_body, field);
        }
        let buttons = button_row(gtk, group_body);
        let reset_key = format!("settings.reset.{}", group.id);
        let reset = ui.button(gtk, &reset_key, "本组恢复默认", "action");
        gtk.append(buttons, reset);
        gtk.append(body, card);
    }
    let status = ui.label(gtk, "settings.status", "尚未加载", "status", 0.0, true);
    gtk.append(body, status);
}

fn add_setting_field(gtk: &Gtk, ui: &mut Ui, parent: Widget, field: &'static FieldSpec) {
    let root = gtk.vbox(4);
    gtk.add_class(root, "field-block");
    gtk.append(
        root,
        gtk.styled_label(&field.label, "field-label", 0.0, true),
    );
    let control = match field.kind {
        FieldKind::Bool => {
            let widget = gtk.check_button("");
            Control::Check(widget)
        }
        FieldKind::Number | FieldKind::SelectNumber => {
            if !field.options.is_empty() {
                dropdown_control(gtk, &field.options)
            } else {
                let min = field.min.unwrap_or(-1_000_000.0);
                let max = field.max.unwrap_or(1_000_000.0);
                Control::Spin(gtk.spin(
                    min,
                    max,
                    field.step,
                    spin_digits(field.step, field.integer),
                ))
            }
        }
        FieldKind::Slider => {
            let widget = gtk.scale(
                field.min.unwrap_or(0.0),
                field.max.unwrap_or(100.0),
                field.step,
            );
            Control::Scale(widget)
        }
        FieldKind::SliderInput => {
            let min = field.min.unwrap_or(0.0);
            let max = field.max.unwrap_or(100_000.0);
            let scale = gtk.scale(min, max, field.step);
            let spin = gtk.spin(
                field.input_min.unwrap_or(min),
                field.input_max.unwrap_or(100_000.0),
                field.step,
                spin_digits(field.step, field.integer),
            );
            Control::SliderInput { scale, spin }
        }
        FieldKind::Select => {
            if field.path == "provider" || field.path == "visionProvider" {
                let placeholder = if field.path == "provider" {
                    "读取模型服务…"
                } else {
                    "读取看图服务商…"
                };
                Control::DropDown {
                    widget: gtk.drop_down(&[placeholder]),
                    options: RefCell::new(DropDownOptions::default()),
                }
            } else if field.editable || field.options.is_empty() {
                let entry = gtk.entry();
                Control::Entry(entry)
            } else {
                dropdown_control(gtk, &field.options)
            }
        }
        FieldKind::Multiline | FieldKind::MultiSelect => Control::TextView(gtk.text_view("")),
        FieldKind::Secret => Control::Password(gtk.password_entry()),
        FieldKind::Text | FieldKind::File | FieldKind::Color => Control::Entry(gtk.entry()),
    };
    let control_widget = match &control {
        Control::Entry(widget)
        | Control::Password(widget)
        | Control::TextView(widget)
        | Control::Check(widget)
        | Control::Spin(widget)
        | Control::Scale(widget) => *widget,
        Control::DropDown { widget, .. } => *widget,
        Control::SliderInput { scale, spin } => {
            let pair = gtk.hbox(6);
            gtk.expand(*scale, true, false);
            gtk.append(pair, *scale);
            gtk.append(pair, *spin);
            gtk.append(root, pair);
            let hint = hint_text(field);
            if !hint.is_empty() {
                gtk.append(root, gtk.styled_label(&hint, "field-hint", 0.0, true));
            }
            let status = if field.is_secret() {
                let label = gtk.styled_label("", "secret-state", 0.0, false);
                Some(label)
            } else {
                None
            };
            ui.settings.push(SettingControl {
                field,
                control,
                secret_status: status,
            });
            gtk.append(parent, root);
            return;
        }
    };
    match control_widget {
        _ if field.kind == FieldKind::Bool => gtk.add_class(control_widget, "check"),
        _ if matches!(field.kind, FieldKind::Multiline | FieldKind::MultiSelect) => {
            gtk.add_class(control_widget, "field-text")
        }
        _ => gtk.add_class(control_widget, "field"),
    }
    gtk.append(root, control_widget);
    let secret_status = if field.is_secret() {
        let status = gtk.styled_label("", "secret-state", 0.0, false);
        gtk.append(root, status);
        if field.target == FieldTarget::Config {
            let clear_key = format!("settings.clear-secret.{}", field.path);
            let clear = ui.button(gtk, &clear_key, "清除已保存密钥", "danger");
            gtk.append(root, clear);
        }
        Some(status)
    } else {
        None
    };
    let hint = hint_text(field);
    if !hint.is_empty() {
        gtk.append(root, gtk.styled_label(&hint, "field-hint", 0.0, true));
    }
    ui.settings.push(SettingControl {
        field,
        control,
        secret_status,
    });
    gtk.append(parent, root);
}

fn dropdown_control(gtk: &Gtk, options: &[crate::settings_schema::FieldOption]) -> Control {
    let labels = options
        .iter()
        .map(|item| item.label.as_str())
        .collect::<Vec<_>>();
    Control::DropDown {
        widget: gtk.drop_down(&labels),
        options: RefCell::new(DropDownOptions {
            values: options.iter().map(|item| item.value.clone()).collect(),
            labels: options.iter().map(|item| item.label.clone()).collect(),
        }),
    }
}

fn hint_text(field: &FieldSpec) -> String {
    let range = match (field.min, field.max) {
        (Some(min), Some(max)) => format!("范围 {min}–{max}。"),
        (Some(min), None) => format!("最小值 {min}。"),
        _ => String::new(),
    };
    let options = if field.options.is_empty() {
        String::new()
    } else {
        format!(
            "选项：{}。",
            field
                .options
                .iter()
                .map(|item| item.value.as_str())
                .collect::<Vec<_>>()
                .join(" / ")
        )
    };
    format!("{} {}{}{}", field.hint, range, options, field.unit)
        .trim()
        .to_owned()
}

fn spin_digits(step: f64, integer: bool) -> u32 {
    if integer || !step.is_finite() || step <= 0.0 {
        return 0;
    }
    let mut digits = 0;
    let mut scaled = step;
    while scaled < 1.0 && digits < 6 {
        scaled *= 10.0;
        digits += 1;
    }
    digits.max(2)
}

#[derive(Clone)]
struct RuntimeContext {
    api: VerifiedApi,
    paths: Paths,
    service: Arc<ServiceController>,
    offline: Option<OfflineSnapshot>,
}

#[derive(Clone)]
struct VerifiedApi {
    client: ApiClient,
    paths: Paths,
}

impl VerifiedApi {
    fn verify_workspace(&self) -> Result<(), ApiError> {
        let config = self
            .client
            .get("/api/config")
            .map_err(|error| workspace_error(format!("内核配置身份读取失败：{error}")))?;
        let settings = self
            .client
            .get("/api/settings")
            .map_err(|error| workspace_error(format!("内核数据目录身份读取失败：{error}")))?;
        verify_workspace_payloads(&config, &settings, &self.paths)
    }

    fn get(&self, path: &str) -> Result<Value, ApiError> {
        self.verify_workspace()?;
        self.client.get(path)
    }

    fn post(&self, path: &str, body: &Value) -> Result<Value, ApiError> {
        self.verify_workspace()?;
        self.client.post(path, body)
    }

    fn post_timeout(&self, path: &str, body: &Value, timeout: Duration) -> Result<Value, ApiError> {
        self.verify_workspace()?;
        self.client.post_timeout(path, body, timeout)
    }

    fn base_url(&self) -> Result<String, ApiError> {
        self.client.base_url()
    }
}

fn verify_workspace_payloads(
    config: &Value,
    settings: &Value,
    paths: &Paths,
) -> Result<(), ApiError> {
    let config_file = config
        .get("configFile")
        .and_then(Value::as_str)
        .map(Path::new);
    let settings_file = config
        .get("settingsFile")
        .and_then(Value::as_str)
        .map(Path::new);
    if !config_file.is_some_and(|path| same_path(path, &paths.config_file()))
        || !settings_file
            .is_some_and(|path| same_path(path, &paths.data_home.join("settings.json")))
    {
        return Err(workspace_error(
            "当前端口上的内核使用了另一套配置目录，已拒绝读写",
        ));
    }
    let data_dir = settings.get("dataDir").and_then(Value::as_str);
    if !data_dir.is_some_and(|path| same_path(Path::new(path), &paths.data_home)) {
        return Err(workspace_error(
            "当前端口上的内核没有返回匹配的 dataDir，已拒绝读写",
        ));
    }
    Ok(())
}

impl RuntimeContext {
    fn save_configuration(&self, path: &str, body: &Value) -> Result<Value, String> {
        match self.api.post(path, body) {
            Ok(value) => Ok(value),
            Err(error) if can_fallback_offline(path, &error) => {
                let Some(offline) = &self.offline else {
                    return Err(error.to_string());
                };
                offline
                    .save(&json!({ "path": path, "body": body }))
                    .map_err(|offline_error| format!("{error}；离线保存也失败：{offline_error}"))
            }
            Err(error) => Err(error.to_string()),
        }
    }

    fn patch_configuration(&self, patch: Value) -> Result<Value, String> {
        self.save_configuration("/api/config", &json!({ "patch": patch }))
    }
}

fn is_configuration_route(path: &str) -> bool {
    matches!(
        path,
        "/api/config"
            | "/api/config/reset"
            | "/api/config/clear-secrets"
            | "/api/settings"
            | "/api/persona"
            | "/api/persona/preset"
            | "/api/persona/preset/save"
            | "/api/persona/preset/delete"
            | "/api/persona/preset/rename"
            | "/api/persona/preset/reset-market"
            | "/api/features"
            | "/api/moments/settings"
            | "/api/moments/publish-settings"
    )
}

fn is_offline_fallback_error(error: &ApiError) -> bool {
    matches!(
        error.code.as_str(),
        "connection_refused"
            | "timeout"
            | "workspace_mismatch"
            | "resolve_failed"
            | "io_error"
            | "port_unknown"
    )
}

fn can_fallback_offline(path: &str, error: &ApiError) -> bool {
    is_configuration_route(path) && is_offline_fallback_error(error)
}

fn workspace_error(message: impl Into<String>) -> ApiError {
    ApiError::new("workspace_mismatch", message)
}

fn same_path(left: &Path, right: &Path) -> bool {
    match (fs::canonicalize(left), fs::canonicalize(right)) {
        (Ok(left), Ok(right)) => left == right,
        _ => left == right,
    }
}

#[derive(Clone, Copy, Debug, Eq, PartialEq)]
enum TaskKind {
    Bootstrap,
    Status,
    Recent,
    Config,
    Settings,
    Persona,
    Presets,
    PersonaChats,
    StickerStatus,
    MomentsSettings,
    MomentsPublish,
    MomentsLatest,
    Reminders,
    Diary,
    Accounts,
    Plugins,
    PluginCapabilities,
    Diagnostics,
    ActionResult,
}

struct WorkResult {
    kind: TaskKind,
    result: Result<Value, String>,
}

struct App {
    gtk: Arc<Gtk>,
    ui: Rc<Ui>,
    context: RuntimeContext,
    sender: Sender<WorkResult>,
    receiver: Receiver<WorkResult>,
    current_page: Cell<usize>,
    ticks: Cell<u32>,
    pending: Cell<u32>,
    last_status: RefCell<Value>,
    last_config: RefCell<Value>,
    last_settings: RefCell<Value>,
    last_persona: RefCell<Value>,
    last_plugins: RefCell<Value>,
    last_diagnostics: RefCell<Value>,
}

impl App {
    fn new(gtk: Arc<Gtk>, paths: Paths, ui: Rc<Ui>) -> Rc<Self> {
        let client = api_client(&paths);
        let service = Arc::new(ServiceController::new(paths.clone(), client.clone()));
        let api = VerifiedApi {
            client,
            paths: paths.clone(),
        };
        let offline = OfflineSnapshot::resolve(&paths).ok();
        ui.set_label(
            &gtk,
            "status.path",
            &format!("配置：{}", paths.config_home.display()),
        );
        let (sender, receiver) = mpsc::channel();
        Rc::new(Self {
            gtk,
            ui,
            context: RuntimeContext {
                api,
                paths,
                service,
                offline,
            },
            sender,
            receiver,
            current_page: Cell::new(0),
            ticks: Cell::new(0),
            pending: Cell::new(0),
            last_status: RefCell::new(Value::Null),
            last_config: RefCell::new(Value::Null),
            last_settings: RefCell::new(Value::Null),
            last_persona: RefCell::new(Value::Null),
            last_plugins: RefCell::new(Value::Null),
            last_diagnostics: RefCell::new(Value::Null),
        })
    }

    fn wire(self: &Rc<Self>) {
        for (index, button) in self.ui.nav_buttons.iter().copied().enumerate() {
            let app = Rc::clone(self);
            connect(&self.gtk, button, "clicked", move || app.navigate(index));
        }
        self.on_clicked("kernel.start", |app| {
            app.service_action(ServiceAction::Start)
        });
        self.on_clicked("kernel.stop", |app| app.service_action(ServiceAction::Stop));
        self.on_clicked("kernel.restart", |app| {
            app.service_action(ServiceAction::Restart)
        });
        self.on_clicked("status.start", |app| {
            app.service_action(ServiceAction::Start)
        });
        self.on_clicked("status.stop", |app| app.service_action(ServiceAction::Stop));
        self.on_clicked("status.restart", |app| {
            app.service_action(ServiceAction::Restart)
        });
        self.on_clicked("status.refresh", |app| app.refresh_status_page());
        self.on_clicked("persona.reload", |app| app.refresh_persona());
        self.on_clicked("persona.save", |app| app.save_persona());
        self.on_clicked("persona.apply-preset", |app| app.apply_persona_preset());
        self.on_clicked("persona.save-preset", |app| app.save_persona_preset());
        self.on_clicked("persona.refresh-chats", |app| app.refresh_persona_chats());
        self.on_clicked("persona.reset-memory", |app| app.reset_persona_chat());
        self.on_clicked("stickers.refresh", |app| app.refresh_stickers());
        self.on_clicked("stickers.save", |app| app.save_stickers());
        self.on_clicked("stickers.add-category", |app| app.add_sticker_category());
        self.on_clicked("stickers.remove-category-btn", |app| {
            app.remove_sticker_category()
        });
        self.on_clicked("stickers.test", |app| app.test_sticker());
        self.on_clicked("stickers.import", |app| app.import_stickers());
        self.on_clicked("stickers.open-folder", |app| app.open_sticker_folder());
        self.on_clicked("voice.refresh", |app| app.refresh_voice());
        self.on_clicked("moments.refresh", |app| app.refresh_moments());
        self.on_clicked("moments.read", |app| app.read_moments());
        self.on_clicked("moments.save-auto", |app| app.save_moments_auto());
        self.on_clicked("moments.save-publish", |app| app.save_moments_publish());
        self.on_clicked("moments.test-publish", |app| app.test_moments_publish());
        self.on_clicked("reminders.refresh", |app| app.refresh_reminders_page());
        self.on_clicked("diary.save", |app| app.save_diary());
        self.on_clicked("diary.generate", |app| app.generate_diary());
        self.on_clicked("diary.open", |app| {
            app.open_directory(&app.context.paths.data_home.join("diary"))
        });
        self.on_clicked("care.save", |app| app.save_care());
        self.on_clicked("reminder.save", |app| app.save_reminder_rules());
        self.on_clicked("reminder.cancel", |app| app.cancel_reminder());
        self.on_clicked("bridge.refresh", |app| app.refresh_bridge());
        self.on_clicked("bridge.scan", |app| app.scan_accounts());
        self.on_clicked("bridge.save", |app| app.save_bridge());
        self.on_clicked("diagnostics.refresh", |app| app.refresh_diagnostics());
        self.on_clicked("diagnostics.open-data", |app| {
            app.open_directory(&app.context.paths.data_home)
        });
        self.on_clicked("plugins.refresh", |app| app.refresh_plugins());
        self.on_clicked("plugins.save", |app| app.save_plugin_toggle());
        self.on_clicked("settings.reload", |app| app.refresh_settings());
        self.on_clicked("settings.save", |app| app.save_settings());
        self.on_clicked("settings.test-model", |app| app.test_model());
        self.wire_setting_buttons();
        self.start_timer();
    }

    fn on_clicked(self: &Rc<Self>, key: &str, action: impl Fn(&Rc<App>) + 'static) {
        let button = self.ui.widget(key);
        if button.is_null() {
            return;
        }
        let app = Rc::clone(self);
        connect(&self.gtk, button, "clicked", move || action(&app));
    }

    fn wire_setting_buttons(self: &Rc<Self>) {
        for group in &schema().groups {
            let key = format!("settings.reset.{}", group.id);
            let button = self.ui.widget(&key);
            if button.is_null() {
                continue;
            }
            let paths = group
                .fields
                .iter()
                .filter(|field| field.target == FieldTarget::Config)
                .map(|field| field.path.clone())
                .collect::<Vec<_>>();
            let app = Rc::clone(self);
            connect(&self.gtk, button, "clicked", move || {
                app.reset_setting_group(paths.clone(), &group.title);
            });
        }
        for field in schema().fields().filter(|field| field.is_secret()) {
            let key = format!("settings.clear-secret.{}", field.path);
            let button = self.ui.widget(&key);
            if button.is_null() {
                continue;
            }
            let app = Rc::clone(self);
            let path = field.path.clone();
            connect(&self.gtk, button, "clicked", move || {
                app.clear_secret(&path);
            });
        }
    }

    fn start_timer(self: &Rc<Self>) {
        let data = Box::into_raw(Box::new(Rc::downgrade(self))) as *mut c_void;
        self.gtk
            .timeout_add(180, timer_tick as *const () as *const c_void, data);
    }

    fn drain_results(self: &Rc<Self>) {
        while let Ok(work) = self.receiver.try_recv() {
            self.pending.set(self.pending.get().saturating_sub(1));
            self.apply_result(work);
        }
    }

    fn tick(self: &Rc<Self>) {
        let ticks = self.ticks.get().wrapping_add(1);
        self.ticks.set(ticks);
        if ticks % 20 == 0 {
            self.spawn_io(TaskKind::Status, |context| {
                context
                    .api
                    .get("/api/status")
                    .map_err(|error| error.to_string())
            });
        }
        if ticks % 80 == 0 && self.current_page.get() == 0 {
            self.spawn_io(TaskKind::Recent, |context| {
                context
                    .api
                    .get("/api/recent?limit=10")
                    .map_err(|error| error.to_string())
            });
        }
    }

    fn refresh_initial(self: &Rc<Self>) {
        self.set_status("正在读取本地配置与内核状态…");
        self.spawn_io(TaskKind::Bootstrap, |context| bootstrap(&context));
    }

    fn navigate(self: &Rc<Self>, index: usize) {
        let index = index.min(PAGE_KEYS.len() - 1);
        self.current_page.set(index);
        self.ui.set_page(&self.gtk, index);
        self.refresh_page(index);
    }

    fn refresh_page(self: &Rc<Self>, index: usize) {
        match index {
            0 => self.refresh_status_page(),
            1 => self.refresh_persona(),
            2 => self.refresh_stickers(),
            3 => self.refresh_voice(),
            4 => self.refresh_moments(),
            5 => self.refresh_reminders_page(),
            6 => self.refresh_bridge(),
            7 => self.refresh_diagnostics(),
            8 => self.refresh_plugins(),
            9 => self.refresh_settings(),
            _ => {}
        }
    }

    fn refresh_status_page(self: &Rc<Self>) {
        self.spawn_io(TaskKind::Status, |context| {
            context
                .api
                .get("/api/status")
                .map_err(|error| error.to_string())
        });
        self.spawn_io(TaskKind::Recent, |context| {
            context
                .api
                .get("/api/recent?limit=10")
                .map_err(|error| error.to_string())
        });
    }

    fn refresh_settings(self: &Rc<Self>) {
        self.spawn_io(TaskKind::Config, |context| {
            fetch_or_offline(&context, "/api/config")
        });
        self.spawn_io(TaskKind::Settings, |context| {
            fetch_or_offline(&context, "/api/settings")
        });
        self.spawn_io(TaskKind::Persona, |context| {
            fetch_or_offline(&context, "/api/persona")
        });
    }

    fn refresh_persona(self: &Rc<Self>) {
        self.spawn_io(TaskKind::Persona, |context| {
            fetch_or_offline(&context, "/api/persona")
        });
        self.spawn_io(TaskKind::Presets, |context| {
            fetch_or_offline(&context, "/api/persona/presets")
        });
        self.spawn_io(TaskKind::Settings, |context| {
            fetch_or_offline(&context, "/api/settings")
        });
        self.spawn_io(TaskKind::Config, |context| {
            fetch_or_offline(&context, "/api/config")
        });
    }

    fn refresh_persona_chats(self: &Rc<Self>) {
        self.spawn_io(TaskKind::PersonaChats, |context| {
            context
                .api
                .get("/api/memory/chats")
                .map_err(|error| format!("读取对话列表失败：{error}"))
        });
    }

    fn refresh_stickers(self: &Rc<Self>) {
        self.spawn_io(TaskKind::StickerStatus, |context| {
            context
                .api
                .get("/api/stickers/status")
                .map_err(|error| format!("表情包状态不可用：{error}"))
        });
        self.spawn_io(TaskKind::Config, |context| {
            fetch_or_offline(&context, "/api/config")
        });
    }

    fn refresh_voice(self: &Rc<Self>) {
        self.spawn_io(TaskKind::Status, |context| {
            context
                .api
                .get("/api/status")
                .map_err(|error| error.to_string())
        });
        self.spawn_io(TaskKind::Config, |context| {
            fetch_or_offline(&context, "/api/config")
        });
        self.spawn_io(TaskKind::Settings, |context| {
            fetch_or_offline(&context, "/api/settings")
        });
    }

    fn refresh_moments(self: &Rc<Self>) {
        self.spawn_io(TaskKind::MomentsSettings, |context| {
            fetch_or_offline(&context, "/api/moments/settings")
        });
        self.spawn_io(TaskKind::MomentsPublish, |context| {
            fetch_or_offline(&context, "/api/moments/publish-settings")
        });
        self.spawn_io(TaskKind::MomentsLatest, |context| {
            context
                .api
                .get("/api/moments/latest")
                .map_err(|error| error.to_string())
        });
        self.spawn_io(TaskKind::Config, |context| {
            fetch_or_offline(&context, "/api/config")
        });
    }

    fn refresh_reminders_page(self: &Rc<Self>) {
        self.spawn_io(TaskKind::Reminders, |context| {
            fetch_or_offline(&context, "/api/reminders")
        });
        self.spawn_io(TaskKind::Diary, |context| {
            fetch_or_offline(&context, "/api/diary")
        });
        self.spawn_io(TaskKind::Config, |context| {
            fetch_or_offline(&context, "/api/config")
        });
    }

    fn refresh_bridge(self: &Rc<Self>) {
        self.spawn_io(TaskKind::Status, |context| {
            context
                .api
                .get("/api/status")
                .map_err(|error| error.to_string())
        });
        self.spawn_io(TaskKind::Accounts, |context| {
            context
                .api
                .get("/api/wechat/accounts")
                .map_err(|error| error.to_string())
        });
        self.spawn_io(TaskKind::Config, |context| {
            fetch_or_offline(&context, "/api/config")
        });
    }

    fn refresh_diagnostics(self: &Rc<Self>) {
        self.spawn_io(TaskKind::Diagnostics, |context| diagnostics(&context));
    }

    fn refresh_plugins(self: &Rc<Self>) {
        self.spawn_io(TaskKind::Plugins, |context| {
            context
                .api
                .get("/api/plugins/status")
                .map_err(|error| format!("插件运行时不可用：{error}"))
        });
        self.spawn_io(TaskKind::PluginCapabilities, |context| {
            context
                .api
                .get("/api/plugins/capabilities")
                .map_err(|error| error.to_string())
        });
        self.load_official_plugins();
    }

    fn spawn_io<F>(self: &Rc<Self>, kind: TaskKind, work: F)
    where
        F: FnOnce(RuntimeContext) -> Result<Value, String> + Send + 'static,
    {
        let sender = self.sender.clone();
        let context = self.context.clone();
        self.pending.set(self.pending.get() + 1);
        thread::spawn(move || {
            let result = work(context);
            let _ = sender.send(WorkResult { kind, result });
        });
    }

    fn apply_result(self: &Rc<Self>, work: WorkResult) {
        match work.result {
            Ok(value) => match work.kind {
                TaskKind::Bootstrap => self.apply_bootstrap(&value),
                TaskKind::Status => self.apply_status(&value),
                TaskKind::Recent => self.apply_recent(&value),
                TaskKind::Config => self.apply_config(&value),
                TaskKind::Settings => self.apply_settings(&value),
                TaskKind::Persona => self.apply_persona(&value),
                TaskKind::Presets => self.apply_presets(&value),
                TaskKind::PersonaChats => self.apply_persona_chats(&value),
                TaskKind::StickerStatus => self.apply_stickers(&value),
                TaskKind::MomentsSettings => self.apply_moments_settings(&value),
                TaskKind::MomentsPublish => self.apply_moments_publish(&value),
                TaskKind::MomentsLatest => self.apply_moments_latest(&value),
                TaskKind::Reminders => self.apply_reminders(&value),
                TaskKind::Diary => self.apply_diary(&value),
                TaskKind::Accounts => self.apply_accounts(&value),
                TaskKind::Plugins => self.apply_plugins(&value),
                TaskKind::PluginCapabilities => self.apply_plugin_capabilities(&value),
                TaskKind::Diagnostics => self.apply_diagnostics(&value),
                TaskKind::ActionResult => self.apply_action(&value),
            },
            Err(error) => self.apply_error(work.kind, &error),
        }
    }

    fn apply_error(&self, kind: TaskKind, error: &str) {
        let key = match kind {
            TaskKind::Bootstrap | TaskKind::Status => "status.support",
            TaskKind::Persona | TaskKind::Presets | TaskKind::PersonaChats => "persona.status",
            TaskKind::StickerStatus => "stickers.status",
            TaskKind::MomentsSettings | TaskKind::MomentsPublish | TaskKind::MomentsLatest => {
                "moments.status"
            }
            TaskKind::Reminders | TaskKind::Diary => "reminders.status",
            TaskKind::Accounts => "bridge.status",
            TaskKind::Plugins | TaskKind::PluginCapabilities => "plugins.status",
            TaskKind::Diagnostics => "diagnostics.checks",
            TaskKind::Config | TaskKind::Settings => "settings.status",
            TaskKind::Recent => "status.recent",
            TaskKind::ActionResult => "status.global",
        };
        self.ui.set_label(&self.gtk, key, error);
        if kind == TaskKind::Bootstrap {
            self.ui.set_label(&self.gtk, "runtime.pill", "内核离线");
            self.ui
                .set_label(&self.gtk, "status.kernel", "未启动\n离线配置读取失败");
            self.ui
                .set_label(&self.gtk, "status.bridge", "不可用\n离线身份未核验");
            self.ui.set_label(&self.gtk, "status.wechat", "未连接");
            self.ui.set_label(
                &self.gtk,
                "status.support",
                &format!("离线模式，微信桥未核验\n{error}"),
            );
            self.set_status("内核离线 · 离线配置读取失败");
        } else if kind == TaskKind::ActionResult {
            self.set_status(error);
        }
    }

    fn apply_bootstrap(&self, value: &Value) {
        if let Some(status) = value.get("status").filter(|value| value.is_object()) {
            self.apply_status(status);
        }
        let online = value
            .get("online")
            .and_then(Value::as_bool)
            .unwrap_or(false);
        if let Some(data) = value.get("data").and_then(Value::as_object) {
            for (path, payload) in data {
                match path.as_str() {
                    "/api/config" => self.apply_config(payload),
                    "/api/settings" => self.apply_settings(payload),
                    "/api/persona" => self.apply_persona(payload),
                    "/api/persona/presets" => self.apply_presets(payload),
                    "/api/stickers/status" => self.apply_stickers(payload),
                    "/api/moments/settings" => self.apply_moments_settings(payload),
                    "/api/moments/publish-settings" => self.apply_moments_publish(payload),
                    "/api/moments/latest" => self.apply_moments_latest(payload),
                    "/api/reminders" => self.apply_reminders(payload),
                    "/api/diary" => self.apply_diary(payload),
                    "/api/wechat/accounts" => self.apply_accounts(payload),
                    "/api/plugins/status" => self.apply_plugins(payload),
                    "/api/plugins/capabilities" => self.apply_plugin_capabilities(payload),
                    _ => {}
                }
            }
        }
        if let Some(errors) = value.get("errors").and_then(Value::as_object) {
            if !errors.is_empty() {
                let text = errors
                    .iter()
                    .filter_map(|(path, error)| {
                        error.as_str().map(|error| format!("{path}: {error}"))
                    })
                    .collect::<Vec<_>>()
                    .join("；");
                self.ui.set_label(&self.gtk, "status.support", &text);
            }
        }
        self.load_official_plugins();
        if online {
            self.set_status("内核在线；配置由回环 API 读取");
        } else {
            self.ui.set_label(&self.gtk, "runtime.pill", "内核离线");
            self.ui
                .set_label(&self.gtk, "status.kernel", "未启动\n离线配置已读取");
            self.ui
                .set_label(&self.gtk, "status.bridge", "不可用\n离线身份未核验");
            self.ui.set_label(&self.gtk, "status.wechat", "未连接");
            self.ui
                .set_label(&self.gtk, "status.support", "离线模式，微信桥未核验");
            self.set_status("内核离线 · 已通过 Node launcherSnapshot 离线读取本地配置");
        }
    }

    fn apply_status(&self, value: &Value) {
        *self.last_status.borrow_mut() = value.clone();
        let ok = value.get("ok").and_then(Value::as_bool).unwrap_or(false);
        let provider = text(value, "providerLabel");
        let provider = if provider.is_empty() {
            text(value, "provider")
        } else {
            provider
        };
        let model = text(value, "model");
        self.ui.set_label(
            &self.gtk,
            "runtime.pill",
            &if ok {
                format!("内核在线 · {provider}/{model}")
            } else {
                "内核离线".to_owned()
            },
        );
        self.ui.set_label(
            &self.gtk,
            "status.kernel",
            &if ok {
                format!(
                    "运行中\n模型 {provider} / {model}\n版本 {} · Node {}",
                    text(value, "packageVersion"),
                    text(value, "node")
                )
            } else {
                "未启动\n点顶栏启动内核".to_owned()
            },
        );
        let bridge = value.get("wechatBridge").unwrap_or(&Value::Null);
        let supported = bridge
            .get("supported")
            .and_then(Value::as_bool)
            .unwrap_or(false);
        let bridge_reason = text(bridge, "reason");
        self.ui.set_label(
            &self.gtk,
            "status.bridge",
            &if supported {
                format!("可用\nbackend {}", text(bridge, "backend"))
            } else {
                format!("不支持\n{bridge_reason}")
            },
        );
        let account = gateway_bridge(value, "accountNick");
        let account_reason = gateway_bridge(value, "accountWhy");
        self.ui.set_label(
            &self.gtk,
            "status.wechat",
            &if supported {
                if account.is_empty() {
                    "账号未确认\n查看微信桥接页".to_owned()
                } else {
                    format!("{account}\n{account_reason}")
                }
            } else {
                "认证门禁未通过\n启动器不直接退出/重启/杀死微信".to_owned()
            },
        );
        let memory = value.get("memory").unwrap_or(&Value::Null);
        self.ui.set_label(
            &self.gtk,
            "status.usage",
            &format!(
                "会话 {} · 消息 {} · 回复 {}\n模型 {} · Mock {} · 密钥 {}",
                integer(memory, "sessions"),
                integer(memory, "messages"),
                integer(memory, "totalReplies"),
                model,
                yes_no(value.get("mock").and_then(Value::as_bool).unwrap_or(false)),
                if value
                    .get("hasKey")
                    .and_then(Value::as_bool)
                    .unwrap_or(false)
                {
                    "已配置"
                } else {
                    "未配置"
                }
            ),
        );
        self.ui.set_label(
            &self.gtk,
            "status.support",
            &if supported {
                "微信桥接认证门禁：已通过。仍只执行用户明确发起的受控操作。".to_owned()
            } else {
                format!("微信桥接认证门禁：{bridge_reason}")
            },
        );
        self.ui.set_label(
            &self.gtk,
            "bridge.capability",
            &format!(
                "{} · backend {} · 客户端 {}\n{}",
                if supported {
                    "桥接可用"
                } else {
                    "桥接不可用"
                },
                text(bridge, "backend"),
                text(bridge, "clientVersion"),
                bridge_reason
            ),
        );
        self.ui.set_label(
            &self.gtk,
            "voice.support",
            &if supported {
                "微信桥接认证已通过。语音发送仍需已登录微信、录音权限和前台窗口。".to_owned()
            } else {
                format!("Linux 语音发送暂不可用：{bridge_reason}")
            },
        );
    }

    fn apply_recent(&self, value: &Value) {
        let mut lines = Vec::new();
        if let Some(items) = value.get("items").and_then(Value::as_array) {
            for item in items.iter().take(10) {
                let who = text(item, "who");
                let body = truncate(&text(item, "text"), 180);
                lines.push(format!("{who}：{body}"));
            }
        }
        let content = if lines.is_empty() {
            "还没有消息。先在微信里跟她说一句。".to_owned()
        } else {
            lines.join("\n\n")
        };
        self.ui.set_label(&self.gtk, "status.recent", &content);
    }

    fn apply_config(&self, value: &Value) {
        *self.last_config.borrow_mut() = value.clone();
        let config = value.get("config").unwrap_or(value);
        let masks = value.get("secretMasks").unwrap_or(&Value::Null);
        let secrets = value.get("secrets").unwrap_or(&Value::Null);
        self.update_setting_controls(config, masks, secrets);
        self.update_persona_config_fields(config);
        self.update_sticker_config_fields(config);
        self.update_reminder_config_fields(config);
        self.update_bridge_config_fields(config);
        self.ui.set_label(
            &self.gtk,
            "settings.status",
            &format!("已读取 {}\n密钥留空表示不修改。", text(value, "configFile")),
        );
        self.ui.set_label(
            &self.gtk,
            "voice.config",
            &format!(
                "语音识别：{} · provider {}\n模型 {} · 超时 {} ms · 最长 {} 秒",
                if bool_at(config, "voice.enabled") {
                    "开启"
                } else {
                    "关闭"
                },
                text_at(config, "voice.provider"),
                text_at(config, "voice.model"),
                integer_at(config, "voice.timeoutMs"),
                integer_at(config, "voice.maxSeconds")
            ),
        );
    }

    fn update_setting_controls(&self, config: &Value, masks: &Value, secrets: &Value) {
        let local = read_launcher_ui(&self.context.paths).unwrap_or_else(|| json!({}));
        for control in &self.ui.settings {
            let source = match control.field.target {
                FieldTarget::Config => config,
                FieldTarget::LauncherJson => &local,
                FieldTarget::Settings => continue,
            };
            let value = dotted(source, &control.field.path);
            if control.field.is_secret() {
                set_control_value(&self.gtk, &control.control, &Value::Null);
            } else {
                set_control_value(&self.gtk, &control.control, &value);
            }
            if let Some(status) = control.secret_status {
                let has_secret = secrets
                    .get(&control.field.path)
                    .and_then(Value::as_bool)
                    .unwrap_or(false);
                let mask = text_at(masks, &control.field.path);
                self.gtk.set_label(
                    status,
                    &if has_secret {
                        format!("已设置：{mask}")
                    } else {
                        "未设置".to_owned()
                    },
                );
                self.gtk.set_visible(status, true);
            }
        }
    }

    fn apply_settings(&self, value: &Value) {
        *self.last_settings.borrow_mut() = value.clone();
        for control in &self.ui.settings {
            if control.field.target != FieldTarget::Settings {
                continue;
            }
            if matches!(control.field.path.as_str(), "provider" | "visionProvider") {
                self.update_provider_dropdown(control, value);
                continue;
            }
            let read_path = control
                .field
                .read_path
                .as_deref()
                .unwrap_or(&control.field.path);
            let projected = dotted(value, read_path);
            if control.field.is_secret() {
                set_control_value(&self.gtk, &control.control, &Value::Null);
            } else {
                set_control_value(&self.gtk, &control.control, &projected);
            }
            if let Some(status) = control.secret_status {
                let (configured, mask) = match control.field.path.as_str() {
                    "apiKey" => (
                        value
                            .get("hasKey")
                            .and_then(Value::as_bool)
                            .unwrap_or(false),
                        text(value, "keyMasked"),
                    ),
                    "visionApiKey" => (
                        value
                            .get("vision")
                            .and_then(|vision| vision.get("configured"))
                            .and_then(Value::as_bool)
                            .unwrap_or(false),
                        text(&value["vision"], "keyMasked"),
                    ),
                    _ => (false, String::new()),
                };
                self.gtk.set_label(
                    status,
                    &if configured {
                        format!("已设置：{mask}")
                    } else {
                        "未设置".to_owned()
                    },
                );
            }
        }
        self.ui.set_label(
            &self.gtk,
            "voice.config",
            &format!(
                "{} · {}\n接口 {} · 模型 {}\n{}",
                text(value, "providerLabel"),
                text(value, "model"),
                text(value, "baseUrl"),
                text(value, "model"),
                if value
                    .get("thinking")
                    .and_then(Value::as_bool)
                    .unwrap_or(false)
                {
                    "深度思考已开启"
                } else {
                    "深度思考已关闭"
                }
            ),
        );
        self.ui.set_label(
            &self.gtk,
            "settings.status",
            &format!(
                "模型：{} / {}\n密钥：{}",
                text(value, "providerLabel"),
                text(value, "model"),
                if value
                    .get("hasKey")
                    .and_then(Value::as_bool)
                    .unwrap_or(false)
                {
                    "已保存"
                } else {
                    "未保存"
                }
            ),
        );
    }

    fn update_provider_dropdown(&self, control: &SettingControl, settings: &Value) {
        let providers = settings.get("providers").unwrap_or(&Value::Null);
        let mut entries = providers
            .as_object()
            .map(|object| object.iter().collect::<Vec<_>>())
            .unwrap_or_default();
        entries.sort_by(|left, right| left.0.cmp(right.0));
        let mut values = Vec::new();
        let mut labels = Vec::new();
        if control.field.path == "visionProvider" {
            values.push(String::new());
            labels.push("自动跟随聊天模型".to_owned());
        }
        for (key, provider) in entries {
            if control.field.path == "visionProvider"
                && provider
                    .get("visionModels")
                    .and_then(Value::as_array)
                    .is_none_or(Vec::is_empty)
            {
                continue;
            }
            let label = provider.get("label").and_then(Value::as_str).unwrap_or(key);
            values.push(key.clone());
            labels.push(format!("{label}（{key}）"));
        }
        let current_path = if control.field.path == "visionProvider" {
            "vision.provider"
        } else {
            "provider"
        };
        let current = dotted(settings, current_path)
            .as_str()
            .unwrap_or_default()
            .to_owned();
        if control.field.path == "visionProvider" {
            values.push("custom".to_owned());
            labels.push("自定义（自己填接口地址和模型）".to_owned());
        }
        let mut index = values.iter().position(|value| value == &current);
        if current.is_empty() && control.field.path == "visionProvider" {
            index = Some(0);
        }
        if index.is_none() {
            values.push(current.clone());
            labels.push(format!("{current}（未识别，保留原值）"));
            index = Some(values.len() - 1);
        }
        if let Control::DropDown { widget, options } = &control.control {
            *options.borrow_mut() = DropDownOptions { values, labels };
            let labels = options.borrow().labels.clone();
            self.gtk.set_drop_down_options(*widget, &labels);
            self.gtk
                .drop_down_select(*widget, index.unwrap_or_default());
        }
    }

    fn apply_persona(&self, value: &Value) {
        *self.last_persona.borrow_mut() = value.clone();
        let persona = value.get("persona").unwrap_or(&Value::Null);
        for (key, path) in [
            ("persona.name", "name"),
            ("persona.age", "age"),
            ("persona.job", "job"),
            ("persona.private-chars", "privateMaxChars"),
            ("persona.group-chars", "groupMaxChars"),
            ("persona.bubbles", "maxBubbles"),
            ("persona.history-turns", "historyTurns"),
            ("persona.group-history-turns", "groupHistoryTurns"),
        ] {
            self.ui
                .set_text(&self.gtk, key, &value_text(&dotted(persona, path)));
        }
        for (key, path) in [
            ("persona.appearance", "appearance"),
            ("persona.personality", "personality"),
            ("persona.background", "background"),
            ("persona.prompt", "customPrompt"),
        ] {
            self.ui
                .set_view_text(&self.gtk, key, &value_text(&dotted(persona, path)));
        }
        if let Some(owner) = self.last_settings.borrow().get("userName") {
            self.ui
                .set_text(&self.gtk, "persona.owner", &value_text(owner));
        }
        let config = self.last_config.borrow().clone();
        self.update_persona_config_fields(&config);
        let warnings = value
            .get("warnings")
            .and_then(Value::as_array)
            .map(Vec::len)
            .unwrap_or(0);
        self.ui.set_label(
            &self.gtk,
            "persona.status",
            &if warnings > 0 {
                format!("人设已读取；有 {warnings} 条冲突提醒，保存后会返回详细提示。")
            } else {
                "人设已读取；修改后点击保存。".to_owned()
            },
        );
    }

    fn update_persona_config_fields(&self, config: &Value) {
        let aliases = dotted(config, "persona.aliases");
        self.ui
            .set_view_text(&self.gtk, "persona.aliases", &value_text(&aliases));
        self.ui.set_text(
            &self.gtk,
            "persona.emoji-chance",
            &format!(
                "{:.0}",
                number_at(config, "chat.emojiChance").unwrap_or(0.0) * 100.0
            ),
        );
        self.ui.set_checked(
            &self.gtk,
            "persona.master-roast",
            bool_at(config, "persona.masterRoast"),
        );
    }

    fn apply_presets(&self, value: &Value) {
        let mut lines = Vec::new();
        if let Some(items) = value.get("presets").and_then(Value::as_array) {
            for item in items {
                lines.push(format!(
                    "{} · {} · {}{}",
                    text(item, "id"),
                    text(item, "name"),
                    text(item, "version"),
                    if item
                        .get("source")
                        .and_then(Value::as_str)
                        .is_some_and(|source| source == "market")
                    {
                        " · 市场"
                    } else {
                        ""
                    }
                ));
            }
        }
        let content = if lines.is_empty() {
            "presets 目录里没有人设预设。".to_owned()
        } else {
            lines.join("\n")
        };
        self.ui.set_label(&self.gtk, "persona.presets", &content);
    }

    fn apply_persona_chats(&self, value: &Value) {
        let mut lines = Vec::new();
        if let Some(items) = value.get("chats").and_then(Value::as_array) {
            for item in items {
                lines.push(format!(
                    "{} · {} · {} 条",
                    text(item, "key"),
                    text(item, "name"),
                    integer(item, "messages")
                ));
            }
        }
        let content = if lines.is_empty() {
            "没有可清空的对话记忆。".to_owned()
        } else {
            lines.join("\n")
        };
        self.ui.set_label(&self.gtk, "persona.chats", &content);
    }

    fn apply_stickers(&self, value: &Value) {
        self.ui.set_checked(
            &self.gtk,
            "stickers.enabled",
            value
                .get("enabled")
                .and_then(Value::as_bool)
                .unwrap_or(false),
        );
        self.ui
            .set_text(&self.gtk, "stickers.dir", &text(value, "configuredDir"));
        self.ui.set_text(
            &self.gtk,
            "stickers.demand",
            &format!("{:.3}", number_at(value, "demandChance").unwrap_or(0.7)),
        );
        self.ui
            .set_checked(&self.gtk, "stickers.ensure", bool_at(value, "ensureSend"));
        self.ui.set_checked(
            &self.gtk,
            "stickers.collect",
            bool_at(value, "collectReceived"),
        );
        let mut lines = Vec::new();
        if let Some(items) = value.get("emotions").and_then(Value::as_array) {
            for item in items {
                let files = item
                    .get("files")
                    .and_then(Value::as_array)
                    .map(|files| {
                        files
                            .iter()
                            .filter_map(Value::as_str)
                            .take(4)
                            .collect::<Vec<_>>()
                            .join("、")
                    })
                    .unwrap_or_default();
                lines.push(format!(
                    "{} [{}] · {} 张{}",
                    text(item, "label"),
                    text(item, "key"),
                    integer(item, "count"),
                    if files.is_empty() {
                        String::new()
                    } else {
                        format!(" · {files}")
                    }
                ));
            }
        }
        let content = if lines.is_empty() {
            "图库为空。可在分类目录里放图片，或导入预设表情包。".to_owned()
        } else {
            lines.join("\n")
        };
        self.ui.set_label(&self.gtk, "stickers.list", &content);
        self.ui.set_label(
            &self.gtk,
            "stickers.status",
            &format!(
                "目录 {}\n队列 {} · 维护 {} {}/{}",
                text(value, "dir"),
                integer(value, "pending"),
                text(&value["maintenance"], "phase"),
                integer(&value["maintenance"], "done"),
                integer(&value["maintenance"], "total")
            ),
        );
    }

    fn update_sticker_config_fields(&self, config: &Value) {
        self.ui.set_text(
            &self.gtk,
            "stickers.test-chat",
            &text_at(config, "sticker.testChat"),
        );
        self.ui
            .set_text(&self.gtk, "stickers.dir", &text_at(config, "sticker.dir"));
        self.ui.set_text(
            &self.gtk,
            "stickers.demand",
            &format!(
                "{:.3}",
                number_at(config, "sticker.demandChance").unwrap_or(0.7)
            ),
        );
        self.ui.set_checked(
            &self.gtk,
            "stickers.ensure",
            bool_at(config, "sticker.ensureSend"),
        );
        self.ui.set_checked(
            &self.gtk,
            "stickers.collect",
            bool_at(config, "sticker.collectReceived"),
        );
    }

    fn apply_moments_settings(&self, value: &Value) {
        self.ui
            .set_checked(&self.gtk, "moments.auto-like", bool_at(value, "autoLike"));
        self.ui.set_text(
            &self.gtk,
            "moments.auto-hours",
            &integer(value, "autoReadEveryHours").to_string(),
        );
    }

    fn apply_moments_publish(&self, value: &Value) {
        self.ui.set_checked(
            &self.gtk,
            "moments.publish-feature",
            bool_at(value, "featureEnabled"),
        );
        self.ui.set_checked(
            &self.gtk,
            "moments.publish-enabled",
            bool_at(value, "enabled"),
        );
        self.ui.set_checked(
            &self.gtk,
            "moments.publish-image",
            bool_at(value, "withImage"),
        );
        self.ui.set_text(
            &self.gtk,
            "moments.interval",
            &value_text(value.get("interval").unwrap_or(&Value::Null)),
        );
        self.ui.set_text(
            &self.gtk,
            "moments.max",
            &integer(value, "maxPerDay").to_string(),
        );
        self.ui.set_label(
            &self.gtk,
            "moments.status",
            &format!(
                "发表状态：{} · 今日 {} 条{}",
                text(value, "status"),
                integer(value, "count"),
                if text(value, "error").is_empty() {
                    String::new()
                } else {
                    format!(" · {}", text(value, "error"))
                }
            ),
        );
    }

    fn apply_moments_latest(&self, value: &Value) {
        let snapshot = value.get("snapshot").unwrap_or(value);
        let mut lines = Vec::new();
        if let Some(items) = snapshot.get("items").and_then(Value::as_array) {
            for item in items.iter().take(100) {
                lines.push(format!(
                    "{} · 图片 {} / 视频 {}\n{}",
                    text(item, "nickname"),
                    integer(item, "imageCount"),
                    integer(item, "videoCount"),
                    truncate(&text(item, "text"), 400)
                ));
            }
        }
        let content = if lines.is_empty() {
            "尚无本地快照。".to_owned()
        } else {
            lines.join("\n\n")
        };
        self.ui.set_label(&self.gtk, "moments.output", &content);
    }

    fn update_reminder_config_fields(&self, config: &Value) {
        for (key, path) in [
            ("care.every", "care.everyMinutes"),
            ("care.jitter", "care.jitterMinutes"),
            ("care.max", "care.maxPerDay"),
            ("care.quiet", "care.quietAfterMinutes"),
            ("reminder.max", "reminder.maxPerDay"),
            ("reminder.quiet", "reminder.quietAfterMinutes"),
            ("diary.time", "diary.time"),
        ] {
            self.ui
                .set_text(&self.gtk, key, &value_text(&dotted(config, path)));
        }
        for (key, path) in [
            ("care.enabled", "care.enabled"),
            ("care.only-master", "care.onlyMaster"),
            ("care.groups", "care.allowGroups"),
            ("care.others", "care.allowOthers"),
            ("reminder.enabled", "reminder.enabled"),
            ("diary.enabled", "diary.enabled"),
            ("diary.send", "diary.sendToOwner"),
            ("care.whitelist-only", "wechat.whitelistOnly"),
        ] {
            self.ui.set_checked(&self.gtk, key, bool_at(config, path));
        }
        self.ui.set_view_text(
            &self.gtk,
            "care.windows",
            &value_text(&dotted(config, "care.windows")),
        );
        self.ui.set_view_text(
            &self.gtk,
            "care.whitelist",
            &value_text(&dotted(config, "care.whitelist")),
        );
        self.ui.set_view_text(
            &self.gtk,
            "group.muted-groups",
            &value_text(&dotted(config, "group.mutedGroups")),
        );
    }

    fn update_bridge_config_fields(&self, config: &Value) {
        self.ui.set_checked(
            &self.gtk,
            "bridge.send-enabled",
            bool_at(config, "wechat.linuxSendEnabled"),
        );
        self.ui.set_checked(
            &self.gtk,
            "bridge.account-guard",
            bool_at(config, "wechat.accountGuard"),
        );
        self.ui
            .set_checked(&self.gtk, "bridge.pat", bool_at(config, "features.pat"));
        self.ui.set_text(
            &self.gtk,
            "bridge.image-fetch",
            &text_at(config, "wechat.imageFetchMode"),
        );
        self.ui
            .set_text(&self.gtk, "bridge.db-dir", &text_at(config, "wechat.dbDir"));
    }

    fn apply_reminders(&self, value: &Value) {
        let mut lines = Vec::new();
        if let Some(items) = value.get("items").and_then(Value::as_array) {
            for item in items {
                lines.push(format!(
                    "{} · {} · {} · {}\n{}",
                    text(item, "id"),
                    text(item, "status"),
                    text(item, "name"),
                    text(item, "dueAt"),
                    truncate(&text(item, "text"), 240)
                ));
            }
        }
        let content = if lines.is_empty() {
            "还没有提醒。".to_owned()
        } else {
            lines.join("\n\n")
        };
        self.ui.set_label(&self.gtk, "reminders.list", &content);
        self.ui.set_label(
            &self.gtk,
            "reminders.status",
            &format!("共 {} 条提醒", lines.len()),
        );
    }

    fn apply_diary(&self, value: &Value) {
        self.ui.set_label(
            &self.gtk,
            "diary.status",
            &format!(
                "状态 {} · {}\n{}",
                text(value, "status"),
                if bool_at(value, "enabled") {
                    "已开启"
                } else {
                    "已关闭"
                },
                text(value, "message")
            ),
        );
    }

    fn apply_accounts(&self, value: &Value) {
        let mut lines = Vec::new();
        if let Some(items) = value.get("accounts").and_then(Value::as_array) {
            for item in items {
                lines.push(format!(
                    "{} · {}{}",
                    text(item, "account"),
                    text(item, "nick"),
                    if bool_at(item, "active") {
                        " · 当前在用"
                    } else {
                        ""
                    }
                ));
            }
        }
        let content = if lines.is_empty() {
            "没有扫描到账号。请确认微信已登录且数据目录可读。".to_owned()
        } else {
            lines.join("\n")
        };
        self.ui.set_label(&self.gtk, "bridge.accounts", &content);
        self.ui.set_label(
            &self.gtk,
            "bridge.status",
            &format!(
                "固定账号 {} · 当前 {}\n账号刷新是只读数据库扫描，不直接退出/重启/杀死微信。",
                if text(value, "wanted").is_empty() {
                    "自动"
                } else {
                    "已固定"
                },
                text(value, "current")
            ),
        );
    }

    fn apply_plugins(&self, value: &Value) {
        *self.last_plugins.borrow_mut() = value.clone();
        self.ui
            .set_checked(&self.gtk, "plugins.enabled", bool_at(value, "enabled"));
        let mut lines = Vec::new();
        if let Some(items) = value.get("items").and_then(Value::as_array) {
            for item in items {
                lines.push(format!(
                    "{} · {} · v{} · LV.{}\n调用 {}",
                    text(item, "id"),
                    text(item, "name"),
                    text(item, "version"),
                    integer(item, "level"),
                    item.get("calls")
                        .and_then(Value::as_array)
                        .map(|calls| {
                            calls
                                .iter()
                                .filter_map(Value::as_str)
                                .collect::<Vec<_>>()
                                .join(" / ")
                        })
                        .unwrap_or_default()
                ));
            }
        }
        let content = if lines.is_empty() {
            "没有已安装插件。".to_owned()
        } else {
            lines.join("\n\n")
        };
        self.ui.set_label(&self.gtk, "plugins.installed", &content);
        self.ui.set_label(
            &self.gtk,
            "plugins.status",
            &format!(
                "插件运行时{} · Worker {}",
                if value
                    .get("enabled")
                    .and_then(Value::as_bool)
                    .unwrap_or(false)
                {
                    "已启用"
                } else {
                    "已关闭"
                },
                integer(value, "workers")
            ),
        );
    }

    fn apply_plugin_capabilities(&self, value: &Value) {
        self.ui.set_label(
            &self.gtk,
            "plugins.status",
            &format!(
                "协议 {} · 已启用 {}\n能力调用 {} 项",
                text(value, "protocol"),
                yes_no(bool_at(value, "enabled")),
                value
                    .get("calls")
                    .and_then(Value::as_object)
                    .map(Map::len)
                    .unwrap_or(0)
            ),
        );
    }

    fn apply_diagnostics(&self, value: &Value) {
        *self.last_diagnostics.borrow_mut() = value.clone();
        let checks = value
            .get("checks")
            .and_then(Value::as_array)
            .map(|items| {
                items
                    .iter()
                    .filter_map(Value::as_str)
                    .collect::<Vec<_>>()
                    .join("\n")
            })
            .unwrap_or_else(|| "自检没有返回结果。".to_owned());
        self.ui.set_label(&self.gtk, "diagnostics.checks", &checks);
        self.ui.set_label(
            &self.gtk,
            "diagnostics.paths",
            &format!(
                "应用目录：{}\n配置目录：{}\n数据目录：{}\nAPI：{}\n离线 Node：{}",
                self.context.paths.app_root.display(),
                self.context.paths.config_home.display(),
                self.context.paths.data_home.display(),
                self.context
                    .api
                    .base_url()
                    .unwrap_or_else(|error| format!("不可用：{error}")),
                if self.context.offline.is_some() {
                    "可用"
                } else {
                    "不可用"
                }
            ),
        );
        self.ui
            .set_label(&self.gtk, "diagnostics.logs", &text(value, "log"));
    }

    fn apply_action(self: &Rc<Self>, value: &Value) {
        let message = text(value, "message");
        if !message.is_empty() {
            self.set_status(&message);
        }
        if let Some(refresh) = value.get("refresh").and_then(Value::as_array) {
            for item in refresh.iter().filter_map(Value::as_str) {
                self.refresh_named(item);
            }
        }
    }

    fn refresh_named(self: &Rc<Self>, name: &str) {
        match name {
            "status" => self.refresh_status_page(),
            "config" => self.spawn_io(TaskKind::Config, |context| {
                fetch_or_offline(&context, "/api/config")
            }),
            "settings" => self.spawn_io(TaskKind::Settings, |context| {
                fetch_or_offline(&context, "/api/settings")
            }),
            "persona" => self.refresh_persona(),
            "stickers" => self.refresh_stickers(),
            "moments" => self.refresh_moments(),
            "reminders" => self.refresh_reminders_page(),
            "accounts" => self.refresh_bridge(),
            "plugins" => self.refresh_plugins(),
            "diagnostics" => self.refresh_diagnostics(),
            "chats" => self.refresh_persona_chats(),
            _ => {}
        }
    }

    fn set_status(&self, text: &str) {
        self.ui.set_label(&self.gtk, "status.global", text);
    }

    fn load_official_plugins(&self) {
        let path = self
            .context
            .paths
            .app_root
            .join("launcher/Assets/official-plugins.json");
        let text = match fs::read_to_string(&path) {
            Ok(text) => text,
            Err(error) => {
                self.ui.set_label(
                    &self.gtk,
                    "plugins.official",
                    &format!("读取 {} 失败：{error}", path.display()),
                );
                return;
            }
        };
        let parsed: Value = match serde_json::from_str(&text) {
            Ok(value) => value,
            Err(error) => {
                self.ui.set_label(
                    &self.gtk,
                    "plugins.official",
                    &format!("官方插件目录 JSON 无效：{error}"),
                );
                return;
            }
        };
        let lines = parsed
            .as_array()
            .into_iter()
            .flatten()
            .filter_map(|item| {
                Some(format!(
                    "{} · v{} · sha256 {}",
                    item.get("id")?.as_str()?,
                    item.get("version")?.as_str()?,
                    item.get("packageSha256")?
                        .as_str()?
                        .chars()
                        .take(12)
                        .collect::<String>()
                ))
            })
            .collect::<Vec<_>>();
        let content = if lines.is_empty() {
            "随包官方插件目录为空。".to_owned()
        } else {
            lines.join("\n")
        };
        self.ui.set_label(&self.gtk, "plugins.official", &content);
    }

    fn open_directory(&self, path: &Path) {
        if let Err(error) = fs::create_dir_all(path) {
            self.set_status(&format!("创建目录失败：{error}"));
            return;
        }
        match Command::new("xdg-open").arg(path).spawn() {
            Ok(_) => self.set_status(&format!("已打开 {}", path.display())),
            Err(error) => self.set_status(&format!("打开目录失败：{error}")),
        }
    }
}

fn api_client(paths: &Paths) -> ApiClient {
    if let Some(port) = std::env::var("WHALE_KERNEL_PORT")
        .ok()
        .and_then(|value| value.trim().parse::<u16>().ok())
    {
        if let Ok(client) = ApiClient::from_paths_with_port(paths, port) {
            return client;
        }
    }
    ApiClient::from_paths(paths)
}

unsafe extern "C" fn timer_tick(data: *mut c_void) -> i32 {
    if data.is_null() {
        return 0;
    }
    let weak = unsafe { &*(data as *const Weak<App>) };
    if let Some(app) = weak.upgrade() {
        app.drain_results();
        app.tick();
        1
    } else {
        0
    }
}

fn bootstrap(context: &RuntimeContext) -> Result<Value, String> {
    let status = context.api.get("/api/status");
    let online = status.is_ok();
    let mut data = Map::new();
    let mut errors = Map::new();
    let mut status_value = Value::Null;
    if let Ok(value) = &status {
        status_value = value.clone();
        for path in [
            "/api/config",
            "/api/settings",
            "/api/persona",
            "/api/persona/presets",
            "/api/stickers/status",
            "/api/moments/settings",
            "/api/moments/publish-settings",
            "/api/moments/latest",
            "/api/reminders",
            "/api/diary",
            "/api/wechat/accounts",
            "/api/plugins/status",
            "/api/plugins/capabilities",
        ] {
            match context.api.get(path) {
                Ok(value) => {
                    data.insert(path.to_owned(), value);
                }
                Err(error) => {
                    errors.insert(path.to_owned(), Value::String(error.to_string()));
                }
            }
        }
    } else if let Some(offline) = &context.offline {
        let snapshot = offline.read().map_err(|error| error.to_string())?;
        if let Some(object) = snapshot.as_object() {
            for (key, value) in object {
                data.insert(key.clone(), value.clone());
            }
        }
    } else {
        let error = context
            .offline_error()
            .unwrap_or_else(|| "离线配置不可用".to_owned());
        errors.insert("/api/status".to_owned(), Value::String(error));
    }
    Ok(json!({
        "online": online,
        "status": status_value,
        "data": data,
        "errors": errors,
    }))
}

impl RuntimeContext {
    fn offline_error(&self) -> Option<String> {
        if self.offline.is_none() {
            Some("找不到 Node 或 launcherSnapshot.js".to_owned())
        } else {
            None
        }
    }
}

fn fetch_or_offline(context: &RuntimeContext, path: &str) -> Result<Value, String> {
    match context.api.get(path) {
        Ok(value) => Ok(value),
        Err(api_error) => {
            let Some(offline) = &context.offline else {
                return Err(api_error.to_string());
            };
            let snapshot = offline.read().map_err(|error| error.to_string())?;
            snapshot
                .get(path)
                .cloned()
                .ok_or_else(|| api_error.to_string())
        }
    }
}

fn diagnostics(context: &RuntimeContext) -> Result<Value, String> {
    let status = context.api.get("/api/status").ok();
    let config = fetch_or_offline(context, "/api/config").unwrap_or(Value::Null);
    let settings = fetch_or_offline(context, "/api/settings").unwrap_or(Value::Null);
    let features = context.api.get("/api/features").unwrap_or(Value::Null);
    let plugin = context
        .api
        .get("/api/plugins/status")
        .unwrap_or(Value::Null);
    let bridge_supported = status
        .as_ref()
        .and_then(|value| value.get("wechatBridge"))
        .and_then(|value| value.get("supported"))
        .and_then(Value::as_bool)
        .unwrap_or(false);
    let mut checks = Vec::new();
    checks.push(if status.is_some() {
        "✓ 内核回环 API 可用"
    } else {
        "✗ 内核离线；只能读离线配置"
    });
    checks.push(if bridge_supported {
        "✓ 微信桥认证门禁已通过"
    } else {
        "! 微信桥认证门禁未通过"
    });
    checks.push(if context.paths.config_home.is_dir() {
        "✓ 配置目录存在"
    } else {
        "! 配置目录尚未创建"
    });
    checks.push(if context.paths.data_home.is_dir() {
        "✓ 数据目录存在"
    } else {
        "! 数据目录尚未创建"
    });
    checks.push(if context.offline.is_some() {
        "✓ Node launcherSnapshot 可用"
    } else {
        "✗ 离线配置脚本不可用"
    });
    checks.push(if context.service.healthy() {
        "✓ service 健康检查通过"
    } else {
        "! service 健康检查未通过"
    });
    checks.push(if config.get("config").is_some() {
        "✓ config.json 可解析"
    } else {
        "! config.json 未读取"
    });
    checks.push(if settings.get("providers").is_some() {
        "✓ 模型设置可读取"
    } else {
        "! 模型设置不可读取"
    });
    checks.push(
        if features.get("ok").and_then(Value::as_bool).unwrap_or(false) {
            "✓ 功能开关可读取"
        } else {
            "! 功能开关不可读取"
        },
    );
    checks.push(
        if plugin.get("ok").and_then(Value::as_bool).unwrap_or(false) {
            "✓ 插件运行时状态可读取"
        } else {
            "! 插件运行时不可用"
        },
    );
    let log_text = tail_file(&context.paths.launcher_log(), 12_000);
    Ok(json!({
        "checks": checks,
        "log": log_text,
    }))
}

fn tail_file(path: &Path, limit: usize) -> String {
    match fs::read(path) {
        Ok(mut bytes) => {
            let start = bytes.len().saturating_sub(limit);
            bytes.drain(..start);
            String::from_utf8_lossy(&bytes).into_owned()
        }
        Err(_) => "尚无 linux-launcher.log。".to_owned(),
    }
}

fn read_launcher_ui(paths: &Paths) -> Option<Value> {
    let raw = fs::read_to_string(paths.data_home.join("launcher-ui.json")).ok()?;
    serde_json::from_str(&raw).ok()
}

fn set_control_value(gtk: &Gtk, control: &Control, value: &Value) {
    match control {
        Control::Entry(widget) | Control::Password(widget) => {
            gtk.set_text(*widget, &value_text(value));
        }
        Control::TextView(widget) => gtk.text_view_set_text(*widget, &value_text(value)),
        Control::Check(widget) => gtk.set_check_active(
            *widget,
            value
                .as_bool()
                .unwrap_or_else(|| value.as_str() == Some("true")),
        ),
        Control::DropDown { widget, options } => {
            let text = value_text(value);
            if let Some(index) = options
                .borrow()
                .values
                .iter()
                .position(|item| item == &text)
            {
                gtk.drop_down_select(*widget, index);
            }
        }
        Control::Spin(widget) => {
            if let Some(number) = value.as_f64() {
                gtk.set_spin_value(*widget, number);
            }
        }
        Control::Scale(widget) => {
            if let Some(number) = value.as_f64() {
                gtk.set_scale_value(*widget, number);
            }
        }
        Control::SliderInput { scale, spin } => {
            if let Some(number) = value.as_f64() {
                gtk.set_scale_value(*scale, number);
                gtk.set_spin_value(*spin, number);
            }
        }
    }
}

fn control_text(gtk: &Gtk, control: &Control, values: &mut Vec<(String, String)>, path: &str) {
    let raw = match control {
        Control::Entry(widget) | Control::Password(widget) => gtk.text(*widget),
        Control::TextView(widget) => gtk.text_view_text(*widget),
        Control::Check(widget) => {
            if gtk.check_active(*widget) {
                "true".to_owned()
            } else {
                "false".to_owned()
            }
        }
        Control::DropDown { widget, options } => options
            .borrow()
            .values
            .get(gtk.drop_down_selected(*widget))
            .cloned()
            .unwrap_or_default(),
        Control::Spin(widget) => gtk.spin_value(*widget).to_string(),
        Control::Scale(widget) => gtk.scale_value(*widget).to_string(),
        Control::SliderInput { spin, .. } => gtk.spin_value(*spin).to_string(),
    };
    values.push((path.to_owned(), raw));
}

fn text(value: &Value, key: &str) -> String {
    value.get(key).map(value_text).unwrap_or_default()
}

fn text_at(value: &Value, path: &str) -> String {
    dotted(value, path).as_str().unwrap_or_default().to_owned()
}

fn integer(value: &Value, key: &str) -> i64 {
    value.get(key).and_then(Value::as_i64).unwrap_or(0)
}

fn integer_at(value: &Value, path: &str) -> i64 {
    dotted(value, path).as_i64().unwrap_or(0)
}

fn number_at(value: &Value, path: &str) -> Option<f64> {
    dotted(value, path).as_f64()
}

fn bool_at(value: &Value, path: &str) -> bool {
    dotted(value, path).as_bool().unwrap_or(false)
}

fn gateway_bridge<'a>(status: &'a Value, key: &str) -> String {
    status
        .get("gateways")
        .and_then(Value::as_array)
        .and_then(|items| {
            items.iter().find(|item| {
                item.get("platform")
                    .and_then(Value::as_str)
                    .is_some_and(|platform| platform == "wechat")
            })
        })
        .and_then(|gateway| gateway.get("bridge"))
        .map(|bridge| text(bridge, key))
        .unwrap_or_default()
}

fn truncate(value: &str, max: usize) -> String {
    let mut chars = value.chars();
    let prefix = chars.by_ref().take(max).collect::<String>();
    if chars.next().is_some() {
        format!("{prefix}…")
    } else {
        prefix
    }
}

fn yes_no(value: bool) -> &'static str {
    if value { "是" } else { "否" }
}

enum ServiceAction {
    Start,
    Stop,
    Restart,
}

#[derive(Clone)]
struct SettingsBundle {
    config_patch: Map<String, Value>,
    settings_body: Map<String, Value>,
    launcher_ui: Map<String, Value>,
}

impl App {
    fn service_action(self: &Rc<Self>, action: ServiceAction) {
        self.spawn_io(TaskKind::ActionResult, move |context| {
            let message = match action {
                ServiceAction::Start => context.service.start(),
                ServiceAction::Stop => context.service.stop(),
                ServiceAction::Restart => context.service.restart(),
            }
            .map_err(|error| error.to_string())?;
            Ok(json!({
                "message": message,
                "refresh": ["status", "config", "settings"]
            }))
        });
    }

    fn collect_settings_bundle(&self) -> Result<SettingsBundle, String> {
        let config = self.last_config.borrow().clone();
        let mut values = Vec::new();
        let mut settings_body = Map::new();
        let mut launcher_ui = Map::new();
        for control in &self.ui.settings {
            match control.field.target {
                FieldTarget::Config => {
                    control_text(
                        &self.gtk,
                        &control.control,
                        &mut values,
                        &control.field.path,
                    );
                }
                FieldTarget::Settings => {
                    let raw = control_raw(&self.gtk, &control.control);
                    if control.field.is_secret() && raw.trim().is_empty() {
                        continue;
                    }
                    let request_path = control
                        .field
                        .request_path
                        .as_deref()
                        .unwrap_or(&control.field.path)
                        .trim_start_matches("patch.")
                        .to_owned();
                    let value = match control.field.kind {
                        FieldKind::Bool => Value::Bool(raw == "true"),
                        _ if control.field.path == "visionProvider" && raw == "auto" => {
                            Value::String(String::new())
                        }
                        _ => Value::String(raw),
                    };
                    settings_body.insert(request_path, value);
                }
                FieldTarget::LauncherJson => {
                    let raw = control_raw(&self.gtk, &control.control);
                    let value = match control.field.kind {
                        FieldKind::Bool => Value::Bool(raw == "true"),
                        FieldKind::Number | FieldKind::Slider | FieldKind::SliderInput => raw
                            .parse::<f64>()
                            .ok()
                            .map(|number| {
                                if control.field.integer {
                                    json!(number.round() as i64)
                                } else {
                                    json!(number)
                                }
                            })
                            .unwrap_or_else(|| Value::String(raw)),
                        _ => Value::String(raw),
                    };
                    launcher_ui.insert(control.field.path.clone(), value);
                }
            }
        }
        let config_patch = build_config_patch(&values, &config)
            .map_err(|errors| format!("设置未保存：{}", errors.join("；")))?;
        Ok(SettingsBundle {
            config_patch,
            settings_body,
            launcher_ui,
        })
    }

    fn save_settings(self: &Rc<Self>) {
        let bundle = match self.collect_settings_bundle() {
            Ok(bundle) => bundle,
            Err(error) => {
                self.ui.set_label(&self.gtk, "settings.status", &error);
                return;
            }
        };
        let paths = self.context.paths.clone();
        self.spawn_io(TaskKind::ActionResult, move |context| {
            let mut messages = Vec::new();
            if !bundle.config_patch.is_empty() {
                context.patch_configuration(Value::Object(bundle.config_patch.clone()))
                    .map_err(|error| format!("config.json 保存失败：{error}"))?;
                messages.push("config.json 已保存");
            }
            if !bundle.settings_body.is_empty() {
                context.save_configuration("/api/settings", &Value::Object(bundle.settings_body.clone()))
                    .map_err(|error| format!("模型设置保存失败：{error}"))?;
                messages.push("模型设置已保存");
            }
            if !bundle.launcher_ui.is_empty() {
                write_json_atomic(
                    &paths.data_home.join("launcher-ui.json"),
                    &Value::Object(bundle.launcher_ui.clone()),
                )?;
                messages.push("启动器外观已保存");
            }
            Ok(json!({
                "message": if messages.is_empty() { "没有需要保存的修改".to_owned() } else { messages.join(" · ") },
                "refresh": ["config", "settings"]
            }))
        });
    }

    fn test_model(self: &Rc<Self>) {
        let bundle = match self.collect_settings_bundle() {
            Ok(bundle) => bundle,
            Err(error) => {
                self.ui.set_label(&self.gtk, "settings.status", &error);
                return;
            }
        };
        self.spawn_io(TaskKind::ActionResult, move |context| {
            if !bundle.config_patch.is_empty() {
                context
                    .patch_configuration(Value::Object(bundle.config_patch))
                    .map_err(|error| format!("先保存配置失败：{error}"))?;
            }
            if !bundle.settings_body.is_empty() {
                context
                    .save_configuration("/api/settings", &Value::Object(bundle.settings_body))
                    .map_err(|error| format!("先保存模型设置失败：{error}"))?;
            }
            let result = context
                .api
                .post_timeout("/api/settings/test", &json!({}), Duration::from_secs(60))
                .map_err(|error| format!("模型测试失败：{error}"))?;
            Ok(json!({
                "message": format!("模型连接测试通过：{}", text(&result, "probe.message")),
                "refresh": ["settings", "status"]
            }))
        });
    }

    fn clear_secret(self: &Rc<Self>, path: &str) {
        let path = path.to_owned();
        self.spawn_io(TaskKind::ActionResult, move |context| {
            context
                .save_configuration(
                    "/api/config/clear-secrets",
                    &json!({ "paths": [path.clone()] }),
                )
                .map_err(|error| format!("清除密钥失败：{error}"))?;
            Ok(json!({
                "message": format!("已清除 {path}"),
                "refresh": ["config", "settings"]
            }))
        });
    }

    fn reset_setting_group(self: &Rc<Self>, paths: Vec<String>, title: &str) {
        if paths.is_empty() {
            self.set_status(&format!("「{title}」没有可恢复的 config 字段"));
            return;
        }
        let title = title.to_owned();
        self.spawn_io(TaskKind::ActionResult, move |context| {
            let result = context.save_configuration("/api/config/reset", &json!({ "paths": paths }))
                .map_err(|error| format!("恢复默认失败：{error}"))?;
            let unknown = result
                .get("unknown")
                .and_then(Value::as_array)
                .map(Vec::len)
                .unwrap_or(0);
            Ok(json!({
                "message": format!("「{title}」已恢复默认{}", if unknown > 0 { format!("，{unknown} 项不是可恢复项") } else { String::new() }),
                "refresh": ["config", "settings"]
            }))
        });
    }

    fn save_persona(self: &Rc<Self>) {
        let validation = (|| -> Result<Value, String> {
            let age = parse_i64_entry(&self.ui, &self.gtk, "persona.age", 1, 120)?;
            let private_chars =
                parse_i64_entry(&self.ui, &self.gtk, "persona.private-chars", 20, 4000)?;
            let group_chars =
                parse_i64_entry(&self.ui, &self.gtk, "persona.group-chars", 20, 4000)?;
            let bubbles = parse_i64_entry(&self.ui, &self.gtk, "persona.bubbles", 1, 12)?;
            let history = parse_i64_entry(&self.ui, &self.gtk, "persona.history-turns", 2, 800)?;
            let group_history =
                parse_i64_entry(&self.ui, &self.gtk, "persona.group-history-turns", 2, 800)?;
            let emoji_percent =
                parse_i64_entry(&self.ui, &self.gtk, "persona.emoji-chance", 0, 100)?;
            let aliases = line_list(&self.ui.view_text(&self.gtk, "persona.aliases"));
            let owner = self.ui.text(&self.gtk, "persona.owner").trim().to_owned();
            let name = self.ui.text(&self.gtk, "persona.name").trim().to_owned();
            if name.is_empty() {
                return Err("名字不能为空".to_owned());
            }
            Ok(json!({
                "persona": {
                    "name": name,
                    "age": age,
                    "job": self.ui.text(&self.gtk, "persona.job").trim(),
                    "appearance": self.ui.view_text(&self.gtk, "persona.appearance").trim(),
                    "personality": self.ui.view_text(&self.gtk, "persona.personality").trim(),
                    "background": self.ui.view_text(&self.gtk, "persona.background").trim(),
                    "customPrompt": self.ui.view_text(&self.gtk, "persona.prompt").trim(),
                    "privateMaxChars": private_chars,
                    "groupMaxChars": group_chars,
                    "maxBubbles": bubbles,
                    "historyTurns": history,
                    "groupHistoryTurns": group_history,
                    "emoji": if emoji_percent == 0 { "关" } else { "正常" },
                    "ownerName": owner,
                    "aliases": aliases,
                    "emojiChance": (emoji_percent as f64) / 100.0,
                },
                "owner": owner,
                "aliases": aliases,
                "emojiChance": (emoji_percent as f64) / 100.0,
                "masterRoast": self.ui.checked(&self.gtk, "persona.master-roast"),
            }))
        })();
        let payload = match validation {
            Ok(payload) => payload,
            Err(error) => {
                self.ui.set_label(&self.gtk, "persona.status", &error);
                return;
            }
        };
        self.spawn_io(TaskKind::ActionResult, move |context| {
            let persona_body = payload.get("persona").cloned().unwrap_or_default();
            context
                .save_configuration("/api/persona", &persona_body)
                .map_err(|error| format!("人设保存失败：{error}"))?;
            let owner = text(&payload, "owner");
            if let Err(error) =
                context.save_configuration("/api/settings", &json!({ "userName": owner }))
            {
                return Err(format!("人设已保存，但称呼保存失败：{error}"));
            }
            let aliases = payload.get("aliases").cloned().unwrap_or_else(|| json!([]));
            let emoji_chance = payload
                .get("emojiChance")
                .cloned()
                .unwrap_or_else(|| json!(0.0));
            let master_roast = payload
                .get("masterRoast")
                .cloned()
                .unwrap_or_else(|| json!(false));
            context
                .patch_configuration(json!({
                    "persona.aliases": aliases,
                    "persona.masterRoast": master_roast,
                    "chat.emojiChance": emoji_chance,
                }))
                .map_err(|error| format!("人设已保存，但补充设置保存失败：{error}"))?;
            Ok(json!({
                "message": "人设与称呼已保存，下一轮对话生效",
                "refresh": ["persona", "settings", "config"]
            }))
        });
    }

    fn apply_persona_preset(self: &Rc<Self>) {
        let id = self
            .ui
            .text(&self.gtk, "persona.preset-id")
            .trim()
            .to_owned();
        if id.is_empty() {
            self.ui
                .set_label(&self.gtk, "persona.status", "先填写要应用的人设预设 ID");
            return;
        }
        self.spawn_io(TaskKind::ActionResult, move |context| {
            context
                .save_configuration("/api/persona/preset", &json!({ "id": id }))
                .map_err(|error| format!("应用预设失败：{error}"))?;
            Ok(json!({
                "message": "人设预设已应用",
                "refresh": ["persona", "config", "settings"]
            }))
        });
    }

    fn save_persona_preset(self: &Rc<Self>) {
        let name = self
            .ui
            .text(&self.gtk, "persona.preset-name")
            .trim()
            .to_owned();
        if name.is_empty() || name.chars().count() > 40 {
            self.ui
                .set_label(&self.gtk, "persona.status", "预设标题要 1–40 个字");
            return;
        }
        self.spawn_io(TaskKind::ActionResult, move |context| {
            context
                .save_configuration("/api/persona/preset/save", &json!({ "name": name }))
                .map_err(|error| format!("创建预设失败：{error}"))?;
            Ok(json!({
                "message": "自定义人设预设已保存",
                "refresh": ["persona", "config"]
            }))
        });
    }

    fn reset_persona_chat(self: &Rc<Self>) {
        if !self.ui.checked(&self.gtk, "persona.reset-confirm") {
            self.ui
                .set_label(&self.gtk, "persona.status", "请先勾选清空确认");
            return;
        }
        let key = self
            .ui
            .text(&self.gtk, "persona.chat-key")
            .trim()
            .to_owned();
        if key.is_empty() {
            self.ui
                .set_label(&self.gtk, "persona.status", "先填写会话 key");
            return;
        }
        self.spawn_io(TaskKind::ActionResult, move |context| {
            context
                .save_configuration(
                    "/api/memory/chats/reset",
                    &json!({ "key": key, "confirm": true }),
                )
                .map_err(|error| format!("清空对话记忆失败：{error}"))?;
            Ok(json!({
                "message": "指定对话记忆已清空",
                "refresh": ["chats"]
            }))
        });
    }

    fn save_stickers(self: &Rc<Self>) {
        let enabled = self.ui.checked(&self.gtk, "stickers.enabled");
        let demand = match self
            .ui
            .text(&self.gtk, "stickers.demand")
            .trim()
            .parse::<f64>()
        {
            Ok(value) if (0.0..=1.0).contains(&value) => value,
            _ => {
                self.ui
                    .set_label(&self.gtk, "stickers.status", "表情包频率要填 0–1");
                return;
            }
        };
        let ensure = self.ui.checked(&self.gtk, "stickers.ensure");
        let collect = self.ui.checked(&self.gtk, "stickers.collect");
        let dir = self.ui.text(&self.gtk, "stickers.dir").trim().to_owned();
        let test_chat = self
            .ui
            .text(&self.gtk, "stickers.test-chat")
            .trim()
            .to_owned();
        self.spawn_io(TaskKind::ActionResult, move |context| {
            context
                .save_configuration(
                    "/api/features",
                    &json!({ "key": "stickers", "value": enabled }),
                )
                .map_err(|error| format!("表情包总开关保存失败：{error}"))?;
            context
                .patch_configuration(json!({
                    "sticker.dir": dir,
                    "sticker.demandChance": demand,
                    "sticker.ensureSend": ensure,
                    "sticker.collectReceived": collect,
                    "sticker.testChat": test_chat,
                }))
                .map_err(|error| format!("表情包设置保存失败：{error}"))?;
            Ok(json!({
                "message": "表情包设置已保存",
                "refresh": ["stickers", "config"]
            }))
        });
    }

    fn add_sticker_category(self: &Rc<Self>) {
        let label = self
            .ui
            .text(&self.gtk, "stickers.new-category")
            .trim()
            .to_owned();
        if label.is_empty() {
            self.ui
                .set_label(&self.gtk, "stickers.status", "先填写分类名");
            return;
        }
        self.spawn_io(TaskKind::ActionResult, move |context| {
            context
                .save_configuration(
                    "/api/stickers/category",
                    &json!({ "action": "add", "label": label }),
                )
                .map_err(|error| format!("新增分类失败：{error}"))?;
            Ok(json!({
                "message": format!("已新增分类「{label}」"),
                "refresh": ["stickers"]
            }))
        });
    }

    fn remove_sticker_category(self: &Rc<Self>) {
        let label = self
            .ui
            .text(&self.gtk, "stickers.remove-category")
            .trim()
            .to_owned();
        if label.is_empty() {
            self.ui
                .set_label(&self.gtk, "stickers.status", "先填写自定义分类名");
            return;
        }
        self.spawn_io(TaskKind::ActionResult, move |context| {
            context
                .save_configuration(
                    "/api/stickers/category",
                    &json!({ "action": "remove", "label": label }),
                )
                .map_err(|error| format!("移除分类失败：{error}"))?;
            Ok(json!({
                "message": format!("已移除分类「{label}」，文件夹和图片保留"),
                "refresh": ["stickers"]
            }))
        });
    }

    fn test_sticker(self: &Rc<Self>) {
        let chat = self
            .ui
            .text(&self.gtk, "stickers.test-chat")
            .trim()
            .to_owned();
        self.spawn_io(TaskKind::ActionResult, move |context| {
            let mut body = json!({ "emotion": "happy" });
            if !chat.is_empty() {
                body["chat"] = Value::String(chat.clone());
            }
            context
                .save_configuration("/api/stickers/test", &body)
                .map_err(|error| format!("表情包测试排队失败：{error}"))?;
            Ok(json!({
                "message": "测试表情包已排队；排队不代表送达，请以任务结果为准",
                "refresh": ["stickers"]
            }))
        });
    }

    fn import_stickers(self: &Rc<Self>) {
        self.spawn_io(TaskKind::ActionResult, |context| {
            let value = context
                .save_configuration("/api/stickers/import-presets", &json!({}))
                .map_err(|error| format!("导入预设表情包失败：{error}"))?;
            Ok(json!({
                "message": format!("预设表情包导入完成，新增 {} 张", integer(&value, "copied")),
                "refresh": ["stickers"]
            }))
        });
    }

    fn open_sticker_folder(self: &Rc<Self>) {
        let fallback = self.context.paths.app_root.join("data/stickers");
        let api = self.context.api.clone();
        self.spawn_io(TaskKind::ActionResult, move |_context| {
            let dir = api
                .post(
                    "/api/stickers/open-folder",
                    &json!({ "emotion": "", "open": false }),
                )
                .ok()
                .and_then(|value| value.get("dir").and_then(Value::as_str).map(str::to_owned))
                .unwrap_or_else(|| fallback.to_string_lossy().into_owned());
            fs::create_dir_all(&dir).map_err(|error| format!("创建表情包目录失败：{error}"))?;
            Command::new("xdg-open")
                .arg(&dir)
                .spawn()
                .map_err(|error| format!("打开表情包目录失败：{error}"))?;
            Ok(json!({ "message": format!("已打开 {dir}") }))
        });
    }

    fn save_moments_auto(self: &Rc<Self>) {
        let auto_like = self.ui.checked(&self.gtk, "moments.auto-like");
        let hours = match self
            .ui
            .text(&self.gtk, "moments.auto-hours")
            .trim()
            .parse::<i64>()
        {
            Ok(value) if (0..=24).contains(&value) => value,
            _ => {
                self.ui
                    .set_label(&self.gtk, "moments.status", "自动读取间隔要填 0–24");
                return;
            }
        };
        self.spawn_io(TaskKind::ActionResult, move |context| {
            context
                .patch_configuration(json!({
                    "moments.autoLike": auto_like,
                    "moments.autoReadEveryHours": hours,
                }))
                .map_err(|error| format!("朋友圈自动策略保存失败：{error}"))?;
            Ok(json!({
                "message": "朋友圈自动策略已保存",
                "refresh": ["moments", "config"]
            }))
        });
    }

    fn save_moments_publish(self: &Rc<Self>) {
        let feature = self.ui.checked(&self.gtk, "moments.publish-feature");
        let enabled = self.ui.checked(&self.gtk, "moments.publish-enabled");
        let with_image = self.ui.checked(&self.gtk, "moments.publish-image");
        let interval = self
            .ui
            .text(&self.gtk, "moments.interval")
            .trim()
            .parse::<f64>();
        let max = self.ui.text(&self.gtk, "moments.max").trim().parse::<i64>();
        let (interval, max) = match (interval, max) {
            (Ok(interval), Ok(max)) if interval > 0.0 && max >= 0 => (interval, max),
            _ => {
                self.ui.set_label(
                    &self.gtk,
                    "moments.status",
                    "间隔要大于 0，每日上限要填非负整数",
                );
                return;
            }
        };
        self.spawn_io(TaskKind::ActionResult, move |context| {
            context
                .save_configuration(
                    "/api/moments/publish-settings",
                    &json!({
                        "featureEnabled": feature,
                        "enabled": feature && enabled,
                        "withImage": with_image,
                        "interval": interval,
                        "maxPerDay": max,
                    }),
                )
                .map_err(|error| format!("朋友圈发表设置保存失败：{error}"))?;
            Ok(json!({
                "message": "朋友圈发表设置已保存",
                "refresh": ["moments"]
            }))
        });
    }

    fn read_moments(self: &Rc<Self>) {
        let keyword = self.ui.text(&self.gtk, "moments.keyword").trim().to_owned();
        let username = self
            .ui
            .text(&self.gtk, "moments.username")
            .trim()
            .to_owned();
        let api = self.context.api.clone();
        self.spawn_io(TaskKind::ActionResult, move |_context| {
            let started = api
                .post(
                    "/api/moments/read",
                    &json!({
                        "account": "",
                        "limit": 20,
                        "keyword": keyword,
                        "username": username,
                        "own": false,
                    }),
                )
                .map_err(|error| format!("朋友圈读取请求失败：{error}"))?;
            let id = text(&started, "id");
            if id.is_empty() {
                return Ok(json!({
                    "message": format!("朋友圈读取已提交，但没有任务 ID：{}", text(&started, "error")),
                    "refresh": ["moments"]
                }));
            }
            let deadline = Instant::now() + Duration::from_secs(70);
            while Instant::now() < deadline {
                thread::sleep(Duration::from_secs(2));
                let status = api
                    .get(&format!("/api/moments/result?id={id}"))
                    .map_err(|error| format!("朋友圈读取结果查询失败：{error}"))?;
                match text(&status, "status").as_str() {
                    "done" => {
                        return Ok(json!({
                            "message": format!("朋友圈读取完成，返回 {} 条", status.get("items").and_then(Value::as_array).map(Vec::len).unwrap_or(0)),
                            "refresh": ["moments"]
                        }));
                    }
                    "failed" | "unconfirmed" => {
                        return Err(format!("朋友圈读取未完成：{}", text(&status, "error")));
                    }
                    _ => {}
                }
            }
            Err("朋友圈读取超时，请检查桥接和微信前台状态".to_owned())
        });
    }

    fn test_moments_publish(self: &Rc<Self>) {
        if !self.ui.checked(&self.gtk, "moments.publish-confirm") {
            self.ui.set_label(
                &self.gtk,
                "moments.status",
                "测试发表前必须勾选真实写入确认",
            );
            return;
        }
        let with_image = self.ui.checked(&self.gtk, "moments.publish-image");
        self.spawn_io(TaskKind::ActionResult, move |context| {
            context
                .save_configuration(
                    "/api/moments/publish-test",
                    &json!({ "confirm": true, "withImage": with_image }),
                )
                .map_err(|error| format!("朋友圈测试发表失败：{error}"))?;
            Ok(json!({
                "message": "朋友圈测试发表已提交；请在微信中确认结果",
                "refresh": ["moments"]
            }))
        });
    }

    fn save_diary(self: &Rc<Self>) {
        let enabled = self.ui.checked(&self.gtk, "diary.enabled");
        let send = self.ui.checked(&self.gtk, "diary.send");
        let time = self.ui.text(&self.gtk, "diary.time").trim().to_owned();
        if !valid_clock(&time) {
            self.ui.set_label(
                &self.gtk,
                "diary.status",
                "日记时间要填 24 小时制，如 23:00",
            );
            return;
        }
        self.spawn_io(TaskKind::ActionResult, move |context| {
            context
                .patch_configuration(json!({
                    "diary.enabled": enabled,
                    "diary.sendToOwner": send,
                    "diary.time": time,
                }))
                .map_err(|error| format!("日记设置保存失败：{error}"))?;
            Ok(json!({
                "message": "日记设置已保存",
                "refresh": ["reminders", "config"]
            }))
        });
    }

    fn generate_diary(self: &Rc<Self>) {
        self.spawn_io(TaskKind::ActionResult, |context| {
            context
                .save_configuration("/api/diary/generate", &json!({}))
                .map_err(|error| format!("生成日记失败：{error}"))?;
            Ok(json!({
                "message": "日记生成任务已提交",
                "refresh": ["reminders", "config"]
            }))
        });
    }

    fn save_care(self: &Rc<Self>) {
        let every = parse_i64_entry(&self.ui, &self.gtk, "care.every", 5, 1440);
        let jitter = parse_i64_entry(&self.ui, &self.gtk, "care.jitter", 0, 180);
        let max = parse_i64_entry(&self.ui, &self.gtk, "care.max", 0, 50);
        let quiet = parse_i64_entry(&self.ui, &self.gtk, "care.quiet", 0, 1440);
        let (every, jitter, max, quiet) = match (every, jitter, max, quiet) {
            (Ok(a), Ok(b), Ok(c), Ok(d)) => (a, b, c, d),
            (Err(error), _, _, _)
            | (_, Err(error), _, _)
            | (_, _, Err(error), _)
            | (_, _, _, Err(error)) => {
                self.ui.set_label(&self.gtk, "reminders.status", &error);
                return;
            }
        };
        let windows = line_list(&self.ui.view_text(&self.gtk, "care.windows"));
        let whitelist = line_list(&self.ui.view_text(&self.gtk, "care.whitelist"));
        let muted = line_list(&self.ui.view_text(&self.gtk, "group.muted-groups"));
        let enabled = self.ui.checked(&self.gtk, "care.enabled");
        let only_master = self.ui.checked(&self.gtk, "care.only-master");
        let groups = self.ui.checked(&self.gtk, "care.groups");
        let others = self.ui.checked(&self.gtk, "care.others");
        let whitelist_only = self.ui.checked(&self.gtk, "care.whitelist-only");
        self.spawn_io(TaskKind::ActionResult, move |context| {
            context
                .patch_configuration(json!({
                    "care.enabled": enabled,
                    "care.onlyMaster": only_master,
                    "care.allowGroups": groups,
                    "care.allowOthers": others,
                    "care.everyMinutes": every,
                    "care.jitterMinutes": jitter,
                    "care.maxPerDay": max,
                    "care.quietAfterMinutes": quiet,
                    "care.windows": windows,
                    "care.whitelist": whitelist,
                    "group.mutedGroups": muted,
                    "wechat.whitelistOnly": whitelist_only,
                }))
                .map_err(|error| format!("主动搭话设置保存失败：{error}"))?;
            Ok(json!({
                "message": "主动搭话与发言范围已保存",
                "refresh": ["reminders", "config"]
            }))
        });
    }

    fn save_reminder_rules(self: &Rc<Self>) {
        let max = parse_i64_entry(&self.ui, &self.gtk, "reminder.max", 0, 200);
        let quiet = parse_i64_entry(&self.ui, &self.gtk, "reminder.quiet", 0, 1440);
        let (max, quiet) = match (max, quiet) {
            (Ok(max), Ok(quiet)) => (max, quiet),
            (Err(error), _) | (_, Err(error)) => {
                self.ui.set_label(&self.gtk, "reminders.status", &error);
                return;
            }
        };
        let enabled = self.ui.checked(&self.gtk, "reminder.enabled");
        self.spawn_io(TaskKind::ActionResult, move |context| {
            context
                .patch_configuration(json!({
                    "reminder.enabled": enabled,
                    "reminder.maxPerDay": max,
                    "reminder.quietAfterMinutes": quiet,
                }))
                .map_err(|error| format!("提醒规则保存失败：{error}"))?;
            Ok(json!({
                "message": "提醒规则已保存",
                "refresh": ["reminders", "config"]
            }))
        });
    }

    fn cancel_reminder(self: &Rc<Self>) {
        if !self.ui.checked(&self.gtk, "reminder.cancel-confirm") {
            self.ui
                .set_label(&self.gtk, "reminders.status", "取消提醒前必须勾选确认");
            return;
        }
        let id = self
            .ui
            .text(&self.gtk, "reminder.cancel-id")
            .trim()
            .to_owned();
        if id.is_empty() {
            self.ui
                .set_label(&self.gtk, "reminders.status", "先填写提醒 ID");
            return;
        }
        self.spawn_io(TaskKind::ActionResult, move |context| {
            context
                .save_configuration("/api/reminders/cancel", &json!({ "id": id }))
                .map_err(|error| format!("取消提醒失败：{error}"))?;
            Ok(json!({
                "message": "提醒已取消",
                "refresh": ["reminders"]
            }))
        });
    }

    fn scan_accounts(self: &Rc<Self>) {
        self.spawn_io(TaskKind::ActionResult, |context| {
            let value = context
                .api
                .post_timeout(
                    "/api/wechat/accounts/refresh",
                    &json!({}),
                    Duration::from_secs(45),
                )
                .map_err(|error| format!("刷新账号缓存失败：{error}"))?;
            if !value
                .get("refreshed")
                .and_then(Value::as_bool)
                .unwrap_or(false)
            {
                return Err(format!("账号扫描没有成功：{}", text(&value, "error")));
            }
            Ok(json!({
                "message": "账号缓存已刷新（只读数据库扫描，未直接退出/重启/杀死微信）",
                "refresh": ["accounts", "status"]
            }))
        });
    }

    fn save_bridge(self: &Rc<Self>) {
        let guard = self.ui.checked(&self.gtk, "bridge.account-guard");
        let sending = self.ui.checked(&self.gtk, "bridge.send-enabled");
        let pat = self.ui.checked(&self.gtk, "bridge.pat");
        let image_fetch = self
            .ui
            .text(&self.gtk, "bridge.image-fetch")
            .trim()
            .to_owned();
        if !matches!(image_fetch.as_str(), "clear" | "window") {
            self.ui.set_label(
                &self.gtk,
                "bridge.status",
                "图片取图方式只能是 clear 或 window",
            );
            return;
        }
        let db_dir = self.ui.text(&self.gtk, "bridge.db-dir").trim().to_owned();
        self.spawn_io(TaskKind::ActionResult, move |context| {
            context
                .patch_configuration(json!({
                    "wechat.accountGuard": guard,
                    "wechat.linuxSendEnabled": sending,
                    "features.pat": pat,
                    "wechat.imageFetchMode": image_fetch,
                    "wechat.dbDir": db_dir,
                }))
                .map_err(|error| format!("桥接安全配置保存失败：{error}"))?;
            Ok(json!({
                "message": "桥接安全配置已保存；未触发任何进程控制",
                "refresh": ["config", "status"]
            }))
        });
    }

    fn save_plugin_toggle(self: &Rc<Self>) {
        let enabled = self.ui.checked(&self.gtk, "plugins.enabled");
        self.spawn_io(TaskKind::ActionResult, move |context| {
            context
                .save_configuration(
                    "/api/features",
                    &json!({ "key": "plugins", "value": enabled }),
                )
                .map_err(|error| format!("插件总开关保存失败：{error}"))?;
            Ok(json!({
                "message": "插件总开关已保存",
                "refresh": ["plugins", "config"]
            }))
        });
    }
}

fn control_raw(gtk: &Gtk, control: &Control) -> String {
    match control {
        Control::Entry(widget) | Control::Password(widget) => gtk.text(*widget),
        Control::TextView(widget) => gtk.text_view_text(*widget),
        Control::Check(widget) => {
            if gtk.check_active(*widget) {
                "true".to_owned()
            } else {
                "false".to_owned()
            }
        }
        Control::DropDown { widget, options } => options
            .borrow()
            .values
            .get(gtk.drop_down_selected(*widget))
            .cloned()
            .unwrap_or_default(),
        Control::Spin(widget) => gtk.spin_value(*widget).to_string(),
        Control::Scale(widget) => gtk.scale_value(*widget).to_string(),
        Control::SliderInput { spin, .. } => gtk.spin_value(*spin).to_string(),
    }
}

fn parse_i64_entry(ui: &Ui, gtk: &Gtk, key: &str, min: i64, max: i64) -> Result<i64, String> {
    let raw = ui.text(gtk, key);
    let value = raw
        .trim()
        .parse::<i64>()
        .map_err(|_| format!("{key} 要填整数"))?;
    if value < min || value > max {
        return Err(format!("{key} 要在 {min}–{max} 之间"));
    }
    Ok(value)
}

fn line_list(text: &str) -> Vec<String> {
    text.lines()
        .flat_map(|line| line.split(','))
        .map(str::trim)
        .filter(|line| !line.is_empty())
        .map(str::to_owned)
        .collect()
}

fn valid_clock(value: &str) -> bool {
    let Some((hour, minute)) = value.split_once(':') else {
        return false;
    };
    matches!(
        (hour.parse::<u8>(), minute.parse::<u8>()),
        (Ok(hour), Ok(minute)) if hour < 24 && minute < 60
    )
}

fn write_json_atomic(path: &Path, value: &Value) -> Result<(), String> {
    if let Some(parent) = path.parent() {
        fs::create_dir_all(parent)
            .map_err(|error| format!("创建目录 {} 失败：{error}", parent.display()))?;
    }
    let temp = path.with_extension("json.tmp");
    let raw = serde_json::to_vec_pretty(value)
        .map_err(|error| format!("序列化 {} 失败：{error}", path.display()))?;
    fs::write(&temp, raw).map_err(|error| format!("写入 {} 失败：{error}", temp.display()))?;
    fs::rename(&temp, path).map_err(|error| format!("替换 {} 失败：{error}", path.display()))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn only_configuration_routes_can_fall_back_offline() {
        assert!(is_configuration_route("/api/config"));
        assert!(is_configuration_route("/api/settings"));
        assert!(is_configuration_route("/api/persona"));
        assert!(is_configuration_route("/api/moments/publish-settings"));
        assert!(!is_configuration_route("/api/stickers/test"));
        assert!(!is_configuration_route("/api/reminders/cancel"));
        assert!(!is_configuration_route("/api/moments/read"));
    }

    #[test]
    fn offline_fallback_only_accepts_connection_or_identity_failures() {
        assert!(is_offline_fallback_error(&ApiError::new(
            "connection_refused",
            ""
        )));
        assert!(is_offline_fallback_error(&ApiError::new(
            "workspace_mismatch",
            ""
        )));
        assert!(is_offline_fallback_error(&ApiError::new(
            "port_unknown",
            ""
        )));
        assert!(!is_offline_fallback_error(&ApiError {
            code: "http_400".to_owned(),
            message: String::new(),
            status: Some(400),
        }));
    }

    #[test]
    fn runtime_routes_never_fall_back_offline() {
        let connection = ApiError::new("connection_refused", "");
        assert!(can_fallback_offline("/api/config", &connection));
        assert!(!can_fallback_offline("/api/stickers/test", &connection));
        assert!(!can_fallback_offline("/api/reminders/cancel", &connection));
        assert!(!can_fallback_offline("/api/moments/read", &connection));
        let http_400 = ApiError {
            code: "http_400".to_owned(),
            message: String::new(),
            status: Some(400),
        };
        assert!(!can_fallback_offline("/api/config", &http_400));
    }

    #[test]
    fn workspace_identity_requires_matching_config_and_data_dir() {
        let root = std::env::temp_dir().join(format!("whale-workspace-{}", std::process::id()));
        let paths = Paths {
            app_root: root.join("app"),
            config_home: root.join("config"),
            data_home: root.join("data"),
        };
        let config = json!({
            "configFile": paths.config_file().to_string_lossy(),
            "settingsFile": paths.data_home.join("settings.json").to_string_lossy(),
        });
        let matching = json!({ "dataDir": paths.data_home.to_string_lossy() });
        assert!(verify_workspace_payloads(&config, &matching, &paths).is_ok());
        assert!(verify_workspace_payloads(&config, &json!({}), &paths).is_err());
    }

    #[test]
    fn spin_digits_follow_fractional_step() {
        assert_eq!(spin_digits(1.0, true), 0);
        assert_eq!(spin_digits(0.01, false), 2);
        assert_eq!(spin_digits(0.005, false), 3);
    }
}
