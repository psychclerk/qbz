const std = @import("std");
const ast = @import("ast.zig");
const value = @import("value.zig");
const lexer_mod = @import("lexer.zig");
const parser_mod = @import("parser.zig");
const builtins = @import("runtime/builtins.zig");
const console = @import("runtime/console.zig");
const json = @import("runtime/json.zig");
const gui = @import("runtime/gui.zig");

pub const Value = value.Value;
pub const ListVal = value.ListVal;
pub const DictVal = value.DictVal;
pub const Instance = value.Instance;

pub const Scope = struct {
    vars: std.StringHashMap(Value),
    consts: std.StringHashMap(void),
    parent: ?*Scope,

    pub fn create(alloc: std.mem.Allocator, parent: ?*Scope) !*Scope {
        const s = try alloc.create(Scope);
        s.* = .{
            .vars = std.StringHashMap(Value).init(alloc),
            .consts = std.StringHashMap(void).init(alloc),
            .parent = parent,
        };
        return s;
    }

    pub fn get(self: *Scope, name: []const u8) ?Value {
        var cur: ?*Scope = self;
        while (cur) |sc| {
            if (sc.vars.get(name)) |v| return v;
            cur = sc.parent;
        }
        return null;
    }

    pub fn setExisting(self: *Scope, name: []const u8, v: Value) bool {
        var cur: ?*Scope = self;
        while (cur) |sc| {
            if (sc.vars.getPtr(name)) |slot| {
                slot.* = v;
                return true;
            }
            cur = sc.parent;
        }
        return false;
    }

    pub fn declare(self: *Scope, name: []const u8, v: Value) !void {
        try self.vars.put(name, v);
    }

    pub fn isConst(self: *Scope, name: []const u8) bool {
        var cur: ?*Scope = self;
        while (cur) |sc| {
            if (sc.consts.contains(name)) return true;
            cur = sc.parent;
        }
        return false;
    }
};

const Rand = if (@hasDecl(std, "Random")) std.Random else std.rand;

pub const Interp = struct {
    alloc: std.mem.Allocator,
    out: std.fs.File.Writer,
    stdin: std.fs.File.Reader,
    funcs: std.StringHashMap(*const ast.FuncDef),
    classes: std.StringHashMap(*const ast.ClassDef),
    modules: std.StringHashMap(*const ast.ModuleDef),
    globals: *Scope,
    ret_slot: ?Value = null,
    depth: usize = 0,
    err_msg: []const u8 = "unknown error",
    err_line: u32 = 0,
    prng: Rand.DefaultPrng,
    color_fg: ?u8 = null,
    color_bg: ?u8 = null,
    start_ns: i128,
    form: ?*gui.Form = null,
    gui_depth: usize = 0,
    gui_group: usize = 0,
    self_obj: ?*Instance = null,
    self_class: ?*const ast.ClassDef = null,
    out_buf: ?*std.ArrayList(u8) = null,
    var env_overlay: ?std.StringHashMap([]const u8) = null;

    pub fn init(alloc: std.mem.Allocator) !Interp {
        const globals = try Scope.create(alloc, null);
        const seed: u64 = @bitCast(@as(i64, @truncate(std.time.nanoTimestamp())));
        return .{
            .alloc = alloc,
            .out = std.io.getStdOut().writer(),
            .stdin = std.io.getStdIn().reader(),
            .funcs = std.StringHashMap(*const ast.FuncDef).init(alloc),
            .classes = std.StringHashMap(*const ast.ClassDef).init(alloc),
            .modules = std.StringHashMap(*const ast.ModuleDef).init(alloc),
            .globals = globals,
            .prng = Rand.DefaultPrng.init(seed),
            .start_ns = std.time.nanoTimestamp(),
        };
    }

    pub fn run(self: *Interp, program: []const ast.Stmt) anyerror!void {
        for (program) |s| {
            switch (s) {
                .func_def => |f| try self.funcs.put(f.name, f),
                .class_def => |c| try self.classes.put(c.name, c),
                .module_def => |m| try self.modules.put(m.name, m),
                else => {},
            }
        }
        self.execStmts(program, self.globals) catch |e| switch (e) {
            error.QBZ => return error.QBZ,
            error.ReturnSignal => return,
            else => return e,
        };
    }

    pub fn writeOut(self: *Interp, bytes: []const u8) !void {
        if (self.out_buf) |buf| {
            try buf.appendSlice(bytes);
            return;
        }
        self.out.writeAll(bytes) catch return error.WriteFailed;
    }

    pub fn throwErr(self: *Interp, msg: []const u8, line: u32) anyerror {
        self.err_msg = msg;
        self.err_line = line;
        return error.QBZ;
    }

    // ---------- statement execution ----------

    pub fn execStmts(self: *Interp, stmts: []const ast.Stmt, scope: *Scope) anyerror!void {
        for (stmts) |s| try self.execStmt(s, scope);
    }

    fn execStmt(self: *Interp, s: ast.Stmt, scope: *Scope) anyerror!void {
        switch (s) {
            .dim => |d| try self.execDecl(d, scope, false),
            .let_stmt => |d| try self.execDecl(d, scope, false),
            .const_stmt => |d| try self.execDecl(d, scope, true),
            .assign => |a| try self.assignTo(a.target, a.value, scope, a.line),
            .if_stmt => |stmt| {
                for (stmt.clauses) |clause| {
                    const c = try self.eval(clause.cond, scope);
                    if (try self.truthy(c)) {
                        try self.execStmts(clause.body, scope);
                        return;
                    }
                }
                if (stmt.else_body) |eb| try self.execStmts(eb, scope);
            },
            .select => |stmt| {
                const subject = try self.eval(stmt.subject, scope);
                for (stmt.cases) |case| {
                    var matched = false;
                    for (case.values) |cv| {
                        const lo = try self.eval(cv.lo, scope);
                        if (cv.hi) |hi_e| {
                            const hi = try self.eval(hi_e, scope);
                            matched = valueInRange(subject, lo, hi);
                        } else {
                            matched = subject.equals(lo);
                        }
                        if (matched) break;
                    }
                    if (matched) {
                        try self.execStmts(case.body, scope);
                        return;
                    }
                }
                if (stmt.else_body) |eb| try self.execStmts(eb, scope);
            },
            .for_stmt => |f| {
                var cur = try self.eval(f.from, scope);
                if (!cur.isNumber()) return self.throwErr("FOR loop bounds must be numbers", f.line);
                const target = try self.eval(f.to, scope);
                if (!target.isNumber()) return self.throwErr("FOR loop bounds must be numbers", f.line);
                var step: Value = .{ .integer = 1 };
                if (f.step) |se| {
                    step = try self.eval(se, scope);
                    if (!step.isNumber()) return self.throwErr("STEP must be a number", f.line);
                }
                loop: while (true) {
                    try scope.declare(f.var_name, cur);
                    const done = if (step.asFloat() >= 0)
                        cur.asFloat() > target.asFloat()
                    else
                        cur.asFloat() < target.asFloat();
                    if (done) break;
                    self.execStmts(f.body, scope) catch |e| switch (e) {
                        error.ExitFor => break :loop,
                        else => return e,
                    };
                    cur = addValues(cur, step);
                }
            },
            .for_each => |fe| {
                const iterable = try self.eval(fe.iterable, scope);
                switch (iterable) {
                    .list => |l| {
                        const items = try self.alloc.dupe(Value, l.items.items);
                        loop: for (items) |item| {
                            try scope.declare(fe.var_name, item);
                            self.execStmts(fe.body, scope) catch |e| switch (e) {
                                error.ExitFor => break :loop,
                                else => return e,
                            };
                        }
                    },
                    .dict => |d| {
                        const keys = try self.alloc.dupe([]const u8, d.map.keys());
                        loop: for (keys) |k| {
                            try scope.declare(fe.var_name, .{ .string = k });
                            self.execStmts(fe.body, scope) catch |e| switch (e) {
                                error.ExitFor => break :loop,
                                else => return e,
                            };
                        }
                    },
                    else => return self.throwErr("FOR EACH requires a LIST or DICT", fe.line),
                }
            },
            .while_stmt => |w| {
                outer: while (true) {
                    const c = try self.eval(w.cond, scope);
                    if (!try self.truthy(c)) break;
                    self.execStmts(w.body, scope) catch |e| switch (e) {
                        error.ExitWhile => break :outer,
                        else => return e,
                    };
                }
            },
            .do_while => |d| {
                outer: while (true) {
                    const c = try self.eval(d.cond, scope);
                    if (!try self.truthy(c)) break;
                    self.execStmts(d.body, scope) catch |e| switch (e) {
                        error.ExitDo => break :outer,
                        else => return e,
                    };
                }
            },
            .do_loop => |d| {
                outer: while (true) {
                    self.execStmts(d.body, scope) catch |e| switch (e) {
                        error.ExitDo => break :outer,
                        else => return e,
                    };
                }
            },
            .exit => |k| return switch (k) {
                .for_loop => error.ExitFor,
                .while_loop => error.ExitWhile,
                .do_loop => error.ExitDo,
            },
            .func_def => |f| try self.funcs.put(f.name, f),
            .class_def => |c| try self.classes.put(c.name, c),
            .module_def => |m| try self.modules.put(m.name, m),
            .return_stmt => |maybe| {
                if (maybe) |e| {
                    self.ret_slot = try self.eval(e, scope);
                } else {
                    self.ret_slot = null;
                }
                return error.ReturnSignal;
            },
            .print_stmt => |p| {
                for (p.parts) |part| {
                    const v = try self.eval(part, scope);
                    const text = try self.formatValue(v);
                    try self.writeOut(text);
                }
                if (p.newline) try self.writeOut("\n");
            },
            .input_stmt => |inp| {
                if (inp.prompt) |pe| {
                    const v = try self.eval(pe, scope);
                    const text = try self.formatValue(v);
                    try self.writeOut(text);
                }
                const raw = self.readLine();
                var parsed = parseInputValue(raw);
                if (scope.get(inp.var_name)) |existing| {
                    parsed = switch (existing) {
                        .string => Value{ .string = raw },
                        .integer => switch (parsed) {
                            .integer => parsed,
                            else => blk: {
                                const i = value.Value.safeIntFromFloat(@trunc(parsed.asFloat()));
                                if (parsed == .integer or parsed == .float) {
                                    if (i) |n| break :blk Value{ .integer = n };
                                }
                                return self.throwErr(try std.fmt.allocPrint(self.alloc, "'{s}' is not a valid INTEGER for '{s}'", .{ raw, inp.var_name }), inp.line);
                            },
                        },
                        .float => switch (parsed) {
                            .integer => |i| Value{ .float = @floatFromInt(i) },
                            .float => parsed,
                            else => return self.throwErr(try std.fmt.allocPrint(self.alloc, "'{s}' is not a valid FLOAT for '{s}'", .{ raw, inp.var_name }), inp.line),
                        },
                        .boolean => blk: {
                            const lower = try std.ascii.allocLowerString(self.alloc, raw);
                            if (std.mem.eql(u8, lower, "true")) break :blk Value{ .boolean = true };
                            if (std.mem.eql(u8, lower, "false")) break :blk Value{ .boolean = false };
                            return self.throwErr(try std.fmt.allocPrint(self.alloc, "'{s}' is not a valid BOOL for '{s}' (TRUE or FALSE)", .{ raw, inp.var_name }), inp.line);
                        },
                        else => parsed,
                    };
                }
                if (!scope.setExisting(inp.var_name, parsed)) {
                    try scope.declare(inp.var_name, parsed);
                }
            },
            .cls_stmt => self.out.writeAll(console.clear_sequence) catch return error.WriteFailed,
            .locate_stmt => |loc| {
                const row = try self.eval(loc.row, scope);
                const col = try self.eval(loc.col, scope);
                if (!row.isNumber() or !col.isNumber())
                    return self.throwErr("LOCATE requires numeric row and column", loc.line);
                var buf: [64]u8 = undefined;
                const rf = @min(@max(row.asFloat(), 1), 1_000_000);
                const cf = @min(@max(col.asFloat(), 1), 1_000_000);
                const r: u32 = @intFromFloat(@floor(rf));
                const c2: u32 = @intFromFloat(@floor(cf));
                const seq = std.fmt.bufPrint(&buf, "\x1b[{d};{d}H", .{ r, c2 }) catch "";
                try self.writeOut(seq);
            },
            .color_stmt => |c| try self.execColor(c.fg, c.bg, c.reset, scope),
            .try_stmt => |t| {
                self.execStmts(t.body, scope) catch |e| switch (e) {
                    error.QBZ => {
                        const err_scope = try Scope.create(self.alloc, scope);
                        const d = try DictVal.create(self.alloc);
                        try d.map.put("message", .{ .string = self.err_msg });
                        try d.map.put("category", .{ .string = "runtime" });
                        try d.map.put("line", .{ .integer = @intCast(self.err_line) });
                        try err_scope.declare(t.catch_var, .{ .dict = d });
                        try self.execStmts(t.catch_body, err_scope);
                    },
                    else => return e,
                };
            },
            .include_stmt => {},
            .shell_stmt => |sh| {
                const v = try self.eval(sh.cmd, scope);
                if (v != .string) return self.throwErr("SHELL requires a command STRING", sh.line);
                _ = try builtins.shellExec(self, v.string);
            },
            .window_stmt => |w| {
                if (gui.windowed()) {
                    if (self.form == null) {
                        self.form = try gui.Form.create(self.alloc);
                    }
                    self.form.?.title = w.title;
                } else {
                    try self.writeOut(try std.fmt.allocPrint(self.alloc, "\n=== {s} ===\n", .{w.title}));
                }
            },
            .gui_block => |item| try self.execGuiItem(item, scope),
            .expr_stmt => |e| _ = try self.eval(e, scope),
        }
    }

    fn readLine(self: *Interp) []const u8 {
        const line = self.stdin.readUntilDelimiterOrEofAlloc(self.alloc, '\n', 1 << 20) catch null;
        return std.mem.trim(u8, line orelse "", " \t\r\n");
    }

    fn execGuiItem(self: *Interp, item: ast.GuiItem, scope: *Scope) anyerror!void {
        if (gui.windowed()) {
            if (self.form == null) {
                self.form = try gui.Form.create(self.alloc);
            }
        }
        switch (item) {
            .vertical, .horizontal => {
                const children = switch (item) {
                    .vertical => |c| c,
                    .horizontal => |c| c,
                    else => unreachable,
                };
                try self.preRegisterControls(children, scope);
                if (gui.windowed()) {
                    const form = self.form.?;
                    var group: usize = 0;
                    if (std.meta.activeTag(item) == .horizontal) {
                        group = form.group_counter;
                        form.group_counter += 1;
                    }
                    const saved_group = self.gui_group;
                    self.gui_group = group;
                    self.gui_depth += 1;
                    try self.execStmts(children, scope);
                    self.gui_depth -= 1;
                    self.gui_group = saved_group;
                    if (self.gui_depth == 0) {
                        if (self.form) |f| {
                            self.form = null;
                            gui.runForm(self, f);
                        }
                    }
                } else {
                    try self.execStmts(children, scope);
                }
            },
            .label => |e| {
                if (gui.windowed()) {
                    const v = try self.eval(e, scope);
                    try self.form.?.entries.append(.{ .kind = .label, .text = try self.formatValue(v), .group = self.gui_group });
                    return;
                }
                if (e.* == .ident) {
                    if (scope.get(e.ident)) |v| {
                        if (v == .control) {
                            try self.writeOut(v.control.text);
                            try self.writeOut("\n");
                            return;
                        }
                    }
                }
                const v = try self.eval(e, scope);
                try self.writeOut(try self.formatValue(v));
                try self.writeOut("\n");
            },
            .control => |cd| try self.guiControl(cd, scope),
            .button => |b| {
                if (gui.windowed()) {
                    const caption_v = try self.eval(b.text, scope);
                    try self.form.?.entries.append(.{ .kind = .button, .text = try self.formatValue(caption_v), .handler = b.handler, .group = self.gui_group });
                    return;
                }
                const text_v = try self.eval(b.text, scope);
                const label = try self.formatValue(text_v);
                try self.writeOut(try std.fmt.allocPrint(self.alloc, "[{s}] press ENTER: ", .{label}));
                _ = self.readLine();
                const f = self.funcs.get(b.handler) orelse
                    return self.throwErr(try std.fmt.allocPrint(self.alloc, "unknown handler SUB '{s}'", .{b.handler}), b.line);
                _ = try self.callFunc(f, &.{}, null, scope);
                var it = self.globals.vars.iterator();
                while (it.next()) |entry| {
                    const v = entry.value_ptr.*;
                    if (v == .control and (v.control.kind == .label or v.control.kind == .statusbar)) {
                        if (v.control.text.len > 0) {
                            try self.writeOut(v.control.text);
                            try self.writeOut("\n");
                        }
                    }
                }
            },
        }
    }

    fn colorRef(self: *Interp, v: Value, line: u32) !u32 {
        switch (v) {
            .integer => |n| {
                if (n < 0) return self.throwErr("colour must be 0-15 or an RRGGBB integer", line);
                if (n <= 15) return console.rgb(@intCast(n));
                const r: u32 = @intCast((n >> 16) & 0xFF);
                const g: u32 = @intCast((n >> 8) & 0xFF);
                const b: u32 = @intCast(n & 0xFF);
                return r | (g << 8) | (b << 16);
            },
            else => return self.throwErr("colour must be 0-15 or an RRGGBB integer", line),
        }
    }

    fn ctrlText(self: *Interp, ctrl: *value.Control) ![]const u8 {
        if (gui.windowed()) {
            return gui.getText(self.alloc, ctrl);
        }
        return ctrl.text;
    }

    fn ctrlSetText(self: *Interp, ctrl: *value.Control, text: []const u8) !void {
        _ = self;
        ctrl.text = text;
        if (gui.windowed()) {
            gui.setText(ctrl, text);
        }
    }

    fn controlKindOf(cd: ast.ControlDecl) value.ControlKind {
        return switch (cd.kind) {
            .label => .label,
            .textbox => .textbox,
            .numberbox => .numberbox,
            .textarea => .textarea,
            .checkbox => .checkbox,
            .radiobutton => .radiobutton,
            .dropdown => .dropdown,
            .listbox => .listbox,
            .table => .table,
            .progress => .progress,
            .slider => .slider,
            .statusbar => .statusbar,
        };
    }

    /// Registers every control name in a GUI block before building it, so
    /// button handlers can reference controls declared later in the block.
    fn preRegisterControls(self: *Interp, stmts: []const ast.Stmt, scope: *Scope) anyerror!void {
        for (stmts) |s| {
            switch (s) {
                .gui_block => |item| switch (item) {
                    .vertical => |c| try self.preRegisterControls(c, scope),
                    .horizontal => |c| try self.preRegisterControls(c, scope),
                    .control => |cd| {
                        const ctrl = try self.alloc.create(value.Control);
                        ctrl.* = .{ .kind = controlKindOf(cd), .name = cd.name };
                        const cv = Value{ .control = ctrl };
                        if (!scope.setExisting(cd.name, cv)) {
                            try scope.declare(cd.name, cv);
                        }
                    },
                    else => {},
                },
                else => {},
            }
        }
    }

    fn guiControl(self: *Interp, cd: ast.ControlDecl, scope: *Scope) !void {
        const ctrl = try self.alloc.create(value.Control);
        ctrl.* = .{ .kind = controlKindOf(cd), .name = cd.name };
        const ctrl_v = Value{ .control = ctrl };
        if (!scope.setExisting(cd.name, ctrl_v)) {
            try scope.declare(cd.name, ctrl_v);
        }

        if (gui.windowed()) {
            const form = self.form.?;
            var prompt: []const u8 = cd.name;
            if (cd.arg) |pe| {
                const pv = try self.eval(pe, scope);
                prompt = try self.formatValue(pv);
            }
            ctrl.prompt = prompt;
            switch (cd.kind) {
                .label, .statusbar => try form.entries.append(.{ .kind = if (cd.kind == .label) .label else .statusbar, .ctrl = ctrl, .group = self.gui_group }),
                .textbox, .numberbox, .textarea => {
                    try form.entries.append(.{ .kind = .prompt, .text = prompt, .group = self.gui_group });
                    const ek: gui.EntryKind = switch (cd.kind) {
                        .textbox => .textbox,
                        .numberbox => .numberbox,
                        else => .textarea,
                    };
                    try form.entries.append(.{ .kind = ek, .ctrl = ctrl, .group = self.gui_group });
                },
                .checkbox => try form.entries.append(.{ .kind = .checkbox, .ctrl = ctrl, .text = prompt, .group = self.gui_group }),
                .dropdown, .radiobutton => try form.entries.append(.{ .kind = .dropdown, .ctrl = ctrl, .group = self.gui_group }),
                .listbox => try form.entries.append(.{ .kind = .listbox, .ctrl = ctrl, .group = self.gui_group }),
                .progress, .slider => {
                    if (cd.arg) |de| {
                        const dv = try self.eval(de, scope);
                        if (dv.isNumber()) ctrl.number = dv.asFloat();
                    }
                    try form.entries.append(.{ .kind = if (cd.kind == .progress) .progress else .slider, .ctrl = ctrl, .group = self.gui_group });
                },
                .table => {
                    if (cd.arg) |de| {
                        const dv = try self.eval(de, scope);
                        if (dv == .list) ctrl.items = dv.list;
                    }
                    try form.entries.append(.{ .kind = .table, .ctrl = ctrl, .group = self.gui_group });
                },
            }
            return;
        }

        switch (cd.kind) {
            .label => {},
            .textbox, .numberbox => {
                var prompt: []const u8 = cd.name;
                if (cd.arg) |pe| {
                    const pv = try self.eval(pe, scope);
                    prompt = try self.formatValue(pv);
                }
                ctrl.prompt = prompt;
                var input: []const u8 = "";
                while (true) {
                    try self.writeOut(try std.fmt.allocPrint(self.alloc, "{s}: ", .{prompt}));
                    input = self.readLine();
                    if (cd.kind != .numberbox or input.len == 0) break;
                    if (std.fmt.parseFloat(f64, input)) |f| {
                        ctrl.number = f;
                        break;
                    } else |_| {
                        try self.writeOut(try std.fmt.allocPrint(self.alloc, "  '{s}' is not a number, please try again.\n", .{input}));
                    }
                }
                ctrl.text = input;
            },
            .checkbox => {
                var prompt: []const u8 = cd.name;
                if (cd.arg) |pe| {
                    const pv = try self.eval(pe, scope);
                    prompt = try self.formatValue(pv);
                }
                ctrl.prompt = prompt;
                try self.writeOut(try std.fmt.allocPrint(self.alloc, "{s} (y/n): ", .{prompt}));
                const input = self.readLine();
                const lower = try std.ascii.allocLowerString(self.alloc, input);
                ctrl.checked = std.mem.eql(u8, lower, "y") or std.mem.eql(u8, lower, "yes") or std.mem.eql(u8, lower, "true");
            },
            .dropdown, .listbox, .radiobutton => {
                const items_e = cd.arg orelse
                    return self.throwErr(try std.fmt.allocPrint(self.alloc, "GUI.{s} needs a list of items", .{@tagName(cd.kind)}), cd.line);
                const lv = try self.eval(items_e, scope);
                if (lv != .list) return self.throwErr("GUI list of items must be a LIST", cd.line);
                ctrl.items = lv.list;
                if (lv.list.items.items.len == 0) return;
                for (lv.list.items.items, 1..) |item, i| {
                    try self.writeOut(try std.fmt.allocPrint(self.alloc, "  {d}. {s}\n", .{ i, try self.formatValue(item) }));
                }
                try self.writeOut(try std.fmt.allocPrint(self.alloc, "{s} (1-{d}): ", .{ cd.name, lv.list.items.items.len }));
                const input = self.readLine();
                var idx = std.fmt.parseInt(usize, input, 10) catch 0;
                if (input.len == 0) idx = 1;
                if (idx < 1 or idx > lv.list.items.items.len)
                    return self.throwErr("selection out of range", cd.line);
                ctrl.text = try self.formatValue(lv.list.items.items[idx - 1]);
            },
            .table => {
                const data_e = cd.arg orelse return self.throwErr("GUI.TABLE needs a LIST of rows", cd.line);
                const dv = try self.eval(data_e, scope);
                if (dv != .list) return self.throwErr("GUI.TABLE data must be a LIST", cd.line);
                for (dv.list.items.items) |row| {
                    try self.writeOut(try self.formatValue(row));
                    try self.writeOut("\n");
                }
            },
            .textarea => {
                var prompt: []const u8 = cd.name;
                if (cd.arg) |pe| {
                    const pv = try self.eval(pe, scope);
                    prompt = try self.formatValue(pv);
                }
                ctrl.prompt = prompt;
                try self.writeOut(try std.fmt.allocPrint(self.alloc, "{s} (finish with an empty line):\n", .{prompt}));
                var buf = std.ArrayList(u8).init(self.alloc);
                while (true) {
                    const line = self.readLine();
                    if (line.len == 0) break;
                    try buf.appendSlice(line);
                    try buf.append('\n');
                }
                ctrl.text = buf.items;
            },
            .progress, .slider => {
                if (cd.arg) |de| {
                    const dv = try self.eval(de, scope);
                    if (dv.isNumber()) ctrl.number = dv.asFloat();
                }
            },
            .statusbar => {},
        }
    }

    fn execDecl(self: *Interp, d: ast.Decl, scope: *Scope, is_const: bool) !void {
        var v: Value = undefined;
        if (d.init) |init_e| {
            v = try self.eval(init_e, scope);
        } else {
            v = try self.defaultValue(d.ty, d.line);
        }
        if (d.ty) |ty| try self.checkType(ty, v, d.line);
        if (is_const) try scope.consts.put(d.name, {});
        try scope.declare(d.name, v);
    }

    fn execColor(self: *Interp, fg_e: ?*const ast.Expr, bg_e: ?*const ast.Expr, reset: bool, scope: *Scope) !void {
        if (reset) {
            self.color_fg = null;
            self.color_bg = null;
            try self.writeOut(console.reset_sequence);
            return;
        }
        if (fg_e) |fe| {
            const n = try self.colorNumber(fe, scope);
            self.color_fg = n;
            var buf: [16]u8 = undefined;
            try self.writeOut(console.fgSequence(&buf, n));
        }
        if (bg_e) |be| {
            const n = try self.colorNumber(be, scope);
            self.color_bg = n;
            var buf: [16]u8 = undefined;
            try self.writeOut(console.bgSequence(&buf, n));
        }
    }

    fn colorNumber(self: *Interp, e: *const ast.Expr, scope: *Scope) !u8 {
        if (e.* == .ident) {
            if (console.lookupColor(e.ident)) |n| return n;
        }
        const v = try self.eval(e, scope);
        switch (v) {
            .integer => |i| {
                if (i < 0 or i > 15) return self.throwErr("colour must be 0-15", 0);
                return @intCast(i);
            },
            else => return self.throwErr("colour must be a name or 0-15", 0),
        }
    }

    fn defaultValue(self: *Interp, ty: ?[]const u8, line: u32) !Value {
        const t = ty orelse return .nul;
        if (std.mem.eql(u8, t, "integer")) return .{ .integer = 0 };
        if (std.mem.eql(u8, t, "float")) return .{ .float = 0 };
        if (std.mem.eql(u8, t, "string")) return .{ .string = "" };
        if (std.mem.eql(u8, t, "bool")) return .{ .boolean = false };
        if (std.mem.eql(u8, t, "list")) return .{ .list = try ListVal.create(self.alloc) };
        if (std.mem.eql(u8, t, "dict")) return .{ .dict = try DictVal.create(self.alloc) };
        if (std.mem.eql(u8, t, "date") or std.mem.eql(u8, t, "time")) return .nul;
        return self.throwErr(try std.fmt.allocPrint(self.alloc, "unknown type name '{s}'", .{t}), line);
    }

    fn checkType(self: *Interp, ty: []const u8, v: Value, line: u32) !void {
        const ok = switch (v) {
            .integer => std.mem.eql(u8, ty, "integer"),
            .float => std.mem.eql(u8, ty, "float"),
            .string => std.mem.eql(u8, ty, "string"),
            .boolean => std.mem.eql(u8, ty, "bool"),
            .list => std.mem.eql(u8, ty, "list"),
            .dict => std.mem.eql(u8, ty, "dict"),
            .nul => true,
            .instance => std.mem.eql(u8, ty, "object"),
            .file, .db, .control => true,
            .date, .time => true,
        };
        if (!ok) {
            const msg = try std.fmt.allocPrint(self.alloc, "type mismatch: expected {s}, got {s}", .{ ty, v.typeName() });
            return self.throwErr(msg, line);
        }
    }

    fn truthy(self: *Interp, v: Value) !bool {
        return switch (v) {
            .boolean => |b| b,
            else => self.throwErr("condition must be TRUE or FALSE", 0),
        };
    }

    fn assignTo(self: *Interp, target: *const ast.Expr, value_expr: *const ast.Expr, scope: *Scope, line: u32) anyerror!void {
        const v = try self.eval(value_expr, scope);
        switch (target.*) {
            .ident => |name| {
                if (scope.isConst(name))
                    return self.throwErr(try std.fmt.allocPrint(self.alloc, "cannot assign to constant '{s}'", .{name}), line);
                if (scope.setExisting(name, v)) return;
                if (self.self_obj) |inst| {
                    if (inst.fields.map.getPtr(name)) |slot| {
                        slot.* = v;
                        return;
                    }
                }
                try scope.declare(name, v);
            },
            .member => |m| {
                const obj = blk: {
                    if (m.obj.* == .ident) {
                        if (scope.get(m.obj.ident)) |ov| break :blk ov;
                        if (self.self_obj) |inst| {
                            if (inst.fields.map.get(m.obj.ident)) |ov| break :blk ov;
                        }
                        // Writing to an undeclared <name>.<MEMBER> implicitly
                        // creates a GUI label control (dynamic status pattern).
                        const ctrl = try self.alloc.create(value.Control);
                        ctrl.* = .{ .kind = .label, .name = m.obj.ident };
                        const cv = Value{ .control = ctrl };
                        if (!self.globals.setExisting(m.obj.ident, cv)) {
                            try self.globals.declare(m.obj.ident, cv);
                        }
                        break :blk cv;
                    }
                    break :blk try self.eval(m.obj, scope);
                };
                switch (obj) {
                    .dict => |d| try d.map.put(try self.alloc.dupe(u8, m.name), v),
                    .instance => |inst| try inst.fields.map.put(try self.alloc.dupe(u8, m.name), v),
                    .control => |ctrl| {
                        if (std.mem.eql(u8, m.name, "text")) {
                            try self.ctrlSetText(ctrl, try self.formatValue(v));
                            return;
                        }
                        if (std.mem.eql(u8, m.name, "textcolor")) {
                            ctrl.fg_color = try self.colorRef(v, line);
                            return;
                        }
                        if (std.mem.eql(u8, m.name, "bgcolor")) {
                            ctrl.bg_color = try self.colorRef(v, line);
                            return;
                        }
                        if (std.mem.eql(u8, m.name, "select")) {
                            if (v != .integer) return self.throwErr("control SELECT must be an index", line);
                            if (gui.windowed()) {
                                gui.setSelect(ctrl, v.integer);
                            }
                            return;
                        }
                        if (std.mem.eql(u8, m.name, "value")) {
                            if (!v.isNumber()) return self.throwErr("control VALUE must be a number", line);
                            ctrl.number = v.asFloat();
                            const is_meter = ctrl.kind == .progress or ctrl.kind == .slider;
                            if (gui.windowed() and is_meter) {
                                gui.setValue(ctrl, v.asFloat());
                            } else {
                                try self.ctrlSetText(ctrl, try self.formatValue(v));
                            }
                            return;
                        }
                        if (std.mem.eql(u8, m.name, "checked")) {
                            if (v != .boolean) return self.throwErr("control CHECKED must be TRUE or FALSE", line);
                            if (gui.windowed()) {
                                gui.setChecked(ctrl, v.boolean);
                            } else {
                                ctrl.checked = v.boolean;
                            }
                            return;
                        }
                        return self.throwErr(try std.fmt.allocPrint(self.alloc, "cannot set member '{s}' on a GUI control", .{m.name}), line);
                    },
                    else => return self.throwErr("can only assign to DICT keys and object fields", line),
                }
            },
            .index => |ix| {
                const obj = try self.eval(ix.obj, scope);
                const idx = try self.eval(ix.idx, scope);
                switch (obj) {
                    .list => |l| {
                        if (idx != .integer) return self.throwErr("list index must be an INTEGER", line);
                        const i = idx.integer;
                        if (i < 0 or @as(usize, @intCast(i)) >= l.items.items.len)
                            return self.throwErr("list index out of range", line);
                        l.items.items[@intCast(i)] = v;
                    },
                    .dict => |d| {
                        if (idx != .string) return self.throwErr("dictionary keys must be STRINGs", line);
                        try d.map.put(try self.alloc.dupe(u8, idx.string), v);
                    },
                    else => return self.throwErr("cannot index this value", line),
                }
            },
            .call => |c| {
                if (c.callee.* == .ident and std.mem.eql(u8, c.callee.ident, "env")) {
                    if (c.args.len != 1) return self.throwErr("ENV(name) takes one argument", line);
                    const key = try self.eval(c.args[0].value, scope);
                    if (key != .string) return self.throwErr("environment variable names must be STRINGs", line);
                    const strval = try self.formatValue(v);
                    try self.envSet(key.string, strval);
                    return;
                }
                return self.throwErr("invalid assignment target", line);
            },
            else => return self.throwErr("invalid assignment target", line),
        }
    }

    pub fn envGet(self: *Interp, key: []const u8) !Value {
        if (env_overlay) |*ov| {
            if (ov.get(key)) |v| {
                if (v.len == 0) return .nul;
                return .{ .string = v };
            }
        }
        const v = std.process.getEnvVarOwned(self.alloc, key) catch return .nul;
        return .{ .string = v };
    }

    fn envSet(self: *Interp, key: []const u8, val: []const u8) !void {
        if (env_overlay == null) env_overlay = std.StringHashMap([]const u8).init(self.alloc);
        try env_overlay.?.put(key, val);
    }

    pub fn envUnset(self: *Interp, key: []const u8) !bool {
        if (env_overlay == null) env_overlay = std.StringHashMap([]const u8).init(self.alloc);
        const existed = env_overlay.?.remove(key);
        if (std.process.getEnvVarOwned(self.alloc, key)) |_| {
            try env_overlay.?.put(key, "");
            return true;
        } else |_| {}
        return existed;
    }

    // ---------- expression evaluation ----------

    pub fn eval(self: *Interp, e: *const ast.Expr, scope: *Scope) anyerror!Value {
        switch (e.*) {
            .int_lit => |i| return .{ .integer = i },
            .float_lit => |f| return .{ .float = f },
            .str_lit => |s| return .{ .string = s },
            .bool_lit => |b| return .{ .boolean = b },
            .nul => return .nul,
            .interp => |parts| {
                var out = std.ArrayList(u8).init(self.alloc);
                for (parts) |part| {
                    switch (part) {
                        .text => |t| try out.appendSlice(t),
                        .expr => |sub| {
                            const v = try self.eval(sub, scope);
                            try out.appendSlice(try self.formatValue(v));
                        },
                    }
                }
                return .{ .string = out.items };
            },
            .ident => |name| {
                if (scope.get(name)) |v| return v;
                if (self.self_obj) |inst| {
                    if (inst.fields.map.get(name)) |v| return v;
                }
                if (console.lookupColor(name)) |n| return .{ .integer = n };
                if (std.mem.eql(u8, name, "pi")) return .{ .float = std.math.pi };
                if (std.mem.eql(u8, name, "e")) return .{ .float = std.math.e };
                return self.throwErr(try std.fmt.allocPrint(self.alloc, "unknown variable '{s}'", .{name}), 0);
            },
            .list_lit => |items| {
                const l = try ListVal.create(self.alloc);
                for (items) |item| try l.items.append(try self.eval(item, scope));
                return .{ .list = l };
            },
            .binary => |b| {
                if (b.op == .and_op) {
                    const lhs = try self.eval(b.lhs, scope);
                    if (!try self.truthy(lhs)) return .{ .boolean = false };
                    const rhs = try self.eval(b.rhs, scope);
                    return .{ .boolean = try self.truthy(rhs) };
                }
                if (b.op == .or_op) {
                    const lhs = try self.eval(b.lhs, scope);
                    if (try self.truthy(lhs)) return .{ .boolean = true };
                    const rhs = try self.eval(b.rhs, scope);
                    return .{ .boolean = try self.truthy(rhs) };
                }
                const lhs = try self.eval(b.lhs, scope);
                const rhs = try self.eval(b.rhs, scope);
                return self.binop(b.op, lhs, rhs);
            },
            .unary => |u| {
                const v = try self.eval(u.operand, scope);
                return switch (u.op) {
                    .neg => switch (v) {
                        .integer => |i| blk: {
                            if (i == std.math.minInt(i64))
                                break :blk self.throwErr("integer overflow", 0);
                            break :blk Value{ .integer = -i };
                        },
                        .float => |f| Value{ .float = -f },
                        else => self.throwErr("unary '-' requires a number", 0),
                    },
                    .not => blk: {
                        const b = try self.truthy(v);
                        break :blk Value{ .boolean = !b };
                    },
                };
            },
            .call => |c| return self.dispatchCall(c.callee, c.args, scope, c.line),
            .index => |ix| {
                const obj = try self.eval(ix.obj, scope);
                const idx = try self.eval(ix.idx, scope);
                switch (obj) {
                    .list => |l| {
                        if (idx != .integer) return self.throwErr("list index must be an INTEGER", 0);
                        const i = idx.integer;
                        if (i < 0 or @as(usize, @intCast(i)) >= l.items.items.len)
                            return self.throwErr("list index out of range", 0);
                        return l.items.items[@intCast(i)];
                    },
                    .dict => |d| {
                        if (idx != .string) return self.throwErr("dictionary keys must be STRINGs", 0);
                        return d.map.get(idx.string) orelse Value.nul;
                    },
                    .string => |s| {
                        if (idx != .integer) return self.throwErr("string index must be an INTEGER", 0);
                        if (idx.integer < 0 or @as(usize, @intCast(idx.integer)) >= s.len)
                            return self.throwErr("string index out of range", 0);
                        return .{ .string = try self.alloc.dupe(u8, s[@intCast(idx.integer)..@intCast(idx.integer + 1)]) };
                    },
                    else => return self.throwErr("cannot index this value", 0),
                }
            },
            .member => |m| return self.memberGet(m.obj, m.name, scope, m.line),
            .new => |n| return self.instantiate(n.class, n.args, scope, n.line),
            .parse_expr => |p| {
                const v = try self.eval(p.value, scope);
                return self.parseAs(v, p.ty, p.line);
            },
        }
    }

    fn memberGet(self: *Interp, obj_e: *const ast.Expr, name: []const u8, scope: *Scope, line: u32) anyerror!Value {
        if (obj_e.* == .ident) {
            const base = obj_e.ident;
            if (scope.get(base) == null and namespaces.has(base)) {
                return self.namespaceConst(base, name, line);
            }
        }
        const obj = try self.eval(obj_e, scope);
        switch (obj) {
            .dict => |d| {
                if (d.map.get(name)) |v| return v;
                if (std.mem.eql(u8, name, "length")) return Value{ .integer = @intCast(d.map.count()) };
                return self.throwErr(try std.fmt.allocPrint(self.alloc, "no key '{s}' in dictionary", .{name}), line);
            },
            .list => |l| {
                if (std.mem.eql(u8, name, "length")) return .{ .integer = @intCast(l.items.items.len) };
                return self.throwErr(try std.fmt.allocPrint(self.alloc, "unknown list member '{s}'", .{name}), line);
            },
            .string => |s| {
                if (std.mem.eql(u8, name, "length")) return .{ .integer = @intCast(s.len) };
                return self.throwErr(try std.fmt.allocPrint(self.alloc, "unknown string member '{s}'", .{name}), line);
            },
            .instance => |inst| {
                if (inst.fields.map.get(name)) |v| return v;
                return self.throwErr(try std.fmt.allocPrint(self.alloc, "no field '{s}' in class {s}", .{ name, inst.class.name }), line);
            },
            .control => |ctrl| {
                if (std.mem.eql(u8, name, "text")) return Value{ .string = try self.ctrlText(ctrl) };
                if (std.mem.eql(u8, name, "value")) {
                    var number = ctrl.number;
                    if (gui.windowed()) {
                        if (ctrl.kind == .progress or ctrl.kind == .slider) {
                            number = gui.getValue(ctrl);
                        } else {
                            const text = try self.ctrlText(ctrl);
                            number = if (text.len > 0) (std.fmt.parseFloat(f64, text) catch 0) else 0;
                        }
                    }
                    if (@floor(number) == number and @abs(number) < 9.007199254740992e15) {
                        return Value{ .integer = @intFromFloat(number) };
                    }
                    return Value{ .float = number };
                }
                if (std.mem.eql(u8, name, "checked")) {
                    if (gui.windowed())
                        return Value{ .boolean = gui.getChecked(ctrl) };
                    return Value{ .boolean = ctrl.checked };
                }
                if (std.mem.eql(u8, name, "select")) {
                    if (gui.windowed())
                        return Value{ .integer = gui.getSelect(ctrl) };
                    return Value{ .integer = -1 };
                }
                if (std.mem.eql(u8, name, "items")) {
                    const l = ListVal.create(self.alloc) catch return error.OutOfMemory;
                    if (ctrl.items) |items| try l.items.appendSlice(items.items.items);
                    return Value{ .list = l };
                }
                if (std.mem.eql(u8, name, "prompt")) return Value{ .string = ctrl.prompt };
                if (std.mem.eql(u8, name, "name")) return Value{ .string = ctrl.name };
                return self.throwErr(try std.fmt.allocPrint(self.alloc, "no member '{s}' on a GUI control", .{name}), line);
            },
            .file => |fh| {
                if (std.mem.eql(u8, name, "eof")) return Value{ .boolean = fh.eof };
                return self.throwErr(try std.fmt.allocPrint(self.alloc, "no member '{s}' on a file handle", .{name}), line);
            },
            else => return self.throwErr("member access requires DICT, LIST, STRING or OBJECT", line),
        }
    }

    fn namespaceConst(self: *Interp, ns: []const u8, name: []const u8, line: u32) !Value {
        if (std.mem.eql(u8, ns, "math")) {
            if (std.mem.eql(u8, name, "pi")) return .{ .float = std.math.pi };
            if (std.mem.eql(u8, name, "e")) return .{ .float = std.math.e };
        }
        return self.throwErr(try std.fmt.allocPrint(self.alloc, "unknown constant {s}.{s}", .{ ns, name }), line);
    }

    fn dispatchCall(self: *Interp, callee: *const ast.Expr, args: []const ast.Arg, scope: *Scope, line: u32) anyerror!Value {
        switch (callee.*) {
            .ident => |name| {
                if (self.funcs.get(name)) |f| return self.callFunc(f, args, null, scope);
                if (isConversionName(name)) {
                    const argv = try self.evalArgValues(args, scope);
                    if (argv.len != 1)
                        return self.throwErr(try std.fmt.allocPrint(self.alloc, "{s} takes one argument", .{try upperName(self.alloc, name)}), line);
                    return self.convertValue(name, argv[0], line);
                }
                if (std.mem.eql(u8, name, "env")) {
                    const argv = try self.evalArgValues(args, scope);
                    if (argv.len != 1) return self.throwErr("ENV(name) takes one argument", line);
                    if (argv[0] != .string) return self.throwErr("environment variable names must be STRINGs", line);
                    return self.envGet(argv[0].string);
                }
                if (namespaces.has(name))
                    return self.throwErr(try std.fmt.allocPrint(self.alloc, "'{s}' is a namespace, not a function", .{name}), line);
                return self.throwErr(try std.fmt.allocPrint(self.alloc, "unknown function '{s}'", .{name}), line);
            },
            .member => |m| {
                if (m.obj.* == .ident) {
                    const base = m.obj.ident;
                    const shadowed = scope.get(base) != null or
                        (self.self_obj != null and self.self_obj.?.fields.map.get(base) != null);
                    if (!shadowed) {
                        if (self.modules.get(base)) |module| {
                            for (module.funcs) |f| {
                                if (std.mem.eql(u8, f.name, m.name)) {
                                    return self.callFunc(f, args, null, scope);
                                }
                            }
                            return self.throwErr(try std.fmt.allocPrint(self.alloc, "unknown SUB or FUNCTION '{s}' in module {s}", .{ m.name, base }), line);
                        }
                        if (namespaces.has(base)) {
                            const argv = try self.evalArgValues(args, scope);
                            const full = try std.fmt.allocPrint(self.alloc, "{s}.{s}", .{ base, m.name });
                            return builtins.call(self, full, argv);
                        }
                    }
                }
                const obj = try self.eval(m.obj, scope);
                return self.callMethod(obj, m.name, args, scope, line);
            },
            else => return self.throwErr("this expression cannot be called", line),
        }
    }

    fn evalArgValues(self: *Interp, args: []const ast.Arg, scope: *Scope) ![]Value {
        var out = try self.alloc.alloc(Value, args.len);
        for (args, 0..) |a, i| {
            if (a.name != null) return self.throwErr("named arguments are only supported for SUB, FUNCTION and NEW calls", 0);
            out[i] = try self.eval(a.value, scope);
        }
        return out;
    }

    fn callMethod(self: *Interp, obj: Value, name: []const u8, args: []const ast.Arg, scope: *Scope, line: u32) anyerror!Value {
        switch (obj) {
            .list => |l| {
                const argv = try self.evalArgValues(args, scope);
                if (std.mem.eql(u8, name, "add")) {
                    if (argv.len != 1) return self.throwErr("ADD takes one argument", line);
                    try l.items.append(argv[0]);
                    return .nul;
                }
                if (std.mem.eql(u8, name, "insert")) {
                    if (argv.len != 2 or argv[0] != .integer) return self.throwErr("INSERT takes (index, value)", line);
                    const i = argv[0].integer;
                    if (i < 0 or @as(usize, @intCast(i)) > l.items.items.len) return self.throwErr("insert index out of range", line);
                    try l.items.insert(@intCast(i), argv[1]);
                    return .nul;
                }
                if (std.mem.eql(u8, name, "remove")) {
                    if (argv.len != 1) return self.throwErr("REMOVE takes one argument", line);
                    for (l.items.items, 0..) |item, i| {
                        if (item.equals(argv[0])) {
                            _ = l.items.orderedRemove(i);
                            return .{ .boolean = true };
                        }
                    }
                    return .{ .boolean = false };
                }
                if (std.mem.eql(u8, name, "removeat")) {
                    if (argv.len != 1 or argv[0] != .integer) return self.throwErr("REMOVEAT takes an index", line);
                    const i = argv[0].integer;
                    if (i < 0 or @as(usize, @intCast(i)) >= l.items.items.len) return self.throwErr("index out of range", line);
                    return l.items.orderedRemove(@intCast(i));
                }
                if (std.mem.eql(u8, name, "indexof")) {
                    if (argv.len != 1) return self.throwErr("INDEXOF takes one argument", line);
                    for (l.items.items, 0..) |item, i| {
                        if (item.equals(argv[0])) return .{ .integer = @intCast(i) };
                    }
                    return .{ .integer = -1 };
                }
                if (std.mem.eql(u8, name, "contains")) {
                    if (argv.len != 1) return self.throwErr("CONTAINS takes one argument", line);
                    for (l.items.items) |item| {
                        if (item.equals(argv[0])) return .{ .boolean = true };
                    }
                    return .{ .boolean = false };
                }
                if (std.mem.eql(u8, name, "clear")) {
                    l.items.clearRetainingCapacity();
                    return .nul;
                }
                if (std.mem.eql(u8, name, "sort")) {
                    std.mem.sort(Value, l.items.items, {}, valueLessThan);
                    return .nul;
                }
                if (std.mem.eql(u8, name, "reverse")) {
                    std.mem.reverse(Value, l.items.items);
                    return .nul;
                }
                if (std.mem.eql(u8, name, "length")) {
                    return .{ .integer = @intCast(l.items.items.len) };
                }
                return self.throwErr(try std.fmt.allocPrint(self.alloc, "unknown list method '{s}'", .{name}), line);
            },
            .dict => |d| {
                const argv = try self.evalArgValues(args, scope);
                if (std.mem.eql(u8, name, "add")) {
                    if (argv.len != 2 or argv[0] != .string) return self.throwErr("ADD takes (key, value)", line);
                    if (d.map.contains(argv[0].string))
                        return self.throwErr(try std.fmt.allocPrint(self.alloc, "key '{s}' already exists", .{argv[0].string}), line);
                    try d.map.put(argv[0].string, argv[1]);
                    return .nul;
                }
                if (std.mem.eql(u8, name, "remove")) {
                    if (argv.len != 1 or argv[0] != .string) return self.throwErr("REMOVE takes a key", line);
                    return .{ .boolean = d.map.orderedRemove(argv[0].string) };
                }
                if (std.mem.eql(u8, name, "contains")) {
                    if (argv.len != 1 or argv[0] != .string) return self.throwErr("CONTAINS takes a key", line);
                    return .{ .boolean = d.map.contains(argv[0].string) };
                }
                if (std.mem.eql(u8, name, "keys")) {
                    const l = try ListVal.create(self.alloc);
                    for (d.map.keys()) |k| try l.items.append(.{ .string = k });
                    return .{ .list = l };
                }
                if (std.mem.eql(u8, name, "values")) {
                    const l = try ListVal.create(self.alloc);
                    for (d.map.values()) |v| try l.items.append(v);
                    return .{ .list = l };
                }
                if (std.mem.eql(u8, name, "clear")) {
                    d.map.clearRetainingCapacity();
                    return .nul;
                }
                if (std.mem.eql(u8, name, "length")) {
                    return .{ .integer = @intCast(d.map.count()) };
                }
                return self.throwErr(try std.fmt.allocPrint(self.alloc, "unknown dictionary method '{s}'", .{name}), line);
            },
            .instance => |inst| {
                for (inst.class.methods) |method| {
                    if (std.mem.eql(u8, method.name, name)) {
                        return self.callFunc(method, args, inst, scope);
                    }
                }
                return self.throwErr(try std.fmt.allocPrint(self.alloc, "unknown method '{s}' in class {s}", .{ name, inst.class.name }), line);
            },
            .file => |fh| {
                const argv = try self.evalArgValues(args, scope);
                if (!fh.open) return self.throwErr("file handle is closed", line);
                if (std.mem.eql(u8, name, "readline")) {
                    if (!fh.read_mode) return self.throwErr("file not open for reading", line);
                    const raw = fh.file.reader().readUntilDelimiterOrEofAlloc(self.alloc, '\n', 1 << 24) catch
                        return self.throwErr("read error", line);
                    if (raw) |data| {
                        const pos = fh.file.getPos() catch 0;
                        const size = fh.file.getEndPos() catch 0;
                        if (pos >= size) fh.eof = true;
                        return Value{ .string = std.mem.trimRight(u8, data, "\r\n") };
                    }
                    fh.eof = true;
                    return Value.nul;
                }
                if (std.mem.eql(u8, name, "readall")) {
                    if (!fh.read_mode) return self.throwErr("file not open for reading", line);
                    const data = fh.file.readToEndAlloc(self.alloc, 256 * 1024 * 1024) catch
                        return self.throwErr("read error", line);
                    return Value{ .string = data };
                }
                if (std.mem.eql(u8, name, "writeline")) {
                    if (argv.len != 1) return self.throwErr("WRITELINE takes one argument", line);
                    const text = try self.formatValue(argv[0]);
                    fh.file.writeAll(text) catch return self.throwErr("write error", line);
                    fh.file.writeAll("\n") catch return self.throwErr("write error", line);
                    return .nul;
                }
                if (std.mem.eql(u8, name, "write")) {
                    if (argv.len != 1) return self.throwErr("WRITE takes one argument", line);
                    const text = try self.formatValue(argv[0]);
                    fh.file.writeAll(text) catch return self.throwErr("write error", line);
                    return .nul;
                }
                if (std.mem.eql(u8, name, "flush")) {
                    fh.file.sync() catch {};
                    return .nul;
                }
                if (std.mem.eql(u8, name, "close")) {
                    fh.file.close();
                    fh.open = false;
                    return .nul;
                }
                if (std.mem.eql(u8, name, "eof")) {
                    return Value{ .boolean = fh.eof };
                }
                return self.throwErr(try std.fmt.allocPrint(self.alloc, "unknown file method '{s}'", .{name}), line);
            },
            .db => |dh| {
                const argv = try self.evalArgValues(args, scope);
                if (std.mem.eql(u8, name, "exec")) {
                    if (!dh.open) return self.throwErr("database is closed", line);
                    if (argv.len < 1 or argv[0] != .string) return self.throwErr("EXEC requires an SQL string", line);
                    const params = try self.sqlParams(argv[1..], line);
                    const changed = db_exec(dh, argv[0].string, params) catch |e| {
                        return self.dbError(dh, e, line);
                    };
                    return Value{ .integer = changed };
                }
                if (std.mem.eql(u8, name, "query")) {
                    if (!dh.open) return self.throwErr("database is closed", line);
                    if (argv.len < 1 or argv[0] != .string) return self.throwErr("QUERY requires an SQL string", line);
                    const params = try self.sqlParams(argv[1..], line);
                    return db_query(self.alloc, dh, argv[0].string, params) catch |e| {
                        return self.dbError(dh, e, line);
                    };
                }
                if (std.mem.eql(u8, name, "begin")) {
                    return self.dbSimple(dh, "BEGIN", line);
                }
                if (std.mem.eql(u8, name, "commit")) {
                    return self.dbSimple(dh, "COMMIT", line);
                }
                if (std.mem.eql(u8, name, "rollback")) {
                    return self.dbSimple(dh, "ROLLBACK", line);
                }
                if (std.mem.eql(u8, name, "close")) {
                    if (dh.open) {
                        db_close(dh);
                    }
                    return .nul;
                }
                if (std.mem.eql(u8, name, "lasterror")) {
                    return Value{ .string = db_lastError(dh) };
                }
                return self.throwErr(try std.fmt.allocPrint(self.alloc, "unknown database method '{s}'", .{name}), line);
            },
            .control => |ctrl| {
                const argv = try self.evalArgValues(args, scope);
                if (std.mem.eql(u8, name, "add")) {
                    if (argv.len != 1) return self.throwErr("ADD takes one argument", line);
                    const text = try self.formatValue(argv[0]);
                    if (ctrl.items == null) ctrl.items = try ListVal.create(self.alloc);
                    try ctrl.items.?.items.append(.{ .string = text });
                    if (ctrl.hwnd != 0 and gui.windowed()) {
                        gui.addItem(ctrl, text);
                    }
                    return .nul;
                }
                if (std.mem.eql(u8, name, "clear")) {
                    if (ctrl.items) |items| items.items.clearRetainingCapacity();
                    ctrl.text = "";
                    if (ctrl.hwnd != 0 and gui.windowed()) {
                        gui.clearItems(ctrl);
                    }
                    return .nul;
                }
                if (std.mem.eql(u8, name, "removeat")) {
                    if (argv.len != 1 or argv[0] != .integer) return self.throwErr("REMOVEAT takes an index", line);
                    const idx = argv[0].integer;
                    if (ctrl.items) |items| {
                        if (idx < 0 or @as(usize, @intCast(idx)) >= items.items.items.len)
                            return self.throwErr("index out of range", line);
                        _ = items.items.orderedRemove(@intCast(idx));
                    }
                    if (ctrl.hwnd != 0 and gui.windowed()) {
                        gui.removeItemAt(ctrl, idx);
                    }
                    return .nul;
                }
                return self.throwErr(try std.fmt.allocPrint(self.alloc, "unknown control method '{s}' (ADD, CLEAR, REMOVEAT)", .{name}), line);
            },
            else => return self.throwErr("this value has no methods", line),
        }
    }

    fn sqlParams(self: *Interp, argv: []Value, line: u32) ![]Value {
        if (argv.len == 0) return &.{};
        if (argv.len == 1 and argv[0] == .list) return argv[0].list.items.items;
        for (argv) |a| {
            if (a == .list) return self.throwErr("pass parameters either as one LIST or as separate arguments", line);
        }
        return argv;
    }

    fn dbError(self: *Interp, dh: *value.DbHandle, e: anyerror, line: u32) !Value {
        const detail = switch (e) {
            error.SqlPrepare, error.SqlStep => db_lastError(dh),
            else => @errorName(e),
        };
        return self.throwErr(try std.fmt.allocPrint(self.alloc, "database error: {s}", .{detail}), line);
    }

    fn dbSimple(self: *Interp, dh: *value.DbHandle, sql: []const u8, line: u32) !Value {
        _ = db_exec(dh, sql, &.{}) catch |e| {
            return self.dbError(dh, e, line);
        };
        return .nul;
    }

    pub fn callFunc(self: *Interp, f: *const ast.FuncDef, args: []const ast.Arg, inst: ?*Instance, caller_scope: *Scope) anyerror!Value {
        if (self.depth > 400) return self.throwErr("recursion too deep", f.line);
        const scope = try Scope.create(self.alloc, self.globals);

        var positional = std.ArrayList(Value).init(self.alloc);
        var named = std.StringHashMap(Value).init(self.alloc);
        for (args) |a| {
            if (a.name) |n| {
                if (named.contains(n)) return self.throwErr("duplicate named argument", f.line);
                try named.put(n, try self.eval(a.value, caller_scope));
            } else {
                try positional.append(try self.eval(a.value, caller_scope));
            }
        }
        if (positional.items.len > f.params.len)
            return self.throwErr(try std.fmt.allocPrint(self.alloc, "too many arguments in call to {s}", .{f.name}), f.line);

        const bound = try self.alloc.alloc(bool, f.params.len);
        @memset(bound, false);
        var next_pos: usize = 0;
        for (f.params, 0..) |p, i| {
            var v: ?Value = null;
            if (next_pos < positional.items.len) {
                v = positional.items[next_pos];
                next_pos += 1;
                bound[i] = true;
            } else if (named.get(p.name)) |nv| {
                v = nv;
                bound[i] = true;
            } else if (p.default) |def| {
                v = try self.eval(def, scope);
                bound[i] = true;
            }
            if (v) |vv| {
                if (p.ty) |ty| try self.checkType(ty, vv, f.line);
                try scope.declare(p.name, vv);
            }
        }
        for (f.params, 0..) |p, i| {
            if (!bound[i])
                return self.throwErr(try std.fmt.allocPrint(self.alloc, "missing argument '{s}' in call to {s}", .{ p.name, f.name }), f.line);
        }
        var nit = named.keyIterator();
        while (nit.next()) |kptr| {
            const k = kptr.*;
            var found = false;
            for (f.params) |p| {
                if (std.mem.eql(u8, p.name, k)) found = true;
            }
            if (!found)
                return self.throwErr(try std.fmt.allocPrint(self.alloc, "unknown argument '{s}' in call to {s}", .{ k, f.name }), f.line);
        }

        const saved_obj = self.self_obj;
        const saved_class = self.self_class;
        if (inst) |i| {
            self.self_obj = i;
            self.self_class = i.class;
        }
        self.depth += 1;
        defer {
            self.depth -= 1;
            self.self_obj = saved_obj;
            self.self_class = saved_class;
        }

        self.ret_slot = null;
        self.execStmts(f.body, scope) catch |e| switch (e) {
            error.ReturnSignal => {},
            else => return e,
        };
        if (f.is_function) {
            return self.ret_slot orelse Value.nul;
        }
        return .nul;
    }

    fn instantiate(self: *Interp, class_name: []const u8, args: []const ast.Arg, scope: *Scope, line: u32) !Value {
        const class = self.classes.get(class_name) orelse
            return self.throwErr(try std.fmt.allocPrint(self.alloc, "unknown class '{s}'", .{class_name}), line);
        const inst = try self.alloc.create(Instance);
        inst.* = .{ .class = class, .fields = try DictVal.create(self.alloc) };
        for (class.fields) |field| {
            const v: Value = if (field.init) |ie| try self.eval(ie, scope) else try self.defaultValue(field.ty, line);
            if (field.ty) |ty| try self.checkType(ty, v, line);
            try inst.fields.map.put(field.name, v);
        }
        for (class.methods) |method| {
            if (std.mem.eql(u8, method.name, "init")) {
                _ = try self.callFunc(method, args, inst, scope);
                return Value{ .instance = inst };
            }
        }
        if (args.len > 0)
            return self.throwErr(try std.fmt.allocPrint(self.alloc, "class {s} has no Init constructor", .{class_name}), line);
        return .{ .instance = inst };
    }

    // ---------- type conversion builtins ----------

    fn isConversionName(name: []const u8) bool {
        const names = [_][]const u8{ "int", "float", "str", "val", "bool", "type" };
        for (names) |n| {
            if (std.mem.eql(u8, name, n)) return true;
        }
        return false;
    }

    fn upperName(alloc: std.mem.Allocator, name: []const u8) ![]const u8 {
        const out = try alloc.alloc(u8, name.len);
        for (name, 0..) |c, i| out[i] = std.ascii.toUpper(c);
        return out;
    }

    /// INT, FLOAT, STR, VAL, BOOL and TYPE convert between the scalar types.
    /// Invalid string conversions raise catchable runtime errors rather than
    /// silently producing zero values (spec section 9).
    fn convertValue(self: *Interp, name: []const u8, v: Value, line: u32) !Value {
        if (std.mem.eql(u8, name, "int")) {
            switch (v) {
                .integer => return v,
                .float => |f| {
                    const i = value.Value.safeIntFromFloat(@trunc(f)) orelse
                        return self.throwErr("value out of range for INTEGER", line);
                    return Value{ .integer = i };
                },
                .boolean => |b| return Value{ .integer = if (b) 1 else 0 },
                .string => |s| {
                    const t = std.mem.trim(u8, s, " \t\r\n");
                    if (std.fmt.parseInt(i64, t, 10)) |i| {
                        return Value{ .integer = i };
                    } else |_| {}
                    if (std.fmt.parseFloat(f64, t)) |f| {
                        const i = value.Value.safeIntFromFloat(@trunc(f)) orelse
                            return self.throwErr("value out of range for INTEGER", line);
                        return Value{ .integer = i };
                    } else |_| {}
                    return self.throwErr(try std.fmt.allocPrint(self.alloc, "cannot parse '{s}' as INTEGER", .{s}), line);
                },
                else => return self.throwErr("cannot convert this value to INTEGER", line),
            }
        }
        if (std.mem.eql(u8, name, "float")) {
            switch (v) {
                .integer => |i| return Value{ .float = @floatFromInt(i) },
                .float => return v,
                .boolean => |b| return Value{ .float = if (b) 1 else 0 },
                .string => return self.parseAs(v, "float", line),
                else => return self.throwErr("cannot convert this value to FLOAT", line),
            }
        }
        if (std.mem.eql(u8, name, "bool")) {
            switch (v) {
                .boolean => return v,
                .integer => |i| return Value{ .boolean = i != 0 },
                .float => |f| return Value{ .boolean = f != 0 },
                .string => return self.parseAs(v, "bool", line),
                else => return self.throwErr("cannot convert this value to BOOL", line),
            }
        }
        if (std.mem.eql(u8, name, "str")) {
            return Value{ .string = try self.formatValue(v) };
        }
        if (std.mem.eql(u8, name, "val")) {
            switch (v) {
                .integer, .float => return v,
                .string => |s| {
                    const t = std.mem.trim(u8, s, " \t\r\n");
                    if (std.fmt.parseInt(i64, t, 10)) |i| {
                        return Value{ .integer = i };
                    } else |_| {}
                    if (std.fmt.parseFloat(f64, t)) |f| {
                        return Value{ .float = f };
                    } else |_| {}
                    return self.throwErr(try std.fmt.allocPrint(self.alloc, "cannot parse '{s}' as a number", .{s}), line);
                },
                else => return self.throwErr("VAL requires a STRING or number", line),
            }
        }
        return Value{ .string = v.typeName() };
    }

    fn parseAs(self: *Interp, v: Value, ty: []const u8, line: u32) !Value {        if (std.mem.eql(u8, ty, "integer")) {
            switch (v) {
                .integer => return v,
                .float => |f| {
                    const t = value.Value.safeIntFromFloat(@trunc(f)) orelse
                        return self.throwErr("value out of range for INTEGER", line);
                    return Value{ .integer = t };
                },
                .string => |s| {
                    const t = std.mem.trim(u8, s, " \t\r\n");
                    const i = std.fmt.parseInt(i64, t, 10) catch
                        return self.throwErr(try std.fmt.allocPrint(self.alloc, "cannot parse '{s}' as INTEGER", .{s}), line);
                    return Value{ .integer = i };
                },
                else => return self.throwErr("cannot convert this value to INTEGER", line),
            }
        }
        if (std.mem.eql(u8, ty, "float")) {
            switch (v) {
                .integer => |i| return .{ .float = @floatFromInt(i) },
                .float => return v,
                .string => |s| {
                    const t = std.mem.trim(u8, s, " \t\r\n");
                    const f = std.fmt.parseFloat(f64, t) catch
                        return self.throwErr(try std.fmt.allocPrint(self.alloc, "cannot parse '{s}' as FLOAT", .{s}), line);
                    return Value{ .float = f };
                },
                else => return self.throwErr("cannot convert this value to FLOAT", line),
            }
        }
        if (std.mem.eql(u8, ty, "bool")) {
            switch (v) {
                .boolean => return v,
                .string => |s| {
                    const lower = try std.ascii.allocLowerString(self.alloc, std.mem.trim(u8, s, " \t\r\n"));
                    if (std.mem.eql(u8, lower, "true")) return Value{ .boolean = true };
                    if (std.mem.eql(u8, lower, "false")) return Value{ .boolean = false };
                    return self.throwErr(try std.fmt.allocPrint(self.alloc, "cannot parse '{s}' as BOOL", .{s}), line);
                },
                else => return self.throwErr("cannot convert this value to BOOL", line),
            }
        }
        if (std.mem.eql(u8, ty, "string")) {
            return .{ .string = try self.formatValue(v) };
        }
        if (std.mem.eql(u8, ty, "json")) {
            if (v != .string) return self.throwErr("PARSE AS JSON requires a STRING", line);
            var jerr: []const u8 = "";
            const parsed = json.parse(self.alloc, v.string, &jerr) catch
                return self.throwErr(try std.fmt.allocPrint(self.alloc, "invalid JSON: {s}", .{jerr}), line);
            return parsed;
        }
        if (std.mem.eql(u8, ty, "csv")) {
            if (v != .string) return self.throwErr("PARSE AS CSV requires a STRING", line);
            return builtins.parseCsvText(self, v.string);
        }
        return self.throwErr(try std.fmt.allocPrint(self.alloc, "cannot PARSE AS {s}", .{ty}), line);
    }

    fn binop(self: *Interp, op: ast.BinOp, a: Value, b: Value) !Value {
        switch (op) {
            .add => {
                if (a == .string or b == .string) {
                    const sa = try self.formatValue(a);
                    const sb = try self.formatValue(b);
                    return .{ .string = try std.mem.concat(self.alloc, u8, &.{ sa, sb }) };
                }
                if (a == .list and b == .list) {
                    const l = try ListVal.create(self.alloc);
                    try l.items.appendSlice(a.list.items.items);
                    try l.items.appendSlice(b.list.items.items);
                    return Value{ .list = l };
                }
                return addValues(a, b);
            },
            .sub => return numOp(a, b, struct {
                fn f(x: f64, y: f64) f64 {
                    return x - y;
                }
            }.f, struct {
                fn f(x: i64, y: i64) i64 {
                    return x -% y;
                }
            }.f),
            .mul => return numOp(a, b, struct {
                fn f(x: f64, y: f64) f64 {
                    return x * y;
                }
            }.f, struct {
                fn f(x: i64, y: i64) i64 {
                    return x *% y;
                }
            }.f),
            .div => {
                const bf = b.asFloat();
                if (bf == 0) return self.throwErr("division by zero", 0);
                if (a == .integer and b == .integer) {
                    const bi = b.integer;
                    if (bi == -1 and a.integer == std.math.minInt(i64)) {
                        return .{ .float = a.asFloat() / bf };
                    }
                    if (bi != 0 and @rem(a.integer, bi) == 0) return Value{ .integer = @divTrunc(a.integer, bi) };
                }
                return .{ .float = a.asFloat() / bf };
            },
            .mod => {
                if (a == .integer and b == .integer) {
                    if (b.integer == 0) return self.throwErr("modulo by zero", 0);
                    if (b.integer == -1 and a.integer == std.math.minInt(i64)) {
                        return .{ .float = 0 };
                    }
                    return .{ .integer = @rem(a.integer, b.integer) };
                }
                const bf = b.asFloat();
                if (bf == 0) return self.throwErr("modulo by zero", 0);
                return .{ .float = @mod(a.asFloat(), bf) };
            },
            .pow => {
                if (a == .integer and b == .integer and b.integer >= 0) {
                    var result: i64 = 1;
                    var base = a.integer;
                    var exp: u64 = @intCast(b.integer);
                    var overflowed = false;
                    while (exp > 0) : (exp >>= 1) {
                        if (exp & 1 == 1) {
                            const mul = @mulWithOverflow(result, base);
                            if (mul[1] != 0) {
                                overflowed = true;
                                break;
                            }
                            result = mul[0];
                        }
                        const sq = @mulWithOverflow(base, base);
                        if (sq[1] != 0 and exp > 1) {
                            overflowed = true;
                            break;
                        }
                        base = sq[0];
                    }
                    if (!overflowed) return .{ .integer = result };
                }
                return .{ .float = std.math.pow(f64, a.asFloat(), b.asFloat()) };
            },
            .eq => return .{ .boolean = a.equals(b) },
            .neq => return .{ .boolean = !a.equals(b) },
            .lt => {
                const c = compare(a, b) catch return self.throwErr("cannot compare these values", 0);
                return .{ .boolean = c < 0 };
            },
            .gt => {
                const c = compare(a, b) catch return self.throwErr("cannot compare these values", 0);
                return .{ .boolean = c > 0 };
            },
            .le => {
                const c = compare(a, b) catch return self.throwErr("cannot compare these values", 0);
                return .{ .boolean = c <= 0 };
            },
            .ge => {
                const c = compare(a, b) catch return self.throwErr("cannot compare these values", 0);
                return .{ .boolean = c >= 0 };
            },
            else => return self.throwErr("invalid operator", 0),
        }
    }

    // ---------- formatting ----------

    pub fn formatValue(self: *Interp, v: Value) anyerror![]const u8 {
        return self.formatValueAlloc(self.alloc, v);
    }

    /// Formats into the given allocator, for callers that only need the text
    /// transiently (GUI rendering) and must not grow the interpreter arena
    /// every frame.
    pub fn formatValueAlloc(self: *Interp, alloc: std.mem.Allocator, v: Value) anyerror![]const u8 {
        return switch (v) {
            .integer => |i| try std.fmt.allocPrint(alloc, "{d}", .{i}),
            .float => |f| try std.fmt.allocPrint(alloc, "{d}", .{f}),
            .string => |s| s,
            .boolean => |b| if (b) "TRUE" else "FALSE",
            .nul => "NULL",
            .list => |l| blk: {
                var out = std.ArrayList(u8).init(alloc);
                try out.append('[');
                for (l.items.items, 0..) |item, i| {
                    if (i > 0) try out.appendSlice(", ");
                    try out.appendSlice(try self.formatValue(item));
                }
                try out.append(']');
                break :blk out.items;
            },
            .dict => |d| blk: {
                var out = std.ArrayList(u8).init(alloc);
                try out.append('{');
                var it = d.map.iterator();
                var first = true;
                while (it.next()) |entry| {
                    if (!first) try out.appendSlice(", ");
                    first = false;
                    try out.appendSlice(entry.key_ptr.*);
                    try out.appendSlice(": ");
                    try out.appendSlice(try self.formatValue(entry.value_ptr.*));
                }
                try out.append('}');
                break :blk out.items;
            },
            .instance => |inst| try std.fmt.allocPrint(alloc, "<{s}>", .{inst.class.name}),
            .file => "<FILE>",
            .db => "<DATABASE>",
            .control => |ctrl| ctrl.text,
            .date => |d| try std.fmt.allocPrint(alloc, "{d:0>4}-{d:0>2}-{d:0>2}", .{ @as(u32, @intCast(d.year)), d.month, d.day }),
            .time => |t| try std.fmt.allocPrint(alloc, "{d:0>2}:{d:0>2}:{d:0>2}", .{ t.hour, t.minute, t.second }),
        };
    }
};

// ---------- helpers ----------

fn addValues(a: Value, b: Value) Value {
    if (a == .integer and b == .integer) return .{ .integer = a.integer +% b.integer };
    return .{ .float = a.asFloat() + b.asFloat() };
}

fn numOp(a: Value, b: Value, comptime ff: fn (f64, f64) f64, comptime ii: fn (i64, i64) i64) Value {
    if (a == .integer and b == .integer) return .{ .integer = ii(a.integer, b.integer) };
    return .{ .float = ff(a.asFloat(), b.asFloat()) };
}

fn compare(a: Value, b: Value) !i8 {
    switch (a) {
        .integer, .float => {
            if (!b.isNumber()) return error.QBZ;
            const af = a.asFloat();
            const bf = b.asFloat();
            if (af < bf) return -1;
            if (af > bf) return 1;
            return 0;
        },
        .string => |s| {
            if (b != .string) return error.QBZ;
            return switch (std.mem.order(u8, s, b.string)) {
                .lt => -1,
                .gt => 1,
                .eq => 0,
            };
        },
        .boolean => {
            if (b != .boolean) return error.QBZ;
            const ai: u8 = if (a.boolean) 1 else 0;
            const bi: u8 = if (b.boolean) 1 else 0;
            if (ai < bi) return -1;
            if (ai > bi) return 1;
            return 0;
        },
        else => return error.QBZ,
    }
}

fn valueInRange(subject: Value, lo: Value, hi: Value) bool {
    if (!subject.isNumber() or !lo.isNumber() or !hi.isNumber()) {
        if (subject == .string and lo == .string and hi == .string) {
            return std.mem.order(u8, subject.string, lo.string) != .lt and
                std.mem.order(u8, subject.string, hi.string) != .gt;
        }
        return false;
    }
    return subject.asFloat() >= lo.asFloat() and subject.asFloat() <= hi.asFloat();
}

fn valueLessThan(_: void, a: Value, b: Value) bool {
    if (a == .string and b == .string) return std.mem.order(u8, a.string, b.string) == .lt;
    if (a.isNumber() and b.isNumber()) return a.asFloat() < b.asFloat();
    return false;
}

fn parseInputValue(raw: []const u8) Value {
    if (raw.len == 0) return .{ .string = "" };
    if (std.fmt.parseInt(i64, raw, 10)) |i| {
        return .{ .integer = i };
    } else |_| {}
    if (std.fmt.parseFloat(f64, raw)) |f| {
        return .{ .float = f };
    } else |_| {}
    return .{ .string = raw };
}

pub const namespaces = struct {
    const names = [_][]const u8{
        "string", "math", "date", "time", "rand", "timer", "env", "file", "json", "csv",
        "shell",  "url",  "http", "database", "gui", "console", "dir",
    };

    pub fn has(name: []const u8) bool {
        for (names) |n| {
            if (std.mem.eql(u8, n, name)) return true;
        }
        return false;
    }
};

const database = @import("runtime/database.zig");
const db_exec = database.exec;
const db_query = database.query;
const db_close = database.close;
const db_lastError = database.lastError;
