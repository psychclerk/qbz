//! SQLite database support via rusqlite (bundled).
use crate::errors::*;
use crate::interp::{Interp, ScopeRef};
use crate::value::*;
use std::cell::RefCell;
use std::rc::Rc;

fn value_to_sql(v: &Value) -> Option<rusqlite::types::Value> {
    Some(match v {
        Value::Integer(i) => rusqlite::types::Value::Integer(*i),
        Value::Float(f) => rusqlite::types::Value::Real(*f),
        Value::Str(s) => rusqlite::types::Value::Text(s.to_string()),
        Value::Bool(b) => rusqlite::types::Value::Integer(if *b { 1 } else { 0 }),
        Value::Null => rusqlite::types::Value::Null,
        _ => return None,
    })
}

fn sql_to_value(v: rusqlite::types::ValueRef<'_>) -> Value {
    use rusqlite::types::ValueRef;
    match v {
        ValueRef::Null => Value::Null,
        ValueRef::Integer(i) => Value::Integer(i),
        ValueRef::Real(f) => Value::Float(f),
        ValueRef::Text(t) => Value::str(String::from_utf8_lossy(t).to_string()),
        ValueRef::Blob(b) => Value::str(String::from_utf8_lossy(b).to_string()),
    }
}

fn collect_params(it: &mut Interp, argv: &[Value], line: u32) -> R<Vec<rusqlite::types::Value>> {
    if argv.is_empty() {
        return Ok(Vec::new());
    }
    if argv.len() == 1 {
        if let Value::List(l) = &argv[0] {
            let items = l.borrow().clone();
            let mut out = Vec::new();
            for item in &items {
                match value_to_sql(item) {
                    Some(v) => out.push(v),
                    None => return Err(it.throw("query parameters must be scalars", line)),
                }
            }
            return Ok(out);
        }
    }
    let mut out = Vec::new();
    for a in argv {
        if matches!(a, Value::List(_)) {
            return Err(it.throw(
                "pass parameters either as one LIST or as separate arguments",
                line,
            ));
        }
        match value_to_sql(a) {
            Some(v) => out.push(v),
            None => return Err(it.throw("query parameters must be scalars", line)),
        }
    }
    Ok(out)
}

pub fn call_method(
    it: &mut Interp,
    dh: &Rc<RefCell<DbHandle>>,
    name: &str,
    args: &[Arg],
    scope: &ScopeRef,
    line: u32,
) -> R<Value> {
    let argv = it.eval_arg_values(args, scope)?;
    let name_l = name.to_ascii_lowercase();
    {
        let handle = dh.borrow();
        if !handle.open {
            return Err(it.throw("database is closed", line));
        }
    }
    match name_l.as_str() {
        "exec" => {
            if argv.is_empty() || !matches!(argv[0], Value::Str(_)) {
                return Err(it.throw("EXEC requires an SQL string", line));
            }
            let sql = match &argv[0] {
                Value::Str(s) => s.to_string(),
                _ => unreachable!(),
            };
            let params = collect_params(it, &argv[1..], line)?;
            let mut handle = dh.borrow_mut();
            let changed = exec_sql(&mut handle.conn, &sql, &params)
                .map_err(|e| it.throw(format!("database error: {}", e), line))?;
            Ok(Value::Integer(changed as i64))
        }
        "query" => {
            if argv.is_empty() || !matches!(argv[0], Value::Str(_)) {
                return Err(it.throw("QUERY requires an SQL string", line));
            }
            let sql = match &argv[0] {
                Value::Str(s) => s.to_string(),
                _ => unreachable!(),
            };
            let params = collect_params(it, &argv[1..], line)?;
            let mut handle = dh.borrow_mut();
            query_sql(&mut handle.conn, &sql, &params)
                .map_err(|e| it.throw(format!("database error: {}", e), line))
        }
        "begin" => simple(it, dh, "BEGIN", line),
        "commit" => simple(it, dh, "COMMIT", line),
        "rollback" => simple(it, dh, "ROLLBACK", line),
        "close" => {
            dh.borrow_mut().open = false;
            Ok(Value::Null)
        }
        "lasterror" => Ok(Value::str("")),
        _ => Err(it.throw(format!("unknown database method '{}'", name), line)),
    }
}

fn simple(it: &mut Interp, dh: &Rc<RefCell<DbHandle>>, sql: &str, line: u32) -> R<Value> {
    let mut handle = dh.borrow_mut();
    exec_sql(&mut handle.conn, sql, &[])
        .map_err(|e| it.throw(format!("database error: {}", e), line))?;
    Ok(Value::Null)
}

fn exec_sql(
    conn: &mut rusqlite::Connection,
    sql: &str,
    params: &[rusqlite::types::Value],
) -> Result<usize, String> {
    use rusqlite::ToSql;
    let refs: Vec<&dyn ToSql> = params.iter().map(|p| p as &dyn ToSql).collect();
    conn.execute(sql, refs.as_slice()).map_err(|e| e.to_string())
}

fn query_sql(
    conn: &mut rusqlite::Connection,
    sql: &str,
    params: &[rusqlite::types::Value],
) -> Result<Value, String> {
    use rusqlite::ToSql;
    let refs: Vec<&dyn ToSql> = params.iter().map(|p| p as &dyn ToSql).collect();
    let mut stmt = conn.prepare(sql).map_err(|e| e.to_string())?;
    let col_names: Vec<String> = stmt.column_names().iter().map(|s| s.to_string()).collect();
    let ncols = col_names.len();
    let mut rows = stmt.query(refs.as_slice()).map_err(|e| e.to_string())?;
    let out = Rc::new(RefCell::new(Vec::new()));
    while let Some(row) = rows.next().map_err(|e| e.to_string())? {
        let d = Rc::new(RefCell::new(DictVal::default()));
        for (i, name) in col_names.iter().enumerate() {
            let v = sql_to_value(row.get_ref(i).map_err(|e| e.to_string())?);
            d.borrow_mut().put(name.clone(), v);
        }
        out.borrow_mut().push(Value::Dict(d));
    }
    let _ = ncols;
    Ok(Value::List(out))
}

pub fn open(it: &mut Interp, path: &str, line: u32) -> R<Value> {
    let conn = rusqlite::Connection::open(path)
        .map_err(|e| it.throw(format!("cannot open database '{}': {}", path, e), line))?;
    Ok(Value::Db(Rc::new(RefCell::new(DbHandle { conn, open: true }))))
}
