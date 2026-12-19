//! Value formatting and float display.
use crate::errors::R;
use crate::interp::Interp;
use crate::value::*;
use std::cell::RefCell;
use std::rc::Rc;

impl Interp {
    pub fn format_value(&mut self, v: &Value) -> R<String> {
        Ok(match v {
            Value::Integer(i) => format!("{}", i),
            Value::Float(f) => format_float(*f),
            Value::Str(s) => s.to_string(),
            Value::Bool(b) => if *b { "TRUE".into() } else { "FALSE".into() },
            Value::Null => "NULL".into(),
            Value::List(l) => {
                let items = l.borrow().clone();
                let mut out = String::from("[");
                for (i, item) in items.iter().enumerate() {
                    if i > 0 {
                        out.push_str(", ");
                    }
                    out.push_str(&self.format_value(item)?);
                }
                out.push(']');
                out
            }
            Value::Dict(d) => {
                let items: Vec<(String, Value)> =
                    d.borrow().items.iter().map(|(k, v)| (k.clone(), v.clone())).collect();
                let mut out = String::from("{");
                for (i, (k, val)) in items.iter().enumerate() {
                    if i > 0 {
                        out.push_str(", ");
                    }
                    out.push_str(k);
                    out.push_str(": ");
                    out.push_str(&self.format_value(val)?);
                }
                out.push('}');
                out
            }
            Value::Instance(inst) => format!("<{}>", inst.class.name),
            Value::File(_) => "<FILE>".into(),
            Value::Db(_) => "<DATABASE>".into(),
            Value::Control(ctrl) => ctrl.borrow().text.clone(),
            Value::Date(d) => format!("{:04}-{:02}-{:02}", d.year, d.month, d.day),
            Value::Time(t) => format!("{:02}:{:02}:{:02}", t.hour, t.minute, t.second),
        })
    }
}

/// Prints floats the way the Zig implementation did ({d}): full decimal form.
pub fn format_float(f: f64) -> String {
    if f.is_nan() {
        return "NaN".into();
    }
    if f.is_infinite() {
        return if f > 0.0 { "inf".into() } else { "-inf".into() };
    }
    if f == f.trunc() && f.abs() < 1e15 {
        return format!("{}", f);
    }
    let s = format!("{}", f);
    s
}
