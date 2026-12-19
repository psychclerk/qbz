//! Runtime values for QBZ.
use std::cell::RefCell;
use std::collections::HashMap;
use std::rc::Rc;

pub type ListRef = Rc<RefCell<Vec<Value>>>;
pub type DictRef = Rc<RefCell<DictVal>>;

#[derive(Default)]
pub struct DictVal {
    pub items: Vec<(String, Value)>,
}

impl DictVal {
    pub fn get(&self, key: &str) -> Option<&Value> {
        self.items.iter().find(|(k, _)| k == key).map(|(_, v)| v)
    }
    pub fn put(&mut self, key: String, v: Value) {
        for (k, slot) in self.items.iter_mut() {
            if *k == key {
                *slot = v;
                return;
            }
        }
        self.items.push((key, v));
    }
    pub fn put_if_exists(&mut self, key: String, v: Value) -> bool {
        for (k, slot) in self.items.iter_mut() {
            if *k == key {
                *slot = v;
                return true;
            }
        }
        false
    }
    pub fn remove(&mut self, key: &str) -> bool {
        let before = self.items.len();
        self.items.retain(|(k, _)| k != key);
        self.items.len() != before
    }
    pub fn contains(&self, key: &str) -> bool {
        self.items.iter().any(|(k, _)| k == key)
    }
    pub fn len(&self) -> usize {
        self.items.len()
    }
}

#[derive(Clone, Copy, PartialEq)]
pub struct DateVal {
    pub year: i32,
    pub month: u8,
    pub day: u8,
}

#[derive(Clone, Copy, PartialEq)]
pub struct TimeVal {
    pub hour: u8,
    pub minute: u8,
    pub second: u8,
}

pub struct FileHandle {
    pub file: std::fs::File,
    pub read_mode: bool,
    pub open: bool,
    pub eof: bool,
}

pub struct DbHandle {
    pub conn: rusqlite::Connection,
    pub open: bool,
}

#[derive(Clone, Copy, PartialEq, Eq)]
pub enum ControlKind {
    Label,
    Textbox,
    Numberbox,
    Textarea,
    Checkbox,
    Radiobutton,
    Dropdown,
    Listbox,
    Table,
    Progress,
    Slider,
    Statusbar,
}

/// A GUI control. `buf` is the live text the widget edits; `text` mirrors it
/// (and holds label/status text) so handlers see the current value.
#[derive(Clone)]
pub struct Control {
    pub kind: ControlKind,
    pub name: String,
    pub prompt: String,
    pub text: String,
    pub number: f64,
    pub checked: bool,
    pub items: Option<ListRef>,
    pub handler: Option<String>,
    pub fg_color: Option<u32>,
    pub bg_color: Option<u32>,
    pub buf: String,
    pub choice: usize,
    pub select: i64,
}

impl Control {
    pub fn new(kind: ControlKind, name: &str) -> Control {
        Control {
            kind,
            name: name.to_string(),
            prompt: String::new(),
            text: String::new(),
            number: 0.0,
            checked: false,
            items: None,
            handler: None,
            fg_color: None,
            bg_color: None,
            buf: String::new(),
            choice: 0,
            select: -1,
        }
    }
}

pub type ControlRef = Rc<RefCell<Control>>;

pub struct Instance {
    pub class: Rc<ClassDef>,
    pub fields: DictRef,
}

pub type InstanceRef = Rc<Instance>;

#[derive(Clone)]
pub enum Value {
    Integer(i64),
    Float(f64),
    Str(Rc<String>),
    Bool(bool),
    Null,
    List(ListRef),
    Dict(DictRef),
    Instance(InstanceRef),
    File(Rc<RefCell<FileHandle>>),
    Db(Rc<RefCell<DbHandle>>),
    Control(ControlRef),
    Date(DateVal),
    Time(TimeVal),
}

impl Value {
    pub fn str(s: impl Into<String>) -> Value {
        Value::Str(Rc::new(s.into()))
    }

    pub fn is_number(&self) -> bool {
        matches!(self, Value::Integer(_) | Value::Float(_))
    }

    pub fn as_float(&self) -> f64 {
        match self {
            Value::Integer(i) => *i as f64,
            Value::Float(f) => *f,
            _ => 0.0,
        }
    }

    pub fn type_name(&self) -> &'static str {
        match self {
            Value::Integer(_) => "INTEGER",
            Value::Float(_) => "FLOAT",
            Value::Str(_) => "STRING",
            Value::Bool(_) => "BOOL",
            Value::Null => "NULL",
            Value::List(_) => "LIST",
            Value::Dict(_) => "DICT",
            Value::Instance(_) => "OBJECT",
            Value::File(_) => "FILE",
            Value::Db(_) => "DATABASE",
            Value::Control(_) => "CONTROL",
            Value::Date(_) => "DATE",
            Value::Time(_) => "TIME",
        }
    }

    pub fn equals(&self, other: &Value) -> bool {
        match self {
            Value::Integer(a) => match other {
                Value::Integer(b) => a == b,
                Value::Float(b) => (*a as f64) == *b,
                _ => false,
            },
            Value::Float(a) => match other {
                Value::Integer(b) => *a == (*b as f64),
                Value::Float(b) => a == b,
                _ => false,
            },
            Value::Str(a) => matches!(other, Value::Str(b) if a == b),
            Value::Bool(a) => matches!(other, Value::Bool(b) if a == b),
            Value::Null => matches!(other, Value::Null),
            _ => false,
        }
    }

    /// Converts a float to an i64, returning None when the value is NaN or
    /// outside the i64 range instead of panicking or wrapping.
    pub fn safe_int_from_float(f: f64) -> Option<i64> {
        if f.is_nan() {
            return None;
        }
        if f >= 9223372036854775808.0 || f < -9223372036854775808.0 {
            return None;
        }
        Some(f as i64)
    }
}

pub struct Param {
    pub name: String,
    pub ty: Option<String>,
    pub default: Option<Box<Expr>>,
}

pub struct FuncDef {
    pub name: String,
    pub params: Vec<Param>,
    pub body: Vec<Stmt>,
    pub is_function: bool,
    pub line: u32,
}

pub struct Field {
    pub name: String,
    pub ty: Option<String>,
    pub init: Option<Box<Expr>>,
}

pub struct ClassDef {
    pub name: String,
    pub fields: Vec<Field>,
    pub methods: Vec<Rc<FuncDef>>,
    pub line: u32,
}

pub struct ModuleDef {
    pub name: String,
    pub funcs: Vec<Rc<FuncDef>>,
    pub line: u32,
}

pub type ClassMap = HashMap<String, Rc<ClassDef>>;

// ---------- AST ----------

#[derive(Clone, Copy, PartialEq)]
pub enum BinOp {
    Add,
    Sub,
    Mul,
    Div,
    Mod,
    Pow,
    Eq,
    Neq,
    Lt,
    Gt,
    Le,
    Ge,
    And,
    Or,
}

#[derive(Clone, Copy)]
pub enum UnOp {
    Neg,
    Not,
}

#[derive(Clone)]
pub enum InterpPart {
    Text(String),
    Expr(Box<Expr>),
}

#[derive(Clone)]
pub struct Arg {
    pub name: Option<String>,
    pub value: Box<Expr>,
}

#[derive(Clone)]
pub struct Expr {
    pub node: ExprNode,
    pub line: u32,
}

#[derive(Clone)]
pub enum ExprNode {
    IntLit(i64),
    FloatLit(f64),
    StrLit(String),
    BoolLit(bool),
    Null,
    Interp(Vec<InterpPart>),
    Ident(String),
    ListLit(Vec<Box<Expr>>),
    Binary { op: BinOp, lhs: Box<Expr>, rhs: Box<Expr> },
    Unary { op: UnOp, operand: Box<Expr> },
    Call { callee: Box<Expr>, args: Vec<Arg> },
    Index { obj: Box<Expr>, idx: Box<Expr> },
    Member { obj: Box<Expr>, name: String },
    New { class: String, args: Vec<Arg> },
    ParseExpr { value: Box<Expr>, ty: String },
}

#[derive(Clone)]
pub struct IfClause {
    pub cond: Box<Expr>,
    pub body: Vec<Stmt>,
}

#[derive(Clone)]
pub struct CaseValue {
    pub lo: Box<Expr>,
    pub hi: Option<Box<Expr>>,
}

#[derive(Clone)]
pub struct SelectCase {
    pub values: Vec<CaseValue>,
    pub body: Vec<Stmt>,
}

#[derive(Clone, Copy, PartialEq)]
pub enum GuiControlKind {
    Label,
    Textbox,
    Numberbox,
    Textarea,
    Checkbox,
    Radiobutton,
    Dropdown,
    Listbox,
    Table,
    Progress,
    Slider,
    Statusbar,
}

#[derive(Clone)]
pub struct ControlDecl {
    pub kind: GuiControlKind,
    pub name: String,
    pub arg: Option<Box<Expr>>,
    pub line: u32,
}

#[derive(Clone)]
pub enum GuiItem {
    Vertical(Vec<Stmt>),
    Horizontal(Vec<Stmt>),
    Label(Box<Expr>),
    Control(ControlDecl),
    Button { text: Box<Expr>, handler: String },
}

#[derive(Clone, Copy)]
pub enum ExitKind {
    ForLoop,
    WhileLoop,
    DoLoop,
}

#[derive(Clone)]
pub enum Stmt {
    Dim(Decl),
    Let(Decl),
    Const(Decl),
    Assign { target: Box<Expr>, value: Box<Expr>, line: u32 },
    If { clauses: Vec<IfClause>, else_body: Option<Vec<Stmt>> },
    Select { subject: Box<Expr>, cases: Vec<SelectCase>, else_body: Option<Vec<Stmt>> },
    For { var_name: String, from: Box<Expr>, to: Box<Expr>, step: Option<Box<Expr>>, body: Vec<Stmt>, line: u32 },
    ForEach { var_name: String, iterable: Box<Expr>, body: Vec<Stmt>, line: u32 },
    While { cond: Box<Expr>, body: Vec<Stmt> },
    DoWhile { cond: Box<Expr>, body: Vec<Stmt> },
    DoLoop { body: Vec<Stmt> },
    Exit(ExitKind),
    FuncDef(Rc<FuncDef>),
    ClassDef(Rc<ClassDef>),
    ModuleDef(Rc<ModuleDef>),
    Return(Option<Box<Expr>>),
    Print { parts: Vec<Box<Expr>>, newline: bool },
    Input { prompt: Option<Box<Expr>>, var_name: String, line: u32 },
    Cls,
    Locate { row: Box<Expr>, col: Box<Expr>, line: u32 },
    Color { fg: Option<Box<Expr>>, bg: Option<Box<Expr>>, reset: bool },
    Try { body: Vec<Stmt>, catch_var: String, catch_body: Vec<Stmt> },
    Shell { cmd: Box<Expr>, line: u32 },
    Include(String),
    Window { title: String },
    GuiBlock(GuiItem),
    ExprStmt(Box<Expr>),
}

#[derive(Clone)]
pub struct Decl {
    pub name: String,
    pub ty: Option<String>,
    pub init: Option<Box<Expr>>,
    pub line: u32,
}
