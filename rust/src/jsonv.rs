//! JSON support: parse into QBZ values, stringify, validate.
use crate::errors::*;
use crate::interp::Interp;
use crate::value::*;
use std::cell::RefCell;
use std::collections::HashMap;
use std::rc::Rc;

pub fn parse(it: &mut Interp, text: &str, line: u32) -> R<Value> {
    let v: serde_json::Value = match serde_json::from_str(text) {
        Ok(v) => v,
        Err(e) => return Err(it.throw(format!("invalid JSON: {}", e), line)),
    };
    Ok(from_json(&v))
}

pub fn from_json(v: &serde_json::Value) -> Value {
    match v {
        serde_json::Value::Null => Value::Null,
        serde_json::Value::Bool(b) => Value::Bool(*b),
        serde_json::Value::Number(n) => {
            if let Some(i) = n.as_i64() {
                Value::Integer(i)
            } else {
                Value::Float(n.as_f64().unwrap_or(0.0))
            }
        }
        serde_json::Value::String(s) => Value::str(s.clone()),
        serde_json::Value::Array(items) => {
            Value::List(Rc::new(RefCell::new(items.iter().map(from_json).collect())))
        }
        serde_json::Value::Object(map) => {
            let d = DictVal::default();
            let dict = Rc::new(RefCell::new(d));
            for (k, val) in map {
                dict.borrow_mut().put(k.clone(), from_json(val));
            }
            Value::Dict(dict)
        }
    }
}

pub fn to_json(v: &Value) -> serde_json::Value {
    match v {
        Value::Null => serde_json::Value::Null,
        Value::Bool(b) => serde_json::Value::Bool(*b),
        Value::Integer(i) => serde_json::Value::Number((*i).into()),
        Value::Float(f) => serde_json::Number::from_f64(*f)
            .map(serde_json::Value::Number)
            .unwrap_or(serde_json::Value::Null),
        Value::Str(s) => serde_json::Value::String(s.to_string()),
        Value::List(l) => serde_json::Value::Array(l.borrow().iter().map(to_json).collect()),
        Value::Dict(d) => {
            let mut map = serde_json::Map::new();
            for (k, val) in d.borrow().items.iter() {
                map.insert(k.clone(), to_json(val));
            }
            serde_json::Value::Object(map)
        }
        Value::Date(d) => serde_json::Value::String(format!("{:04}-{:02}-{:02}", d.year, d.month, d.day)),
        Value::Time(t) => serde_json::Value::String(format!("{:02}:{:02}:{:02}", t.hour, t.minute, t.second)),
        _ => serde_json::Value::Null,
    }
}

pub fn stringify(v: &Value) -> String {
    serde_json::to_string(&to_json(v)).unwrap_or_else(|_| "null".into())
}

pub fn validate(_alloc_marker: &mut Interp, text: &str) -> bool {
    serde_json::from_str::<serde_json::Value>(text).is_ok()
}

pub fn string_map_to_value(map: &HashMap<String, String>) -> Value {
    let d = Rc::new(RefCell::new(DictVal::default()));
    for (k, v) in map {
        d.borrow_mut().put(k.clone(), Value::str(v.clone()));
    }
    Value::Dict(d)
}
