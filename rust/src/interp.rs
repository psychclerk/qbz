//! Tree-walking interpreter: statements, declarations, GUI form building.
use crate::console;
use crate::errors::*;
use crate::value::*;
use std::cell::RefCell;
use std::collections::{HashMap, HashSet};
use std::rc::Rc;

pub type ScopeRef = Rc<RefCell<Scope>>;

pub struct Scope {
    pub(crate) vars: HashMap<String, Value>,
    consts: HashSet<String>,
    parent: Option<ScopeRef>,
}

impl Scope {
    pub fn new(parent: Option<ScopeRef>) -> ScopeRef {
        Rc::new(RefCell::new(Scope { vars: HashMap::new(), consts: HashSet::new(), parent }))
    }

    pub fn get(chain: &ScopeRef, name: &str) -> Option<Value> {
        let mut cur = Some(chain.clone());
        while let Some(sc) = cur {
            let next_parent = {
                let sc_ref = sc.borrow();
                if let Some(v) = sc_ref.vars.get(name) {
                    return Some(v.clone());
                }
                sc_ref.parent.clone()
            };
            cur = next_parent;
        }
        None
    }

    pub fn set_existing(chain: &ScopeRef, name: &str, v: Value) -> bool {
        let mut cur = Some(chain.clone());
        while let Some(sc) = cur {
            let parent = {
                let mut sc_ref = sc.borrow_mut();
                if sc_ref.vars.contains_key(name) {
                    sc_ref.vars.insert(name.to_string(), v.clone());
                    return true;
                }
                sc_ref.parent.clone()
            };
            cur = parent;
        }
        false
    }

    pub fn is_const(chain: &ScopeRef, name: &str) -> bool {
        let mut cur = Some(chain.clone());
        while let Some(sc) = cur {
            let next_parent = {
                let sc_ref = sc.borrow();
                if sc_ref.consts.contains(name) {
                    return true;
                }
                sc_ref.parent.clone()
            };
            cur = next_parent;
        }
        false
    }
}

pub struct Interp {
    pub funcs: HashMap<String, Rc<FuncDef>>,
    pub classes: HashMap<String, Rc<ClassDef>>,
    pub modules: HashMap<String, Rc<ModuleDef>>,
    pub globals: ScopeRef,
    pub ret_slot: Option<Value>,
    pub depth: usize,
    pub last_err: QbzErr,
    pub prng: u64,
    pub color_fg: Option<u8>,
    pub color_bg: Option<u8>,
    pub start_ns: i128,
    pub env_overlay: HashMap<String, String>,
    pub self_obj: Option<InstanceRef>,
    pub out_buf: Option<String>,
    pub form: Option<crate::gui::Form>,
    pub gui_depth: usize,
    pub gui_group: usize,
}

impl Interp {
    pub fn new() -> Interp {
        let seed = std::time::SystemTime::now()
            .duration_since(std::time::UNIX_EPOCH)
            .map(|d| d.as_nanos() as u64)
            .unwrap_or(0x9E3779B97F4A7C15);
        Interp {
            funcs: HashMap::new(),
            classes: HashMap::new(),
            modules: HashMap::new(),
            globals: Scope::new(None),
            ret_slot: None,
            depth: 0,
            last_err: QbzErr::new("unknown error", 0),
            prng: seed | 1,
            color_fg: None,
            color_bg: None,
            start_ns: std::time::SystemTime::now()
                .duration_since(std::time::UNIX_EPOCH)
                .map(|d| d.as_nanos() as i128)
                .unwrap_or(0),
            env_overlay: HashMap::new(),
            self_obj: None,
            out_buf: None,
            form: None,
            gui_depth: 0,
            gui_group: 0,
        }
    }

    pub fn throw(&mut self, msg: impl Into<String>, line: u32) -> Abort {
        self.last_err = QbzErr::new(msg, line);
        Abort::Err(self.last_err.clone())
    }

    pub fn write_out(&mut self, bytes: &str) {
        if let Some(buf) = &mut self.out_buf {
            buf.push_str(bytes);
            return;
        }
        use std::io::Write;
        let mut so = std::io::stdout();
        let _ = so.write_all(bytes.as_bytes());
        let _ = so.flush();
    }

    pub fn run(&mut self, program: &[Stmt]) -> R<()> {
        for s in program {
            match s {
                Stmt::FuncDef(f) => {
                    self.funcs.insert(f.name.clone(), f.clone());
                }
                Stmt::ClassDef(c) => {
                    self.classes.insert(c.name.clone(), c.clone());
                }
                Stmt::ModuleDef(m) => {
                    self.modules.insert(m.name.clone(), m.clone());
                }
                _ => {}
            }
        }
        let globals = self.globals.clone();
        match self.exec_stmts(program, &globals) {
            Err(Abort::Flow(Flow::Return)) | Ok(()) => Ok(()),
            Err(e) => Err(e),
        }
    }

    pub fn exec_stmts(&mut self, stmts: &[Stmt], scope: &ScopeRef) -> R<()> {
        for s in stmts {
            self.exec_stmt(s, scope)?;
        }
        Ok(())
    }

    fn read_line(&mut self) -> String {
        use std::io::BufRead;
        let mut line = String::new();
        let stdin = std::io::stdin();
        let mut lock = stdin.lock();
        match lock.read_line(&mut line) {
            Ok(0) => String::new(),
            Ok(_) => line.trim_matches(|c: char| c == '\n' || c == '\r' || c == ' ' || c == '\t').to_string(),
            Err(_) => String::new(),
        }
    }

    fn exec_stmt(&mut self, s: &Stmt, scope: &ScopeRef) -> R<()> {
        match s {
            Stmt::Dim(d) => self.exec_decl(d, scope, false),
            Stmt::Let(d) => self.exec_decl(d, scope, false),
            Stmt::Const(d) => self.exec_decl(d, scope, true),
            Stmt::Assign { target, value, line } => self.assign_to(target, value, scope, *line),
            Stmt::If { clauses, else_body } => {
                for clause in clauses {
                    let c = self.eval(&clause.cond, scope)?;
                    if self.truthy(&c)? {
                        return self.exec_stmts(&clause.body, scope);
                    }
                }
                if let Some(eb) = else_body {
                    return self.exec_stmts(eb, scope);
                }
                Ok(())
            }
            Stmt::Select { subject, cases, else_body } => {
                let subject = self.eval(subject, scope)?;
                for case in cases {
                    let mut matched = false;
                    for cv in &case.values {
                        let lo = self.eval(&cv.lo, scope)?;
                        if let Some(hi_e) = &cv.hi {
                            let hi = self.eval(hi_e, scope)?;
                            matched = value_in_range(&subject, &lo, &hi);
                        } else {
                            matched = subject.equals(&lo);
                        }
                        if matched {
                            break;
                        }
                    }
                    if matched {
                        return self.exec_stmts(&case.body, scope);
                    }
                }
                if let Some(eb) = else_body {
                    return self.exec_stmts(eb, scope);
                }
                Ok(())
            }
            Stmt::For { var_name, from, to, step, body, line } => {
                let mut cur = self.eval(from, scope)?;
                if !cur.is_number() {
                    return Err(self.throw("FOR loop bounds must be numbers", *line));
                }
                let target = self.eval(to, scope)?;
                if !target.is_number() {
                    return Err(self.throw("FOR loop bounds must be numbers", *line));
                }
                let mut step_v: Value = Value::Integer(1);
                if let Some(se) = step {
                    step_v = self.eval(se, scope)?;
                    if !step_v.is_number() {
                        return Err(self.throw("STEP must be a number", *line));
                    }
                }
                loop {
                    scope.borrow_mut().vars.insert(var_name.clone(), cur.clone());
                    let done = if step_v.as_float() >= 0.0 {
                        cur.as_float() > target.as_float()
                    } else {
                        cur.as_float() < target.as_float()
                    };
                    if done {
                        break;
                    }
                    match self.exec_stmts(body, scope) {
                        Err(Abort::Flow(Flow::ExitFor)) => break,
                        Err(e) => return Err(e),
                        Ok(()) => {}
                    }
                    cur = add_values(&cur, &step_v);
                }
                Ok(())
            }
            Stmt::ForEach { var_name, iterable, body, line } => {
                let iterable = self.eval(iterable, scope)?;
                match &iterable {
                    Value::List(l) => {
                        let items = l.borrow().clone();
                        for item in items {
                            scope.borrow_mut().vars.insert(var_name.clone(), item);
                            match self.exec_stmts(body, scope) {
                                Err(Abort::Flow(Flow::ExitFor)) => break,
                                Err(e) => return Err(e),
                                Ok(()) => {}
                            }
                        }
                        Ok(())
                    }
                    Value::Dict(d) => {
                        let keys: Vec<String> = d.borrow().items.iter().map(|(k, _)| k.clone()).collect();
                        for k in keys {
                            scope.borrow_mut().vars.insert(var_name.clone(), Value::str(k));
                            match self.exec_stmts(body, scope) {
                                Err(Abort::Flow(Flow::ExitFor)) => break,
                                Err(e) => return Err(e),
                                Ok(()) => {}
                            }
                        }
                        Ok(())
                    }
                    _ => Err(self.throw("FOR EACH requires a LIST or DICT", *line)),
                }
            }
            Stmt::While { cond, body } => loop {
                let c = self.eval(cond, scope)?;
                if !self.truthy(&c)? {
                    break Ok(());
                }
                match self.exec_stmts(body, scope) {
                    Err(Abort::Flow(Flow::ExitWhile)) => break Ok(()),
                    Err(e) => return Err(e),
                    Ok(()) => {}
                }
            },
            Stmt::DoWhile { cond, body } => loop {
                let c = self.eval(cond, scope)?;
                if !self.truthy(&c)? {
                    break Ok(());
                }
                match self.exec_stmts(body, scope) {
                    Err(Abort::Flow(Flow::ExitDo)) => break Ok(()),
                    Err(e) => return Err(e),
                    Ok(()) => {}
                }
            },
            Stmt::DoLoop { body } => loop {
                match self.exec_stmts(body, scope) {
                    Err(Abort::Flow(Flow::ExitDo)) => break Ok(()),
                    Err(e) => return Err(e),
                    Ok(()) => {}
                }
            },
            Stmt::Exit(k) => Err(Abort::Flow(match k {
                ExitKind::ForLoop => Flow::ExitFor,
                ExitKind::WhileLoop => Flow::ExitWhile,
                ExitKind::DoLoop => Flow::ExitDo,
            })),
            Stmt::FuncDef(f) => {
                self.funcs.insert(f.name.clone(), f.clone());
                Ok(())
            }
            Stmt::ClassDef(c) => {
                self.classes.insert(c.name.clone(), c.clone());
                Ok(())
            }
            Stmt::ModuleDef(m) => {
                self.modules.insert(m.name.clone(), m.clone());
                Ok(())
            }
            Stmt::Return(maybe) => {
                self.ret_slot = match maybe {
                    Some(e) => Some(self.eval(e, scope)?),
                    None => None,
                };
                Err(Abort::Flow(Flow::Return))
            }
            Stmt::Print { parts, newline } => {
                for part in parts {
                    let v = self.eval(part, scope)?;
                    let text = self.format_value(&v)?;
                    self.write_out(&text);
                }
                if *newline {
                    self.write_out("\n");
                }
                Ok(())
            }
            Stmt::Input { prompt, var_name, line } => {
                if let Some(pe) = prompt {
                    let v = self.eval(pe, scope)?;
                    let text = self.format_value(&v)?;
                    self.write_out(&text);
                }
                let raw = self.read_line();
                let mut parsed = parse_input_value(&raw);
                if let Some(existing) = Scope::get(scope, var_name) {
                    parsed = match &existing {
                        Value::Str(_) => Value::str(raw.clone()),
                        Value::Integer(_) => match &parsed {
                            Value::Integer(_) => parsed.clone(),
                            Value::Float(_) => match Value::safe_int_from_float(parsed.as_float().trunc()) {
                                Some(i) => Value::Integer(i),
                                None => return Err(self.throw(
                                    format!("'{}' is not a valid INTEGER for '{}'", raw, var_name),
                                    *line,
                                )),
                            },
                            _ => return Err(self.throw(
                                format!("'{}' is not a valid INTEGER for '{}'", raw, var_name),
                                *line,
                            )),
                        },
                        Value::Float(_) => match &parsed {
                            Value::Integer(i) => Value::Float(*i as f64),
                            Value::Float(_) => parsed.clone(),
                            _ => return Err(self.throw(
                                format!("'{}' is not a valid FLOAT for '{}'", raw, var_name),
                                *line,
                            )),
                        },
                        Value::Bool(_) => match raw.trim().to_ascii_lowercase().as_str() {
                            "true" => Value::Bool(true),
                            "false" => Value::Bool(false),
                            _ => return Err(self.throw(
                                format!("'{}' is not a valid BOOL for '{}' (TRUE or FALSE)", raw, var_name),
                                *line,
                            )),
                        },
                        _ => parsed.clone(),
                    };
                }
                if !Scope::set_existing(scope, var_name, parsed.clone()) {
                    scope.borrow_mut().vars.insert(var_name.clone(), parsed);
                }
                Ok(())
            }
            Stmt::Cls => {
                self.write_out(console::CLEAR);
                Ok(())
            }
            Stmt::Locate { row, col, line } => {
                let row = self.eval(row, scope)?;
                let col = self.eval(col, scope)?;
                if !row.is_number() || !col.is_number() {
                    return Err(self.throw("LOCATE requires numeric row and column", *line));
                }
                let rf = row.as_float().max(1.0).min(1_000_000.0).floor();
                let cf = col.as_float().max(1.0).min(1_000_000.0).floor();
                self.write_out(&format!("\x1b[{};{}H", rf as u32, cf as u32));
                Ok(())
            }
            Stmt::Color { fg, bg, reset } => self.exec_color(fg.as_deref(), bg.as_deref(), *reset, scope),
            Stmt::Try { body, catch_var, catch_body } => match self.exec_stmts(body, scope) {
                Err(Abort::Err(e)) => {
                    let err_scope = Scope::new(Some(scope.clone()));
                    let dict = Rc::new(RefCell::new(DictVal::default()));
                    dict.borrow_mut().put("message".into(), Value::str(e.msg.clone()));
                    dict.borrow_mut().put("category".into(), Value::str("runtime"));
                    dict.borrow_mut().put("line".into(), Value::Integer(e.line as i64));
                    err_scope.borrow_mut().vars.insert(catch_var.clone(), Value::Dict(dict));
                    self.exec_stmts(catch_body, &err_scope)
                }
                Err(e) => Err(e),
                Ok(()) => Ok(()),
            },
            Stmt::Include(_) => Ok(()),
            Stmt::Shell { cmd, line } => {
                let v = self.eval(cmd, scope)?;
                let cmd_text = match &v {
                    Value::Str(s) => s.to_string(),
                    _ => return Err(self.throw("SHELL requires a command STRING", *line)),
                };
                crate::builtins::shell_exec(self, &cmd_text, *line)?;
                Ok(())
            }
            Stmt::Window { title } => {
                if crate::gui::windowed() {
                    if self.form.is_none() {
                        self.form = Some(crate::gui::Form::new());
                    }
                    if let Some(f) = &mut self.form {
                        f.title = title.clone();
                    }
                } else {
                    self.write_out(&format!("\n=== {} ===\n", title));
                }
                Ok(())
            }
            Stmt::GuiBlock(item) => self.exec_gui_item(item, scope),
            Stmt::ExprStmt(e) => {
                self.eval(e, scope)?;
                Ok(())
            }
        }
    }

    fn exec_gui_item(&mut self, item: &GuiItem, scope: &ScopeRef) -> R<()> {
        if crate::gui::windowed() && self.form.is_none() {
            self.form = Some(crate::gui::Form::new());
        }
        match item {
            GuiItem::Vertical(children) | GuiItem::Horizontal(children) => {
                self.pre_register_controls(children, scope)?;
                if crate::gui::windowed() {
                    let mut group: usize = 0;
                    if let GuiItem::Horizontal(_) = item {
                        if let Some(f) = &mut self.form {
                            group = f.group_counter;
                            f.group_counter += 1;
                        }
                    }
                    let saved_group = self.gui_group;
                    self.gui_group = group;
                    self.gui_depth += 1;
                    let r = self.exec_stmts(children, scope);
                    self.gui_depth -= 1;
                    self.gui_group = saved_group;
                    r?;
                    if self.gui_depth == 0 {
                        if let Some(f) = self.form.take() {
                            crate::gui::run_form(self, &f);
                        }
                    }
                } else {
                    self.exec_stmts(children, scope)?;
                }
                Ok(())
            }
            GuiItem::Label(e) => {
                if crate::gui::windowed() {
                    let v = self.eval(e, scope)?;
                    let text = self.format_value(&v)?;
                    if let Some(f) = &mut self.form {
                        f.entries.push(crate::gui::Entry {
                            kind: crate::gui::EntryKind::Label,
                            ctrl: None,
                            text,
                            handler: None,
                            group: self.gui_group,
                        });
                    }
                    return Ok(());
                }
                if let ExprNode::Ident(name) = &e.node {
                    if let Some(v) = Scope::get(scope, name) {
                        if let Value::Control(c) = &v {
                            let text = c.borrow().text.clone();
                            self.write_out(&text);
                            self.write_out("\n");
                            return Ok(());
                        }
                    }
                }
                let v = self.eval(e, scope)?;
                let text = self.format_value(&v)?;
                self.write_out(&text);
                self.write_out("\n");
                Ok(())
            }
            GuiItem::Control(cd) => self.gui_control(cd, scope),
            GuiItem::Button { text, handler } => {
                if crate::gui::windowed() {
                    let v = self.eval(text, scope)?;
                    let label = self.format_value(&v)?;
                    if let Some(f) = &mut self.form {
                        f.entries.push(crate::gui::Entry {
                            kind: crate::gui::EntryKind::Button,
                            ctrl: None,
                            text: label,
                            handler: Some(handler.clone()),
                            group: self.gui_group,
                        });
                    }
                    return Ok(());
                }
                let v = self.eval(text, scope)?;
                let label = self.format_value(&v)?;
                self.write_out(&format!("[{}] press ENTER: ", label));
                let _ = self.read_line();
                let f = match self.funcs.get(handler) {
                    Some(f) => f.clone(),
                    None => return Err(self.throw(format!("unknown handler SUB '{}'", handler), 0)),
                };
                self.call_func(&f, &[], None, scope)?;
                let names: Vec<String> = self.globals.borrow().vars.keys().cloned().collect();
                for name in names {
                    if let Some(Value::Control(c)) = Scope::get(&self.globals, &name) {
                        let text = {
                            let cb = c.borrow();
                            if matches!(cb.kind, ControlKind::Label | ControlKind::Statusbar) && !cb.text.is_empty() {
                                Some(cb.text.clone())
                            } else {
                                None
                            }
                        };
                        if let Some(t) = text {
                            self.write_out(&t);
                            self.write_out("\n");
                        }
                    }
                }
                Ok(())
            }
        }
    }

    fn color_ref(&mut self, v: &Value, line: u32) -> R<u32> {
        match v {
            Value::Integer(n) => {
                if *n < 0 {
                    return Err(self.throw("colour must be 0-15 or an RRGGBB integer", line));
                }
                if *n <= 15 {
                    return Ok(console::rgb(*n as u8));
                }
                let r = ((n >> 16) & 0xFF) as u32;
                let g = ((n >> 8) & 0xFF) as u32;
                let b = (n & 0xFF) as u32;
                Ok(r | (g << 8) | (b << 16))
            }
            _ => Err(self.throw("colour must be 0-15 or an RRGGBB integer", line)),
        }
    }

    fn exec_color(&mut self, fg_e: Option<&Expr>, bg_e: Option<&Expr>, reset: bool, scope: &ScopeRef) -> R<()> {
        if reset {
            self.color_fg = None;
            self.color_bg = None;
            self.write_out(console::RESET);
            return Ok(());
        }
        if let Some(fe) = fg_e {
            let n = self.color_number(fe, scope)?;
            self.color_fg = Some(n);
            self.write_out(&console::fg_sequence(n));
        }
        if let Some(be) = bg_e {
            let n = self.color_number(be, scope)?;
            self.color_bg = Some(n);
            self.write_out(&console::bg_sequence(n));
        }
        Ok(())
    }

    fn color_number(&mut self, e: &Expr, scope: &ScopeRef) -> R<u8> {
        if let ExprNode::Ident(name) = &e.node {
            if let Some(n) = console::lookup_color(name) {
                return Ok(n);
            }
        }
        let v = self.eval(e, scope)?;
        match v {
            Value::Integer(i) => {
                if !(0..=15).contains(&i) {
                    return Err(self.throw("colour must be a name or 0-15", 0));
                }
                Ok(i as u8)
            }
            _ => Err(self.throw("colour must be a name or 0-15", 0)),
        }
    }

    fn pre_register_controls(&mut self, stmts: &[Stmt], scope: &ScopeRef) -> R<()> {
        for s in stmts {
            match s {
                Stmt::GuiBlock(GuiItem::Vertical(c)) | Stmt::GuiBlock(GuiItem::Horizontal(c)) => {
                    self.pre_register_controls(c, scope)?;
                }
                Stmt::GuiBlock(GuiItem::Control(cd)) => {
                    let ctrl = Rc::new(RefCell::new(Control::new(control_kind_of(cd.kind), &cd.name)));
                    if !Scope::set_existing(scope, &cd.name, Value::Control(ctrl.clone())) {
                        scope.borrow_mut().vars.insert(cd.name.clone(), Value::Control(ctrl));
                    }
                }
                _ => {}
            }
        }
        Ok(())
    }

    fn gui_control(&mut self, cd: &ControlDecl, scope: &ScopeRef) -> R<()> {
        let ctrl = Rc::new(RefCell::new(Control::new(control_kind_of(cd.kind), &cd.name)));
        if !Scope::set_existing(scope, &cd.name, Value::Control(ctrl.clone())) {
            scope.borrow_mut().vars.insert(cd.name.clone(), Value::Control(ctrl.clone()));
        }

        if crate::gui::windowed() {
            let mut prompt = cd.name.clone();
            if let Some(pe) = &cd.arg {
                let pv = self.eval(pe, scope)?;
                prompt = self.format_value(&pv)?;
            }
            ctrl.borrow_mut().prompt = prompt.clone();
            use crate::gui::EntryKind;
            let group = self.gui_group;
            let simple = move |kind: EntryKind, ctrl: Rc<RefCell<Control>>| crate::gui::Entry {
                kind,
                ctrl: Some(ctrl),
                text: String::new(),
                handler: None,
                group,
            };
            let form = self.form.as_mut().unwrap();
            match cd.kind {
                GuiControlKind::Label => form.entries.push(simple(EntryKind::Label, ctrl)),
                GuiControlKind::Statusbar => form.entries.push(simple(EntryKind::Statusbar, ctrl)),
                GuiControlKind::Textbox | GuiControlKind::Numberbox | GuiControlKind::Textarea => {
                    form.entries.push(crate::gui::Entry {
                        kind: EntryKind::Prompt,
                        ctrl: None,
                        text: prompt,
                        handler: None,
                        group: self.gui_group,
                    });
                    let ek = match cd.kind {
                        GuiControlKind::Textbox => EntryKind::Textbox,
                        GuiControlKind::Numberbox => EntryKind::Numberbox,
                        _ => EntryKind::Textarea,
                    };
                    form.entries.push(simple(ek, ctrl));
                }
                GuiControlKind::Checkbox => form.entries.push(crate::gui::Entry {
                    kind: EntryKind::Checkbox,
                    ctrl: Some(ctrl),
                    text: prompt,
                    handler: None,
                    group: self.gui_group,
                }),
                GuiControlKind::Dropdown | GuiControlKind::Radiobutton => form.entries.push(simple(EntryKind::Dropdown, ctrl)),
                GuiControlKind::Listbox => form.entries.push(simple(EntryKind::Listbox, ctrl)),
                GuiControlKind::Table => form.entries.push(simple(EntryKind::Table, ctrl)),
                GuiControlKind::Progress | GuiControlKind::Slider => {
                    if let Some(de) = &cd.arg {
                        let dv = self.eval(de, scope)?;
                        if dv.is_number() {
                            ctrl.borrow_mut().number = dv.as_float();
                        }
                    }
                    let ek = if cd.kind == GuiControlKind::Progress { EntryKind::Progress } else { EntryKind::Slider };
                    let form = self.form.as_mut().unwrap();
                    form.entries.push(simple(ek, ctrl));
                }
            }
            return Ok(());
        }

        // console form runtime (headless / tests)
        match cd.kind {
            GuiControlKind::Label | GuiControlKind::Statusbar => {}
            GuiControlKind::Textbox | GuiControlKind::Numberbox => {
                let mut prompt = cd.name.clone();
                if let Some(pe) = &cd.arg {
                    let pv = self.eval(pe, scope)?;
                    prompt = self.format_value(&pv)?;
                }
                ctrl.borrow_mut().prompt = prompt.clone();
                let mut input = String::new();
                loop {
                    self.write_out(&format!("{}: ", prompt));
                    input = self.read_line();
                    if cd.kind != GuiControlKind::Numberbox || input.is_empty() {
                        break;
                    }
                    match input.parse::<f64>() {
                        Ok(f) => {
                            ctrl.borrow_mut().number = f;
                            break;
                        }
                        Err(_) => self.write_out(&format!("  '{}' is not a number, please try again.\n", input)),
                    }
                }
                let mut cb = ctrl.borrow_mut();
                cb.text = input.clone();
                cb.buf = input;
            }
            GuiControlKind::Checkbox => {
                let mut prompt = cd.name.clone();
                if let Some(pe) = &cd.arg {
                    let pv = self.eval(pe, scope)?;
                    prompt = self.format_value(&pv)?;
                }
                ctrl.borrow_mut().prompt = prompt.clone();
                self.write_out(&format!("{} (y/n): ", prompt));
                let input = self.read_line();
                ctrl.borrow_mut().checked = matches!(input.trim().to_ascii_lowercase().as_str(), "y" | "yes" | "true");
            }
            GuiControlKind::Dropdown | GuiControlKind::Listbox | GuiControlKind::Radiobutton => {
                let items_e = match &cd.arg {
                    Some(e) => e,
                    None => return Err(self.throw(format!("GUI.{} needs a list of items", cd_name(cd.kind)), cd.line)),
                };
                let lv = self.eval(items_e, scope)?;
                let list = match &lv {
                    Value::List(l) => l.clone(),
                    _ => return Err(self.throw("GUI list of items must be a LIST", cd.line)),
                };
                ctrl.borrow_mut().items = Some(list.clone());
                let items = list.borrow().clone();
                if items.is_empty() {
                    return Ok(());
                }
                for (i, item) in items.iter().enumerate() {
                    let text = self.format_value(item)?;
                    self.write_out(&format!("  {}. {}\n", i + 1, text));
                }
                self.write_out(&format!("{} (1-{}): ", cd.name, items.len()));
                let input = self.read_line();
                let mut idx: usize = input.parse::<usize>().unwrap_or(0);
                if input.is_empty() {
                    idx = 1;
                }
                if idx < 1 || idx > items.len() {
                    return Err(self.throw("selection out of range", cd.line));
                }
                let text = self.format_value(&items[idx - 1])?;
                let mut cb = ctrl.borrow_mut();
                cb.text = text.clone();
                cb.buf = text;
                cb.select = (idx - 1) as i64;
            }
            GuiControlKind::Table => {
                let data_e = match &cd.arg {
                    Some(e) => e,
                    None => return Err(self.throw("GUI.TABLE needs a LIST of rows", cd.line)),
                };
                let dv = self.eval(data_e, scope)?;
                let list = match &dv {
                    Value::List(l) => l.clone(),
                    _ => return Err(self.throw("GUI.TABLE data must be a LIST", cd.line)),
                };
                ctrl.borrow_mut().items = Some(list.clone());
                let items = list.borrow().clone();
                for row in &items {
                    let text = self.format_value(row)?;
                    self.write_out(&text);
                    self.write_out("\n");
                }
            }
            GuiControlKind::Textarea => {
                let mut prompt = cd.name.clone();
                if let Some(pe) = &cd.arg {
                    let pv = self.eval(pe, scope)?;
                    prompt = self.format_value(&pv)?;
                }
                ctrl.borrow_mut().prompt = prompt.clone();
                self.write_out(&format!("{} (finish with an empty line):\n", prompt));
                let mut buf = String::new();
                loop {
                    let line = self.read_line();
                    if line.is_empty() {
                        break;
                    }
                    buf.push_str(&line);
                    buf.push('\n');
                }
                let mut cb = ctrl.borrow_mut();
                cb.text = buf.clone();
                cb.buf = buf;
            }
            GuiControlKind::Progress | GuiControlKind::Slider => {
                if let Some(de) = &cd.arg {
                    let dv = self.eval(de, scope)?;
                    if dv.is_number() {
                        ctrl.borrow_mut().number = dv.as_float();
                    }
                }
            }
        }
        Ok(())
    }

    fn exec_decl(&mut self, d: &Decl, scope: &ScopeRef, is_const: bool) -> R<()> {
        let v = match &d.init {
            Some(e) => self.eval(e, scope)?,
            None => self.default_value(d.ty.as_deref(), d.line)?,
        };
        if let Some(ty) = &d.ty {
            self.check_type(ty, &v, d.line)?;
        }
        if is_const {
            scope.borrow_mut().consts.insert(d.name.clone());
        }
        scope.borrow_mut().vars.insert(d.name.clone(), v);
        Ok(())
    }

    pub fn default_value(&mut self, ty: Option<&str>, line: u32) -> R<Value> {
        let t = match ty {
            Some(t) => t,
            None => return Ok(Value::Null),
        };
        Ok(match t {
            "integer" => Value::Integer(0),
            "float" => Value::Float(0.0),
            "string" => Value::str(""),
            "bool" => Value::Bool(false),
            "list" => Value::List(Rc::new(RefCell::new(Vec::new()))),
            "dict" => Value::Dict(Rc::new(RefCell::new(DictVal::default()))),
            "date" | "time" => Value::Null,
            _ => return Err(self.throw(format!("unknown type name '{}'", t), line)),
        })
    }

    pub fn check_type(&mut self, ty: &str, v: &Value, line: u32) -> R<()> {
        let ok = match v {
            Value::Integer(_) => ty == "integer",
            Value::Float(_) => ty == "float",
            Value::Str(_) => ty == "string",
            Value::Bool(_) => ty == "bool",
            Value::List(_) => ty == "list",
            Value::Dict(_) => ty == "dict",
            Value::Null => true,
            Value::Instance(_) => ty == "object",
            Value::File(_) | Value::Db(_) | Value::Control(_) => true,
            Value::Date(_) | Value::Time(_) => true,
        };
        if !ok {
            Err(self.throw(format!("type mismatch: expected {}, got {}", ty, v.type_name()), line))
        } else {
            Ok(())
        }
    }

    pub fn truthy(&mut self, v: &Value) -> R<bool> {
        match v {
            Value::Bool(b) => Ok(*b),
            _ => Err(self.throw("condition must be TRUE or FALSE", 0)),
        }
    }

    fn assign_to(&mut self, target: &Expr, value_expr: &Expr, scope: &ScopeRef, line: u32) -> R<()> {
        let v = self.eval(value_expr, scope)?;
        match &target.node {
            ExprNode::Ident(name) => {
                if Scope::is_const(scope, name) {
                    return Err(self.throw(format!("cannot assign to constant '{}'", name), line));
                }
                if Scope::set_existing(scope, name, v.clone()) {
                    return Ok(());
                }
                if let Some(inst) = &self.self_obj {
                    if inst.fields.borrow_mut().put_if_exists(name.clone(), v.clone()) {
                        return Ok(());
                    }
                }
                scope.borrow_mut().vars.insert(name.clone(), v);
                Ok(())
            }
            ExprNode::Member { obj, name } => {
                let obj_v = match &obj.node {
                    ExprNode::Ident(base) => {
                        if let Some(ov) = Scope::get(scope, base) {
                            Some(ov)
                        } else if let Some(inst) = &self.self_obj {
                            inst.fields.borrow().get(base).cloned()
                        } else {
                            None
                        }
                    }
                    _ => Some(self.eval(obj, scope)?),
                };
                let obj_v = match obj_v {
                    Some(o) => o,
                    None => return Err(self.throw(format!("unknown variable '{}'", ident_name(obj)), line)),
                };
                match &obj_v {
                    Value::Dict(d) => {
                        d.borrow_mut().put(name.clone(), v);
                        Ok(())
                    }
                    Value::Instance(inst) => {
                        inst.fields.borrow_mut().put(name.clone(), v);
                        Ok(())
                    }
                    Value::Control(ctrl) => self.control_set(ctrl, name, v, line),
                    _ => Err(self.throw("can only assign to DICT keys and object fields", line)),
                }
            }
            ExprNode::Index { obj, idx } => {
                let obj_v = self.eval(obj, scope)?;
                let idx_v = self.eval(idx, scope)?;
                match (&obj_v, &idx_v) {
                    (Value::List(l), Value::Integer(i)) => {
                        let mut l_ref = l.borrow_mut();
                        if *i < 0 || (*i as usize) >= l_ref.len() {
                            return Err(self.throw("list index out of range", line));
                        }
                        l_ref[*i as usize] = v;
                        Ok(())
                    }
                    (Value::Dict(d), Value::Str(k)) => {
                        d.borrow_mut().put(k.to_string(), v);
                        Ok(())
                    }
                    (Value::List(_), _) => Err(self.throw("list index must be an INTEGER", line)),
                    (Value::Dict(_), _) => Err(self.throw("dictionary keys must be STRINGs", line)),
                    _ => Err(self.throw("cannot index this value", line)),
                }
            }
            ExprNode::Call { callee, args } => {
                if let ExprNode::Ident(name) = &callee.node {
                    if name == "env" {
                        if args.len() != 1 {
                            return Err(self.throw("ENV(name) takes one argument", line));
                        }
                        let key = self.eval(&args[0].value, scope)?;
                        let key = match key {
                            Value::Str(s) => s.to_string(),
                            _ => return Err(self.throw("environment variable names must be STRINGs", line)),
                        };
                        let strval = self.format_value(&v)?;
                        self.env_set(&key, &strval);
                        return Ok(());
                    }
                }
                Err(self.throw("invalid assignment target", line))
            }
            _ => Err(self.throw("invalid assignment target", line)),
        }
    }

    fn control_set(&mut self, ctrl: &ControlRef, name: &str, v: Value, line: u32) -> R<()> {
        let lowered = name.to_ascii_lowercase();
        match lowered.as_str() {
            "text" => {
                let text = self.format_value(&v)?;
                let mut c = ctrl.borrow_mut();
                c.text = text.clone();
                c.buf = text;
                Ok(())
            }
            "textcolor" => {
                ctrl.borrow_mut().fg_color = Some(self.color_ref(&v, line)?);
                Ok(())
            }
            "bgcolor" => {
                ctrl.borrow_mut().bg_color = Some(self.color_ref(&v, line)?);
                Ok(())
            }
            "select" => match v {
                Value::Integer(i) => {
                    let items_snapshot = {
                        let c = ctrl.borrow();
                        c.items.as_ref().map(|l| l.borrow().clone())
                    };
                    if let Some(items) = items_snapshot {
                        if i >= 0 && (i as usize) < items.len() {
                            let text = self.format_value(&items[i as usize])?;
                            let mut c = ctrl.borrow_mut();
                            c.select = i;
                            c.text = text;
                        }
                    }
                    Ok(())
                }
                _ => Err(self.throw("control SELECT must be an index", line)),
            },
            "value" => {
                if !v.is_number() {
                    return Err(self.throw("control VALUE must be a number", line));
                }
                let mut c = ctrl.borrow_mut();
                c.number = v.as_float();
                if !matches!(c.kind, ControlKind::Progress | ControlKind::Slider) {
                    let text = format!("{}", c.number);
                    c.text = text.clone();
                    c.buf = text;
                }
                Ok(())
            }
            "checked" => match v {
                Value::Bool(b) => {
                    ctrl.borrow_mut().checked = b;
                    Ok(())
                }
                _ => Err(self.throw("control CHECKED must be TRUE or FALSE", line)),
            },
            _ => Err(self.throw(format!("cannot set member '{}' on a GUI control", lowered), line)),
        }
    }

    pub fn env_get(&mut self, key: &str) -> Value {
        if let Some(v) = self.env_overlay.get(key) {
            if v.is_empty() {
                return Value::Null;
            }
            return Value::str(v.clone());
        }
        match std::env::var(key) {
            Ok(v) => Value::str(v),
            Err(_) => Value::Null,
        }
    }

    pub fn env_set(&mut self, key: &str, val: &str) {
        self.env_overlay.insert(key.to_string(), val.to_string());
    }

    pub fn env_unset(&mut self, key: &str) -> bool {
        let existed = self.env_overlay.remove(key).is_some();
        if std::env::var(key).is_ok() {
            self.env_overlay.insert(key.to_string(), String::new());
            return true;
        }
        existed
    }

    pub fn next_random(&mut self) -> u64 {
        let mut x = self.prng;
        x ^= x >> 12;
        x ^= x << 25;
        x ^= x >> 27;
        self.prng = x;
        x.wrapping_mul(0x2545F4914F6CDD1D)
    }
}

fn ident_name(e: &Expr) -> String {
    match &e.node {
        ExprNode::Ident(n) => n.clone(),
        _ => "expression".into(),
    }
}

pub fn control_kind_of(k: GuiControlKind) -> ControlKind {
    match k {
        GuiControlKind::Label => ControlKind::Label,
        GuiControlKind::Textbox => ControlKind::Textbox,
        GuiControlKind::Numberbox => ControlKind::Numberbox,
        GuiControlKind::Textarea => ControlKind::Textarea,
        GuiControlKind::Checkbox => ControlKind::Checkbox,
        GuiControlKind::Radiobutton => ControlKind::Radiobutton,
        GuiControlKind::Dropdown => ControlKind::Dropdown,
        GuiControlKind::Listbox => ControlKind::Listbox,
        GuiControlKind::Table => ControlKind::Table,
        GuiControlKind::Progress => ControlKind::Progress,
        GuiControlKind::Slider => ControlKind::Slider,
        GuiControlKind::Statusbar => ControlKind::Statusbar,
    }
}

fn cd_name(k: GuiControlKind) -> &'static str {
    match k {
        GuiControlKind::Label => "LABEL",
        GuiControlKind::Textbox => "TEXTBOX",
        GuiControlKind::Numberbox => "NUMBERBOX",
        GuiControlKind::Textarea => "TEXTAREA",
        GuiControlKind::Checkbox => "CHECKBOX",
        GuiControlKind::Radiobutton => "RADIOBUTTON",
        GuiControlKind::Dropdown => "DROPDOWN",
        GuiControlKind::Listbox => "LISTBOX",
        GuiControlKind::Table => "TABLE",
        GuiControlKind::Progress => "PROGRESS",
        GuiControlKind::Slider => "SLIDER",
        GuiControlKind::Statusbar => "STATUSBAR",
    }
}

pub fn add_values(a: &Value, b: &Value) -> Value {
    if let (Value::Integer(x), Value::Integer(y)) = (a, b) {
        return Value::Integer(x.wrapping_add(*y));
    }
    Value::Float(a.as_float() + b.as_float())
}

pub fn value_in_range(subject: &Value, lo: &Value, hi: &Value) -> bool {
    if !subject.is_number() || !lo.is_number() || !hi.is_number() {
        if let (Value::Str(s), Value::Str(l), Value::Str(h)) = (subject, lo, hi) {
            return s.as_str() >= l.as_str() && s.as_str() <= h.as_str();
        }
        return false;
    }
    subject.as_float() >= lo.as_float() && subject.as_float() <= hi.as_float()
}

pub fn value_less_than(a: &Value, b: &Value) -> std::cmp::Ordering {
    if let (Value::Str(x), Value::Str(y)) = (a, b) {
        return x.cmp(y);
    }
    if a.is_number() && b.is_number() {
        return a.as_float().partial_cmp(&b.as_float()).unwrap_or(std::cmp::Ordering::Equal);
    }
    std::cmp::Ordering::Equal
}

fn parse_input_value(raw: &str) -> Value {
    if raw.is_empty() {
        return Value::str("");
    }
    if let Ok(i) = raw.parse::<i64>() {
        return Value::Integer(i);
    }
    if let Ok(f) = raw.parse::<f64>() {
        return Value::Float(f);
    }
    Value::str(raw.to_string())
}

pub fn is_conversion_name(name: &str) -> bool {
    matches!(name, "int" | "float" | "str" | "val" | "bool" | "type")
}

pub fn namespaces_has(name: &str) -> bool {
    matches!(
        name,
        "string" | "math" | "date" | "time" | "rand" | "timer" | "env" | "file" | "json" | "csv"
            | "shell" | "url" | "http" | "database" | "gui" | "console" | "dir"
    )
}
