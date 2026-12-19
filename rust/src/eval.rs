//! Expression evaluation, method calls, type conversions (second impl block
//! of Interp).
use crate::errors::*;
use crate::interp::{namespaces_has, is_conversion_name, add_values, value_less_than, Scope, ScopeRef, Interp};
use crate::value::*;
use std::cell::RefCell;
use std::collections::HashMap;
use std::rc::Rc;

impl Interp {
    pub fn eval(&mut self, e: &Expr, scope: &ScopeRef) -> R<Value> {
        match &e.node {
            ExprNode::IntLit(i) => Ok(Value::Integer(*i)),
            ExprNode::FloatLit(f) => Ok(Value::Float(*f)),
            ExprNode::StrLit(s) => Ok(Value::str(s.clone())),
            ExprNode::BoolLit(b) => Ok(Value::Bool(*b)),
            ExprNode::Null => Ok(Value::Null),
            ExprNode::Interp(parts) => {
                let mut out = String::new();
                for part in parts {
                    match part {
                        InterpPart::Text(t) => out.push_str(t),
                        InterpPart::Expr(sub) => {
                            let v = self.eval(sub, scope)?;
                            out.push_str(&self.format_value(&v)?);
                        }
                    }
                }
                Ok(Value::str(out))
            }
            ExprNode::Ident(name) => {
                if let Some(v) = Scope::get(scope, name) {
                    return Ok(v);
                }
                if let Some(inst) = &self.self_obj {
                    if let Some(v) = inst.fields.borrow().get(name) {
                        return Ok(v.clone());
                    }
                }
                if let Some(n) = crate::console::lookup_color(name) {
                    return Ok(Value::Integer(n as i64));
                }
                if name == "pi" {
                    return Ok(Value::Float(std::f64::consts::PI));
                }
                if name == "e" {
                    return Ok(Value::Float(std::f64::consts::E));
                }
                Err(self.throw(format!("unknown variable '{}'", name), e.line))
            }
            ExprNode::ListLit(items) => {
                let mut list = Vec::new();
                for item in items {
                    list.push(self.eval(item, scope)?);
                }
                Ok(Value::List(Rc::new(RefCell::new(list))))
            }
            ExprNode::Binary { op, lhs, rhs } => {
                if *op == BinOp::And {
                    let l = self.eval(lhs, scope)?;
                    if !self.truthy(&l)? {
                        return Ok(Value::Bool(false));
                    }
                    let r = self.eval(rhs, scope)?;
                    return Ok(Value::Bool(self.truthy(&r)?));
                }
                if *op == BinOp::Or {
                    let l = self.eval(lhs, scope)?;
                    if self.truthy(&l)? {
                        return Ok(Value::Bool(true));
                    }
                    let r = self.eval(rhs, scope)?;
                    return Ok(Value::Bool(self.truthy(&r)?));
                }
                let l = self.eval(lhs, scope)?;
                let r = self.eval(rhs, scope)?;
                self.binop(*op, l, r, e.line)
            }
            ExprNode::Unary { op, operand } => {
                let v = self.eval(operand, scope)?;
                match op {
                    UnOp::Neg => match v {
                        Value::Integer(i) => {
                            if i == i64::MIN {
                                Err(self.throw("integer overflow", e.line))
                            } else {
                                Ok(Value::Integer(-i))
                            }
                        }
                        Value::Float(f) => Ok(Value::Float(-f)),
                        _ => Err(self.throw("unary '-' requires a number", e.line)),
                    },
                    UnOp::Not => {
                        let b = self.truthy(&v)?;
                        Ok(Value::Bool(!b))
                    }
                }
            }
            ExprNode::Call { callee, args } => self.dispatch_call(callee, args, scope, e.line),
            ExprNode::Index { obj, idx } => {
                let obj_v = self.eval(obj, scope)?;
                let idx_v = self.eval(idx, scope)?;
                match (&obj_v, &idx_v) {
                    (Value::List(l), Value::Integer(i)) => {
                        let l_ref = l.borrow();
                        if *i < 0 || (*i as usize) >= l_ref.len() {
                            Err(self.throw("list index out of range", e.line))
                        } else {
                            Ok(l_ref[*i as usize].clone())
                        }
                    }
                    (Value::Dict(d), Value::Str(k)) => {
                        Ok(d.borrow().get(k).cloned().unwrap_or(Value::Null))
                    }
                    (Value::Str(s), Value::Integer(i)) => {
                        let bytes = s.as_bytes();
                        if *i < 0 || (*i as usize) >= bytes.len() {
                            Err(self.throw("string index out of range", e.line))
                        } else {
                            Ok(Value::str((bytes[*i as usize] as char).to_string()))
                        }
                    }
                    (Value::List(_), _) => Err(self.throw("list index must be an INTEGER", e.line)),
                    (Value::Dict(_), _) => Err(self.throw("dictionary keys must be STRINGs", e.line)),
                    (Value::Str(_), _) => Err(self.throw("string index must be an INTEGER", e.line)),
                    _ => Err(self.throw("cannot index this value", e.line)),
                }
            }
            ExprNode::Member { obj, name } => self.member_get(obj, name, scope, e.line),
            ExprNode::New { class, args } => self.instantiate(class, args, scope, e.line),
            ExprNode::ParseExpr { value, ty } => {
                let v = self.eval(value, scope)?;
                self.parse_as(&v, ty, e.line)
            }
        }
    }

    fn member_get(&mut self, obj_e: &Expr, name: &str, scope: &ScopeRef, line: u32) -> R<Value> {
        if let ExprNode::Ident(base) = &obj_e.node {
            if Scope::get(scope, base).is_none() && namespaces_has(base) {
                return self.namespace_const(base, name, line);
            }
        }
        let obj = self.eval(obj_e, scope)?;
        match &obj {
            Value::Dict(d) => {
                if let Some(v) = d.borrow().get(name) {
                    return Ok(v.clone());
                }
                if name == "length" {
                    return Ok(Value::Integer(d.borrow().len() as i64));
                }
                Err(self.throw(format!("no key '{}' in dictionary", name), line))
            }
            Value::List(l) => {
                if name == "length" {
                    return Ok(Value::Integer(l.borrow().len() as i64));
                }
                Err(self.throw(format!("unknown list member '{}'", name), line))
            }
            Value::Str(s) => {
                if name == "length" {
                    return Ok(Value::Integer(s.len() as i64));
                }
                Err(self.throw(format!("unknown string member '{}'", name), line))
            }
            Value::Instance(inst) => {
                if let Some(v) = inst.fields.borrow().get(name) {
                    return Ok(v.clone());
                }
                Err(self.throw(format!("no field '{}' in class {}", name, inst.class.name), line))
            }
            Value::Control(ctrl) => {
                let lowered = name.to_ascii_lowercase();
                let c = ctrl.borrow();
                match lowered.as_str() {
                    "text" => Ok(Value::str(c.text.clone())),
                    "value" => {
                        let number = if matches!(c.kind, ControlKind::Progress | ControlKind::Slider) {
                            c.number
                        } else if c.text.is_empty() {
                            0.0
                        } else {
                            c.text.trim().parse::<f64>().unwrap_or(0.0)
                        };
                        if number.floor() == number && number.abs() < 9.007199254740992e15 {
                            Ok(Value::Integer(number as i64))
                        } else {
                            Ok(Value::Float(number))
                        }
                    }
                    "checked" => Ok(Value::Bool(c.checked)),
                    "select" => Ok(Value::Integer(c.select)),
                    "items" => {
                        let mut l = Vec::new();
                        if let Some(items) = &c.items {
                            l.extend(items.borrow().iter().cloned());
                        }
                        Ok(Value::List(Rc::new(RefCell::new(l))))
                    }
                    "prompt" => Ok(Value::str(c.prompt.clone())),
                    "name" => Ok(Value::str(c.name.clone())),
                    _ => Err(self.throw(format!("no member '{}' on a GUI control", lowered), line)),
                }
            }
            Value::File(fh) => {
                if name == "eof" {
                    Ok(Value::Bool(fh.borrow().eof))
                } else {
                    Err(self.throw(format!("no member '{}' on a file handle", name), line))
                }
            }
            _ => Err(self.throw("member access requires DICT, LIST, STRING or OBJECT", line)),
        }
    }

    fn namespace_const(&mut self, ns: &str, name: &str, line: u32) -> R<Value> {
        if ns == "math" {
            if name == "pi" {
                return Ok(Value::Float(std::f64::consts::PI));
            }
            if name == "e" {
                return Ok(Value::Float(std::f64::consts::E));
            }
        }
        Err(self.throw(format!("unknown constant {}.{}", ns, name), line))
    }

    fn dispatch_call(&mut self, callee: &Expr, args: &[Arg], scope: &ScopeRef, line: u32) -> R<Value> {
        match &callee.node {
            ExprNode::Ident(name) => {
                if let Some(f) = self.funcs.get(name) {
                    let f = f.clone();
                    return self.call_func(&f, args, None, scope);
                }
                if is_conversion_name(name) {
                    let argv = self.eval_arg_values(args, scope)?;
                    if argv.len() != 1 {
                        return Err(self.throw(
                            format!("{} takes one argument", name.to_ascii_uppercase()),
                            line,
                        ));
                    }
                    return self.convert_value(name, &argv[0], line);
                }
                if name == "env" {
                    let argv = self.eval_arg_values(args, scope)?;
                    if argv.len() != 1 {
                        return Err(self.throw("ENV(name) takes one argument", line));
                    }
                    return match &argv[0] {
                        Value::Str(s) => Ok(self.env_get(s)),
                        _ => Err(self.throw("environment variable names must be STRINGs", line)),
                    };
                }
                if namespaces_has(name) {
                    return Err(self.throw(format!("'{}' is a namespace, not a function", name), line));
                }
                Err(self.throw(format!("unknown function '{}'", name), line))
            }
            ExprNode::Member { obj, name } => {
                if let ExprNode::Ident(base) = &obj.node {
                    let shadowed = Scope::get(scope, base).is_some()
                        || self
                            .self_obj
                            .as_ref()
                            .map(|i| i.fields.borrow().contains(base))
                            .unwrap_or(false);
                    if !shadowed {
                        if let Some(module) = self.modules.get(base) {
                            let module = module.clone();
                            for f in &module.funcs {
                                if f.name == *name {
                                    return self.call_func(f, args, None, scope);
                                }
                            }
                            return Err(self.throw(
                                format!("unknown SUB or FUNCTION '{}' in module {}", name, base),
                                line,
                            ));
                        }
                        if namespaces_has(base) {
                            let argv = self.eval_arg_values(args, scope)?;
                            let full = format!("{}.{}", base, name);
                            return crate::builtins::call(self, &full, &argv, line);
                        }
                    }
                }
                let obj_v = self.eval(obj, scope)?;
                self.call_method(&obj_v, name, args, scope, line)
            }
            _ => Err(self.throw("this expression cannot be called", line)),
        }
    }

    pub fn eval_arg_values(&mut self, args: &[Arg], scope: &ScopeRef) -> R<Vec<Value>> {
        let mut out = Vec::with_capacity(args.len());
        for a in args {
            if a.name.is_some() {
                return Err(self.throw(
                    "named arguments are only supported for SUB, FUNCTION and NEW calls",
                    0,
                ));
            }
            out.push(self.eval(&a.value, scope)?);
        }
        Ok(out)
    }

    pub fn call_method(
        &mut self,
        obj: &Value,
        name: &str,
        args: &[Arg],
        scope: &ScopeRef,
        line: u32,
    ) -> R<Value> {
        match obj {
            Value::List(l) => {
                let argv = self.eval_arg_values(args, scope)?;
                let name_l = name.to_ascii_lowercase();
                match name_l.as_str() {
                    "add" => {
                        if argv.len() != 1 {
                            return Err(self.throw("ADD takes one argument", line));
                        }
                        l.borrow_mut().push(argv[0].clone());
                        Ok(Value::Null)
                    }
                    "insert" => {
                        if argv.len() != 2 || !matches!(argv[0], Value::Integer(_)) {
                            return Err(self.throw("INSERT takes (index, value)", line));
                        }
                        let i = argv[0].as_float() as i64;
                        let mut l_ref = l.borrow_mut();
                        if i < 0 || (i as usize) > l_ref.len() {
                            return Err(self.throw("insert index out of range", line));
                        }
                        l_ref.insert(i as usize, argv[1].clone());
                        Ok(Value::Null)
                    }
                    "remove" => {
                        if argv.len() != 1 {
                            return Err(self.throw("REMOVE takes one argument", line));
                        }
                        let mut l_ref = l.borrow_mut();
                        for (i, item) in l_ref.iter().enumerate() {
                            if item.equals(&argv[0]) {
                                l_ref.remove(i);
                                return Ok(Value::Bool(true));
                            }
                        }
                        Ok(Value::Bool(false))
                    }
                    "removeat" => {
                        if argv.len() != 1 || !matches!(argv[0], Value::Integer(_)) {
                            return Err(self.throw("REMOVEAT takes an index", line));
                        }
                        let i = argv[0].as_float() as i64;
                        let mut l_ref = l.borrow_mut();
                        if i < 0 || (i as usize) >= l_ref.len() {
                            return Err(self.throw("index out of range", line));
                        }
                        Ok(l_ref.remove(i as usize))
                    }
                    "indexof" => {
                        if argv.len() != 1 {
                            return Err(self.throw("INDEXOF takes one argument", line));
                        }
                        let l_ref = l.borrow();
                        for (i, item) in l_ref.iter().enumerate() {
                            if item.equals(&argv[0]) {
                                return Ok(Value::Integer(i as i64));
                            }
                        }
                        Ok(Value::Integer(-1))
                    }
                    "contains" => {
                        if argv.len() != 1 {
                            return Err(self.throw("CONTAINS takes one argument", line));
                        }
                        let l_ref = l.borrow();
                        Ok(Value::Bool(l_ref.iter().any(|item| item.equals(&argv[0]))))
                    }
                    "clear" => {
                        l.borrow_mut().clear();
                        Ok(Value::Null)
                    }
                    "sort" => {
                        l.borrow_mut().sort_by(value_less_than);
                        Ok(Value::Null)
                    }
                    "reverse" => {
                        l.borrow_mut().reverse();
                        Ok(Value::Null)
                    }
                    "length" => Ok(Value::Integer(l.borrow().len() as i64)),
                    _ => Err(self.throw(format!("unknown list method '{}'", name), line)),
                }
            }
            Value::Dict(d) => {
                let argv = self.eval_arg_values(args, scope)?;
                let name_l = name.to_ascii_lowercase();
                match name_l.as_str() {
                    "add" => {
                        if argv.len() != 2 || !matches!(argv[0], Value::Str(_)) {
                            return Err(self.throw("ADD takes (key, value)", line));
                        }
                        let key = match &argv[0] {
                            Value::Str(s) => s.to_string(),
                            _ => unreachable!(),
                        };
                        let mut d_ref = d.borrow_mut();
                        if d_ref.contains(&key) {
                            return Err(self.throw(format!("key '{}' already exists", key), line));
                        }
                        d_ref.put(key, argv[1].clone());
                        Ok(Value::Null)
                    }
                    "remove" => {
                        if argv.len() != 1 || !matches!(argv[0], Value::Str(_)) {
                            return Err(self.throw("REMOVE takes a key", line));
                        }
                        let key = match &argv[0] {
                            Value::Str(s) => s.to_string(),
                            _ => unreachable!(),
                        };
                        Ok(Value::Bool(d.borrow_mut().remove(&key)))
                    }
                    "contains" => {
                        if argv.len() != 1 || !matches!(argv[0], Value::Str(_)) {
                            return Err(self.throw("CONTAINS takes a key", line));
                        }
                        let key = match &argv[0] {
                            Value::Str(s) => s.to_string(),
                            _ => unreachable!(),
                        };
                        Ok(Value::Bool(d.borrow().contains(&key)))
                    }
                    "keys" => {
                        let l: Vec<Value> =
                            d.borrow().items.iter().map(|(k, _)| Value::str(k.clone())).collect();
                        Ok(Value::List(Rc::new(RefCell::new(l))))
                    }
                    "values" => {
                        let l: Vec<Value> = d.borrow().items.iter().map(|(_, v)| v.clone()).collect();
                        Ok(Value::List(Rc::new(RefCell::new(l))))
                    }
                    "clear" => {
                        d.borrow_mut().items.clear();
                        Ok(Value::Null)
                    }
                    "length" => Ok(Value::Integer(d.borrow().len() as i64)),
                    _ => Err(self.throw(format!("unknown dictionary method '{}'", name), line)),
                }
            }
            Value::Instance(inst) => {
                for m in &inst.class.methods {
                    if m.name == name {
                        return self.call_func(m, args, Some(obj.clone()), scope);
                    }
                }
                Err(self.throw(format!("unknown method '{}' in class {}", name, inst.class.name), line))
            }
            Value::File(fh) => {
                let argv = self.eval_arg_values(args, scope)?;
                let name_l = name.to_ascii_lowercase();
                if !fh.borrow().open {
                    return Err(self.throw("file handle is closed", line));
                }
                match name_l.as_str() {
                    "readline" => {
                        use std::io::Read;
                        let mut fh_ref = fh.borrow_mut();
                        if !fh_ref.read_mode {
                            return Err(self.throw("file not open for reading", line));
                        }
                        let mut buf = Vec::new();
                        let mut byte = [0u8; 1];
                        loop {
                            match fh_ref.file.read(&mut byte) {
                                Ok(0) => {
                                    fh_ref.eof = true;
                                    if buf.is_empty() {
                                        return Ok(Value::Null);
                                    }
                                    break;
                                }
                                Ok(_) => {
                                    if byte[0] == b'\n' {
                                        break;
                                    }
                                    buf.push(byte[0]);
                                }
                                Err(_) => return Err(self.throw("read error", line)),
                            }
                        }
                        while buf.last() == Some(&b'\r') {
                            buf.pop();
                        }
                        use std::io::Seek as _;
                        if let Ok(pos) = fh_ref.file.seek(std::io::SeekFrom::Current(0)) {
                            if let Ok(size) = fh_ref.file.metadata().map(|m| m.len()) {
                                if pos >= size {
                                    fh_ref.eof = true;
                                }
                            }
                        }
                        Ok(Value::str(String::from_utf8_lossy(&buf).to_string()))
                    }
                    "readall" => {
                        use std::io::Read;
                        let mut fh_ref = fh.borrow_mut();
                        if !fh_ref.read_mode {
                            return Err(self.throw("file not open for reading", line));
                        }
                        let mut buf = String::new();
                        match fh_ref.file.read_to_string(&mut buf) {
                            Ok(_) => Ok(Value::str(buf)),
                            Err(_) => Err(self.throw("read error", line)),
                        }
                    }
                    "writeline" | "write" => {
                        if argv.len() != 1 {
                            return Err(self.throw("WRITE takes one argument", line));
                        }
                        let text = self.format_value(&argv[0])?;
                        use std::io::Write;
                        let mut fh_ref = fh.borrow_mut();
                        if fh_ref.file.write_all(text.as_bytes()).is_err() {
                            return Err(self.throw("write error", line));
                        }
                        if name_l == "writeline" && fh_ref.file.write_all(b"\n").is_err() {
                            return Err(self.throw("write error", line));
                        }
                        Ok(Value::Null)
                    }
                    "flush" => {
                        let _ = fh.borrow().file.sync_all();
                        Ok(Value::Null)
                    }
                    "close" => {
                        let mut fh_ref = fh.borrow_mut();
                        fh_ref.file.sync_all().ok();
                        fh_ref.open = false;
                        Ok(Value::Null)
                    }
                    "eof" => Ok(Value::Bool(fh.borrow().eof)),
                    _ => Err(self.throw(format!("unknown file method '{}'", name), line)),
                }
            }
            Value::Db(dh) => crate::db::call_method(self, dh, name, args, scope, line),
            Value::Control(ctrl) => {
                let argv = self.eval_arg_values(args, scope)?;
                let name_l = name.to_ascii_lowercase();
                match name_l.as_str() {
                    "add" => {
                        if argv.len() != 1 {
                            return Err(self.throw("ADD takes one argument", line));
                        }
                        let text = self.format_value(&argv[0])?;
                        let list = {
                            let mut c = ctrl.borrow_mut();
                            c.items.get_or_insert_with(|| Rc::new(RefCell::new(Vec::new()))).clone()
                        };
                        list.borrow_mut().push(Value::str(text));
                        Ok(Value::Null)
                    }
                    "clear" => {
                        let mut c = ctrl.borrow_mut();
                        if let Some(items) = &c.items {
                            items.borrow_mut().clear();
                        }
                        c.text.clear();
                        c.buf.clear();
                        c.choice = 0;
                        c.select = -1;
                        Ok(Value::Null)
                    }
                    "removeat" => {
                        if argv.len() != 1 || !matches!(argv[0], Value::Integer(_)) {
                            return Err(self.throw("REMOVEAT takes an index", line));
                        }
                        let idx = argv[0].as_float() as i64;
                        let mut c = ctrl.borrow_mut();
                        if let Some(items) = &c.items {
                            let mut i_ref = items.borrow_mut();
                            if idx < 0 || (idx as usize) >= i_ref.len() {
                                return Err(self.throw("index out of range", line));
                            }
                            i_ref.remove(idx as usize);
                        }
                        Ok(Value::Null)
                    }
                    _ => Err(self.throw(
                        format!("unknown control method '{}' (ADD, CLEAR, REMOVEAT)", name),
                        line,
                    )),
                }
            }
            _ => Err(self.throw("this value has no methods", line)),
        }
    }

    pub fn call_func(
        &mut self,
        f: &Rc<FuncDef>,
        args: &[Arg],
        inst: Option<Value>,
        caller_scope: &ScopeRef,
    ) -> R<Value> {
        if self.depth > 400 {
            return Err(self.throw("recursion too deep", f.line));
        }
        let scope = Scope::new(Some(self.globals.clone()));

        let mut positional: Vec<Value> = Vec::new();
        let mut named: HashMap<String, Value> = HashMap::new();
        for a in args {
            if let Some(n) = &a.name {
                if named.contains_key(n) {
                    return Err(self.throw("duplicate named argument", f.line));
                }
                named.insert(n.clone(), self.eval(&a.value, caller_scope)?);
            } else {
                positional.push(self.eval(&a.value, caller_scope)?);
            }
        }
        if positional.len() > f.params.len() {
            return Err(self.throw(format!("too many arguments in call to {}", f.name), f.line));
        }

        let mut bound = vec![false; f.params.len()];
        let mut next_pos: usize = 0;
        for (i, p) in f.params.iter().enumerate() {
            let mut v: Option<Value> = None;
            if next_pos < positional.len() {
                v = Some(positional[next_pos].clone());
                next_pos += 1;
                bound[i] = true;
            } else if let Some(nv) = named.get(&p.name) {
                v = Some(nv.clone());
                bound[i] = true;
            } else if let Some(def) = &p.default {
                v = Some(self.eval(def, &scope)?);
                bound[i] = true;
            }
            if let Some(vv) = v {
                if let Some(ty) = &p.ty {
                    self.check_type(ty, &vv, f.line)?;
                }
                scope.borrow_mut().vars.insert(p.name.clone(), vv);
            }
        }
        for (i, p) in f.params.iter().enumerate() {
            if !bound[i] {
                return Err(self.throw(
                    format!("missing argument '{}' in call to {}", p.name, f.name),
                    f.line,
                ));
            }
        }
        for k in named.keys() {
            if !f.params.iter().any(|p| &p.name == k) {
                return Err(self.throw(format!("unknown argument '{}' in call to {}", k, f.name), f.line));
            }
        }

        let saved_obj = self.self_obj.clone();
        if let Some(Value::Instance(i)) = inst {
            self.self_obj = Some(i);
        }
        self.depth += 1;

        self.ret_slot = None;
        let result = self.exec_stmts(&f.body, &scope);
        self.depth -= 1;
        self.self_obj = saved_obj;

        match result {
            Err(Abort::Flow(Flow::Return)) | Ok(()) => {}
            Err(e) => return Err(e),
        }
        if f.is_function {
            return Ok(self.ret_slot.take().unwrap_or(Value::Null));
        }
        Ok(Value::Null)
    }

    fn instantiate(&mut self, class_name: &str, args: &[Arg], scope: &ScopeRef, line: u32) -> R<Value> {
        let class = match self.classes.get(class_name) {
            Some(c) => c.clone(),
            None => return Err(self.throw(format!("unknown class '{}'", class_name), line)),
        };
        let inst = Rc::new(Instance {
            class: class.clone(),
            fields: Rc::new(RefCell::new(DictVal::default())),
        });
        for field in &class.fields {
            let v = match &field.init {
                Some(ie) => self.eval(ie, scope)?,
                None => self.default_value(field.ty.as_deref(), line)?,
            };
            if let Some(ty) = &field.ty {
                self.check_type(ty, &v, line)?;
            }
            inst.fields.borrow_mut().put(field.name.clone(), v);
        }
        for method in &class.methods {
            if method.name == "init" {
                self.call_func(method, args, Some(Value::Instance(inst.clone())), scope)?;
                return Ok(Value::Instance(inst));
            }
        }
        if !args.is_empty() {
            return Err(self.throw(format!("class {} has no Init constructor", class_name), line));
        }
        Ok(Value::Instance(inst))
    }

    // ---------- type conversions ----------

    pub fn convert_value(&mut self, name: &str, v: &Value, line: u32) -> R<Value> {
        match name {
            "int" => match v {
                Value::Integer(_) => Ok(v.clone()),
                Value::Float(f) => match Value::safe_int_from_float(f.trunc()) {
                    Some(i) => Ok(Value::Integer(i)),
                    None => Err(self.throw("value out of range for INTEGER", line)),
                },
                Value::Bool(b) => Ok(Value::Integer(if *b { 1 } else { 0 })),
                Value::Str(s) => {
                    let t = s.trim();
                    if let Ok(i) = t.parse::<i64>() {
                        return Ok(Value::Integer(i));
                    }
                    if let Ok(f) = t.parse::<f64>() {
                        return match Value::safe_int_from_float(f.trunc()) {
                            Some(i) => Ok(Value::Integer(i)),
                            None => Err(self.throw("value out of range for INTEGER", line)),
                        };
                    }
                    Err(self.throw(format!("cannot parse '{}' as INTEGER", s), line))
                }
                _ => Err(self.throw("cannot convert this value to INTEGER", line)),
            },
            "float" => match v {
                Value::Integer(i) => Ok(Value::Float(*i as f64)),
                Value::Float(_) => Ok(v.clone()),
                Value::Bool(b) => Ok(Value::Float(if *b { 1.0 } else { 0.0 })),
                Value::Str(s) => match s.trim().parse::<f64>() {
                    Ok(f) => Ok(Value::Float(f)),
                    Err(_) => Err(self.throw(format!("cannot parse '{}' as FLOAT", s), line)),
                },
                _ => Err(self.throw("cannot convert this value to FLOAT", line)),
            },
            "bool" => match v {
                Value::Bool(_) => Ok(v.clone()),
                Value::Integer(i) => Ok(Value::Bool(*i != 0)),
                Value::Float(f) => Ok(Value::Bool(*f != 0.0)),
                Value::Str(s) => match s.trim().to_ascii_lowercase().as_str() {
                    "true" => Ok(Value::Bool(true)),
                    "false" => Ok(Value::Bool(false)),
                    _ => Err(self.throw(format!("cannot parse '{}' as BOOL", s), line)),
                },
                _ => Err(self.throw("cannot convert this value to BOOL", line)),
            },
            "str" => Ok(Value::str(self.format_value(v)?)),
            "val" => match v {
                Value::Integer(_) | Value::Float(_) => Ok(v.clone()),
                Value::Str(s) => {
                    let t = s.trim();
                    if let Ok(i) = t.parse::<i64>() {
                        return Ok(Value::Integer(i));
                    }
                    if let Ok(f) = t.parse::<f64>() {
                        return Ok(Value::Float(f));
                    }
                    Err(self.throw(format!("cannot parse '{}' as a number", s), line))
                }
                _ => Err(self.throw("VAL requires a STRING or number", line)),
            },
            _ => Ok(Value::str(v.type_name())),
        }
    }

    pub fn parse_as(&mut self, v: &Value, ty: &str, line: u32) -> R<Value> {
        let ty_l = ty.to_ascii_lowercase();
        match ty_l.as_str() {
            "integer" => self.convert_value("int", v, line),
            "float" => self.convert_value("float", v, line),
            "bool" => self.convert_value("bool", v, line),
            "string" => Ok(Value::str(self.format_value(v)?)),
            "json" => {
                let s = match v {
                    Value::Str(s) => s.to_string(),
                    _ => return Err(self.throw("PARSE AS JSON requires a STRING", line)),
                };
                crate::jsonv::parse(self, &s, line)
            }
            "csv" => {
                let s = match v {
                    Value::Str(s) => s.to_string(),
                    _ => return Err(self.throw("PARSE AS CSV requires a STRING", line)),
                };
                crate::builtins::parse_csv_text(self, &s, line)
            }
            _ => Err(self.throw(format!("cannot PARSE AS {}", ty), line)),
        }
    }

    fn binop(&mut self, op: BinOp, a: Value, b: Value, line: u32) -> R<Value> {
        match op {
            BinOp::Add => {
                if matches!(a, Value::Str(_)) || matches!(b, Value::Str(_)) {
                    let sa = self.format_value(&a)?;
                    let sb = self.format_value(&b)?;
                    return Ok(Value::str(format!("{}{}", sa, sb)));
                }
                if let (Value::List(x), Value::List(y)) = (&a, &b) {
                    let mut l = x.borrow().clone();
                    l.extend(y.borrow().iter().cloned());
                    return Ok(Value::List(Rc::new(RefCell::new(l))));
                }
                Ok(add_values(&a, &b))
            }
            BinOp::Sub => Ok(num_op(&a, &b, |x, y| x - y, |x, y| x.wrapping_sub(y))),
            BinOp::Mul => Ok(num_op(&a, &b, |x, y| x * y, |x, y| x.wrapping_mul(y))),
            BinOp::Div => {
                let bf = b.as_float();
                if bf == 0.0 {
                    return Err(self.throw("division by zero", line));
                }
                if let (Value::Integer(ai), Value::Integer(bi)) = (&a, &b) {
                    if *bi == -1 && *ai == i64::MIN {
                        return Ok(Value::Float(a.as_float() / bf));
                    }
                    if *bi != 0 && ai.wrapping_rem(*bi) == 0 {
                        return Ok(Value::Integer(ai.wrapping_div(*bi)));
                    }
                }
                Ok(Value::Float(a.as_float() / bf))
            }
            BinOp::Mod => {
                if let (Value::Integer(ai), Value::Integer(bi)) = (&a, &b) {
                    if *bi == 0 {
                        return Err(self.throw("modulo by zero", line));
                    }
                    if *bi == -1 && *ai == i64::MIN {
                        return Ok(Value::Float(0.0));
                    }
                    return Ok(Value::Integer(ai.wrapping_rem(*bi)));
                }
                let bf = b.as_float();
                if bf == 0.0 {
                    return Err(self.throw("modulo by zero", line));
                }
                Ok(Value::Float(a.as_float() - bf * (a.as_float() / bf).floor()))
            }
            BinOp::Pow => {
                if let (Value::Integer(ai), Value::Integer(bi)) = (&a, &b) {
                    if *bi >= 0 && *bi < 63 {
                        let mut result: i64 = 1;
                        let mut base = *ai;
                        let mut exp = *bi as u64;
                        let mut overflowed = false;
                        while exp > 0 {
                            if exp & 1 == 1 {
                                match result.checked_mul(base) {
                                    Some(r) => result = r,
                                    None => {
                                        overflowed = true;
                                        break;
                                    }
                                }
                            }
                            exp >>= 1;
                            if exp > 0 {
                                match base.checked_mul(base) {
                                    Some(b2) => base = b2,
                                    None => {
                                        overflowed = true;
                                        break;
                                    }
                                }
                            }
                        }
                        if !overflowed {
                            return Ok(Value::Integer(result));
                        }
                    }
                }
                Ok(Value::Float(a.as_float().powf(b.as_float())))
            }
            BinOp::Eq => Ok(Value::Bool(a.equals(&b))),
            BinOp::Neq => Ok(Value::Bool(!a.equals(&b))),
            BinOp::Lt | BinOp::Gt | BinOp::Le | BinOp::Ge => {
                let c = compare(&a, &b);
                let c = match c {
                    Some(c) => c,
                    None => return Err(self.throw("cannot compare these values", line)),
                };
                Ok(Value::Bool(match op {
                    BinOp::Lt => c < 0,
                    BinOp::Gt => c > 0,
                    BinOp::Le => c <= 0,
                    _ => c >= 0,
                }))
            }
            BinOp::And | BinOp::Or => Err(self.throw("invalid operator", line)),
        }
    }
}

fn num_op(a: &Value, b: &Value, ff: fn(f64, f64) -> f64, ii: fn(i64, i64) -> i64) -> Value {
    if let (Value::Integer(x), Value::Integer(y)) = (a, b) {
        return Value::Integer(ii(*x, *y));
    }
    Value::Float(ff(a.as_float(), b.as_float()))
}

fn compare(a: &Value, b: &Value) -> Option<i8> {
    match a {
        Value::Integer(_) | Value::Float(_) => {
            if !b.is_number() {
                return None;
            }
            let (af, bf) = (a.as_float(), b.as_float());
            Some(if af < bf { -1 } else if af > bf { 1 } else { 0 })
        }
        Value::Str(s) => {
            let other = match b {
                Value::Str(o) => o,
                _ => return None,
            };
            Some(match s.as_str().cmp(other.as_str()) {
                std::cmp::Ordering::Less => -1,
                std::cmp::Ordering::Greater => 1,
                std::cmp::Ordering::Equal => 0,
            })
        }
        Value::Bool(x) => {
            let y = match b {
                Value::Bool(y) => y,
                _ => return None,
            };
            Some(match (*x as u8).cmp(&(*y as u8)) {
                std::cmp::Ordering::Less => -1,
                std::cmp::Ordering::Greater => 1,
                std::cmp::Ordering::Equal => 0,
            })
        }
        _ => None,
    }
}
