//! HTTP client support via ureq (blocking) and URL helpers.
use crate::value::{DictVal, Value};
use std::cell::RefCell;
use std::rc::Rc;

pub struct Response {
    pub status: i64,
    pub body: String,
    pub headers: Vec<(String, String)>,
}

pub fn request(method: &str, url: &str, payload: Option<&str>) -> Result<Response, String> {
    let agent = ureq::AgentBuilder::new().build();
    let req = match method {
        "GET" => agent.get(url),
        "POST" => agent.post(url),
        "PUT" => agent.put(url),
        "DELETE" => agent.delete(url),
        _ => return Err("invalid HTTP method".into()),
    };
    let send_result = match payload {
        Some(p) => req
            .set("Content-Type", "application/json")
            .send_string(p),
        None => req.call(),
    };
    match send_result {
        Ok(resp) => to_response(resp),
        Err(ureq::Error::Status(_code, resp)) => to_response(resp),
        Err(ureq::Error::Transport(t)) => {
            let text = format!("{}", t);
            if text.contains("Dns Failed") || text.contains("failed to lookup") {
                Err("unknown host".into())
            } else {
                Err(text)
            }
        }
    }
}

fn to_response(resp: ureq::Response) -> Result<Response, String> {
    let status = resp.status() as i64;
    let mut headers = Vec::new();
    for name in resp.headers_names() {
        if let Some(v) = resp.header(&name) {
            headers.push((name, v.to_string()));
        }
    }
    let body = resp.into_string().map_err(|e| format!("{}", e))?;
    Ok(Response { status, body, headers })
}

pub fn response_to_value(resp: &Response) -> Value {
    let d = Rc::new(RefCell::new(DictVal::default()));
    d.borrow_mut().put("status".into(), Value::Integer(resp.status));
    d.borrow_mut().put("body".into(), Value::str(resp.body.clone()));
    let headers = Rc::new(RefCell::new(DictVal::default()));
    for (k, v) in &resp.headers {
        headers.borrow_mut().put(k.to_ascii_lowercase(), Value::str(v.clone()));
    }
    d.borrow_mut().put("headers".into(), Value::Dict(headers));
    Value::Dict(d)
}

pub fn percent_encode(text: &str) -> String {
    let mut out = String::new();
    for b in text.bytes() {
        match b {
            b'A'..=b'Z' | b'a'..=b'z' | b'0'..=b'9' | b'-' | b'_' | b'.' | b'~' => out.push(b as char),
            _ => out.push_str(&format!("%{:02X}", b)),
        }
    }
    out
}

pub fn percent_decode(text: &str) -> String {
    let bytes = text.as_bytes();
    let mut out = Vec::new();
    let mut i = 0;
    while i < bytes.len() {
        if bytes[i] == b'%' && i + 2 < bytes.len() {
            let hi = (bytes[i + 1] as char).to_digit(16);
            let lo = (bytes[i + 2] as char).to_digit(16);
            if let (Some(h), Some(l)) = (hi, lo) {
                out.push((h * 16 + l) as u8);
                i += 3;
                continue;
            }
        }
        if bytes[i] == b'+' {
            out.push(b' ');
            i += 1;
            continue;
        }
        out.push(bytes[i]);
        i += 1;
    }
    String::from_utf8_lossy(&out).to_string()
}

pub struct UrlParts {
    pub scheme: String,
    pub host: String,
    pub port: i64,
    pub path: String,
    pub query: String,
}

pub fn parse_url(url: &str) -> Option<UrlParts> {
    let (scheme, rest) = url.split_once("://")?;
    let (authority, path_q) = match rest.find('/') {
        Some(i) => (&rest[..i], &rest[i..]),
        None => (rest, ""),
    };
    let path = match path_q.find('?') {
        Some(i) => &path_q[..i],
        None => path_q,
    };
    let query = match path_q.find('?') {
        Some(i) => &path_q[i + 1..],
        None => "",
    };
    let (host, port) = match authority.rsplit_once(':') {
        Some((h, p)) if !p.is_empty() && p.chars().all(|c| c.is_ascii_digit()) => {
            (h.to_string(), p.parse::<i64>().unwrap_or(80))
        }
        _ => (authority.to_string(), if scheme == "https" { 443 } else { 80 }),
    };
    Some(UrlParts {
        scheme: scheme.to_string(),
        host,
        port,
        path: if path.is_empty() { "/".into() } else { path.to_string() },
        query: query.to_string(),
    })
}
