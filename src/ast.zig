pub const BinOp = enum { add, sub, mul, div, mod, pow, eq, neq, lt, gt, le, ge, and_op, or_op };
pub const UnOp = enum { neg, not };

pub const InterpPart = union(enum) {
    text: []const u8,
    expr: *const Expr,
};

pub const Arg = struct {
    name: ?[]const u8 = null,
    value: *const Expr,
};

pub const Expr = union(enum) {
    int_lit: i64,
    float_lit: f64,
    str_lit: []const u8,
    bool_lit: bool,
    nul,
    interp: []const InterpPart,
    ident: []const u8,
    list_lit: []const *const Expr,
    binary: struct { op: BinOp, lhs: *const Expr, rhs: *const Expr },
    unary: struct { op: UnOp, operand: *const Expr },
    call: struct { callee: *const Expr, args: []const Arg, line: u32 },
    index: struct { obj: *const Expr, idx: *const Expr },
    member: struct { obj: *const Expr, name: []const u8, line: u32 },
    new: struct { class: []const u8, args: []const Arg, line: u32 },
    parse_expr: struct { value: *const Expr, ty: []const u8, line: u32 },
};

pub const Param = struct {
    name: []const u8,
    ty: ?[]const u8 = null,
    default: ?*const Expr = null,
};

pub const FuncDef = struct {
    name: []const u8,
    params: []const Param,
    ret: ?[]const u8 = null,
    body: []const Stmt,
    is_function: bool,
    line: u32,
};

pub const Field = struct {
    name: []const u8,
    ty: ?[]const u8 = null,
    init: ?*const Expr = null,
};

pub const ClassDef = struct {
    name: []const u8,
    fields: []const Field,
    methods: []const *const FuncDef,
    line: u32,
};

pub const ModuleDef = struct {
    name: []const u8,
    funcs: []const *const FuncDef,
    line: u32,
};

pub const IfClause = struct {
    cond: *const Expr,
    body: []const Stmt,
};

pub const CaseValue = struct {
    lo: *const Expr,
    hi: ?*const Expr = null,
};

pub const SelectCase = struct {
    values: []const CaseValue,
    body: []const Stmt,
};

pub const GuiControlKind = enum { label, textbox, numberbox, textarea, checkbox, radiobutton, dropdown, listbox, table, progress, slider, statusbar };

pub const ControlDecl = struct {
    kind: GuiControlKind,
    name: []const u8,
    arg: ?*const Expr = null,
    line: u32,
};

pub const GuiItem = union(enum) {
    vertical: []const Stmt,
    horizontal: []const Stmt,
    label: *const Expr,
    control: ControlDecl,
    button: struct { text: *const Expr, handler: []const u8, line: u32 },
};

pub const Stmt = union(enum) {
    dim: Decl,
    let_stmt: Decl,
    const_stmt: Decl,
    assign: struct { target: *const Expr, value: *const Expr, line: u32 },
    if_stmt: struct {
        clauses: []const IfClause,
        else_body: ?[]const Stmt,
    },
    select: struct { subject: *const Expr, cases: []const SelectCase, else_body: ?[]const Stmt },
    for_stmt: struct { var_name: []const u8, from: *const Expr, to: *const Expr, step: ?*const Expr, body: []const Stmt, line: u32 },
    for_each: struct { var_name: []const u8, iterable: *const Expr, body: []const Stmt, line: u32 },
    while_stmt: struct { cond: *const Expr, body: []const Stmt },
    do_while: struct { cond: *const Expr, body: []const Stmt },
    do_loop: struct { body: []const Stmt },
    exit: enum { for_loop, while_loop, do_loop },
    func_def: *const FuncDef,
    class_def: *const ClassDef,
    module_def: *const ModuleDef,
    return_stmt: ?*const Expr,
    print_stmt: struct { parts: []const *const Expr, newline: bool },
    input_stmt: struct { prompt: ?*const Expr, var_name: []const u8, line: u32 },
    cls_stmt,
    locate_stmt: struct { row: *const Expr, col: *const Expr, line: u32 },
    color_stmt: struct { fg: ?*const Expr, bg: ?*const Expr, reset: bool },
    try_stmt: struct { body: []const Stmt, catch_var: []const u8, catch_body: []const Stmt },
    include_stmt: struct { path: []const u8, line: u32 },
    shell_stmt: struct { cmd: *const Expr, wait: bool, line: u32 },
    window_stmt: struct { title: []const u8 },
    gui_block: GuiItem,
    expr_stmt: *const Expr,
};

pub const Decl = struct {
    name: []const u8,
    ty: ?[]const u8 = null,
    init: ?*const Expr = null,
    line: u32,
};
