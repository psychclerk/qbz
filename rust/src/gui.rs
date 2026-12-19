//! GUI: declarative form rendering. On platforms with a display the form is
//! rendered with egui (via eframe/glow); headless builds (tests, no display)
//! fall back to the console form runtime.
use crate::interp::Interp;
use crate::value::{Control, ControlKind};
use std::cell::RefCell;
use std::rc::Rc;

pub type ControlRef = Rc<RefCell<Control>>;

#[derive(Clone, Copy, PartialEq)]
pub enum EntryKind {
    Label,
    Prompt,
    Textbox,
    Numberbox,
    Textarea,
    Checkbox,
    Dropdown,
    Listbox,
    Table,
    Progress,
    Slider,
    Statusbar,
    Button,
}

#[derive(Clone)]
pub struct Entry {
    pub kind: EntryKind,
    pub ctrl: Option<ControlRef>,
    pub text: String,
    pub handler: Option<String>,
    pub group: usize,
}

#[derive(Clone)]
pub struct Form {
    pub title: String,
    pub entries: Vec<Entry>,
    pub group_counter: usize,
}

impl Form {
    pub fn new() -> Form {
        Form { title: String::new(), entries: Vec::new(), group_counter: 1 }
    }
}

/// A windowed backend exists when a display is available and console mode is
/// not forced (QBZ_CONSOLE=1 overrides, used by the test suite).
pub fn windowed() -> bool {
    if std::env::var("QBZ_CONSOLE").map(|v| v == "1").unwrap_or(false) {
        return false;
    }
    if std::env::var("DISPLAY").map(|v| !v.is_empty()).unwrap_or(false) {
        return true;
    }
    if std::env::var("WAYLAND_DISPLAY").map(|v| !v.is_empty()).unwrap_or(false) {
        return true;
    }
    cfg!(windows)
}

pub fn run_form(interp: &mut Interp, form: &Form) {
    if windowed() {
        egui::run(interp, form);
    } else {
        console::run_form(interp, form);
    }
}

/// egui backend. Handlers are invoked through a raw pointer to the Interp,
/// which lives on run_form's stack frame for the whole event loop.
mod egui {
    use super::*;
    use eframe::egui;

    struct App {
        form: Form,
        interp: *mut Interp,
        redraw: bool,
        close: bool,
    }

    impl eframe::App for App {
        fn update(&mut self, ctx: &egui::Context, _frame: &mut eframe::Frame) {
            let interp = unsafe { &mut *self.interp };
            egui::CentralPanel::default().show(ctx, |ui| {
                egui::ScrollArea::vertical().show(ui, |ui| {
                    ui.add_space(8.0);
                    let mut current_group: usize = 0;
                    let mut row_open = false;
                    for (ei, e) in self.form.entries.iter().enumerate() {
                        let _ = ei;
                        if e.group != current_group && row_open {
                            ui.end_row();
                            row_open = false;
                        }
                        current_group = e.group;
                        match e.kind {
                            EntryKind::Label => {
                                let (text, fg, bg) = match &e.ctrl {
                                    Some(c) => {
                                        let cb = c.borrow();
                                        (cb.text.clone(), cb.fg_color, cb.bg_color)
                                    }
                                    None => (e.text.clone(), None, None),
                                };
                                render_label(ui, &text, fg, bg);
                                if e.group != 0 {
                                    ui.end_row();
                                } else {
                                    row_open = false;
                                }
                            }
                            EntryKind::Statusbar => {
                                if let Some(c) = &e.ctrl {
                                    let (text, fg, bg) = {
                                        let cb = c.borrow();
                                        (cb.text.clone(), cb.fg_color, cb.bg_color)
                                    };
                                    let _ = bg;
                                    render_label(ui, &text, fg, Some(0x00D9D9D9));
                                    ui.end_row();
                                }
                                row_open = false;
                            }
                            EntryKind::Prompt => {
                                ui.horizontal(|ui| {
                                    ui.label(&e.text);
                                });
                                row_open = true;
                            }
                            EntryKind::Textbox | EntryKind::Numberbox | EntryKind::Textarea => {
                                if let Some(c) = &e.ctrl {
                                    let mut cb = c.borrow_mut();
                                    if e.kind == EntryKind::Textarea {
                                        ui.add(egui::TextEdit::multiline(&mut cb.buf).desired_rows(5));
                                    } else {
                                        ui.add_sized([200.0, 22.0], egui::TextEdit::singleline(&mut cb.buf));
                                    }
                                    cb.text = cb.buf.clone();
                                    if e.kind == EntryKind::Numberbox && !cb.text.is_empty() {
                                        if let Ok(f) = cb.text.trim().parse::<f64>() {
                                            cb.number = f;
                                        }
                                    }
                                }
                                if row_open || e.group != 0 {
                                    ui.end_row();
                                    row_open = false;
                                }
                            }
                            EntryKind::Checkbox => {
                                if let Some(c) = &e.ctrl {
                                    let mut cb = c.borrow_mut();
                                    ui.checkbox(&mut cb.checked, &e.text);
                                }
                                if row_open || e.group != 0 {
                                    ui.end_row();
                                    row_open = false;
                                }
                            }
                            EntryKind::Dropdown => {
                                if let Some(c) = &e.ctrl {
                                    let mut cb = c.borrow_mut();
                                    let items = cb.items.clone();
                                    if let Some(list) = items {
                                        let texts: Vec<String> = list
                                            .borrow()
                                            .iter()
                                            .map(|v| display_value(v))
                                            .collect();
                                        if !texts.is_empty() {
                                            if cb.choice >= texts.len() {
                                                cb.choice = 0;
                                            }
                                            egui::ComboBox::from_id_salt(("dd", ei))
                                                .selected_text(texts[cb.choice].clone())
                                                .show_ui(ui, |ui| {
                                                    for (i, t) in texts.iter().enumerate() {
                                                        ui.selectable_value(&mut cb.choice, i, t);
                                                    }
                                                });
                                            cb.text = texts[cb.choice].clone();
                                        } else {
                                            ui.label("(no choices)");
                                        }
                                    } else {
                                        ui.label("(no choices)");
                                    }
                                }
                                if row_open || e.group != 0 {
                                    ui.end_row();
                                    row_open = false;
                                }
                            }
                            EntryKind::Listbox | EntryKind::Table => {
                                if let Some(c) = &e.ctrl {
                                    let mut cb = c.borrow_mut();
                                    let items = cb.items.clone();
                                    egui::ScrollArea::vertical()
                                        .id_salt(("lb", ei))
                                        .max_height(120.0)
                                        .show(ui, |ui| {
                                            if let Some(list) = items {
                                                for (i, item) in list.borrow().iter().enumerate() {
                                                    let text = display_value(item);
                                                    if ui.selectable_label(cb.select == i as i64, &text).clicked() {
                                                        cb.select = i as i64;
                                                        cb.text = text;
                                                    }
                                                }
                                            }
                                        });
                                }
                                if row_open || e.group != 0 {
                                    ui.end_row();
                                    row_open = false;
                                }
                            }
                            EntryKind::Progress => {
                                if let Some(c) = &e.ctrl {
                                    let mut cb = c.borrow_mut();
                                    let frac = (cb.number.max(0.0).min(100.0)) / 100.0;
                                    let bar = egui::ProgressBar::new(frac as f32).show_percentage();
                                    ui.add(bar);
                                }
                                if row_open || e.group != 0 {
                                    ui.end_row();
                                    row_open = false;
                                }
                            }
                            EntryKind::Slider => {
                                if let Some(c) = &e.ctrl {
                                    let mut cb = c.borrow_mut();
                                    let mut frac = (cb.number.max(0.0).min(100.0) / 100.0) as f32;
                                    if ui.add(egui::Slider::new(&mut frac, 0.0..=1.0)).changed() {
                                        cb.number = (frac * 100.0) as f64;
                                    }
                                }
                                if row_open || e.group != 0 {
                                    ui.end_row();
                                    row_open = false;
                                }
                            }
                            EntryKind::Button => {
                                let clicked = ui.button(&e.text).clicked();
                                if row_open || e.group != 0 {
                                    ui.end_row();
                                    row_open = false;
                                }
                                if clicked {
                                    if let Some(handler) = &e.handler {
                                        run_handler(interp, handler);
                                        self.redraw = true;
                                    }
                                }
                            }
                        }
                    }
                });
            });
            if self.redraw {
                self.redraw = false;
                ctx.request_repaint();
            }
        }
    }

    fn display_value(v: &crate::value::Value) -> String {
        match v {
            crate::value::Value::Str(s) => s.to_string(),
            other => {
                let mut tmp = Interp::new();
                // best-effort: numbers and simple values format without an interpreter
                match other {
                    crate::value::Value::Integer(i) => format!("{}", i),
                    crate::value::Value::Float(f) => format!("{}", f),
                    crate::value::Value::Bool(b) => if *b { "TRUE".into() } else { "FALSE".into() },
                    _ => {
                        let _ = &mut tmp;
                        String::new()
                    }
                }
            }
        }
    }

    fn render_label(ui: &mut egui::Ui, text: &str, fg: Option<u32>, bg: Option<u32>) {
        let text_color = fg.map(|c| {
            egui::Color32::from_rgb((c & 0xFF) as u8, ((c >> 8) & 0xFF) as u8, ((c >> 16) & 0xFF) as u8)
        });
        let fill = bg.map(|c| {
            egui::Color32::from_rgb((c & 0xFF) as u8, ((c >> 8) & 0xFF) as u8, ((c >> 16) & 0xFF) as u8)
        });
        match (fill, text_color) {
            (Some(bg), tc) => {
                let (rect, _) = ui.allocate_exact_size(
                    egui::vec2(ui.available_width(), 22.0),
                    egui::Sense::hover(),
                );
                ui.painter().rect_filled(rect, 2.0, bg);
                ui.painter().text(
                    rect.left_top() + egui::vec2(4.0, 11.0),
                    egui::Align2::LEFT_CENTER,
                    text,
                    egui::FontId::default(),
                    tc.unwrap_or(egui::Color32::BLACK),
                );
            }
            (None, Some(tc)) => {
                ui.colored_label(tc, text);
            }
            _ => {
                ui.label(text);
            }
        }
    }

    fn run_handler(interp: &mut Interp, handler: &str) {
        let f = match interp.funcs.get(handler) {
            Some(f) => f.clone(),
            None => {
                eprintln!("unknown handler SUB '{}'", handler);
                return;
            }
        };
        let globals = interp.globals.clone();
        if let Err(crate::errors::Abort::Err(e)) = interp.call_func(&f, &[], None, &globals) {
            eprintln!("runtime error in handler '{}': {}", handler, e.msg);
        }
    }

    pub fn run(interp: &mut Interp, form: &Form) {
        let app = App {
            form: Form {
                title: form.title.clone(),
                entries: form.entries.clone(),
                group_counter: form.group_counter,
            },
            interp: interp as *mut Interp,
            redraw: false,
            close: false,
        };
        let native_options = eframe::NativeOptions {
            viewport: egui::ViewportBuilder::default()
                .with_title(&app.form.title)
                .with_inner_size([520.0, 680.0])
                .with_min_inner_size([300.0, 300.0]),
            ..Default::default()
        };
        let title = app.form.title.clone();
        let _ = eframe::run_native(
            &title,
            native_options,
            Box::new(move |_cc| Ok(Box::new(app))),
        );
    }
}

/// Console form runtime: lays controls out in source order, prompts on the
/// console, and runs button handlers in sequence (mirrors the Zig console
/// backend's interactive behaviour for windowed builds that lost their
/// display).
mod console {
    use super::*;

    pub fn run_form(interp: &mut Interp, form: &Form) {
        interp.write_out(&format!("\n[form: {} - interactive display not available]\n", form.title));
        for e in &form.entries {
            match e.kind {
                EntryKind::Label => {
                    let text = match &e.ctrl {
                        Some(c) => c.borrow().text.clone(),
                        None => e.text.clone(),
                    };
                    interp.write_out(&text);
                    interp.write_out("\n");
                }
                EntryKind::Statusbar => {
                    if let Some(c) = &e.ctrl {
                        let t = c.borrow().text.clone();
                        if !t.is_empty() {
                            interp.write_out(&t);
                            interp.write_out("\n");
                        }
                    }
                }
                _ => {}
            }
        }
        for e in &form.entries {
            if e.kind == EntryKind::Button {
                if let Some(handler) = &e.handler {
                    let f = interp.funcs.get(handler).cloned();
                    if let Some(f) = f {
                        let globals = interp.globals.clone();
                        let _ = interp.call_func(&f, &[], None, &globals);
                    }
                }
            }
        }
        for e in &form.entries {
            if let Some(c) = &e.ctrl {
                let t = c.borrow().text.clone();
                let kind = c.borrow().kind;
                if !t.is_empty() && matches!(kind, ControlKind::Label | ControlKind::Statusbar) {
                    interp.write_out(&t);
                    interp.write_out("\n");
                }
            }
        }
    }
}
