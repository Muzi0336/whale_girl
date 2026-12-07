use libloading::{Library, Symbol};
use std::error::Error;
use std::ffi::{CStr, CString, c_char, c_int, c_void};
use std::fmt;
use std::sync::Arc;

pub type GtkWidget = c_void;
pub type GtkApplication = c_void;
pub type GObject = c_void;
pub type WindowBuilder = Box<dyn FnOnce(*mut GtkApplication) -> Result<*mut GtkWidget, GtkError>>;

const GTK_ORIENTATION_HORIZONTAL: c_int = 0;
const GTK_ORIENTATION_VERTICAL: c_int = 1;
pub const GTK_ALIGN_START: c_int = 1;
pub const GTK_ALIGN_FILL: c_int = 0;
pub const GTK_WRAP_WORD_CHAR: c_int = 2;
pub const GTK_POLICY_AUTOMATIC: c_int = 1;
pub const GTK_POLICY_NEVER: c_int = 2;
pub const PANGO_ELLIPSIZE_END: c_int = 3;
const GTK_STYLE_PROVIDER_PRIORITY_APPLICATION: u32 = 600;

type FnVoid = unsafe extern "C" fn();
type FnNewGtk = unsafe extern "C" fn(*const c_char, u32) -> *mut GtkApplication;
type FnRun = unsafe extern "C" fn(*mut GtkApplication, c_int, *mut *mut c_char) -> c_int;
type FnUnref = unsafe extern "C" fn(*mut GObject);
type FnWindowNew = unsafe extern "C" fn(*mut GtkApplication) -> *mut GtkWidget;
type FnWindowPresent = unsafe extern "C" fn(*mut GtkWidget);
type FnStr = unsafe extern "C" fn(*mut GtkWidget, *const c_char);
type FnSize = unsafe extern "C" fn(*mut GtkWidget, c_int, c_int);
type FnSetChild = unsafe extern "C" fn(*mut GtkWidget, *mut GtkWidget);
type FnBoxNew = unsafe extern "C" fn(c_int, c_int) -> *mut GtkWidget;
type FnBoxAppend = unsafe extern "C" fn(*mut GtkWidget, *mut GtkWidget);
type FnLabelNew = unsafe extern "C" fn(*const c_char) -> *mut GtkWidget;
type FnLabelXAlign = unsafe extern "C" fn(*mut GtkWidget, f32);
type FnLabelWrap = unsafe extern "C" fn(*mut GtkWidget, c_int);
type FnLabelSetI32 = unsafe extern "C" fn(*mut GtkWidget, c_int);
type FnBoxHomogeneous = unsafe extern "C" fn(*mut GtkWidget, c_int);
type FnCssNew = unsafe extern "C" fn() -> *mut GObject;
type FnCssLoad = unsafe extern "C" fn(*mut GObject, *const c_char, isize);
type FnWidgetDisplay = unsafe extern "C" fn(*mut GtkWidget) -> *mut c_void;
type FnAddCssProvider = unsafe extern "C" fn(*mut c_void, *mut GObject, u32);
type FnWidgetSetI32 = unsafe extern "C" fn(*mut GtkWidget, c_int);
type FnWidgetSetSize = unsafe extern "C" fn(*mut GtkWidget, c_int, c_int);
type FnWidgetSetText = unsafe extern "C" fn(*mut GtkWidget, *const c_char);
type FnWidgetGetText = unsafe extern "C" fn(*mut GtkWidget) -> *const c_char;
type FnWidgetGetActive = unsafe extern "C" fn(*mut GtkWidget) -> c_int;
type FnWidgetSetActive = unsafe extern "C" fn(*mut GtkWidget, c_int);
type FnStackAdd = unsafe extern "C" fn(*mut GtkWidget, *mut GtkWidget, *const c_char);
type FnScrolledNew = unsafe extern "C" fn() -> *mut GtkWidget;
type FnScrolledSetChild = unsafe extern "C" fn(*mut GtkWidget, *mut GtkWidget);
type FnScrolledPolicy = unsafe extern "C" fn(*mut GtkWidget, c_int, c_int);
type FnScrolledPropagate = unsafe extern "C" fn(*mut GtkWidget, c_int);
type FnButtonNew = unsafe extern "C" fn(*const c_char) -> *mut GtkWidget;
type FnCheckNew = unsafe extern "C" fn(*const c_char) -> *mut GtkWidget;
type FnEntryNew = unsafe extern "C" fn() -> *mut GtkWidget;
type FnEntryPlaceholder = unsafe extern "C" fn(*mut GtkWidget, *const c_char);
type FnTextViewNew = unsafe extern "C" fn() -> *mut GtkWidget;
type FnTextViewBuffer = unsafe extern "C" fn(*mut GtkWidget) -> *mut c_void;
type FnTextViewWrap = unsafe extern "C" fn(*mut GtkWidget, c_int);
type FnTextViewMono = unsafe extern "C" fn(*mut GtkWidget, c_int);
type FnBufferSetText = unsafe extern "C" fn(*mut c_void, *const c_char, c_int);
type FnBufferIter = unsafe extern "C" fn(*mut c_void, *mut c_void);
type FnBufferGetText =
    unsafe extern "C" fn(*mut c_void, *mut c_void, *mut c_void, c_int) -> *mut c_char;
type FnDropDownNew = unsafe extern "C" fn(*const *const c_char) -> *mut GtkWidget;
type FnDropDownGet = unsafe extern "C" fn(*mut GtkWidget) -> u32;
type FnDropDownSet = unsafe extern "C" fn(*mut GtkWidget, u32);
type FnStringListNew = unsafe extern "C" fn(*const *const c_char) -> *mut c_void;
type FnDropDownSetModel = unsafe extern "C" fn(*mut GtkWidget, *mut c_void);
type FnScaleNew = unsafe extern "C" fn(c_int, f64, f64, f64) -> *mut GtkWidget;
type FnRangeGet = unsafe extern "C" fn(*mut GtkWidget) -> f64;
type FnRangeSet = unsafe extern "C" fn(*mut GtkWidget, f64);
type FnSpinNew = unsafe extern "C" fn(f64, f64, f64) -> *mut GtkWidget;
type FnSpinGet = unsafe extern "C" fn(*mut GtkWidget) -> f64;
type FnSpinSet = unsafe extern "C" fn(*mut GtkWidget, f64);
type FnSpinDigits = unsafe extern "C" fn(*mut GtkWidget, u32);
type FnTimeoutAdd = unsafe extern "C" fn(u32, *const c_void, *mut c_void) -> u32;
type FnFree = unsafe extern "C" fn(*mut c_void);
type FnDisplayDefault = unsafe extern "C" fn() -> *mut c_void;
type FnDisplayMonitors = unsafe extern "C" fn(*mut c_void) -> *mut c_void;
type FnListNItems = unsafe extern "C" fn(*mut c_void) -> u32;
type FnListItem = unsafe extern "C" fn(*mut c_void, u32) -> *mut c_void;
type FnMonitorGeometry = unsafe extern "C" fn(*mut c_void, *mut GdkRectangle);

#[repr(C)]
#[derive(Default)]
struct GdkRectangle {
    x: c_int,
    y: c_int,
    width: c_int,
    height: c_int,
}
type FnConnect = unsafe extern "C" fn(
    *mut c_void,
    *const c_char,
    *const c_void,
    *mut c_void,
    *const c_void,
    c_int,
) -> usize;

#[repr(C)]
struct ActivateContext {
    gtk: *const Gtk,
    css: *const c_char,
    window: *mut GtkWidget,
    builder: Option<WindowBuilder>,
}

unsafe extern "C" fn startup(app: *mut c_void, data: *mut c_void) {
    if data.is_null() {
        return;
    }
    let context = unsafe { &mut *(data as *mut ActivateContext) };
    let css = unsafe { CStr::from_ptr(context.css) }.to_string_lossy();
    let gtk = unsafe { &*context.gtk };
    let Some(builder) = context.builder.take() else {
        return;
    };
    match builder(app.cast()) {
        Ok(window) => {
            if let Err(error) = unsafe { gtk.install_css(window, &css) } {
                eprintln!("GTK CSS 应用失败：{error}");
            }
            context.window = window;
        }
        Err(error) => eprintln!("GTK 窗口创建失败：{error}"),
    }
}

unsafe extern "C" fn activate(_app: *mut c_void, data: *mut c_void) {
    if data.is_null() {
        return;
    }
    let context = unsafe { &*(data as *const ActivateContext) };
    if !context.window.is_null() {
        unsafe { ((*context.gtk).window_present)(context.window) };
    }
}

pub struct Gtk {
    _gtk: Arc<Library>,
    _gobject: Arc<Library>,
    _gio: Arc<Library>,
    _glib: Arc<Library>,
    init: FnVoid,
    application_new: FnNewGtk,
    application_run: FnRun,
    object_unref: FnUnref,
    application_window_new: FnWindowNew,
    window_present: FnWindowPresent,
    window_set_title: FnStr,
    window_set_default_size: FnSize,
    window_set_child: FnSetChild,
    box_new: FnBoxNew,
    box_append: FnBoxAppend,
    label_new: FnLabelNew,
    label_set_xalign: FnLabelXAlign,
    label_set_wrap: FnLabelWrap,
    label_set_max_width_chars: FnLabelSetI32,
    label_set_ellipsize: FnLabelSetI32,
    css_provider_new: FnCssNew,
    css_provider_load_from_data: FnCssLoad,
    widget_get_display: FnWidgetDisplay,
    style_context_add_provider_for_display: FnAddCssProvider,
    widget_set_hexpand: FnWidgetSetI32,
    widget_set_vexpand: FnWidgetSetI32,
    widget_set_halign: FnWidgetSetI32,
    widget_set_valign: FnWidgetSetI32,
    widget_set_margin_start: FnWidgetSetI32,
    widget_set_margin_end: FnWidgetSetI32,
    widget_set_margin_top: FnWidgetSetI32,
    widget_set_margin_bottom: FnWidgetSetI32,
    widget_set_size_request: FnWidgetSetSize,
    widget_add_css_class: FnStr,
    widget_remove_css_class: FnStr,
    widget_set_visible: FnWidgetSetI32,
    widget_set_tooltip_text: FnWidgetSetText,
    label_set_text: FnWidgetSetText,
    label_set_selectable: FnWidgetSetI32,
    stack_new: unsafe extern "C" fn() -> *mut GtkWidget,
    stack_add_named: FnStackAdd,
    stack_set_visible_child_name: FnWidgetSetText,
    scrolled_window_new: FnScrolledNew,
    scrolled_window_set_child: FnScrolledSetChild,
    scrolled_window_set_policy: FnScrolledPolicy,
    scrolled_window_set_propagate_natural_width: FnScrolledPropagate,
    box_set_homogeneous: FnBoxHomogeneous,
    button_new: FnButtonNew,
    check_button_new: FnCheckNew,
    check_button_get_active: FnWidgetGetActive,
    check_button_set_active: FnWidgetSetActive,
    entry_new: FnEntryNew,
    entry_set_placeholder_text: FnEntryPlaceholder,
    editable_set_text: FnWidgetSetText,
    editable_get_text: FnWidgetGetText,
    password_entry_new: unsafe extern "C" fn() -> *mut GtkWidget,
    text_view_new: FnTextViewNew,
    text_view_get_buffer: FnTextViewBuffer,
    text_view_set_wrap_mode: FnTextViewWrap,
    text_view_set_monospace: FnTextViewMono,
    text_buffer_set_text: FnBufferSetText,
    text_buffer_get_text: FnBufferGetText,
    text_buffer_get_start_iter: FnBufferIter,
    text_buffer_get_end_iter: FnBufferIter,
    drop_down_new: FnDropDownNew,
    drop_down_get_selected: FnDropDownGet,
    drop_down_set_selected: FnDropDownSet,
    string_list_new: FnStringListNew,
    drop_down_set_model: FnDropDownSetModel,
    scale_new: FnScaleNew,
    range_get_value: FnRangeGet,
    range_set_value: FnRangeSet,
    spin_button_new: FnSpinNew,
    spin_button_get_value: FnSpinGet,
    spin_button_set_value: FnSpinSet,
    spin_button_set_digits: FnSpinDigits,
    signal_connect_data: FnConnect,
    timeout_add: FnTimeoutAdd,
    free: FnFree,
    display_get_default: FnDisplayDefault,
    display_get_monitors: FnDisplayMonitors,
    list_model_get_n_items: FnListNItems,
    list_model_get_item: FnListItem,
    monitor_get_geometry: FnMonitorGeometry,
}

impl Gtk {
    pub fn load() -> Result<Self, GtkError> {
        unsafe {
            let gtk = Arc::new(open("libgtk-4.so.1")?);
            let gobject = Arc::new(open("libgobject-2.0.so.0")?);
            let gio = Arc::new(open("libgio-2.0.so.0")?);
            let glib = Arc::new(open("libglib-2.0.so.0")?);
            macro_rules! symbol {
                ($library:expr, $name:literal) => {{
                    let symbol: Symbol<'_, *const ()> =
                        $library.get(concat!($name, "\0").as_bytes()).map_err(|error| {
                            GtkError::new(format!("缺少符号 {}：{error}", $name))
                        })?;
                    std::mem::transmute(*symbol)
                }};
            }
            Ok(Self {
                init: symbol!(gtk, "gtk_init"),
                application_new: symbol!(gtk, "gtk_application_new"),
                application_window_new: symbol!(gtk, "gtk_application_window_new"),
                window_present: symbol!(gtk, "gtk_window_present"),
                window_set_title: symbol!(gtk, "gtk_window_set_title"),
                window_set_default_size: symbol!(gtk, "gtk_window_set_default_size"),
                window_set_child: symbol!(gtk, "gtk_window_set_child"),
                box_new: symbol!(gtk, "gtk_box_new"),
                box_append: symbol!(gtk, "gtk_box_append"),
                label_new: symbol!(gtk, "gtk_label_new"),
                label_set_xalign: symbol!(gtk, "gtk_label_set_xalign"),
                label_set_wrap: symbol!(gtk, "gtk_label_set_wrap"),
                label_set_max_width_chars: symbol!(gtk, "gtk_label_set_max_width_chars"),
                label_set_ellipsize: symbol!(gtk, "gtk_label_set_ellipsize"),
                css_provider_new: symbol!(gtk, "gtk_css_provider_new"),
                css_provider_load_from_data: symbol!(gtk, "gtk_css_provider_load_from_data"),
                widget_get_display: symbol!(gtk, "gtk_widget_get_display"),
                style_context_add_provider_for_display: symbol!(
                    gtk,
                    "gtk_style_context_add_provider_for_display"
                ),
                widget_set_hexpand: symbol!(gtk, "gtk_widget_set_hexpand"),
                widget_set_vexpand: symbol!(gtk, "gtk_widget_set_vexpand"),
                widget_set_halign: symbol!(gtk, "gtk_widget_set_halign"),
                widget_set_valign: symbol!(gtk, "gtk_widget_set_valign"),
                widget_set_margin_start: symbol!(gtk, "gtk_widget_set_margin_start"),
                widget_set_margin_end: symbol!(gtk, "gtk_widget_set_margin_end"),
                widget_set_margin_top: symbol!(gtk, "gtk_widget_set_margin_top"),
                widget_set_margin_bottom: symbol!(gtk, "gtk_widget_set_margin_bottom"),
                widget_set_size_request: symbol!(gtk, "gtk_widget_set_size_request"),
                widget_add_css_class: symbol!(gtk, "gtk_widget_add_css_class"),
                widget_remove_css_class: symbol!(gtk, "gtk_widget_remove_css_class"),
                widget_set_visible: symbol!(gtk, "gtk_widget_set_visible"),
                widget_set_tooltip_text: symbol!(gtk, "gtk_widget_set_tooltip_text"),
                label_set_text: symbol!(gtk, "gtk_label_set_text"),
                label_set_selectable: symbol!(gtk, "gtk_label_set_selectable"),
                stack_new: symbol!(gtk, "gtk_stack_new"),
                stack_add_named: symbol!(gtk, "gtk_stack_add_named"),
                stack_set_visible_child_name: symbol!(gtk, "gtk_stack_set_visible_child_name"),
                scrolled_window_new: symbol!(gtk, "gtk_scrolled_window_new"),
                scrolled_window_set_child: symbol!(gtk, "gtk_scrolled_window_set_child"),
                scrolled_window_set_policy: symbol!(gtk, "gtk_scrolled_window_set_policy"),
                scrolled_window_set_propagate_natural_width: symbol!(
                    gtk,
                    "gtk_scrolled_window_set_propagate_natural_width"
                ),
                box_set_homogeneous: symbol!(gtk, "gtk_box_set_homogeneous"),
                button_new: symbol!(gtk, "gtk_button_new_with_label"),
                check_button_new: symbol!(gtk, "gtk_check_button_new_with_label"),
                check_button_get_active: symbol!(gtk, "gtk_check_button_get_active"),
                check_button_set_active: symbol!(gtk, "gtk_check_button_set_active"),
                entry_new: symbol!(gtk, "gtk_entry_new"),
                entry_set_placeholder_text: symbol!(gtk, "gtk_entry_set_placeholder_text"),
                editable_set_text: symbol!(gtk, "gtk_editable_set_text"),
                editable_get_text: symbol!(gtk, "gtk_editable_get_text"),
                password_entry_new: symbol!(gtk, "gtk_password_entry_new"),
                text_view_new: symbol!(gtk, "gtk_text_view_new"),
                text_view_get_buffer: symbol!(gtk, "gtk_text_view_get_buffer"),
                text_view_set_wrap_mode: symbol!(gtk, "gtk_text_view_set_wrap_mode"),
                text_view_set_monospace: symbol!(gtk, "gtk_text_view_set_monospace"),
                text_buffer_set_text: symbol!(gtk, "gtk_text_buffer_set_text"),
                text_buffer_get_text: symbol!(gtk, "gtk_text_buffer_get_text"),
                text_buffer_get_start_iter: symbol!(gtk, "gtk_text_buffer_get_start_iter"),
                text_buffer_get_end_iter: symbol!(gtk, "gtk_text_buffer_get_end_iter"),
                drop_down_new: symbol!(gtk, "gtk_drop_down_new_from_strings"),
                drop_down_get_selected: symbol!(gtk, "gtk_drop_down_get_selected"),
                drop_down_set_selected: symbol!(gtk, "gtk_drop_down_set_selected"),
                string_list_new: symbol!(gtk, "gtk_string_list_new"),
                drop_down_set_model: symbol!(gtk, "gtk_drop_down_set_model"),
                scale_new: symbol!(gtk, "gtk_scale_new_with_range"),
                range_get_value: symbol!(gtk, "gtk_range_get_value"),
                range_set_value: symbol!(gtk, "gtk_range_set_value"),
                spin_button_new: symbol!(gtk, "gtk_spin_button_new_with_range"),
                spin_button_get_value: symbol!(gtk, "gtk_spin_button_get_value"),
                spin_button_set_value: symbol!(gtk, "gtk_spin_button_set_value"),
                spin_button_set_digits: symbol!(gtk, "gtk_spin_button_set_digits"),
                object_unref: symbol!(gobject, "g_object_unref"),
                signal_connect_data: symbol!(gobject, "g_signal_connect_data"),
                application_run: symbol!(gio, "g_application_run"),
                timeout_add: symbol!(glib, "g_timeout_add"),
                free: symbol!(glib, "g_free"),
                display_get_default: symbol!(gtk, "gdk_display_get_default"),
                display_get_monitors: symbol!(gtk, "gdk_display_get_monitors"),
                list_model_get_n_items: symbol!(gio, "g_list_model_get_n_items"),
                list_model_get_item: symbol!(gio, "g_list_model_get_item"),
                monitor_get_geometry: symbol!(gtk, "gdk_monitor_get_geometry"),
                _gtk: gtk,
                _gobject: gobject,
                _gio: gio,
                _glib: glib,
            })
        }
    }

    pub fn label(&self, text: &str) -> *mut GtkWidget {
        let text = cstring(text);
        unsafe { (self.label_new)(text.as_ptr()) }
    }

    pub fn styled_label(
        &self,
        text: &str,
        css_class: &str,
        xalign: f32,
        wrap: bool,
    ) -> *mut GtkWidget {
        let widget = self.label(text);
        unsafe {
            (self.label_set_xalign)(widget, xalign);
            (self.label_set_wrap)(widget, i32::from(wrap));
            (self.widget_add_css_class)(widget, cstring(css_class).as_ptr());
        }
        widget
    }

    pub fn button(&self, text: &str) -> *mut GtkWidget {
        unsafe { (self.button_new)(cstring(text).as_ptr()) }
    }

    pub fn check_button(&self, text: &str) -> *mut GtkWidget {
        unsafe { (self.check_button_new)(cstring(text).as_ptr()) }
    }

    pub fn entry(&self) -> *mut GtkWidget {
        unsafe { (self.entry_new)() }
    }

    pub fn password_entry(&self) -> *mut GtkWidget {
        unsafe { (self.password_entry_new)() }
    }

    pub fn set_placeholder(&self, entry: *mut GtkWidget, text: &str) {
        unsafe { (self.entry_set_placeholder_text)(entry, cstring(text).as_ptr()) }
    }

    pub fn set_text(&self, editable: *mut GtkWidget, text: &str) {
        unsafe { (self.editable_set_text)(editable, cstring(text).as_ptr()) }
    }

    pub fn text(&self, editable: *mut GtkWidget) -> String {
        unsafe { cstr_lossy((self.editable_get_text)(editable)) }
    }

    pub fn set_label(&self, label: *mut GtkWidget, text: &str) {
        unsafe { (self.label_set_text)(label, cstring(text).as_ptr()) }
    }

    pub fn set_selectable(&self, label: *mut GtkWidget) {
        unsafe { (self.label_set_selectable)(label, 1) }
    }

    pub fn label_set_max_width_chars(&self, label: *mut GtkWidget, chars: i32) {
        unsafe { (self.label_set_max_width_chars)(label, chars.max(1)) }
    }

    pub fn label_set_ellipsize_end(&self, label: *mut GtkWidget) {
        unsafe { (self.label_set_ellipsize)(label, PANGO_ELLIPSIZE_END) }
    }

    pub fn set_visible(&self, widget: *mut GtkWidget, visible: bool) {
        unsafe { (self.widget_set_visible)(widget, i32::from(visible)) }
    }

    pub fn set_tooltip(&self, widget: *mut GtkWidget, text: &str) {
        unsafe { (self.widget_set_tooltip_text)(widget, cstring(text).as_ptr()) }
    }

    pub fn add_class(&self, widget: *mut GtkWidget, css_class: &str) {
        unsafe { (self.widget_add_css_class)(widget, cstring(css_class).as_ptr()) }
    }

    pub fn remove_class(&self, widget: *mut GtkWidget, css_class: &str) {
        unsafe { (self.widget_remove_css_class)(widget, cstring(css_class).as_ptr()) }
    }

    pub fn stack(&self) -> *mut GtkWidget {
        unsafe { (self.stack_new)() }
    }

    pub fn stack_add(&self, stack: *mut GtkWidget, child: *mut GtkWidget, name: &str) {
        unsafe { (self.stack_add_named)(stack, child, cstring(name).as_ptr()) }
    }

    pub fn stack_show(&self, stack: *mut GtkWidget, name: &str) {
        unsafe { (self.stack_set_visible_child_name)(stack, cstring(name).as_ptr()) }
    }

    pub fn scrolled(&self, child: *mut GtkWidget) -> *mut GtkWidget {
        unsafe {
            let scroll = (self.scrolled_window_new)();
            (self.scrolled_window_set_child)(scroll, child);
            (self.scrolled_window_set_policy)(scroll, GTK_POLICY_NEVER, GTK_POLICY_AUTOMATIC);
            (self.scrolled_window_set_propagate_natural_width)(scroll, 0);
            (self.widget_set_hexpand)(scroll, 1);
            (self.widget_set_vexpand)(scroll, 1);
            scroll
        }
    }

    pub fn box_homogeneous(&self, widget: *mut GtkWidget, homogeneous: bool) {
        unsafe { (self.box_set_homogeneous)(widget, i32::from(homogeneous)) }
    }

    pub fn text_view(&self, initial: &str) -> *mut GtkWidget {
        unsafe {
            let view = (self.text_view_new)();
            (self.text_view_set_wrap_mode)(view, GTK_WRAP_WORD_CHAR);
            (self.text_view_set_monospace)(view, 0);
            (self.widget_set_size_request)(view, -1, 105);
            self.text_view_set_text(view, initial);
            view
        }
    }

    pub fn text_view_set_text(&self, view: *mut GtkWidget, text: &str) {
        let buffer = unsafe { (self.text_view_get_buffer)(view) };
        unsafe { (self.text_buffer_set_text)(buffer, cstring(text).as_ptr(), text.len() as c_int) }
    }

    pub fn text_view_text(&self, view: *mut GtkWidget) -> String {
        #[repr(C, align(8))]
        struct Buffer([u8; 128]);
        let mut start = Buffer([0; 128]);
        let mut end = Buffer([0; 128]);
        let buffer = unsafe { (self.text_view_get_buffer)(view) };
        unsafe {
            (self.text_buffer_get_start_iter)(buffer, start.0.as_mut_ptr().cast());
            (self.text_buffer_get_end_iter)(buffer, end.0.as_mut_ptr().cast());
            let value = (self.text_buffer_get_text)(
                buffer,
                start.0.as_mut_ptr().cast(),
                end.0.as_mut_ptr().cast(),
                1,
            );
            let out = cstr_lossy(value);
            if !value.is_null() {
                (self.free)(value.cast());
            }
            out
        }
    }

    pub fn drop_down(&self, options: &[&str]) -> *mut GtkWidget {
        let values = options
            .iter()
            .map(|value| cstring(value))
            .collect::<Vec<_>>();
        let mut pointers = values
            .iter()
            .map(|value| value.as_ptr())
            .collect::<Vec<_>>();
        pointers.push(std::ptr::null());
        unsafe { (self.drop_down_new)(pointers.as_ptr()) }
    }

    pub fn drop_down_selected(&self, widget: *mut GtkWidget) -> usize {
        unsafe { (self.drop_down_get_selected)(widget) as usize }
    }

    pub fn drop_down_select(&self, widget: *mut GtkWidget, index: usize) {
        unsafe { (self.drop_down_set_selected)(widget, index.min(u32::MAX as usize) as u32) }
    }

    pub fn set_drop_down_options(&self, widget: *mut GtkWidget, labels: &[String]) {
        let values = labels
            .iter()
            .map(|label| cstring(label))
            .collect::<Vec<_>>();
        let mut pointers = values
            .iter()
            .map(|value| value.as_ptr())
            .collect::<Vec<_>>();
        pointers.push(std::ptr::null());
        unsafe {
            let model = (self.string_list_new)(pointers.as_ptr());
            (self.drop_down_set_model)(widget, model);
            (self.object_unref)(model);
        }
    }

    pub fn scale(&self, min: f64, max: f64, step: f64) -> *mut GtkWidget {
        unsafe {
            let scale = (self.scale_new)(GTK_ORIENTATION_HORIZONTAL, min, max, step);
            (self.widget_set_hexpand)(scale, 1);
            scale
        }
    }

    pub fn scale_value(&self, scale: *mut GtkWidget) -> f64 {
        unsafe { (self.range_get_value)(scale) }
    }

    pub fn set_scale_value(&self, scale: *mut GtkWidget, value: f64) {
        unsafe { (self.range_set_value)(scale, value) }
    }

    pub fn spin(&self, min: f64, max: f64, step: f64, digits: u32) -> *mut GtkWidget {
        unsafe {
            let spin = (self.spin_button_new)(min, max, step);
            (self.spin_button_set_digits)(spin, digits);
            spin
        }
    }

    pub fn spin_value(&self, spin: *mut GtkWidget) -> f64 {
        unsafe { (self.spin_button_get_value)(spin) }
    }

    pub fn set_spin_value(&self, spin: *mut GtkWidget, value: f64) {
        unsafe { (self.spin_button_set_value)(spin, value) }
    }

    pub fn check_active(&self, check: *mut GtkWidget) -> bool {
        unsafe { (self.check_button_get_active)(check) != 0 }
    }

    pub fn set_check_active(&self, check: *mut GtkWidget, active: bool) {
        unsafe { (self.check_button_set_active)(check, i32::from(active)) }
    }

    pub fn connect(
        &self,
        instance: *mut GtkWidget,
        signal: &str,
        callback: *const c_void,
        data: *mut c_void,
        destroy: *const c_void,
    ) {
        unsafe {
            (self.signal_connect_data)(
                instance.cast(),
                cstring(signal).as_ptr(),
                callback,
                data,
                destroy,
                0,
            )
        };
    }

    pub fn timeout_add(&self, milliseconds: u32, callback: *const c_void, data: *mut c_void) {
        unsafe {
            (self.timeout_add)(milliseconds, callback, data);
        }
    }

    pub fn vbox(&self, spacing: i32) -> *mut GtkWidget {
        unsafe { (self.box_new)(GTK_ORIENTATION_VERTICAL, spacing) }
    }

    pub fn hbox(&self, spacing: i32) -> *mut GtkWidget {
        unsafe { (self.box_new)(GTK_ORIENTATION_HORIZONTAL, spacing) }
    }

    pub fn append(&self, container: *mut GtkWidget, child: *mut GtkWidget) {
        unsafe { (self.box_append)(container, child) }
    }

    pub fn margins(&self, widget: *mut GtkWidget, top: i32, end: i32, bottom: i32, start: i32) {
        unsafe {
            (self.widget_set_margin_top)(widget, top);
            (self.widget_set_margin_end)(widget, end);
            (self.widget_set_margin_bottom)(widget, bottom);
            (self.widget_set_margin_start)(widget, start);
        }
    }

    pub fn expand(&self, widget: *mut GtkWidget, horizontal: bool, vertical: bool) {
        unsafe {
            (self.widget_set_hexpand)(widget, i32::from(horizontal));
            (self.widget_set_vexpand)(widget, i32::from(vertical));
        }
    }

    pub fn align(&self, widget: *mut GtkWidget, horizontal: i32, vertical: i32) {
        unsafe {
            (self.widget_set_halign)(widget, horizontal);
            (self.widget_set_valign)(widget, vertical);
        }
    }

    pub fn size(&self, widget: *mut GtkWidget, width: i32, height: i32) {
        unsafe { (self.widget_set_size_request)(widget, width, height) }
    }

    pub unsafe fn install_css(&self, widget: *mut GtkWidget, css: &str) -> Result<(), GtkError> {
        let provider = unsafe { (self.css_provider_new)() };
        let css = cstring(css);
        unsafe {
            (self.css_provider_load_from_data)(
                provider,
                css.as_ptr(),
                css.as_bytes().len() as isize,
            )
        };
        let display = unsafe { (self.widget_get_display)(widget) };
        unsafe {
            (self.style_context_add_provider_for_display)(
                display,
                provider,
                GTK_STYLE_PROVIDER_PRIORITY_APPLICATION,
            );
            (self.object_unref)(provider);
        }
        Ok(())
    }

    pub fn application_window(&self, app: *mut GtkApplication) -> Result<*mut GtkWidget, GtkError> {
        unsafe {
            let window = (self.application_window_new)(app);
            if window.is_null() {
                return Err(GtkError::new("GTK 无法创建窗口"));
            }
            (self.window_set_title)(window, cstring("鲸鲸").as_ptr());
            self.adaptive_window_size(window);
            Ok(window)
        }
    }

    pub fn adaptive_window_size(&self, window: *mut GtkWidget) {
        let mut width = 1180;
        let mut height = 760;
        unsafe {
            let display = (self.display_get_default)();
            if !display.is_null() {
                let monitors = (self.display_get_monitors)(display);
                if !monitors.is_null() && (self.list_model_get_n_items)(monitors) > 0 {
                    let monitor = (self.list_model_get_item)(monitors, 0);
                    if !monitor.is_null() {
                        let mut geometry = GdkRectangle::default();
                        (self.monitor_get_geometry)(monitor, &mut geometry);
                        if geometry.width > 0 && geometry.height > 0 {
                            width = (geometry.width - 72).clamp(520, 1180);
                            height = (geometry.height - 96).clamp(460, 760);
                        }
                        (self.object_unref)(monitor);
                    }
                }
            }
            (self.window_set_default_size)(window, width, height);
        }
    }

    pub fn set_window_child(&self, window: *mut GtkWidget, child: *mut GtkWidget) {
        unsafe { (self.window_set_child)(window, child) }
    }

    pub fn run_with<F>(&self, app_id: &str, css: &str, builder: F) -> Result<(), GtkError>
    where
        F: FnOnce(*mut GtkApplication) -> Result<*mut GtkWidget, GtkError> + 'static,
    {
        unsafe {
            (self.init)();
            let app = (self.application_new)(cstring(app_id).as_ptr(), 0);
            if app.is_null() {
                return Err(GtkError::new("GTK 无法创建应用"));
            }
            let context = Box::new(ActivateContext {
                gtk: self,
                css: cstring(css).into_raw(),
                window: std::ptr::null_mut(),
                builder: Some(Box::new(builder)),
            });
            let context = Box::into_raw(context) as *mut c_void;
            let startup_signal = cstring("startup");
            (self.signal_connect_data)(
                app,
                startup_signal.as_ptr(),
                startup as *const () as *const c_void,
                context,
                std::ptr::null(),
                0,
            );
            let activate_signal = cstring("activate");
            (self.signal_connect_data)(
                app,
                activate_signal.as_ptr(),
                activate as *const () as *const c_void,
                context,
                std::ptr::null(),
                0,
            );
            let args = std::env::args()
                .map(|arg| {
                    CString::new(arg)
                        .unwrap_or_else(|_| CString::new("whale-girl-launcher").unwrap())
                })
                .collect::<Vec<_>>();
            let mut argv = args
                .iter()
                .map(|arg| arg.as_ptr() as *mut c_char)
                .collect::<Vec<_>>();
            let code = (self.application_run)(app, argv.len() as c_int, argv.as_mut_ptr());
            (self.object_unref)(app);
            if code == 0 {
                Ok(())
            } else {
                Err(GtkError::new(format!("GTK 事件循环退出码 {code}")))
            }
        }
    }
}

unsafe fn open(name: &str) -> Result<Library, GtkError> {
    unsafe {
        Library::new(name).map_err(|error| GtkError::new(format!("无法加载 {name}：{error}")))
    }
}

fn cstring(value: &str) -> CString {
    CString::new(value.replace('\0', "")).unwrap_or_else(|_| CString::new("").unwrap())
}

pub fn cstr_lossy(value: *const c_char) -> String {
    if value.is_null() {
        return String::new();
    }
    unsafe { CStr::from_ptr(value).to_string_lossy().into_owned() }
}

#[derive(Debug)]
pub struct GtkError(String);

impl GtkError {
    pub fn new(message: impl Into<String>) -> Self {
        Self(message.into())
    }
}

impl fmt::Display for GtkError {
    fn fmt(&self, formatter: &mut fmt::Formatter<'_>) -> fmt::Result {
        formatter.write_str(&self.0)
    }
}

impl Error for GtkError {}

pub const CSS: &str = r#"
window {
  background: #111827;
  color: #e5edf8;
  font-family: "Noto Sans CJK SC", "Microsoft YaHei", sans-serif;
  font-size: 13px;
}
.app-shell { background: #111827; }
.topbar {
  background: #162033;
  border-bottom: 1px solid #2b3a52;
}
.topbar button { min-height: 28px; padding: 4px 9px; }
.brand {
  color: #f2f7ff;
  font-size: 18px;
  font-weight: 700;
}
.muted {
  color: #93a4bd;
  font-size: 12px;
}
.pill {
  background: #1b3144;
  color: #74d9cc;
  border: 1px solid #2b5b5a;
  border-radius: 8px;
  padding: 5px 10px;
}
.top-action, .action, .primary, .danger {
  border-radius: 6px;
  padding: 6px 11px;
  border: 1px solid #35455f;
  background: #202c40;
  color: #e7eef9;
}
button:hover {
  background: #293951;
  border-color: #4a6285;
}
button.primary {
  background: #2b5dcc;
  border-color: #4678e8;
  color: #ffffff;
  font-weight: 600;
}
button.danger {
  background: #3b2530;
  border-color: #7a4359;
  color: #ffd9e4;
}
.nav {
  background: #0d1524;
  border-right: 1px solid #2b3a52;
}
.nav-scroll {
  background: #0d1524;
  border-right: 1px solid #2b3a52;
}
.nav-item, .nav-active {
  border-radius: 6px;
  padding: 9px 11px;
  border: 1px solid transparent;
  background: transparent;
  color: #9fb0c8;
}
.nav-item {
  color: #9fb0c8;
}
.nav-active {
  background: #203c63;
  border-color: #355b8e;
  color: #ffffff;
  font-weight: 600;
}
.nav-heading {
  color: #61738f;
  font-size: 11px;
  font-weight: 700;
  padding: 7px 10px;
}
.nav-note {
  color: #71829b;
  font-size: 11px;
  line-height: 1.45;
  padding: 10px;
}
.content-stack, .page, .page-body {
  background: #111827;
}
.page-title {
  color: #f7faff;
  font-size: 24px;
  font-weight: 700;
}
.page-subtitle {
  color: #95a7c0;
  font-size: 12px;
  line-height: 1.4;
}
.card {
  background: #182235;
  border: 1px solid #2b3a52;
  border-radius: 8px;
}
.card-title {
  color: #eaf2ff;
  font-size: 15px;
  font-weight: 600;
}
.card-note, .field-hint {
  color: #8fa1ba;
  font-size: 11.5px;
  line-height: 1.4;
}
.body {
  color: #c6d2e2;
  line-height: 1.45;
}
.metric {
  color: #eaf2ff;
  font-size: 16px;
  font-weight: 600;
  line-height: 1.45;
}
.field-block {
  padding: 7px 0;
  border-bottom: 1px solid rgba(65, 84, 112, 0.35);
}
.field-label {
  color: #dbe6f5;
  font-size: 12.5px;
  font-weight: 600;
}
entry, spinbutton, dropdown, passwordentry {
  min-height: 30px;
  border-radius: 6px;
  border: 1px solid #3a4a63;
  background: #111a29;
  color: #edf4ff;
  padding: 3px 8px;
}
entry:focus, spinbutton:focus, dropdown:focus {
  border-color: #5b8def;
}
.field-text {
  border: 1px solid #3a4a63;
  border-radius: 6px;
  background: #111a29;
  color: #edf4ff;
  padding: 6px;
}
.field-text text {
  background: #111a29;
  color: #edf4ff;
}
.check {
  color: #dce6f4;
  padding: 3px 0;
}
.button-row {
  padding-top: 8px;
}
.secret-state {
  color: #76d5c8;
  font-size: 11px;
}
.warning {
  color: #f1c77a;
  font-size: 11.5px;
  line-height: 1.45;
}
.status {
  color: #79d8ca;
  font-size: 12px;
  line-height: 1.5;
}
.list {
  color: #c8d4e4;
  font-size: 12px;
  line-height: 1.5;
}
.log {
  color: #b9c8dc;
  background: #0c1420;
  border: 1px solid #293a52;
  border-radius: 6px;
  padding: 10px;
  font-family: "Noto Sans Mono CJK SC", monospace;
  font-size: 11px;
}
.statusbar {
  background: #0c1420;
  border-top: 1px solid #2b3a52;
}
.status-text { color: #9fb2cc; font-size: 11.5px; }
.status-path { color: #637893; font-size: 11px; }
"#;
