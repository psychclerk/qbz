//! Recursive-descent parser producing the AST in value.rs, including
//! INCLUDE expansion and interpolation sub-expression parsing.
use crate::lexer::{Kind, Lexer, Seg, Token};
use crate::value::*;
use std::collections::HashSet;
use std::rc::Rc;

pub struct ParseError {
    pub msg: String,
    pub line: u32,
}

pub struct Parser<'a> {
    toks: Vec<Token>,
    pos: usize,
    pub err: Option<ParseError>,
    loader: Option<&'a IncludeLoader>,
    depth: usize,
}

pub struct IncludeLoader {
    pub included: std::cell::RefCell<HashSet<String>>,
    pub base_dir: std::path::PathBuf,
}

impl IncludeLoader {
    pub fn new() -> IncludeLoader {
        IncludeLoader { included: std::cell::RefCell::new(HashSet::new()), base_dir: std::path::PathBuf::from(".") }
    }

    fn load(&self, from_dir: &std::path::Path, rel: &str) -> Result<(String, String, std::path::PathBuf), String> {
        let mut path = std::path::PathBuf::from(rel);
        if !path.is_absolute() && !from_dir.as_os_str().is_empty() {
            path = from_dir.join(&path);
        }
        if path.extension().is_none() {
            path.set_extension("bas");
        }
        let src = std::fs::read_to_string(&path).map_err(|_| format!("cannot include '{}'", path.display()))?;
        let canon = std::fs::canonicalize(&path)
            .map(|p| p.to_string_lossy().to_string())
            .unwrap_or_else(|_| path.to_string_lossy().to_string());
        let dir = path.parent().map(|p| p.to_path_buf()).unwrap_or_default();
        Ok((src, canon, dir))
    }
}

type PResult<T> = Result<T, ()>;

impl<'a> Parser<'a> {
    pub fn new(toks: Vec<Token>, loader: Option<&'a IncludeLoader>) -> Parser<'a> {
        Parser { toks, pos: 0, err: None, loader, depth: 0 }
    }

    fn peek(&self) -> &Token {
        &self.toks[self.pos.min(self.toks.len() - 1)]
    }

    fn peek_at(&self, off: usize) -> &Token {
        &self.toks[(self.pos + off).min(self.toks.len() - 1)]
    }

    fn next(&mut self) -> Token {
        let t = self.toks[self.pos.min(self.toks.len() - 1)].clone();
        if self.pos < self.toks.len() - 1 {
            self.pos += 1;
        }
        t
    }

    fn at(&self, k: Kind) -> bool {
        self.peek().kind == k
    }

    fn at_any(&self, kinds: &[Kind]) -> bool {
        kinds.contains(&self.peek().kind)
    }

    fn skip_newlines(&mut self) {
        while self.at(Kind::Newline) {
            self.next();
        }
    }

    fn fail(&mut self, msg: impl Into<String>) {
        if self.err.is_none() {
            self.err = Some(ParseError { msg: msg.into(), line: self.peek().line });
        }
    }

    fn expect(&mut self, k: Kind, what: &str) -> PResult<Token> {
        if self.at(k) {
            Ok(self.next())
        } else {
            self.fail(format!("expected {} found '{}'", what, self.peek().text));
            Err(())
        }
    }

    fn expect_ident(&mut self, what: &str) -> PResult<String> {
        if self.at(Kind::Ident) {
            Ok(self.next().text)
        } else {
            self.fail(format!("expected {}", what));
            Err(())
        }
    }

    fn expect_type_name(&mut self) -> PResult<String> {
        if self.at(Kind::Ident) {
            Ok(self.next().text)
        } else {
            self.fail("expected a type name");
            Err(())
        }
    }

    fn expect_line_end(&mut self) -> PResult<()> {
        if self.at(Kind::Newline) {
            self.next();
            Ok(())
        } else if self.at(Kind::Eof) {
            Ok(())
        } else {
            self.fail(format!("unexpected '{}' at end of statement", self.peek().text));
            Err(())
        }
    }

    fn expr(&mut self, node: ExprNode, line: u32) -> Box<Expr> {
        Box::new(Expr { node, line })
    }

    fn stmt_box(&mut self, s: Stmt) -> Box<Stmt> {
        Box::new(s)
    }

    pub fn parse_program(&mut self) -> Result<Vec<Stmt>, ParseError> {
        let mut stmts = self.parse_stmts_until_eof();
        if let Some(pe) = self.err.take() {
            return Err(pe);
        }
        stmts = self.expand_includes(stmts)?;
        Ok(stmts)
    }

    fn parse_stmts_until_eof(&mut self) -> Vec<Stmt> {
        let mut out = Vec::new();
        self.skip_newlines();
        while !self.at(Kind::Eof) {
            match self.parse_statement() {
                Ok(s) => out.push(*s),
                Err(()) => break,
            }
            self.skip_newlines();
        }
        out
    }

    fn expand_includes(&mut self, stmts: Vec<Stmt>) -> Result<Vec<Stmt>, ParseError> {
        let mut out = Vec::new();
        for s in stmts {
            let path = match &s {
                Stmt::Include(path) => path.clone(),
                _ => {
                    out.push(s);
                    continue;
                }
            };
            let loader = match self.loader {
                Some(l) => l,
                None => {
                    out.push(s);
                    continue;
                }
            };
            if self.depth > 32 {
                return Err(ParseError { msg: "INCLUDE nesting too deep".into(), line: 0 });
            }
            let (src, canon, dir) = match loader.load(&loader.base_dir, &path) {
                Ok(v) => v,
                Err(msg) => return Err(ParseError { msg, line: 0 }),
            };
            if loader.included.borrow().contains(&canon) {
                continue;
            }
            loader.included.borrow_mut().insert(canon);
            let toks = match Lexer::new(&src).tokenize() {
                Ok(t) => t,
                Err(le) => {
                    return Err(ParseError {
                        msg: format!("lexical error in included file '{}': {}", path, le.msg),
                        line: le.line,
                    })
                }
            };
            let mut sub = Parser::new(toks, Some(loader));
            sub.depth = self.depth + 1;
            let included = sub.parse_program().map_err(|mut pe| {
                pe.msg = format!("{} (in included file '{}')", pe.msg, path);
                pe
            })?;
            out.extend(included);
        }
        Ok(out)
    }

    fn parse_statement(&mut self) -> PResult<Box<Stmt>> {
        let t = self.peek().clone();
        match t.kind {
            Kind::KwDim | Kind::KwLet | Kind::KwConst => self.parse_decl(),
            Kind::KwIf => self.parse_if(),
            Kind::KwSelect => self.parse_select(),
            Kind::KwFor => self.parse_for(),
            Kind::KwWhile => self.parse_while(),
            Kind::KwDo => self.parse_do(),
            Kind::KwExit => {
                self.next();
                if self.at(Kind::KwFor) {
                    self.next();
                    Ok(self.stmt_box(Stmt::Exit(ExitKind::ForLoop)))
                } else if self.at(Kind::KwWhile) {
                    self.next();
                    Ok(self.stmt_box(Stmt::Exit(ExitKind::WhileLoop)))
                } else if self.at(Kind::KwDo) {
                    self.next();
                    Ok(self.stmt_box(Stmt::Exit(ExitKind::DoLoop)))
                } else {
                    self.fail("expected FOR, WHILE or DO after EXIT");
                    Err(())
                }
            }
            Kind::KwSub | Kind::KwFunction => self.parse_func_def(),
            Kind::KwReturn => {
                self.next();
                if self.at(Kind::Newline) || self.at(Kind::Eof) {
                    return Ok(self.stmt_box(Stmt::Return(None)));
                }
                let v = self.parse_expression()?;
                self.expect_line_end()?;
                Ok(self.stmt_box(Stmt::Return(Some(v))))
            }
            Kind::KwPrint => self.parse_print(),
            Kind::KwInput => self.parse_input(),
            Kind::KwCls => {
                self.next();
                self.expect_line_end()?;
                Ok(self.stmt_box(Stmt::Cls))
            }
            Kind::KwLocate => {
                self.next();
                let row = self.parse_expression()?;
                self.expect(Kind::Comma, "',' in LOCATE")?;
                let col = self.parse_expression()?;
                self.expect_line_end()?;
                Ok(self.stmt_box(Stmt::Locate { row, col, line: t.line }))
            }
            Kind::KwColor => self.parse_color(),
            Kind::KwTry => self.parse_try(),
            Kind::KwInclude => {
                self.next();
                let p = self.expect(Kind::Str, "a file path string after INCLUDE")?;
                self.expect_line_end()?;
                Ok(self.stmt_box(Stmt::Include(p.text)))
            }
            Kind::KwImport => {
                self.next();
                self.expect_ident("a module name after IMPORT")?;
                self.expect_line_end()?;
                Ok(self.stmt_box(Stmt::Include(String::new())))
            }
            Kind::KwShell => {
                self.next();
                let cmd = self.parse_expression()?;
                if self.at(Kind::Ident) && self.peek().text == "wait" {
                    self.next();
                }
                self.expect_line_end()?;
                Ok(self.stmt_box(Stmt::Shell { cmd, line: t.line }))
            }
            Kind::KwWindow => {
                self.next();
                let p = self.expect(Kind::Str, "a title string after WINDOW")?;
                self.expect_line_end()?;
                Ok(self.stmt_box(Stmt::Window { title: p.text }))
            }
            Kind::KwGui => self.parse_gui_block(),
            Kind::KwClass => self.parse_class(),
            Kind::KwModule => self.parse_module(),
            _ => self.parse_expr_statement(),
        }
    }

    fn parse_decl(&mut self) -> PResult<Box<Stmt>> {
        let kw = self.next().kind;
        let name = self.expect_ident("a variable name")?;
        let mut ty = None;
        if self.at(Kind::KwAs) {
            self.next();
            ty = Some(self.expect_type_name()?);
        }
        let mut init = None;
        if self.at(Kind::Eq) {
            self.next();
            init = Some(self.parse_expression()?);
        }
        self.expect_line_end()?;
        let decl = Decl { name, ty, init, line: self.peek().line };
        Ok(self.stmt_box(match kw {
            Kind::KwDim => Stmt::Dim(decl),
            Kind::KwLet => Stmt::Let(decl),
            _ => Stmt::Const(decl),
        }))
    }

    fn parse_if(&mut self) -> PResult<Box<Stmt>> {
        self.expect(Kind::KwIf, "IF")?;
        let mut clauses = Vec::new();
        loop {
            let cond = self.parse_expression()?;
            self.expect(Kind::KwThen, "THEN")?;
            if self.at(Kind::Newline) {
                self.skip_newlines();
                let body = self.parse_block(&[Kind::KwElseif, Kind::KwElse, Kind::KwEnd])?;
                clauses.push(IfClause { cond, body });
            } else {
                let s = self.parse_statement()?;
                clauses.push(IfClause { cond, body: vec![*s] });
                return Ok(self.stmt_box(Stmt::If { clauses, else_body: None }));
            }
            if self.at(Kind::KwElseif) {
                self.next();
                continue;
            }
            break;
        }
        let mut else_body = None;
        if self.at(Kind::KwElse) {
            self.next();
            self.skip_newlines();
            else_body = Some(self.parse_block(&[Kind::KwEnd])?);
        }
        self.expect(Kind::KwEnd, "END")?;
        self.expect(Kind::KwIf, "IF after END")?;
        self.expect_line_end()?;
        Ok(self.stmt_box(Stmt::If { clauses, else_body }))
    }

    fn parse_select(&mut self) -> PResult<Box<Stmt>> {
        self.expect(Kind::KwSelect, "SELECT")?;
        self.expect(Kind::KwCase, "CASE after SELECT")?;
        let subject = self.parse_expression()?;
        self.expect_line_end()?;
        let mut cases = Vec::new();
        let mut else_body = None;
        while !self.at(Kind::KwEnd) {
            if self.at(Kind::KwCase) {
                self.next();
                if self.at(Kind::KwElse) {
                    self.next();
                    self.skip_newlines();
                    else_body = Some(self.parse_block(&[Kind::KwCase, Kind::KwEnd])?);
                    continue;
                }
                let mut values = Vec::new();
                loop {
                    let lo = self.parse_expression()?;
                    let mut hi = None;
                    if self.at(Kind::KwTo) {
                        self.next();
                        hi = Some(self.parse_expression()?);
                    }
                    values.push(CaseValue { lo, hi });
                    if self.at(Kind::Comma) {
                        self.next();
                        continue;
                    }
                    break;
                }
                self.expect_line_end()?;
                let body = self.parse_block(&[Kind::KwCase, Kind::KwEnd])?;
                cases.push(SelectCase { values, body });
                continue;
            }
            self.fail("expected CASE inside SELECT");
            return Err(());
        }
        self.expect(Kind::KwEnd, "END")?;
        self.expect(Kind::KwSelect, "SELECT after END")?;
        self.expect_line_end()?;
        Ok(self.stmt_box(Stmt::Select { subject, cases, else_body }))
    }

    fn parse_for(&mut self) -> PResult<Box<Stmt>> {
        let line = self.peek().line;
        self.expect(Kind::KwFor, "FOR")?;
        if self.at(Kind::KwEach) {
            self.next();
            let name = self.expect_ident("a loop variable")?;
            self.expect(Kind::KwIn, "IN")?;
            let iterable = self.parse_expression()?;
            self.expect_line_end()?;
            let body = self.parse_block(&[Kind::KwNext])?;
            self.expect(Kind::KwNext, "NEXT")?;
            if self.at(Kind::Ident) {
                self.next();
            }
            self.expect_line_end()?;
            return Ok(self.stmt_box(Stmt::ForEach { var_name: name, iterable, body, line }));
        }
        let name = self.expect_ident("a loop variable")?;
        self.expect(Kind::Eq, "'=' in FOR")?;
        let from = self.parse_expression()?;
        self.expect(Kind::KwTo, "TO")?;
        let to = self.parse_expression()?;
        let mut step = None;
        if self.at(Kind::KwStep) {
            self.next();
            step = Some(self.parse_expression()?);
        }
        self.expect_line_end()?;
        let body = self.parse_block(&[Kind::KwNext])?;
        self.expect(Kind::KwNext, "NEXT")?;
        if self.at(Kind::Ident) {
            self.next();
        }
        self.expect_line_end()?;
        Ok(self.stmt_box(Stmt::For { var_name: name, from, to, step, body, line }))
    }

    fn parse_while(&mut self) -> PResult<Box<Stmt>> {
        self.expect(Kind::KwWhile, "WHILE")?;
        let cond = self.parse_expression()?;
        self.expect_line_end()?;
        let body = self.parse_block(&[Kind::KwWend])?;
        self.expect(Kind::KwWend, "WEND")?;
        self.expect_line_end()?;
        Ok(self.stmt_box(Stmt::While { cond, body }))
    }

    fn parse_do(&mut self) -> PResult<Box<Stmt>> {
        self.expect(Kind::KwDo, "DO")?;
        let mut cond = None;
        if self.at(Kind::KwWhile) {
            self.next();
            cond = Some(self.parse_expression()?);
        }
        self.expect_line_end()?;
        let body = self.parse_block(&[Kind::KwLoop])?;
        self.expect(Kind::KwLoop, "LOOP")?;
        self.expect_line_end()?;
        Ok(self.stmt_box(match cond {
            Some(c) => Stmt::DoWhile { cond: c, body },
            None => Stmt::DoLoop { body },
        }))
    }

    fn parse_func_def(&mut self) -> PResult<Box<Stmt>> {
        let line = self.peek().line;
        let kw = self.next().kind;
        let name = self.expect_ident("a name")?;
        let mut params = Vec::new();
        if self.at(Kind::Lparen) {
            self.next();
            while !self.at(Kind::Rparen) {
                let pname = self.expect_ident("a parameter name")?;
                self.expect(Kind::KwAs, "AS")?;
                let pty = self.expect_type_name()?;
                let mut def = None;
                if self.at(Kind::Eq) {
                    self.next();
                    def = Some(self.parse_expression()?);
                }
                params.push(Param { name: pname, ty: Some(pty), default: def });
                if self.at(Kind::Comma) {
                    self.next();
                    continue;
                }
                break;
            }
            self.expect(Kind::Rparen, "')'")?;
        }
        if self.at(Kind::KwAs) {
            self.next();
            self.expect_type_name()?;
        }
        self.expect_line_end()?;
        let end_kind = if kw == Kind::KwSub { Kind::KwSub } else { Kind::KwFunction };
        let body = self.parse_block(&[Kind::KwEnd])?;
        self.expect(Kind::KwEnd, "END")?;
        self.expect(end_kind, if kw == Kind::KwSub { "SUB after END" } else { "FUNCTION after END" })?;
        self.expect_line_end()?;
        Ok(self.stmt_box(Stmt::FuncDef(Rc::new(FuncDef {
            name,
            params,
            body,
            is_function: kw == Kind::KwFunction,
            line,
        }))))
    }

    fn parse_class(&mut self) -> PResult<Box<Stmt>> {
        let line = self.peek().line;
        self.expect(Kind::KwClass, "CLASS")?;
        let name = self.expect_ident("a class name")?;
        self.expect_line_end()?;
        let mut fields = Vec::new();
        let mut methods = Vec::new();
        while !self.at(Kind::KwEnd) {
            self.skip_newlines();
            if self.at(Kind::KwEnd) {
                break;
            }
            if self.at(Kind::KwDim) {
                self.next();
                let fname = self.expect_ident("a field name")?;
                let mut fty = None;
                if self.at(Kind::KwAs) {
                    self.next();
                    fty = Some(self.expect_type_name()?);
                }
                let mut finit = None;
                if self.at(Kind::Eq) {
                    self.next();
                    finit = Some(self.parse_expression()?);
                }
                self.expect_line_end()?;
                fields.push(Field { name: fname, ty: fty, init: finit });
                continue;
            }
            if self.at(Kind::KwSub) || self.at(Kind::KwFunction) {
                let s = self.parse_func_def()?;
                if let Stmt::FuncDef(f) = &*s {
                    methods.push(f.clone());
                }
                continue;
            }
            self.fail("expected DIM, SUB or FUNCTION inside CLASS");
            return Err(());
        }
        self.expect(Kind::KwEnd, "END")?;
        self.expect(Kind::KwClass, "CLASS after END")?;
        self.expect_line_end()?;
        Ok(self.stmt_box(Stmt::ClassDef(Rc::new(ClassDef { name, fields, methods, line }))))
    }

    fn parse_module(&mut self) -> PResult<Box<Stmt>> {
        let line = self.peek().line;
        self.expect(Kind::KwModule, "MODULE")?;
        let name = self.expect_ident("a module name")?;
        self.expect_line_end()?;
        let mut funcs = Vec::new();
        while !self.at(Kind::KwEnd) {
            self.skip_newlines();
            if self.at(Kind::KwEnd) {
                break;
            }
            if self.at(Kind::KwSub) || self.at(Kind::KwFunction) {
                let s = self.parse_func_def()?;
                if let Stmt::FuncDef(f) = &*s {
                    funcs.push(f.clone());
                }
                continue;
            }
            self.fail("expected SUB or FUNCTION inside MODULE");
            return Err(());
        }
        self.expect(Kind::KwEnd, "END")?;
        self.expect(Kind::KwModule, "MODULE after END")?;
        self.expect_line_end()?;
        Ok(self.stmt_box(Stmt::ModuleDef(Rc::new(ModuleDef { name, funcs, line }))))
    }

    fn parse_print(&mut self) -> PResult<Box<Stmt>> {
        self.expect(Kind::KwPrint, "PRINT")?;
        let mut parts = Vec::new();
        let mut newline = true;
        if !(self.at(Kind::Newline) || self.at(Kind::Eof)) {
            loop {
                let e = self.parse_expression()?;
                parts.push(e);
                if self.at(Kind::Semi) {
                    self.next();
                    if self.at(Kind::Newline) || self.at(Kind::Eof) {
                        newline = false;
                        break;
                    }
                    continue;
                }
                break;
            }
        } else {
            parts.push(self.expr(ExprNode::StrLit(String::new()), self.peek().line));
        }
        self.expect_line_end()?;
        Ok(self.stmt_box(Stmt::Print { parts, newline }))
    }

    fn parse_input(&mut self) -> PResult<Box<Stmt>> {
        let line = self.peek().line;
        self.expect(Kind::KwInput, "INPUT")?;
        let mut prompt = None;
        if self.at(Kind::Str) || self.at(Kind::InterpStr) {
            prompt = Some(self.parse_expression()?);
            if self.at(Kind::Comma) {
                self.next();
            }
        }
        let name = self.expect_ident("a variable name")?;
        self.expect_line_end()?;
        Ok(self.stmt_box(Stmt::Input { prompt, var_name: name, line }))
    }

    fn parse_color(&mut self) -> PResult<Box<Stmt>> {
        self.expect(Kind::KwColor, "COLOR")?;
        if self.at(Kind::KwReset) {
            self.next();
            self.expect_line_end()?;
            return Ok(self.stmt_box(Stmt::Color { fg: None, bg: None, reset: true }));
        }
        let fg = self.parse_expression()?;
        let mut bg = None;
        if self.at(Kind::Comma) {
            self.next();
            bg = Some(self.parse_expression()?);
        }
        self.expect_line_end()?;
        Ok(self.stmt_box(Stmt::Color { fg: Some(fg), bg, reset: false }))
    }

    fn parse_try(&mut self) -> PResult<Box<Stmt>> {
        self.expect(Kind::KwTry, "TRY")?;
        self.expect_line_end()?;
        let body = self.parse_block(&[Kind::KwCatch])?;
        self.expect(Kind::KwCatch, "CATCH")?;
        let catch_var = self.expect_ident("an error variable after CATCH")?;
        self.expect_line_end()?;
        let catch_body = self.parse_block(&[Kind::KwEnd])?;
        self.expect(Kind::KwEnd, "END")?;
        self.expect(Kind::KwTry, "TRY after END")?;
        self.expect_line_end()?;
        Ok(self.stmt_box(Stmt::Try { body, catch_var, catch_body }))
    }

    fn parse_gui_block(&mut self) -> PResult<Box<Stmt>> {
        let _line = self.peek().line;
        self.expect(Kind::KwGui, "GUI")?;
        self.expect(Kind::Dot, "'.' after GUI")?;
        let kind = self.expect_ident("a GUI statement")?;

        if kind == "end" {
            self.fail("GUI.END without a matching GUI.VERTICAL");
            return Err(());
        }

        if matches!(kind.as_str(), "vertical" | "panel" | "tabs" | "horizontal") {
            let horizontal = kind == "horizontal";
            self.expect_line_end()?;
            let mut children = Vec::new();
            self.skip_newlines();
            while !self.at(Kind::Eof) {
                if self.is_gui_end() {
                    self.next();
                    self.next();
                    self.next();
                    self.expect_line_end()?;
                    break;
                }
                if self.at(Kind::Newline) {
                    self.skip_newlines();
                    continue;
                }
                let child = if self.at(Kind::KwGui) {
                    self.parse_gui_block()?
                } else {
                    self.parse_statement()?
                };
                children.push(*child);
                self.skip_newlines();
            }
            return Ok(self.stmt_box(if horizontal {
                Stmt::GuiBlock(GuiItem::Horizontal(children))
            } else {
                Stmt::GuiBlock(GuiItem::Vertical(children))
            }));
        }

        if kind == "label" {
            if self.at(Kind::Ident) {
                let name = self.next().text;
                self.expect_line_end()?;
                return Ok(self.stmt_box(Stmt::GuiBlock(GuiItem::Control(ControlDecl {
                    kind: GuiControlKind::Label,
                    name,
                    arg: None,
                    line: _line,
                }))));
            }
            let e = self.parse_expression()?;
            self.expect_line_end()?;
            return Ok(self.stmt_box(Stmt::GuiBlock(GuiItem::Label(e))));
        }

        if kind == "button" {
            let text = self.parse_expression()?;
            self.expect(Kind::Comma, "',' then handler name after BUTTON text")?;
            let handler = self.expect_ident("a SUB name as button handler")?;
            self.expect_line_end()?;
            return Ok(self.stmt_box(Stmt::GuiBlock(GuiItem::Button { text, handler })));
        }

        if kind == "menu" {
            while !self.at(Kind::Newline) && !self.at(Kind::Eof) {
                self.next();
            }
            self.expect_line_end()?;
            return Ok(self.stmt_box(Stmt::GuiBlock(GuiItem::Vertical(Vec::new()))));
        }

        let ck = match kind.as_str() {
            "textbox" => GuiControlKind::Textbox,
            "numberbox" => GuiControlKind::Numberbox,
            "textarea" => GuiControlKind::Textarea,
            "checkbox" => GuiControlKind::Checkbox,
            "radiobutton" => GuiControlKind::Radiobutton,
            "dropdown" => GuiControlKind::Dropdown,
            "listbox" => GuiControlKind::Listbox,
            "table" => GuiControlKind::Table,
            "progress" => GuiControlKind::Progress,
            "slider" => GuiControlKind::Slider,
            "statusbar" => GuiControlKind::Statusbar,
            _ => {
                self.fail(format!("unknown GUI control '{}'", kind));
                return Err(());
            }
        };

        let name = self.expect_ident("a control variable name")?;
        let mut arg = None;
        if self.at(Kind::Comma) {
            self.next();
            arg = Some(self.parse_expression()?);
        }
        self.expect_line_end()?;
        Ok(self.stmt_box(Stmt::GuiBlock(GuiItem::Control(ControlDecl { kind: ck, name, arg, line: _line }))))
    }

    fn is_gui_end(&self) -> bool {
        self.at(Kind::KwGui)
            && self.peek_at(1).kind == Kind::Dot
            && self.peek_at(2).kind == Kind::KwEnd
    }

    fn parse_expr_statement(&mut self) -> PResult<Box<Stmt>> {
        let line = self.peek().line;
        let first = self.parse_postfix_expr()?;
        if self.at(Kind::Eq) {
            self.next();
            let value = self.parse_expression()?;
            self.expect_line_end()?;
            return Ok(self.stmt_box(Stmt::Assign { target: first, value, line }));
        }
        self.expect_line_end()?;
        Ok(self.stmt_box(Stmt::ExprStmt(first)))
    }

    fn parse_block(&mut self, terminators: &[Kind]) -> PResult<Vec<Stmt>> {
        let mut stmts = Vec::new();
        self.skip_newlines();
        while !self.at_any(terminators) && !self.at(Kind::Eof) {
            let s = self.parse_statement()?;
            stmts.push(*s);
            self.skip_newlines();
        }
        Ok(stmts)
    }

    // ----- expressions -----

    pub fn parse_expression(&mut self) -> PResult<Box<Expr>> {
        self.parse_or()
    }

    fn parse_or(&mut self) -> PResult<Box<Expr>> {
        let mut lhs = self.parse_and()?;
        while self.at(Kind::KwOr) {
            let line = self.peek().line;
            self.next();
            let rhs = self.parse_and()?;
            lhs = self.expr(ExprNode::Binary { op: BinOp::Or, lhs, rhs }, line);
        }
        Ok(lhs)
    }

    fn parse_and(&mut self) -> PResult<Box<Expr>> {
        let mut lhs = self.parse_not()?;
        while self.at(Kind::KwAnd) {
            let line = self.peek().line;
            self.next();
            let rhs = self.parse_not()?;
            lhs = self.expr(ExprNode::Binary { op: BinOp::And, lhs, rhs }, line);
        }
        Ok(lhs)
    }

    fn parse_not(&mut self) -> PResult<Box<Expr>> {
        if self.at(Kind::KwNot) {
            let line = self.peek().line;
            self.next();
            let operand = self.parse_not()?;
            return Ok(self.expr(ExprNode::Unary { op: UnOp::Not, operand }, line));
        }
        self.parse_comparison()
    }

    fn parse_comparison(&mut self) -> PResult<Box<Expr>> {
        let mut lhs = self.parse_additive()?;
        loop {
            let op = match self.peek().kind {
                Kind::Eq => BinOp::Eq,
                Kind::Neq => BinOp::Neq,
                Kind::Lt => BinOp::Lt,
                Kind::Gt => BinOp::Gt,
                Kind::Le => BinOp::Le,
                Kind::Ge => BinOp::Ge,
                _ => return Ok(lhs),
            };
            let line = self.peek().line;
            self.next();
            let rhs = self.parse_additive()?;
            lhs = self.expr(ExprNode::Binary { op, lhs, rhs }, line);
        }
    }

    fn parse_additive(&mut self) -> PResult<Box<Expr>> {
        let mut lhs = self.parse_multiplicative()?;
        loop {
            let op = match self.peek().kind {
                Kind::Plus => BinOp::Add,
                Kind::Minus => BinOp::Sub,
                _ => return Ok(lhs),
            };
            let line = self.peek().line;
            self.next();
            let rhs = self.parse_multiplicative()?;
            lhs = self.expr(ExprNode::Binary { op, lhs, rhs }, line);
        }
    }

    fn parse_multiplicative(&mut self) -> PResult<Box<Expr>> {
        let mut lhs = self.parse_unary()?;
        loop {
            let op = match self.peek().kind {
                Kind::Star => BinOp::Mul,
                Kind::Slash => BinOp::Div,
                Kind::KwMod => BinOp::Mod,
                _ => return Ok(lhs),
            };
            let line = self.peek().line;
            self.next();
            let rhs = self.parse_unary()?;
            lhs = self.expr(ExprNode::Binary { op, lhs, rhs }, line);
        }
    }

    fn parse_unary(&mut self) -> PResult<Box<Expr>> {
        if self.at(Kind::Minus) {
            let line = self.peek().line;
            self.next();
            let operand = self.parse_unary()?;
            return Ok(self.expr(ExprNode::Unary { op: UnOp::Neg, operand }, line));
        }
        self.parse_power()
    }

    fn parse_power(&mut self) -> PResult<Box<Expr>> {
        let base = self.parse_postfix_expr()?;
        if self.at(Kind::Caret) {
            let line = self.peek().line;
            self.next();
            let exp = self.parse_unary()?;
            return Ok(self.expr(ExprNode::Binary { op: BinOp::Pow, lhs: base, rhs: exp }, line));
        }
        Ok(base)
    }

    fn parse_args(&mut self) -> PResult<Vec<Arg>> {
        let mut args = Vec::new();
        while !self.at(Kind::Rparen) {
            if self.peek().kind == Kind::Ident && self.peek_at(1).kind == Kind::Colon {
                let name = self.next().text;
                self.next();
                let v = self.parse_expression()?;
                args.push(Arg { name: Some(name), value: v });
            } else {
                let v = self.parse_expression()?;
                args.push(Arg { name: None, value: v });
            }
            if self.at(Kind::Comma) {
                self.next();
                continue;
            }
            break;
        }
        self.expect(Kind::Rparen, "')'")?;
        Ok(args)
    }

    fn parse_postfix_expr(&mut self) -> PResult<Box<Expr>> {
        let mut e = self.parse_primary()?;
        loop {
            if self.at(Kind::Dot) {
                self.next();
                let nt = self.peek().clone();
                if nt.kind != Kind::Ident && nt.kind != Kind::KwParse {
                    self.fail("expected a member name after '.'");
                    return Err(());
                }
                self.next();
                e = self.expr(ExprNode::Member { obj: e, name: nt.text }, nt.line);
                continue;
            }
            if self.at(Kind::Lbracket) {
                let line = e.line;
                self.next();
                let idx = self.parse_expression()?;
                self.expect(Kind::Rbracket, "']'")?;
                e = self.expr(ExprNode::Index { obj: e, idx }, line);
                continue;
            }
            if self.at(Kind::Lparen) {
                let line = self.peek().line;
                self.next();
                let args = self.parse_args()?;
                e = self.expr(ExprNode::Call { callee: e, args }, line);
                continue;
            }
            return Ok(e);
        }
    }

    fn parse_primary(&mut self) -> PResult<Box<Expr>> {
        let t = self.peek().clone();
        let line = t.line;
        match t.kind {
            Kind::Int => {
                self.next();
                Ok(self.expr(ExprNode::IntLit(t.num_int), line))
            }
            Kind::Float => {
                self.next();
                Ok(self.expr(ExprNode::FloatLit(t.num_float), line))
            }
            Kind::Str => {
                self.next();
                Ok(self.expr(ExprNode::StrLit(t.text), line))
            }
            Kind::InterpStr => {
                self.next();
                let mut parts = Vec::new();
                for seg in t.segs {
                    match seg {
                        Seg::Text(s) => parts.push(InterpPart::Text(s)),
                        Seg::ExprSrc(src) => {
                            let sub = self.parse_sub_expression(&src, line)?;
                            parts.push(InterpPart::Expr(sub));
                        }
                    }
                }
                Ok(self.expr(ExprNode::Interp(parts), line))
            }
            Kind::KwTrue => {
                self.next();
                Ok(self.expr(ExprNode::BoolLit(true), line))
            }
            Kind::KwFalse => {
                self.next();
                Ok(self.expr(ExprNode::BoolLit(false), line))
            }
            Kind::KwNull => {
                self.next();
                Ok(self.expr(ExprNode::Null, line))
            }
            Kind::Lparen => {
                self.next();
                let e = self.parse_expression()?;
                self.expect(Kind::Rparen, "')'")?;
                Ok(e)
            }
            Kind::Lbracket => {
                self.next();
                self.skip_newlines();
                let mut items = Vec::new();
                while !self.at(Kind::Rbracket) {
                    let e = self.parse_expression()?;
                    items.push(e);
                    if self.at(Kind::Comma) {
                        self.next();
                        continue;
                    }
                    break;
                }
                self.expect(Kind::Rbracket, "']'")?;
                Ok(self.expr(ExprNode::ListLit(items), line))
            }
            Kind::Ident => {
                self.next();
                Ok(self.expr(ExprNode::Ident(t.text), line))
            }
            Kind::KwNew => {
                self.next();
                let cname = self.expect_ident("a class name after NEW")?;
                let mut args = Vec::new();
                if self.at(Kind::Lparen) {
                    self.next();
                    args = self.parse_args()?;
                }
                Ok(self.expr(ExprNode::New { class: cname, args }, line))
            }
            Kind::KwParse => {
                self.next();
                self.expect(Kind::Lparen, "'(' after PARSE")?;
                let v = self.parse_expression()?;
                self.expect(Kind::KwAs, "AS")?;
                let ty = self.expect_type_name()?;
                self.expect(Kind::Rparen, "')'")?;
                Ok(self.expr(ExprNode::ParseExpr { value: v, ty }, line))
            }
            _ => {
                self.fail("expected an expression");
                Err(())
            }
        }
    }

    fn parse_sub_expression(&mut self, src: &str, line: u32) -> PResult<Box<Expr>> {
        let toks = Lexer::new(src).tokenize().map_err(|_| {
            self.fail("invalid interpolation expression");
        })?;
        let mut sub = Parser::new(toks, self.loader);
        let e = sub.parse_expression().map_err(|_| {
            self.fail(format!("invalid interpolation expression on line {}", line));
        })?;
        if let Some(pe) = sub.err {
            self.fail(format!("{} (in interpolation on line {})", pe.msg, line));
            return Err(());
        }
        Ok(e)
    }
}

