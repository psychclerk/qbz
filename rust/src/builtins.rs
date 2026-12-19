//! Standard library namespaces: STRING, MATH, DATE, TIME, RAND, TIMER, ENV,
//! FILE, JSON, CSV, SHELL, URL, DATABASE.
use crate::errors::*;
use crate::interp::{Interp, value_less_than};
use crate::value::*;
use std::cell::RefCell;
use std::rc::Rc;

pub fn call(it: &mut Interp, name: &str, args: &[Value], line: u32) -> R<Value> {
    let name_l = name.to_ascii_lowercase();
    match name_l.as_str() {
        "string.upper" => upper_lower(it, args, true, line),
        "string.lower" => upper_lower(it, args, false, line),
        "string.trim" => {
            let s = want_str(it, args, 0, "STRING.TRIM", line)?;
            Ok(Value::str(s.trim_matches(|c| c == ' ' || c == '\t' || c == '\r' || c == '\n').to_string()))
        }
        "string.left" => {
            let s = want_str(it, args, 0, "STRING.LEFT", line)?;
            let n = want_int(it, args, 1, "STRING.LEFT", line)?;
            let count = (n.max(0) as usize).min(s.len());
            Ok(Value::str(s[..count].to_string()))
        }
        "string.right" => {
            let s = want_str(it, args, 0, "STRING.RIGHT", line)?;
            let n = want_int(it, args, 1, "STRING.RIGHT", line)?;
            let count = (n.max(0) as usize).min(s.len());
            Ok(Value::str(s[s.len() - count..].to_string()))
        }
        "string.mid" => {
            let s = want_str(it, args, 0, "STRING.MID", line)?;
            let start = want_int(it, args, 1, "STRING.MID", line)?;
            let count = want_int(it, args, 2, "STRING.MID", line)?;
            if start < 1 || count < 0 {
                return Ok(Value::str(""));
            }
            let from = (start - 1) as usize;
            if from >= s.len() {
                return Ok(Value::str(""));
            }
            let to = (from + count as usize).min(s.len());
            Ok(Value::str(s[from..to].to_string()))
        }
        "string.length" => {
            let s = want_str(it, args, 0, "STRING.LENGTH", line)?;
            Ok(Value::Integer(s.len() as i64))
        }
        "string.find" => {
            let s = want_str(it, args, 0, "STRING.FIND", line)?;
            let needle = want_str(it, args, 1, "STRING.FIND", line)?;
            Ok(Value::Integer(match s.find(&needle.as_str()) {
                Some(i) => i as i64,
                None => -1,
            }))
        }
        "string.replace" => {
            let s = want_str(it, args, 0, "STRING.REPLACE", line)?;
            let old = want_str(it, args, 1, "STRING.REPLACE", line)?;
            let new = want_str(it, args, 2, "STRING.REPLACE", line)?;
            Ok(Value::str(replace_all(&s, &old, &new)))
        }
        "string.split" => {
            let s = want_str(it, args, 0, "STRING.SPLIT", line)?;
            let delim = want_str(it, args, 1, "STRING.SPLIT", line)?;
            let mut l = Vec::new();
            if delim.is_empty() {
                l.push(Value::str(s.to_string()));
                return Ok(Value::List(Rc::new(RefCell::new(l))));
            }
            let mut rest = s.as_str();
            while let Some(i) = rest.find(delim.as_str()) {
                l.push(Value::str(rest[..i].to_string()));
                rest = &rest[i + delim.len()..];
            }
            l.push(Value::str(rest.to_string()));
            Ok(Value::List(Rc::new(RefCell::new(l))))
        }
        "string.join" => {
            let l = want_list(it, args, 0, "STRING.JOIN", line)?;
            let delim = want_str(it, args, 1, "STRING.JOIN", line)?;
            let items = l.borrow().clone();
            let mut out = String::new();
            for (i, item) in items.iter().enumerate() {
                if i > 0 {
                    out.push_str(&delim);
                }
                out.push_str(&it.format_value(item)?);
            }
            Ok(Value::str(out))
        }
        "string.repeat" => {
            let s = want_str(it, args, 0, "STRING.REPEAT", line)?;
            let n = want_int(it, args, 1, "STRING.REPEAT", line)?;
            if n <= 0 {
                return Ok(Value::str(""));
            }
            Ok(Value::str(s.repeat(n as usize)))
        }
        "string.reverse" => {
            let s = want_str(it, args, 0, "STRING.REVERSE", line)?;
            Ok(Value::str(s.chars().rev().collect::<String>()))
        }
        "string.tostring" => {
            let v = want_arg(it, args, 0, "STRING.TOSTRING", line)?;
            Ok(Value::str(it.format_value(&v)?))
        }
        "math.abs" => {
            let v = want_arg(it, args, 0, "MATH.ABS", line)?;
            match v {
                Value::Integer(i) => {
                    if i == i64::MIN {
                        Err(it.throw("integer overflow", line))
                    } else {
                        Ok(Value::Integer(i.abs()))
                    }
                }
                Value::Float(f) => Ok(Value::Float(f.abs())),
                _ => Err(it.throw("MATH.ABS requires a number", line)),
            }
        }
        "math.sqrt" => float_fn(it, args, "MATH.SQRT", f64::sqrt, line),
        "math.sin" => float_fn(it, args, "MATH.SIN", f64::sin, line),
        "math.cos" => float_fn(it, args, "MATH.COS", f64::cos, line),
        "math.tan" => float_fn(it, args, "MATH.TAN", f64::tan, line),
        "math.pow" => {
            let a = want_num(it, args, 0, "MATH.POW", line)?;
            let b = want_num(it, args, 1, "MATH.POW", line)?;
            Ok(Value::Float(a.powf(b)))
        }
        "math.floor" => int_fn(it, args, f64::floor, line),
        "math.ceil" => int_fn(it, args, f64::ceil, line),
        "math.round" => {
            let v = want_arg(it, args, 0, "MATH.ROUND", line)?;
            match v {
                Value::Integer(_) => Ok(v),
                Value::Float(f) => Ok(Value::Float(round_half_away(f))),
                _ => Err(it.throw("MATH.ROUND requires a number", line)),
            }
        }
        "math.min" => min_max(it, args, true, line),
        "math.max" => min_max(it, args, false, line),
        "rand.int" => {
            let a = want_int(it, args, 0, "RAND.INT", line)?;
            let b = want_int(it, args, 1, "RAND.INT", line)?;
            if b < a {
                return Ok(Value::Integer(a));
            }
            let span = (b - a + 1) as u64;
            Ok(Value::Integer(a + (it.next_random() % span) as i64))
        }
        "rand.float" => Ok(Value::Float((it.next_random() >> 11) as f64 / (1u64 << 53) as f64)),
        "rand.seed" => {
            let n = want_int(it, args, 0, "RAND.SEED", line)?;
            it.prng = n as u64 | 1;
            Ok(Value::Null)
        }
        "date.today" => Ok(Value::Date(today_utc())),
        "date.year" | "date.month" | "date.day" => {
            let v = want_arg(it, args, 0, "DATE", line)?;
            match v {
                Value::Date(d) => Ok(Value::Integer(match name_l.as_str() {
                    "date.year" => d.year as i64,
                    "date.month" => d.month as i64,
                    _ => d.day as i64,
                })),
                _ => Err(it.throw("expected a DATE value", line)),
            }
        }
        "date.format" => {
            let v = want_arg(it, args, 0, "DATE.FORMAT", line)?;
            let d = match v {
                Value::Date(d) => d,
                _ => return Err(it.throw("expected a DATE value", line)),
            };
            let fmt = want_str(it, args, 1, "DATE.FORMAT", line)?;
            Ok(Value::str(apply_format(&fmt, &[
                ("YYYY", format!("{:04}", d.year)),
                ("MM", format!("{:02}", d.month)),
                ("DD", format!("{:02}", d.day)),
            ])))
        }
        "time.now" => {
            let secs = std::time::SystemTime::now()
                .duration_since(std::time::UNIX_EPOCH)
                .map(|d| d.as_secs() as i64)
                .unwrap_or(0);
            let sod = secs.rem_euclid(86400);
            Ok(Value::Time(TimeVal {
                hour: (sod / 3600) as u8,
                minute: ((sod % 3600) / 60) as u8,
                second: (sod % 60) as u8,
            }))
        }
        "time.hour" | "time.minute" | "time.second" => {
            let v = want_arg(it, args, 0, "TIME", line)?;
            match v {
                Value::Time(t) => Ok(Value::Integer(match name_l.as_str() {
                    "time.hour" => t.hour as i64,
                    "time.minute" => t.minute as i64,
                    _ => t.second as i64,
                })),
                _ => Err(it.throw("expected a TIME value", line)),
            }
        }
        "time.format" => {
            let v = want_arg(it, args, 0, "TIME.FORMAT", line)?;
            let t = match v {
                Value::Time(t) => t,
                _ => return Err(it.throw("expected a TIME value", line)),
            };
            let fmt = want_str(it, args, 1, "TIME.FORMAT", line)?;
            Ok(Value::str(apply_format(&fmt, &[
                ("HH", format!("{:02}", t.hour)),
                ("MM", format!("{:02}", t.minute)),
                ("SS", format!("{:02}", t.second)),
            ])))
        }
        "timer.now" => {
            let now = std::time::SystemTime::now()
                .duration_since(std::time::UNIX_EPOCH)
                .map(|d| d.as_nanos() as i128)
                .unwrap_or(0);
            Ok(Value::Float((now - it.start_ns) as f64 / 1_000_000_000.0))
        }
        "env.exists" => {
            let k = want_str(it, args, 0, "ENV.EXISTS", line)?;
            Ok(Value::Bool(!matches!(it.env_get(&k), Value::Null)))
        }
        "env.delete" => {
            let k = want_str(it, args, 0, "ENV.DELETE", line)?;
            it.env_unset(&k);
            Ok(Value::Null)
        }
        "env.all" => {
            let d = Rc::new(RefCell::new(DictVal::default()));
            for (k, v) in std::env::vars() {
                d.borrow_mut().put(k, Value::str(v));
            }
            Ok(Value::Dict(d))
        }
        "file.read" => {
            let path = want_str(it, args, 0, "FILE.READ", line)?;
            match std::fs::read_to_string(&path.as_str()) {
                Ok(data) => Ok(Value::str(data)),
                Err(_) => Err(it.throw(format!("cannot read file '{}'", path), line)),
            }
        }
        "file.write" => {
            let path = want_str(it, args, 0, "FILE.WRITE", line)?;
            let v = want_arg(it, args, 1, "FILE.WRITE", line)?;
            let data = it.format_value(&v)?;
            match std::fs::write(&path.as_str(), data) {
                Ok(_) => Ok(Value::Null),
                Err(_) => Err(it.throw(format!("cannot write file '{}'", path), line)),
            }
        }
        "file.append" => {
            let path = want_str(it, args, 0, "FILE.APPEND", line)?;
            let v = want_arg(it, args, 1, "FILE.APPEND", line)?;
            let data = it.format_value(&v)?;
            use std::io::Write;
            match std::fs::OpenOptions::new().create(true).append(true).open(path.as_str()) {
                Ok(mut f) => match f.write_all(data.as_bytes()) {
                    Ok(_) => Ok(Value::Null),
                    Err(_) => Err(it.throw(format!("cannot write to file '{}'", path), line)),
                },
                Err(_) => Err(it.throw(format!("cannot open file '{}' for appending", path), line)),
            }
        }
        "file.exists" => {
            let path = want_str(it, args, 0, "FILE.EXISTS", line)?;
            Ok(Value::Bool(std::fs::metadata(path.as_str()).is_ok()))
        }
        "file.delete" => {
            let path = want_str(it, args, 0, "FILE.DELETE", line)?;
            match std::fs::remove_file(path.as_str()) {
                Ok(_) => Ok(Value::Null),
                Err(e) if e.kind() == std::io::ErrorKind::NotFound => Ok(Value::Null),
                Err(_) => Err(it.throw(format!("cannot delete file '{}'", path), line)),
            }
        }
        "file.copy" => {
            let src = want_str(it, args, 0, "FILE.COPY", line)?;
            let dst = want_str(it, args, 1, "FILE.COPY", line)?;
            match std::fs::copy(src.as_str(), dst.as_str()) {
                Ok(_) => Ok(Value::Null),
                Err(_) => Err(it.throw(format!("cannot copy '{}' to '{}'", src, dst), line)),
            }
        }
        "file.move" => {
            let src = want_str(it, args, 0, "FILE.MOVE", line)?;
            let dst = want_str(it, args, 1, "FILE.MOVE", line)?;
            match std::fs::rename(src.as_str(), dst.as_str()) {
                Ok(_) => Ok(Value::Null),
                Err(_) => Err(it.throw(format!("cannot move '{}' to '{}'", src, dst), line)),
            }
        }
        "file.size" => {
            let path = want_str(it, args, 0, "FILE.SIZE", line)?;
            match std::fs::metadata(path.as_str()) {
                Ok(m) => Ok(Value::Integer(m.len() as i64)),
                Err(_) => Err(it.throw(format!("cannot stat file '{}'", path), line)),
            }
        }
        "file.mkdir" => {
            let path = want_str(it, args, 0, "FILE.MKDIR", line)?;
            match std::fs::create_dir_all(path.as_str()) {
                Ok(_) => Ok(Value::Null),
                Err(_) => Err(it.throw(format!("cannot create directory '{}'", path), line)),
            }
        }
        "file.list" => {
            let path = want_str(it, args, 0, "FILE.LIST", line)?;
            match std::fs::read_dir(path.as_str()) {
                Ok(entries) => {
                    let mut l = Vec::new();
                    for entry in entries.flatten() {
                        l.push(Value::str(entry.file_name().to_string_lossy().to_string()));
                    }
                    l.sort_by(value_less_than);
                    Ok(Value::List(Rc::new(RefCell::new(l))))
                }
                Err(_) => Err(it.throw(format!("cannot open directory '{}'", path), line)),
            }
        }
        "file.open" => {
            let path = want_str(it, args, 0, "FILE.OPEN", line)?;
            let mut mode = String::from("read");
            if args.len() > 1 {
                mode = want_str(it, args, 1, "FILE.OPEN", line)?;
            }
            let fh = match mode.to_ascii_lowercase().as_str() {
                "read" => {
                    let f = std::fs::File::open(path.as_str())
                        .map_err(|_| it.throw(format!("cannot open '{}' for reading", path), line))?;
                    FileHandle { file: f, read_mode: true, open: true, eof: false }
                }
                "append" => {
                    use std::io::Seek;
                    let mut f = std::fs::OpenOptions::new()
                        .append(true)
                        .open(path.as_str())
                        .map_err(|_| it.throw(format!("cannot open '{}' for appending", path), line))?;
                    let _ = f.seek(std::io::SeekFrom::End(0));
                    FileHandle { file: f, read_mode: false, open: true, eof: false }
                }
                "write" => {
                    let f = std::fs::File::create(path.as_str())
                        .map_err(|_| it.throw(format!("cannot open '{}' for writing", path), line))?;
                    FileHandle { file: f, read_mode: false, open: true, eof: false }
                }
                _ => return Err(it.throw(format!("unknown FILE.OPEN mode '{}' (read, write, append)", mode), line)),
            };
            Ok(Value::File(Rc::new(RefCell::new(fh))))
        }
        "json.parse" => {
            let s = want_str(it, args, 0, "JSON.PARSE", line)?;
            crate::jsonv::parse(it, &s, line)
        }
        "json.stringify" => {
            let v = want_arg(it, args, 0, "JSON.STRINGIFY", line)?;
            Ok(Value::str(crate::jsonv::stringify(&v)))
        }
        "json.validate" => {
            let s = want_str(it, args, 0, "JSON.VALIDATE", line)?;
            Ok(Value::Bool(serde_json::from_str::<serde_json::Value>(&s).is_ok()))
        }
        "json.read" => {
            let path = want_str(it, args, 0, "JSON.READ", line)?;
            let data = std::fs::read_to_string(path.as_str())
                .map_err(|_| it.throw(format!("cannot read file '{}'", path), line))?;
            match crate::jsonv::parse(it, &data, line) {
                Ok(v) => Ok(v),
                Err(e) => Err(e),
            }
        }
        "json.write" => {
            let path = want_str(it, args, 0, "JSON.WRITE", line)?;
            let v = want_arg(it, args, 1, "JSON.WRITE", line)?;
            let data = crate::jsonv::stringify(&v);
            match std::fs::write(path.as_str(), data) {
                Ok(_) => Ok(Value::Null),
                Err(_) => Err(it.throw(format!("cannot write file '{}'", path), line)),
            }
        }
        "csv.read" => {
            let path = want_str(it, args, 0, "CSV.READ", line)?;
            let data = std::fs::read_to_string(path.as_str())
                .map_err(|_| it.throw(format!("cannot read file '{}'", path), line))?;
            parse_csv_text(it, &data, line)
        }
        "csv.write" => {
            let _path = want_str(it, args, 0, "CSV.WRITE", line)?;
            let rows = want_list(it, args, 1, "CSV.WRITE", line)?;
            let path = match &args[0] {
                Value::Str(s) => s.to_string(),
                _ => unreachable!(),
            };
            let data = csv_stringify(it, &rows)?;
            match std::fs::write(&path, data) {
                Ok(_) => Ok(Value::Null),
                Err(_) => Err(it.throw(format!("cannot write file '{}'", path), line)),
            }
        }
        "shell.output" => {
            let cmd = want_str(it, args, 0, "SHELL.OUTPUT", line)?;
            run_shell(it, &cmd, true, line)
        }
        "shell.run" => {
            let cmd = want_str(it, args, 0, "SHELL.RUN", line)?;
            run_shell(it, &cmd, false, line)
        }
        "url.get" | "url.post" | "url.put" | "url.delete" => {
            let method = match name_l.as_str() {
                "url.get" => "GET",
                "url.post" => "POST",
                "url.put" => "PUT",
                _ => "DELETE",
            };
            let url = want_str(it, args, 0, "URL", line)?;
            let payload = if args.len() > 1 {
                Some(if let Value::Str(s) = &args[1] {
                    s.to_string()
                } else {
                    crate::jsonv::stringify(&args[1])
                })
            } else {
                None
            };
            match crate::http::request(method, &url, payload.as_deref()) {
                Ok(resp) => Ok(crate::http::response_to_value(&resp)),
                Err(detail) => Err(it.throw(format!("request failed: {}", detail), line)),
            }
        }
        "url.encode" => {
            let text = want_str(it, args, 0, "URL.ENCODE", line)?;
            Ok(Value::str(crate::http::percent_encode(&text)))
        }
        "url.decode" => {
            let text = want_str(it, args, 0, "URL.DECODE", line)?;
            Ok(Value::str(crate::http::percent_decode(&text)))
        }
        "url.parse" => {
            let url = want_str(it, args, 0, "URL.PARSE", line)?;
            match crate::http::parse_url(&url) {
                Some(parts) => {
                    let d = Rc::new(RefCell::new(DictVal::default()));
                    d.borrow_mut().put("scheme".into(), Value::str(parts.scheme));
                    d.borrow_mut().put("host".into(), Value::str(parts.host));
                    d.borrow_mut().put("port".into(), Value::Integer(parts.port));
                    d.borrow_mut().put("path".into(), Value::str(parts.path));
                    d.borrow_mut().put("query".into(), Value::str(parts.query));
                    Ok(Value::Dict(d))
                }
                None => Err(it.throw(format!("invalid URL '{}'", url), line)),
            }
        }
        "url.download" => {
            let url = want_str(it, args, 0, "URL.DOWNLOAD", line)?;
            let path = want_str(it, args, 1, "URL.DOWNLOAD", line)?;
            match crate::http::request("GET", &url, None) {
                Ok(resp) => match std::fs::write(path.as_str(), &resp.body) {
                    Ok(_) => Ok(Value::Integer(resp.body.len() as i64)),
                    Err(_) => Err(it.throw(format!("cannot write file '{}'", path), line)),
                },
                Err(detail) => Err(it.throw(format!("download failed: {}", detail), line)),
            }
        }
        "dir.cwd" => {
            match std::env::current_dir() {
                Ok(p) => Ok(Value::str(p.to_string_lossy().to_string())),
                Err(_) => Err(it.throw("cannot determine current directory", line)),
            }
        }
        "dir.change" => {
            let path = want_str(it, args, 0, "DIR.CHANGE", line)?;
            match std::env::set_current_dir(path.as_str()) {
                Ok(_) => Ok(Value::Null),
                Err(_) => Err(it.throw(format!("cannot change directory to '{}'", path), line)),
            }
        }
        "dir.create" => {
            let path = want_str(it, args, 0, "DIR.CREATE", line)?;
            match std::fs::create_dir_all(path.as_str()) {
                Ok(_) => Ok(Value::Null),
                Err(_) => Err(it.throw(format!("cannot create directory '{}'", path), line)),
            }
        }
        "dir.delete" => {
            let path = want_str(it, args, 0, "DIR.DELETE", line)?;
            match std::fs::remove_dir(path.as_str()) {
                Ok(_) => Ok(Value::Null),
                Err(e) if e.kind() == std::io::ErrorKind::NotFound => Ok(Value::Null),
                Err(_) => Err(it.throw(format!("cannot delete directory '{}' (must be empty)", path), line)),
            }
        }
        "dir.exists" => {
            let path = want_str(it, args, 0, "DIR.EXISTS", line)?;
            Ok(Value::Bool(std::fs::metadata(path.as_str()).map(|m| m.is_dir()).unwrap_or(false)))
        }
        "dir.list" => {
            let path = want_str(it, args, 0, "DIR.LIST", line)?;
            match std::fs::read_dir(path.as_str()) {
                Ok(entries) => {
                    let mut l = Vec::new();
                    for entry in entries.flatten() {
                        l.push(Value::str(entry.file_name().to_string_lossy().to_string()));
                    }
                    l.sort_by(value_less_than);
                    Ok(Value::List(Rc::new(RefCell::new(l))))
                }
                Err(_) => Err(it.throw(format!("cannot open directory '{}'", path), line)),
            }
        }
        "dir.home" => match std::env::var("HOME").or_else(|_| std::env::var("USERPROFILE")) {
            Ok(h) => Ok(Value::str(h)),
            Err(_) => Err(it.throw("cannot determine the home directory", line)),
        },
        "dir.temp" => Ok(Value::str(std::env::temp_dir().to_string_lossy().to_string())),
        "database.open" => {
            let path = want_str(it, args, 0, "DATABASE.OPEN", line)?;
            crate::db::open(it, &path, line)
        }
        _ => Err(it.throw(format!("unknown function '{}'", name), line)),
    }
}

pub fn shell_exec(it: &mut Interp, cmd: &str, line: u32) -> R<i64> {
    match run_shell(it, cmd, false, line)? {
        Value::Integer(code) => Ok(code),
        _ => Ok(-1),
    }
}

fn run_shell(it: &mut Interp, cmd: &str, capture: bool, line: u32) -> R<Value> {
    let argv: Vec<&str> = cmd.split_whitespace().collect();
    if argv.is_empty() {
        return Err(it.throw("SHELL requires a command", line));
    }
    let output = std::process::Command::new(argv[0])
        .args(&argv[1..])
        .output();
    match output {
        Ok(out) => {
            if capture {
                Ok(Value::str(String::from_utf8_lossy(&out.stdout).to_string()))
            } else {
                Ok(Value::Integer(match out.status.code() {
                    Some(c) => c as i64,
                    None => -1,
                }))
            }
        }
        Err(_) => Err(it.throw(format!("cannot run command '{}'", cmd), line)),
    }
}

pub fn parse_csv_text(it: &mut Interp, text: &str, line: u32) -> R<Value> {
    let mut rows: Vec<Value> = Vec::new();
    let mut field = String::new();
    let mut row: Vec<Value> = Vec::new();
    let mut in_quotes = false;
    let mut chars = text.chars().peekable();
    while let Some(c) = chars.next() {
        if in_quotes {
            if c == '"' {
                if chars.peek() == Some(&'"') {
                    field.push('"');
                    chars.next();
                    continue;
                }
                in_quotes = false;
                continue;
            }
            field.push(c);
            continue;
        }
        match c {
            '"' => in_quotes = true,
            ',' => {
                row.push(Value::str(std::mem::take(&mut field)));
            }
            '\r' => {}
            '\n' => {
                row.push(Value::str(std::mem::take(&mut field)));
                rows.push(Value::List(Rc::new(RefCell::new(std::mem::take(&mut row)))));
            }
            _ => field.push(c),
        }
    }
    if !field.is_empty() || !row.is_empty() {
        row.push(Value::str(std::mem::take(&mut field)));
        rows.push(Value::List(Rc::new(RefCell::new(row))));
    }
    let _ = it;
    let _ = line;
    Ok(Value::List(Rc::new(RefCell::new(rows))))
}

fn csv_stringify(it: &mut Interp, rows: &ListRef) -> R<String> {
    let mut out = String::new();
    let rows_ref = rows.borrow().clone();
    for row_v in rows_ref {
        let cells = match &row_v {
            Value::List(l) => l.borrow().clone(),
            _ => continue,
        };
        for (ci, cell) in cells.iter().enumerate() {
            if ci > 0 {
                out.push(',');
            }
            let text = it.format_value(cell)?;
            let needs_quotes =
                text.contains([',', '"', '\n', '\r']) || text.starts_with(' ') || text.ends_with(' ');
            if needs_quotes {
                out.push('"');
                for c in text.chars() {
                    if c == '"' {
                        out.push('"');
                    }
                    out.push(c);
                }
                out.push('"');
            } else {
                out.push_str(&text);
            }
        }
        out.push('\n');
    }
    Ok(out)
}

// ---------- argument helpers ----------

fn want_arg(it: &mut Interp, args: &[Value], i: usize, who: &str, line: u32) -> R<Value> {
    if i >= args.len() {
        return Err(it.throw(format!("{} is missing argument {}", who, i + 1), line));
    }
    Ok(args[i].clone())
}

fn want_str(it: &mut Interp, args: &[Value], i: usize, who: &str, line: u32) -> R<String> {
    let v = want_arg(it, args, i, who, line)?;
    Ok(it.format_value(&v)?)
}

fn want_int(it: &mut Interp, args: &[Value], i: usize, who: &str, line: u32) -> R<i64> {
    let v = want_arg(it, args, i, who, line)?;
    match v {
        Value::Integer(n) => Ok(n),
        Value::Float(f) => match Value::safe_int_from_float(f.trunc()) {
            Some(n) => Ok(n),
            None => Err(it.throw(format!("{} argument {} is out of range for an integer", who, i + 1), line)),
        },
        _ => Err(it.throw(format!("{} expects an integer for argument {}", who, i + 1), line)),
    }
}

fn want_num(it: &mut Interp, args: &[Value], i: usize, who: &str, line: u32) -> R<f64> {
    let v = want_arg(it, args, i, who, line)?;
    if !v.is_number() {
        return Err(it.throw(format!("{} expects a number for argument {}", who, i + 1), line));
    }
    Ok(v.as_float())
}

fn want_list(it: &mut Interp, args: &[Value], i: usize, who: &str, line: u32) -> R<ListRef> {
    let v = want_arg(it, args, i, who, line)?;
    match v {
        Value::List(l) => Ok(l),
        _ => Err(it.throw(format!("{} expects a LIST for argument {}", who, i + 1), line)),
    }
}

fn upper_lower(it: &mut Interp, args: &[Value], to_upper: bool, line: u32) -> R<Value> {
    let s = want_str(it, args, 0, "STRING", line)?;
    Ok(Value::str(if to_upper { s.to_uppercase() } else { s.to_lowercase() }))
}

fn float_fn(it: &mut Interp, args: &[Value], who: &str, f: fn(f64) -> f64, line: u32) -> R<Value> {
    let x = want_num(it, args, 0, who, line)?;
    Ok(Value::Float(f(x)))
}

fn int_fn(it: &mut Interp, args: &[Value], f: fn(f64) -> f64, line: u32) -> R<Value> {
    let v = want_arg(it, args, 0, "MATH", line)?;
    match v {
        Value::Integer(_) => Ok(v),
        Value::Float(fv) => match Value::safe_int_from_float(f(fv)) {
            Some(i) => Ok(Value::Integer(i)),
            None => Err(it.throw("value out of range for INTEGER", line)),
        },
        _ => Err(it.throw("MATH requires a number", line)),
    }
}

fn min_max(it: &mut Interp, args: &[Value], is_min: bool, line: u32) -> R<Value> {
    if args.len() < 2 {
        return Err(it.throw("MATH.MIN/MAX take two arguments", line));
    }
    if !args[0].is_number() || !args[1].is_number() {
        return Err(it.throw("MATH.MIN/MAX require numbers", line));
    }
    let (a, b) = (args[0].as_float(), args[1].as_float());
    let result = if is_min { a.min(b) } else { a.max(b) };
    if let (Value::Integer(_), Value::Integer(_)) = (&args[0], &args[1]) {
        return match Value::safe_int_from_float(result) {
            Some(i) => Ok(Value::Integer(i)),
            None => Ok(Value::Float(result)),
        };
    }
    Ok(Value::Float(result))
}

fn round_half_away(f: f64) -> f64 {
    if f >= 0.0 {
        (f + 0.5).floor()
    } else {
        (f - 0.5).ceil()
    }
}

fn replace_all(s: &str, old: &str, new: &str) -> String {
    if old.is_empty() {
        return s.to_string();
    }
    s.replace(old, new)
}

fn apply_format(fmt: &str, subs: &[(&str, String)]) -> String {
    let mut out = fmt.to_string();
    for (pat, val) in subs {
        out = out.replace(pat, val);
    }
    out
}

pub fn today_utc() -> DateVal {
    let secs = std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .map(|d| d.as_secs() as i64)
        .unwrap_or(0);
    civil_from_days(secs.div_euclid(86400))
}

fn civil_from_days(z_in: i64) -> DateVal {
    let z = z_in + 719468;
    let era = z.div_euclid(146097);
    let doe = z - era * 146097;
    let yoe = (doe - doe.div_euclid(1460) + doe.div_euclid(36524) - doe.div_euclid(146096)).div_euclid(365);
    let mut y = yoe + era * 400;
    let doy = doe - (365 * yoe + yoe.div_euclid(4) - yoe.div_euclid(100));
    let mp = (5 * doy + 2).div_euclid(153);
    let d = doy - (153 * mp + 2).div_euclid(5) + 1;
    let m = if mp < 10 { mp + 3 } else { mp - 9 };
    if m <= 2 {
        y += 1;
    }
    DateVal { year: y as i32, month: m as u8, day: d as u8 }
}
