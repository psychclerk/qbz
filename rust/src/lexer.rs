//! Lexer: case-insensitive keywords and identifiers, `'` comments, `${}`
//! interpolation, triple-quoted strings, `_` line continuation.
#[derive(Debug, Clone, Copy, PartialEq)]
pub enum Kind {
    Newline,
    Eof,
    Int,
    Float,
    Str,
    InterpStr,
    Ident,
    Plus,
    Minus,
    Star,
    Slash,
    Caret,
    Lparen,
    Rparen,
    Lbracket,
    Rbracket,
    Comma,
    Dot,
    Colon,
    Semi,
    Eq,
    Neq,
    Lt,
    Gt,
    Le,
    Ge,
    KwDim,
    KwLet,
    KwConst,
    KwIf,
    KwThen,
    KwElseif,
    KwElse,
    KwEnd,
    KwSelect,
    KwCase,
    KwTo,
    KwStep,
    KwFor,
    KwEach,
    KwNext,
    KwWhile,
    KwWend,
    KwDo,
    KwLoop,
    KwExit,
    KwSub,
    KwFunction,
    KwReturn,
    KwPrint,
    KwInput,
    KwCls,
    KwLocate,
    KwColor,
    KwAnd,
    KwOr,
    KwNot,
    KwMod,
    KwNew,
    KwClass,
    KwTry,
    KwCatch,
    KwInclude,
    KwImport,
    KwTrue,
    KwFalse,
    KwNull,
    KwAs,
    KwIn,
    KwReset,
    KwParse,
    KwShell,
    KwWindow,
    KwModule,
    KwGui,
}

#[derive(Debug, Clone)]
pub enum Seg {
    Text(String),
    ExprSrc(String),
}

#[derive(Debug, Clone)]
pub struct Token {
    pub kind: Kind,
    pub text: String,
    pub line: u32,
    pub num_int: i64,
    pub num_float: f64,
    pub segs: Vec<Seg>,
}

impl Token {
    fn simple(kind: Kind, text: impl Into<String>, line: u32) -> Token {
        Token { kind, text: text.into(), line, num_int: 0, num_float: 0.0, segs: Vec::new() }
    }
}

pub struct LexError {
    pub msg: String,
    pub line: u32,
}

fn keyword_kind(lower: &str) -> Option<Kind> {
    Some(match lower {
        "dim" => Kind::KwDim,
        "let" => Kind::KwLet,
        "const" => Kind::KwConst,
        "if" => Kind::KwIf,
        "then" => Kind::KwThen,
        "elseif" => Kind::KwElseif,
        "else" => Kind::KwElse,
        "end" => Kind::KwEnd,
        "select" => Kind::KwSelect,
        "case" => Kind::KwCase,
        "to" => Kind::KwTo,
        "step" => Kind::KwStep,
        "for" => Kind::KwFor,
        "each" => Kind::KwEach,
        "next" => Kind::KwNext,
        "while" => Kind::KwWhile,
        "wend" => Kind::KwWend,
        "do" => Kind::KwDo,
        "loop" => Kind::KwLoop,
        "exit" => Kind::KwExit,
        "sub" => Kind::KwSub,
        "function" => Kind::KwFunction,
        "return" => Kind::KwReturn,
        "print" => Kind::KwPrint,
        "input" => Kind::KwInput,
        "cls" => Kind::KwCls,
        "locate" => Kind::KwLocate,
        "color" => Kind::KwColor,
        "and" => Kind::KwAnd,
        "or" => Kind::KwOr,
        "not" => Kind::KwNot,
        "mod" => Kind::KwMod,
        "new" => Kind::KwNew,
        "class" => Kind::KwClass,
        "try" => Kind::KwTry,
        "catch" => Kind::KwCatch,
        "include" => Kind::KwInclude,
        "import" => Kind::KwImport,
        "true" => Kind::KwTrue,
        "false" => Kind::KwFalse,
        "null" => Kind::KwNull,
        "as" => Kind::KwAs,
        "in" => Kind::KwIn,
        "reset" => Kind::KwReset,
        "parse" => Kind::KwParse,
        "shell" => Kind::KwShell,
        "window" => Kind::KwWindow,
        "module" => Kind::KwModule,
        "gui" => Kind::KwGui,
        _ => return None,
    })
}

pub struct Lexer<'a> {
    src: &'a str,
    bytes: &'a [u8],
    pos: usize,
    line: u32,
    tokens: Vec<Token>,
    error: Option<LexError>,
}

impl<'a> Lexer<'a> {
    pub fn new(src: &'a str) -> Lexer<'a> {
        Lexer { src, bytes: src.as_bytes(), pos: 0, line: 1, tokens: Vec::new(), error: None }
    }

    pub fn tokenize(mut self) -> Result<Vec<Token>, LexError> {
        while self.error.is_none() {
            self.skip_space_and_continuation();
            if self.pos >= self.bytes.len() {
                break;
            }
            let c = self.bytes[self.pos];
            match c {
                b'\n' => {
                    self.advance();
                    self.emit_simple(Kind::Newline, "\n");
                }
                b'\r' => self.advance(),
                b'"' => {
                    if self.starts_with("\"\"\"") {
                        self.scan_triple_string(b'"')?;
                    } else {
                        self.scan_double_string()?;
                    }
                }
                b'\'' => {
                    if self.starts_with("'''") {
                        self.scan_triple_string(b'\'')?;
                    } else {
                        while self.pos < self.bytes.len() && self.bytes[self.pos] != b'\n' {
                            self.advance();
                        }
                    }
                }
                b'0'..=b'9' => self.scan_number()?,
                b'a'..=b'z' | b'A'..=b'Z' | b'_' => self.scan_ident(),
                b'+' => self.single(Kind::Plus),
                b'-' => self.single(Kind::Minus),
                b'*' => self.single(Kind::Star),
                b'/' => self.single(Kind::Slash),
                b'^' => self.single(Kind::Caret),
                b'(' => self.single(Kind::Lparen),
                b')' => self.single(Kind::Rparen),
                b'[' => self.single(Kind::Lbracket),
                b']' => self.single(Kind::Rbracket),
                b',' => self.single(Kind::Comma),
                b'.' => self.single(Kind::Dot),
                b':' => self.single(Kind::Colon),
                b';' => self.single(Kind::Semi),
                b'=' => self.single(Kind::Eq),
                b'<' => {
                    if self.match_next(b'>') {
                        self.emit_simple(Kind::Neq, "<>");
                    } else if self.match_next(b'=') {
                        self.emit_simple(Kind::Le, "<=");
                    } else {
                        self.single(Kind::Lt);
                    }
                }
                b'>' => {
                    if self.match_next(b'=') {
                        self.emit_simple(Kind::Ge, ">=");
                    } else {
                        self.single(Kind::Gt);
                    }
                }
                _ => {
                    self.error = Some(LexError {
                        msg: format!("unexpected character '{}'", c as char),
                        line: self.line,
                    });
                }
            }
        }
        if let Some(e) = self.error {
            return Err(e);
        }
        self.tokens.push(Token::simple(Kind::Eof, "", self.line));
        Ok(self.tokens)
    }

    fn peek(&self) -> Option<u8> {
        self.bytes.get(self.pos).copied()
    }

    fn peek_at(&self, off: usize) -> Option<u8> {
        self.bytes.get(self.pos + off).copied()
    }

    fn advance(&mut self) {
        if self.pos < self.bytes.len() {
            if self.bytes[self.pos] == b'\n' {
                self.line += 1;
            }
            self.pos += 1;
        }
    }

    fn starts_with(&self, s: &str) -> bool {
        self.src[self.pos..].starts_with(s)
    }

    fn match_next(&mut self, c: u8) -> bool {
        if self.peek_at(1) == Some(c) {
            self.pos += 2;
            true
        } else {
            false
        }
    }

    fn single(&mut self, kind: Kind) {
        let start = self.pos;
        self.advance();
        let text = self.src[start..self.pos].to_string();
        self.tokens.push(Token::simple(kind, text, self.line));
    }

    fn emit_simple(&mut self, kind: Kind, text: &str) {
        self.tokens.push(Token::simple(kind, text, self.line));
    }

    fn skip_space_and_continuation(&mut self) {
        while self.pos < self.bytes.len() {
            let c = self.bytes[self.pos];
            if c == b' ' || c == b'\t' || c == b'\r' {
                self.pos += 1;
                continue;
            }
            if c == b'\'' {
                while self.pos < self.bytes.len() && self.bytes[self.pos] != b'\n' {
                    self.pos += 1;
                }
                continue;
            }
            if c == b'_' && self.line_ends_with_whitespace(self.pos + 1) {
                self.pos += 1;
                while self.pos < self.bytes.len()
                    && (self.bytes[self.pos] == b' '
                        || self.bytes[self.pos] == b'\t'
                        || self.bytes[self.pos] == b'\r')
                {
                    self.pos += 1;
                }
                if self.pos < self.bytes.len() && self.bytes[self.pos] == b'\n' {
                    self.pos += 1;
                    self.line += 1;
                }
                continue;
            }
            break;
        }
    }

    fn line_ends_with_whitespace(&self, from: usize) -> bool {
        for &c in self.bytes.get(from..).unwrap_or(&[]) {
            match c {
                b' ' | b'\t' | b'\r' => {}
                b'\n' => return true,
                _ => return false,
            }
        }
        true
    }

    fn scan_number(&mut self) -> Result<(), LexError> {
        let start = self.pos;
        let mut is_float = false;
        while self.pos < self.bytes.len() && self.bytes[self.pos].is_ascii_digit() {
            self.pos += 1;
        }
        if self.pos + 1 < self.bytes.len()
            && self.bytes[self.pos] == b'.'
            && self.bytes[self.pos + 1].is_ascii_digit()
        {
            is_float = true;
            self.pos += 1;
            while self.pos < self.bytes.len() && self.bytes[self.pos].is_ascii_digit() {
                self.pos += 1;
            }
        }
        if self.pos < self.bytes.len() && (self.bytes[self.pos] | 0x20) == b'e' {
            let mut j = self.pos + 1;
            if j < self.bytes.len() && (self.bytes[j] == b'+' || self.bytes[j] == b'-') {
                j += 1;
            }
            if j < self.bytes.len() && self.bytes[j].is_ascii_digit() {
                is_float = true;
                self.pos = j;
                while self.pos < self.bytes.len() && self.bytes[self.pos].is_ascii_digit() {
                    self.pos += 1;
                }
            }
        }
        let text = &self.src[start..self.pos];
        let line = self.line;
        if is_float {
            match text.parse::<f64>() {
                Ok(f) => {
                    let mut t = Token::simple(Kind::Float, text, line);
                    t.num_float = f;
                    self.tokens.push(t);
                }
                Err(_) => {
                    return Err(LexError { msg: "invalid number".into(), line });
                }
            }
        } else {
            match text.parse::<i64>() {
                Ok(n) => {
                    let mut t = Token::simple(Kind::Int, text, line);
                    t.num_int = n;
                    self.tokens.push(t);
                }
                Err(_) => {
                    return Err(LexError { msg: "integer literal too large".into(), line });
                }
            }
        }
        Ok(())
    }

    fn scan_ident(&mut self) {
        let start = self.pos;
        while self.pos < self.bytes.len()
            && (self.bytes[self.pos].is_ascii_alphanumeric() || self.bytes[self.pos] == b'_')
        {
            self.pos += 1;
        }
        let lower = self.src[start..self.pos].to_ascii_lowercase();
        let kind = keyword_kind(&lower).unwrap_or(Kind::Ident);
        self.tokens.push(Token::simple(kind, lower, self.line));
    }

    fn scan_double_string(&mut self) -> Result<(), LexError> {
        let open_line = self.line;
        self.pos += 1;
        let mut segs: Vec<Seg> = Vec::new();
        let mut lit = String::new();
        loop {
            let c = match self.peek() {
                Some(c) => c,
                None => return Err(LexError { msg: "unterminated string".into(), line: open_line }),
            };
            if c == b'"' {
                self.pos += 1;
                break;
            }
            if c == b'\n' {
                return Err(LexError { msg: "unterminated string".into(), line: open_line });
            }
            if c == b'\\' {
                self.pos += 1;
                let e = match self.peek() {
                    Some(e) => e,
                    None => return Err(LexError { msg: "unterminated string".into(), line: open_line }),
                };
                match e {
                    b'n' => lit.push('\n'),
                    b't' => lit.push('\t'),
                    b'r' => lit.push('\r'),
                    b'\\' => lit.push('\\'),
                    b'"' => lit.push('"'),
                    b'$' => lit.push('$'),
                    _ => {
                        lit.push('\\');
                        lit.push(e as char);
                    }
                }
                self.pos += 1;
                continue;
            }
            if c == b'$' && self.peek_at(1) == Some(b'{') {
                if !lit.is_empty() {
                    segs.push(Seg::Text(std::mem::take(&mut lit)));
                }
                self.scan_interpolation(&mut segs)?;
                continue;
            }
            let ch_len = self.src[self.pos..].chars().next().map(|ch| ch.len_utf8()).unwrap_or(1);
            lit.push_str(&self.src[self.pos..self.pos + ch_len]);
            self.pos += ch_len;
        }
        if !lit.is_empty() {
            segs.push(Seg::Text(lit));
        }
        if segs.is_empty() {
            self.tokens.push(Token::simple(Kind::Str, "", open_line));
        } else if segs.len() == 1 {
            if let Seg::Text(t) = &segs[0] {
                self.tokens.push(Token::simple(Kind::Str, t.clone(), open_line));
            }
        } else {
            let mut t = Token::simple(Kind::InterpStr, "", open_line);
            t.segs = segs;
            self.tokens.push(t);
        }
        Ok(())
    }

    fn scan_interpolation(&mut self, segs: &mut Vec<Seg>) -> Result<(), LexError> {
        let start = self.pos + 2;
        self.pos += 2;
        let mut depth: usize = 1;
        while self.pos < self.bytes.len() {
            let c = self.bytes[self.pos];
            if c == b'{' {
                depth += 1;
            }
            if c == b'}' {
                depth -= 1;
                if depth == 0 {
                    break;
                }
            }
            self.advance();
        }
        if self.pos >= self.bytes.len() {
            return Err(LexError {
                msg: "unterminated ${...} interpolation".into(),
                line: self.line,
            });
        }
        let expr_src = self.src[start..self.pos].to_string();
        self.pos += 1;
        segs.push(Seg::ExprSrc(expr_src));
        Ok(())
    }

    fn scan_triple_string(&mut self, quote: u8) -> Result<(), LexError> {
        let open_line = self.line;
        self.pos += 3;
        let start = self.pos;
        while self.pos < self.bytes.len() {
            if self.bytes[self.pos] == quote
                && self.bytes.get(self.pos + 1) == Some(&quote)
                && self.bytes.get(self.pos + 2) == Some(&quote)
            {
                let content = self.src[start..self.pos].to_string();
                self.pos += 3;
                self.tokens.push(Token::simple(Kind::Str, content, open_line));
                return Ok(());
            }
            self.advance();
        }
        Err(LexError { msg: "unterminated triple-quoted string".into(), line: open_line })
    }
}
