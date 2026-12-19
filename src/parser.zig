const std = @import("std");
const tok = @import("token.zig");
const ast = @import("ast.zig");

const Kind = tok.Kind;
const Token = tok.Token;

pub const LoadedFile = struct {
    src: []const u8,
    canon: []const u8,
    dir: []const u8,
};

pub const Loader = struct {
    alloc: std.mem.Allocator,
    included: *std.StringHashMap(void),
    load: *const fn (alloc: std.mem.Allocator, from_dir: []const u8, rel: []const u8) anyerror!LoadedFile,
    from_dir: []const u8 = ".",
};

pub const ParseError = struct {
    msg: []const u8,
    line: u32,
};

pub const Parser = struct {
    alloc: std.mem.Allocator,
    tokens: []Token,
    pos: usize = 0,
    err: ?ParseError = null,
    loader: ?*Loader = null,
    depth: usize = 0,

    pub fn init(alloc: std.mem.Allocator, tokens: []Token) Parser {
        return .{ .alloc = alloc, .tokens = tokens };
    }

    pub fn parseProgram(self: *Parser) ![]ast.Stmt {
        var stmts = std.ArrayList(ast.Stmt).init(self.alloc);
        self.skipNewlines();
        while (!self.at(.eof)) {
            const s = self.parseStatement() catch |e| return e;
            try stmts.append(s);
            self.skipNewlines();
        }
        if (self.err != null) return error.ParseFailed;
        return self.expandIncludes(stmts.items);
    }

    fn expandIncludes(self: *Parser, stmts: []ast.Stmt) anyerror![]ast.Stmt {
        var out = std.ArrayList(ast.Stmt).init(self.alloc);
        for (stmts) |s| {
            if (s != .include_stmt) {
                try out.append(s);
                continue;
            }
            const inc = s.include_stmt;
            const ld = self.loader orelse {
                try out.append(s);
                continue;
            };
            if (self.depth > 32) {
                self.fail("INCLUDE nesting too deep");
                return error.ParseFailed;
            }
            const loaded = ld.load(ld.alloc, ld.from_dir, inc.path) catch {
                self.fail(try std.fmt.allocPrint(self.alloc, "cannot include '{s}'", .{inc.path}));
                return error.ParseFailed;
            };
            if (ld.included.contains(loaded.canon)) continue;
            try ld.included.put(loaded.canon, {});
            var lex = @import("lexer.zig").Lexer.init(self.alloc, loaded.src);
            const toks = lex.tokenize() catch {
                self.fail(try std.fmt.allocPrint(self.alloc, "lexical error in included file '{s}'", .{inc.path}));
                return error.ParseFailed;
            };
            var sub = Parser.init(self.alloc, toks);
            sub.loader = ld;
            sub.depth = self.depth + 1;
            const included_stmts = sub.parseProgram() catch {
                if (sub.err) |se| {
                    self.fail(try std.fmt.allocPrint(self.alloc, "{s} (in included file '{s}')", .{ se.msg, inc.path }));
                }
                return error.ParseFailed;
            };
            try out.appendSlice(included_stmts);
        }
        return out.items;
    }

    // ----- token helpers -----

    fn peek(self: *Parser) Token {
        return self.tokens[self.pos];
    }

    fn peekAt(self: *Parser, off: usize) Token {
        const i = @min(self.pos + off, self.tokens.len - 1);
        return self.tokens[i];
    }

    fn next(self: *Parser) Token {
        const t = self.tokens[self.pos];
        if (self.pos < self.tokens.len - 1) self.pos += 1;
        return t;
    }

    fn at(self: *Parser, kind: Kind) bool {
        return self.peek().kind == kind;
    }

    fn atAny(self: *Parser, kinds: []const Kind) bool {
        const k = self.peek().kind;
        for (kinds) |kk| {
            if (k == kk) return true;
        }
        return false;
    }

    fn expect(self: *Parser, kind: Kind, what: []const u8) !Token {
        if (self.peek().kind != kind) {
            self.fail(try std.fmt.allocPrint(self.alloc, "expected {s}", .{what}));
            return error.ParseFailed;
        }
        return self.next();
    }

    fn expectIdent(self: *Parser, what: []const u8) ![]const u8 {
        if (self.peek().kind != .ident) {
            self.fail(try std.fmt.allocPrint(self.alloc, "expected {s}", .{what}));
            return error.ParseFailed;
        }
        return self.next().text;
    }

    fn fail(self: *Parser, msg: []const u8) void {
        if (self.err == null) self.err = .{ .msg = msg, .line = self.peek().line };
    }

    fn skipNewlines(self: *Parser) void {
        while (self.at(.newline)) _ = self.next();
    }

    fn expectLineEnd(self: *Parser) !void {
        if (self.at(.eof)) return;
        if (self.peek().kind != .newline) {
            self.fail("expected end of line");
            return error.ParseFailed;
        }
        self.skipNewlines();
    }

    fn makeExpr(self: *Parser, e: ast.Expr) !*const ast.Expr {
        const p = try self.alloc.create(ast.Expr);
        p.* = e;
        return p;
    }

    // ----- statements -----

    fn parseStatement(self: *Parser) anyerror!ast.Stmt {
        const t = self.peek();
        switch (t.kind) {
            .kw_dim, .kw_let, .kw_const => return self.parseDecl(),
            .kw_if => return self.parseIf(),
            .kw_select => return self.parseSelect(),
            .kw_for => return self.parseFor(),
            .kw_while => return self.parseWhile(),
            .kw_do => return self.parseDo(),
            .kw_exit => {
                _ = self.next();
                if (self.at(.kw_for)) {
                    _ = self.next();
                    return .{ .exit = .for_loop };
                }
                if (self.at(.kw_while)) {
                    _ = self.next();
                    return .{ .exit = .while_loop };
                }
                if (self.at(.kw_do)) {
                    _ = self.next();
                    return .{ .exit = .do_loop };
                }
                self.fail("expected FOR, WHILE or DO after EXIT");
                return error.ParseFailed;
            },
            .kw_sub, .kw_function => return self.parseFuncDef(),
            .kw_return => {
                _ = self.next();
                if (self.at(.newline) or self.at(.eof)) return .{ .return_stmt = null };
                const v = try self.parseExpression();
                try self.expectLineEnd();
                return .{ .return_stmt = v };
            },
            .kw_print => return self.parsePrint(),
            .kw_input => return self.parseInput(),
            .kw_cls => {
                _ = self.next();
                try self.expectLineEnd();
                return .cls_stmt;
            },
            .kw_locate => {
                const line = self.next().line;
                const row = try self.parseExpression();
                _ = try self.expect(.comma, "',' in LOCATE");
                const col = try self.parseExpression();
                try self.expectLineEnd();
                return .{ .locate_stmt = .{ .row = row, .col = col, .line = line } };
            },
            .kw_color => return self.parseColor(),
            .kw_try => return self.parseTry(),
            .kw_include => {
                _ = self.next();
                const p = try self.expect(.str, "a file path string after INCLUDE");
                try self.expectLineEnd();
                return .{ .include_stmt = .{ .path = p.text, .line = p.line } };
            },
            .kw_import => {
                _ = self.next();
                _ = try self.expectIdent("a module name after IMPORT");
                try self.expectLineEnd();
                // IMPORT is a no-op: standard namespaces are always available.
                return .{ .include_stmt = .{ .path = "", .line = self.peek().line } };
            },
            .kw_shell => {
                _ = self.next();
                const cmd = try self.parseExpression();
                var wait = false;
                if (self.at(.ident) and std.mem.eql(u8, self.peek().text, "wait")) {
                    _ = self.next();
                    wait = true;
                }
                const line = self.peek().line;
                try self.expectLineEnd();
                return .{ .shell_stmt = .{ .cmd = cmd, .wait = wait, .line = line } };
            },
            .kw_window => {
                _ = self.next();
                const p = try self.expect(.str, "a title string after WINDOW");
                try self.expectLineEnd();
                return .{ .window_stmt = .{ .title = p.text } };
            },
            .kw_gui => return self.parseGuiBlock(),
            .kw_class => return self.parseClass(),
            .kw_module => return self.parseModule(),
            else => return self.parseExprStatement(),
        }
    }

    fn parseDecl(self: *Parser) anyerror!ast.Stmt {
        const kw = self.next().kind;
        const name = try self.expectIdent("a variable name");
        var ty: ?[]const u8 = null;
        if (self.at(.kw_as)) {
            _ = self.next();
            ty = try self.expectTypeName();
        }
        var initializer: ?*const ast.Expr = null;
        if (self.at(.eq)) {
            _ = self.next();
            initializer = try self.parseExpression();
        }
        try self.expectLineEnd();
        const decl = ast.Decl{ .name = name, .ty = ty, .init = initializer, .line = self.peek().line };
        return switch (kw) {
            .kw_dim => .{ .dim = decl },
            .kw_let => .{ .let_stmt = decl },
            else => .{ .const_stmt = decl },
        };
    }

    fn expectTypeName(self: *Parser) ![]const u8 {
        const t = self.peek();
        if (t.kind != .ident) {
            self.fail("expected a type name");
            return error.ParseFailed;
        }
        _ = self.next();
        return t.text;
    }

    fn parseIf(self: *Parser) anyerror!ast.Stmt {
        _ = try self.expect(.kw_if, "IF");
        var clauses = std.ArrayList(ast.IfClause).init(self.alloc);

        while (true) {
            const cond = try self.parseExpression();
            _ = try self.expect(.kw_then, "THEN");
            if (self.at(.newline)) {
                self.skipNewlines();
                const body = try self.parseBlock(&.{ .kw_elseif, .kw_else, .kw_end });
                try clauses.append(.{ .cond = cond, .body = body });
            } else {
                const s = try self.parseStatement();
                var one = try self.alloc.alloc(ast.Stmt, 1);
                one[0] = s;
                try clauses.append(.{ .cond = cond, .body = one });
                return .{ .if_stmt = .{ .clauses = clauses.items, .else_body = null } };
            }
            if (self.at(.kw_elseif)) {
                _ = self.next();
                continue;
            }
            break;
        }
        var else_body: ?[]ast.Stmt = null;
        if (self.at(.kw_else)) {
            _ = self.next();
            self.skipNewlines();
            else_body = try self.parseBlock(&.{.kw_end});
        }
        _ = try self.expect(.kw_end, "END");
        _ = try self.expect(.kw_if, "IF after END");
        try self.expectLineEnd();
        return .{ .if_stmt = .{ .clauses = clauses.items, .else_body = else_body } };
    }

    fn parseSelect(self: *Parser) anyerror!ast.Stmt {
        _ = try self.expect(.kw_select, "SELECT");
        _ = try self.expect(.kw_case, "CASE after SELECT");
        const subject = try self.parseExpression();
        try self.expectLineEnd();
        var cases = std.ArrayList(ast.SelectCase).init(self.alloc);
        var else_body: ?[]ast.Stmt = null;
        while (!self.at(.kw_end)) {
            if (self.at(.kw_case)) {
                _ = self.next();
                if (self.at(.kw_else)) {
                    _ = self.next();
                    self.skipNewlines();
                    else_body = try self.parseBlock(&.{ .kw_case, .kw_end });
                    continue;
                }
                var values = std.ArrayList(ast.CaseValue).init(self.alloc);
                while (true) {
                    const lo = try self.parseExpression();
                    var hi: ?*const ast.Expr = null;
                    if (self.at(.kw_to)) {
                        _ = self.next();
                        hi = try self.parseExpression();
                    }
                    try values.append(.{ .lo = lo, .hi = hi });
                    if (self.at(.comma)) {
                        _ = self.next();
                        continue;
                    }
                    break;
                }
                try self.expectLineEnd();
                const body = try self.parseBlock(&.{ .kw_case, .kw_end });
                try cases.append(.{ .values = values.items, .body = body });
                continue;
            }
            self.fail("expected CASE inside SELECT");
            return error.ParseFailed;
        }
        _ = try self.expect(.kw_end, "END");
        _ = try self.expect(.kw_select, "SELECT after END");
        try self.expectLineEnd();
        return .{ .select = .{ .subject = subject, .cases = cases.items, .else_body = else_body } };
    }

    fn parseFor(self: *Parser) anyerror!ast.Stmt {
        const line = self.peek().line;
        _ = try self.expect(.kw_for, "FOR");
        if (self.at(.kw_each)) {
            _ = self.next();
            const name = try self.expectIdent("a loop variable");
            _ = try self.expect(.kw_in, "IN");
            const iterable = try self.parseExpression();
            try self.expectLineEnd();
            const body = try self.parseBlock(&.{.kw_next});
            _ = try self.expect(.kw_next, "NEXT");
            if (self.at(.ident)) _ = self.next();
            try self.expectLineEnd();
            return .{ .for_each = .{ .var_name = name, .iterable = iterable, .body = body, .line = line } };
        }
        const name = try self.expectIdent("a loop variable");
        _ = try self.expect(.eq, "'=' in FOR");
        const from = try self.parseExpression();
        _ = try self.expect(.kw_to, "TO");
        const to = try self.parseExpression();
        var step: ?*const ast.Expr = null;
        if (self.at(.kw_step)) {
            _ = self.next();
            step = try self.parseExpression();
        }
        try self.expectLineEnd();
        const body = try self.parseBlock(&.{.kw_next});
        _ = try self.expect(.kw_next, "NEXT");
        if (self.at(.ident)) _ = self.next();
        try self.expectLineEnd();
        return .{ .for_stmt = .{ .var_name = name, .from = from, .to = to, .step = step, .body = body, .line = line } };
    }

    fn parseWhile(self: *Parser) anyerror!ast.Stmt {
        _ = try self.expect(.kw_while, "WHILE");
        const cond = try self.parseExpression();
        try self.expectLineEnd();
        const body = try self.parseBlock(&.{.kw_wend});
        _ = try self.expect(.kw_wend, "WEND");
        try self.expectLineEnd();
        return .{ .while_stmt = .{ .cond = cond, .body = body } };
    }

    fn parseDo(self: *Parser) anyerror!ast.Stmt {
        _ = try self.expect(.kw_do, "DO");
        var cond: ?*const ast.Expr = null;
        if (self.at(.kw_while)) {
            _ = self.next();
            cond = try self.parseExpression();
        }
        try self.expectLineEnd();
        const body = try self.parseBlock(&.{.kw_loop});
        _ = try self.expect(.kw_loop, "LOOP");
        try self.expectLineEnd();
        if (cond) |c| {
            return .{ .do_while = .{ .cond = c, .body = body } };
        }
        return .{ .do_loop = .{ .body = body } };
    }

    fn parseFuncDef(self: *Parser) anyerror!ast.Stmt {
        const line = self.peek().line;
        const kw = self.next().kind;
        const name = try self.expectIdent("a name");
        var params = std.ArrayList(ast.Param).init(self.alloc);
        if (self.at(.lparen)) {
            _ = self.next();
            while (!self.at(.rparen)) {
                const pname = try self.expectIdent("a parameter name");
                _ = try self.expect(.kw_as, "AS");
                const pty = try self.expectTypeName();
                var def: ?*const ast.Expr = null;
                if (self.at(.eq)) {
                    _ = self.next();
                    def = try self.parseExpression();
                }
                try params.append(.{ .name = pname, .ty = pty, .default = def });
                if (self.at(.comma)) {
                    _ = self.next();
                    continue;
                }
                break;
            }
            _ = try self.expect(.rparen, "')'");
        }
        var ret: ?[]const u8 = null;
        if (self.at(.kw_as)) {
            _ = self.next();
            ret = try self.expectTypeName();
        }
        try self.expectLineEnd();
        const end_kind: Kind = if (kw == .kw_sub) .kw_sub else .kw_function;
        const body = try self.parseBlock(&.{.kw_end});
        _ = try self.expect(.kw_end, "END");
        _ = try self.expect(end_kind, if (kw == .kw_sub) "SUB after END" else "FUNCTION after END");
        try self.expectLineEnd();
        const def = try self.alloc.create(ast.FuncDef);
        def.* = .{
            .name = name,
            .params = params.items,
            .ret = ret,
            .body = body,
            .is_function = kw == .kw_function,
            .line = line,
        };
        return .{ .func_def = def };
    }

    fn parseClass(self: *Parser) anyerror!ast.Stmt {
        const line = self.peek().line;
        _ = try self.expect(.kw_class, "CLASS");
        const name = try self.expectIdent("a class name");
        try self.expectLineEnd();
        var fields = std.ArrayList(ast.Field).init(self.alloc);
        var methods = std.ArrayList(*const ast.FuncDef).init(self.alloc);
        while (!self.at(.kw_end)) {
            self.skipNewlines();
            if (self.at(.kw_end)) break;
            if (self.at(.kw_dim)) {
                _ = self.next();
                const fname = try self.expectIdent("a field name");
                var fty: ?[]const u8 = null;
                if (self.at(.kw_as)) {
                    _ = self.next();
                    fty = try self.expectTypeName();
                }
                var finit: ?*const ast.Expr = null;
                if (self.at(.eq)) {
                    _ = self.next();
                    finit = try self.parseExpression();
                }
                try self.expectLineEnd();
                try fields.append(.{ .name = fname, .ty = fty, .init = finit });
                continue;
            }
            if (self.at(.kw_sub) or self.at(.kw_function)) {
                const s = try self.parseFuncDef();
                try methods.append(s.func_def);
                continue;
            }
            self.fail("expected DIM, SUB or FUNCTION inside CLASS");
            return error.ParseFailed;
        }
        _ = try self.expect(.kw_end, "END");
        _ = try self.expect(.kw_class, "CLASS after END");
        try self.expectLineEnd();
        const def = try self.alloc.create(ast.ClassDef);
        def.* = .{ .name = name, .fields = fields.items, .methods = methods.items, .line = line };
        return .{ .class_def = def };
    }

    fn parseModule(self: *Parser) anyerror!ast.Stmt {
        const line = self.peek().line;
        _ = try self.expect(.kw_module, "MODULE");
        const name = try self.expectIdent("a module name");
        try self.expectLineEnd();
        var funcs = std.ArrayList(*const ast.FuncDef).init(self.alloc);
        while (!self.at(.kw_end)) {
            self.skipNewlines();
            if (self.at(.kw_end)) break;
            if (self.at(.kw_sub) or self.at(.kw_function)) {
                const s = try self.parseFuncDef();
                try funcs.append(s.func_def);
                continue;
            }
            self.fail("expected SUB or FUNCTION inside MODULE");
            return error.ParseFailed;
        }
        _ = try self.expect(.kw_end, "END");
        _ = try self.expect(.kw_module, "MODULE after END");
        try self.expectLineEnd();
        const def = try self.alloc.create(ast.ModuleDef);
        def.* = .{ .name = name, .funcs = funcs.items, .line = line };
        return .{ .module_def = def };
    }

    fn parsePrint(self: *Parser) anyerror!ast.Stmt {
        _ = try self.expect(.kw_print, "PRINT");
        var parts = std.ArrayList(*const ast.Expr).init(self.alloc);
        var newline = true;
        if (!(self.at(.newline) or self.at(.eof))) {
            while (true) {
                const e = try self.parseExpression();
                try parts.append(e);
                if (self.at(.semi)) {
                    _ = self.next();
                    if (self.at(.newline) or self.at(.eof)) {
                        newline = false;
                        break;
                    }
                    continue;
                }
                break;
            }
        } else {
            try parts.append(try self.makeExpr(.{ .str_lit = "" }));
        }
        try self.expectLineEnd();
        return .{ .print_stmt = .{ .parts = parts.items, .newline = newline } };
    }

    fn parseInput(self: *Parser) anyerror!ast.Stmt {
        const line = self.peek().line;
        _ = try self.expect(.kw_input, "INPUT");
        var prompt: ?*const ast.Expr = null;
        if (self.at(.str) or self.at(.interp_str)) {
            prompt = try self.parseExpression();
            if (self.at(.comma)) _ = self.next();
        }
        const name = try self.expectIdent("a variable name");
        try self.expectLineEnd();
        return .{ .input_stmt = .{ .prompt = prompt, .var_name = name, .line = line } };
    }

    fn parseColor(self: *Parser) anyerror!ast.Stmt {
        _ = try self.expect(.kw_color, "COLOR");
        if (self.at(.kw_reset)) {
            _ = self.next();
            try self.expectLineEnd();
            return .{ .color_stmt = .{ .fg = null, .bg = null, .reset = true } };
        }
        const fg = try self.parseExpression();
        var bg: ?*const ast.Expr = null;
        if (self.at(.comma)) {
            _ = self.next();
            bg = try self.parseExpression();
        }
        try self.expectLineEnd();
        return .{ .color_stmt = .{ .fg = fg, .bg = bg, .reset = false } };
    }

    fn parseTry(self: *Parser) anyerror!ast.Stmt {
        _ = try self.expect(.kw_try, "TRY");
        try self.expectLineEnd();
        const body = try self.parseBlock(&.{.kw_catch});
        _ = try self.expect(.kw_catch, "CATCH");
        const var_name = try self.expectIdent("an error variable after CATCH");
        try self.expectLineEnd();
        const catch_body = try self.parseBlock(&.{.kw_end});
        _ = try self.expect(.kw_end, "END");
        _ = try self.expect(.kw_try, "TRY after END");
        try self.expectLineEnd();
        return .{ .try_stmt = .{ .body = body, .catch_var = var_name, .catch_body = catch_body } };
    }

    fn parseGuiBlock(self: *Parser) anyerror!ast.Stmt {
        const line = self.peek().line;
        _ = try self.expect(.kw_gui, "GUI");
        _ = try self.expect(.dot, "'.' after GUI");
        const kind = try self.expectIdent("a GUI statement");

        if (std.mem.eql(u8, kind, "end")) {
            self.fail("GUI.END without a matching GUI.VERTICAL");
            return error.ParseFailed;
        }

        if (std.mem.eql(u8, kind, "vertical") or std.mem.eql(u8, kind, "panel") or std.mem.eql(u8, kind, "tabs") or
            std.mem.eql(u8, kind, "horizontal"))
        {
            const horizontal = std.mem.eql(u8, kind, "horizontal");
            try self.expectLineEnd();
            var children = std.ArrayList(ast.Stmt).init(self.alloc);
            self.skipNewlines();
            while (!self.at(.eof)) {
                if (self.isGuiEnd()) {
                    _ = self.next();
                    _ = self.next();
                    _ = self.next();
                    try self.expectLineEnd();
                    break;
                }
                if (self.at(.newline)) {
                    self.skipNewlines();
                    continue;
                }
                const child = if (self.at(.kw_gui)) try self.parseGuiBlock() else try self.parseStatement();
                try children.append(child);
                self.skipNewlines();
            }
            if (horizontal) {
                return .{ .gui_block = .{ .horizontal = children.items } };
            }
            return .{ .gui_block = .{ .vertical = children.items } };
        }

        if (std.mem.eql(u8, kind, "label")) {
            // GUI.LABEL <expr> renders text; GUI.LABEL <name> declares a
            // label control whose .TEXT can be set from handlers.
            if (self.at(.ident)) {
                const name = self.next().text;
                try self.expectLineEnd();
                return .{ .gui_block = .{ .control = .{ .kind = .label, .name = name, .arg = null, .line = line } } };
            }
            const e = try self.parseExpression();
            try self.expectLineEnd();
            return .{ .gui_block = .{ .label = e } };
        }

        if (std.mem.eql(u8, kind, "button")) {
            const text = try self.parseExpression();
            _ = try self.expect(.comma, "',' then handler name after BUTTON text");
            const handler = try self.expectIdent("a SUB name as button handler");
            try self.expectLineEnd();
            return .{ .gui_block = .{ .button = .{ .text = text, .handler = handler, .line = line } } };
        }

        if (std.mem.eql(u8, kind, "menu")) {
            while (!self.at(.newline) and !self.at(.eof)) _ = self.next();
            try self.expectLineEnd();
            return .{ .gui_block = .{ .vertical = &.{} } };
        }

        const ck: ast.GuiControlKind = blk: {
            if (std.mem.eql(u8, kind, "textbox")) break :blk .textbox;
            if (std.mem.eql(u8, kind, "numberbox")) break :blk .numberbox;
            if (std.mem.eql(u8, kind, "textarea")) break :blk .textarea;
            if (std.mem.eql(u8, kind, "checkbox")) break :blk .checkbox;
            if (std.mem.eql(u8, kind, "radiobutton")) break :blk .radiobutton;
            if (std.mem.eql(u8, kind, "dropdown")) break :blk .dropdown;
            if (std.mem.eql(u8, kind, "listbox")) break :blk .listbox;
            if (std.mem.eql(u8, kind, "table")) break :blk .table;
            if (std.mem.eql(u8, kind, "progress")) break :blk .progress;
            if (std.mem.eql(u8, kind, "slider")) break :blk .slider;
            if (std.mem.eql(u8, kind, "statusbar")) break :blk .statusbar;
            self.fail(try std.fmt.allocPrint(self.alloc, "unknown GUI control '{s}'", .{kind}));
            return error.ParseFailed;
        };

        const name = try self.expectIdent("a control variable name");
        var arg: ?*const ast.Expr = null;
        if (self.at(.comma)) {
            _ = self.next();
            arg = try self.parseExpression();
        }
        try self.expectLineEnd();
        return .{ .gui_block = .{ .control = .{ .kind = ck, .name = name, .arg = arg, .line = line } } };
    }

    fn isGuiEnd(self: *Parser) bool {
        return self.at(.kw_gui) and self.peekAt(1).kind == .dot and self.peekAt(2).kind == .kw_end;
    }

    fn parseExprStatement(self: *Parser) anyerror!ast.Stmt {
        const line = self.peek().line;
        const first = try self.parsePostfixExpr();
        if (self.at(.eq)) {
            _ = self.next();
            const value = try self.parseExpression();
            try self.expectLineEnd();
            switch (first.*) {
                .ident, .member, .index, .call => {},
                else => {
                    self.fail("invalid assignment target");
                    return error.ParseFailed;
                },
            }
            return .{ .assign = .{ .target = first, .value = value, .line = line } };
        }
        try self.expectLineEnd();
        return .{ .expr_stmt = first };
    }

    fn parseBlock(self: *Parser, terminators: []const Kind) anyerror![]ast.Stmt {
        var stmts = std.ArrayList(ast.Stmt).init(self.alloc);
        self.skipNewlines();
        while (!self.atAny(terminators) and !self.at(.eof)) {
            const s = try self.parseStatement();
            try stmts.append(s);
            self.skipNewlines();
        }
        return stmts.items;
    }

    // ----- expressions -----

    pub fn parseExpression(self: *Parser) anyerror!*const ast.Expr {
        return self.parseOr();
    }

    fn parseOr(self: *Parser) anyerror!*const ast.Expr {
        var lhs = try self.parseAnd();
        while (self.at(.kw_or)) {
            _ = self.next();
            const rhs = try self.parseAnd();
            lhs = try self.makeExpr(.{ .binary = .{ .op = .or_op, .lhs = lhs, .rhs = rhs } });
        }
        return lhs;
    }

    fn parseAnd(self: *Parser) anyerror!*const ast.Expr {
        var lhs = try self.parseNot();
        while (self.at(.kw_and)) {
            _ = self.next();
            const rhs = try self.parseNot();
            lhs = try self.makeExpr(.{ .binary = .{ .op = .and_op, .lhs = lhs, .rhs = rhs } });
        }
        return lhs;
    }

    fn parseNot(self: *Parser) anyerror!*const ast.Expr {
        if (self.at(.kw_not)) {
            _ = self.next();
            const operand = try self.parseNot();
            return self.makeExpr(.{ .unary = .{ .op = .not, .operand = operand } });
        }
        return self.parseComparison();
    }

    fn parseComparison(self: *Parser) anyerror!*const ast.Expr {
        var lhs = try self.parseAdditive();
        while (true) {
            const op: ast.BinOp = switch (self.peek().kind) {
                .eq => .eq,
                .neq => .neq,
                .lt => .lt,
                .gt => .gt,
                .le => .le,
                .ge => .ge,
                else => return lhs,
            };
            _ = self.next();
            const rhs = try self.parseAdditive();
            lhs = try self.makeExpr(.{ .binary = .{ .op = op, .lhs = lhs, .rhs = rhs } });
        }
    }

    fn parseAdditive(self: *Parser) anyerror!*const ast.Expr {
        var lhs = try self.parseMultiplicative();
        while (true) {
            const op: ast.BinOp = switch (self.peek().kind) {
                .plus => .add,
                .minus => .sub,
                else => return lhs,
            };
            _ = self.next();
            const rhs = try self.parseMultiplicative();
            lhs = try self.makeExpr(.{ .binary = .{ .op = op, .lhs = lhs, .rhs = rhs } });
        }
    }

    fn parseMultiplicative(self: *Parser) anyerror!*const ast.Expr {
        var lhs = try self.parseUnary();
        while (true) {
            const op: ast.BinOp = switch (self.peek().kind) {
                .star => .mul,
                .slash => .div,
                .kw_mod => .mod,
                else => return lhs,
            };
            _ = self.next();
            const rhs = try self.parseUnary();
            lhs = try self.makeExpr(.{ .binary = .{ .op = op, .lhs = lhs, .rhs = rhs } });
        }
    }

    fn parseUnary(self: *Parser) anyerror!*const ast.Expr {
        if (self.at(.minus)) {
            _ = self.next();
            const operand = try self.parseUnary();
            return self.makeExpr(.{ .unary = .{ .op = .neg, .operand = operand } });
        }
        return self.parsePower();
    }

    fn parsePower(self: *Parser) anyerror!*const ast.Expr {
        const base = try self.parsePostfixExpr();
        if (self.at(.caret)) {
            _ = self.next();
            const exp = try self.parseUnary(); // right associative
            return self.makeExpr(.{ .binary = .{ .op = .pow, .lhs = base, .rhs = exp } });
        }
        return base;
    }

    fn parsePostfixExpr(self: *Parser) anyerror!*const ast.Expr {
        var e = try self.parsePrimary();
        while (true) {
            if (self.at(.dot)) {
                _ = self.next();
                const line = self.peek().line;
                const nt = self.peek();
                if (nt.kind != .ident and nt.kind != .kw_parse) {
                    self.fail("expected a member name after '.'");
                    return error.ParseFailed;
                }
                _ = self.next();
                e = try self.makeExpr(.{ .member = .{ .obj = e, .name = nt.text, .line = line } });
                continue;
            }
            if (self.at(.lbracket)) {
                _ = self.next();
                const idx = try self.parseExpression();
                _ = try self.expect(.rbracket, "']'");
                e = try self.makeExpr(.{ .index = .{ .obj = e, .idx = idx } });
                continue;
            }
            if (self.at(.lparen)) {
                const line = self.peek().line;
                _ = self.next();
                var args = std.ArrayList(ast.Arg).init(self.alloc);
                while (!self.at(.rparen)) {
                    if (self.peek().kind == .ident and self.peekAt(1).kind == .colon) {
                        const aname = self.next().text;
                        _ = self.next(); // colon
                        const v = try self.parseExpression();
                        try args.append(.{ .name = aname, .value = v });
                    } else {
                        const v = try self.parseExpression();
                        try args.append(.{ .value = v });
                    }
                    if (self.at(.comma)) {
                        _ = self.next();
                        continue;
                    }
                    break;
                }
                _ = try self.expect(.rparen, "')'");
                e = try self.makeExpr(.{ .call = .{ .callee = e, .args = args.items, .line = line } });
                continue;
            }
            return e;
        }
    }

    fn parsePrimary(self: *Parser) anyerror!*const ast.Expr {
        const t = self.peek();
        switch (t.kind) {
            .int => {
                _ = self.next();
                return self.makeExpr(.{ .int_lit = t.num_int });
            },
            .float => {
                _ = self.next();
                return self.makeExpr(.{ .float_lit = t.num_float });
            },
            .str => {
                _ = self.next();
                return self.makeExpr(.{ .str_lit = t.text });
            },
            .interp_str => {
                _ = self.next();
                var parts = std.ArrayList(ast.InterpPart).init(self.alloc);
                for (t.segs) |seg| {
                    switch (seg) {
                        .text => |s| try parts.append(.{ .text = s }),
                        .expr => |src| {
                            const sub = try self.parseSubExpression(src, t.line);
                            try parts.append(.{ .expr = sub });
                        },
                    }
                }
                return self.makeExpr(.{ .interp = parts.items });
            },
            .kw_true => {
                _ = self.next();
                return self.makeExpr(.{ .bool_lit = true });
            },
            .kw_null => {
                _ = self.next();
                return self.makeExpr(.nul);
            },
            .kw_false => {
                _ = self.next();
                return self.makeExpr(.{ .bool_lit = false });
            },
            .lparen => {
                _ = self.next();
                const e = try self.parseExpression();
                _ = try self.expect(.rparen, "')'");
                return e;
            },
            .lbracket => {
                _ = self.next();
                var items = std.ArrayList(*const ast.Expr).init(self.alloc);
                self.skipNewlines();
                while (!self.at(.rbracket)) {
                    const e = try self.parseExpression();
                    try items.append(e);
                    if (self.at(.comma)) {
                        _ = self.next();
                        continue;
                    }
                    break;
                }
                _ = try self.expect(.rbracket, "']'");
                return self.makeExpr(.{ .list_lit = items.items });
            },
            .ident => {
                _ = self.next();
                return self.makeExpr(.{ .ident = t.text });
            },
            .kw_new => {
                const line = t.line;
                _ = self.next();
                const cname = try self.expectIdent("a class name after NEW");
                var args = std.ArrayList(ast.Arg).init(self.alloc);
                if (self.at(.lparen)) {
                    _ = self.next();
                    while (!self.at(.rparen)) {
                        if (self.peek().kind == .ident and self.peekAt(1).kind == .colon) {
                            const aname = self.next().text;
                            _ = self.next();
                            const v = try self.parseExpression();
                            try args.append(.{ .name = aname, .value = v });
                        } else {
                            const v = try self.parseExpression();
                            try args.append(.{ .value = v });
                        }
                        if (self.at(.comma)) {
                            _ = self.next();
                            continue;
                        }
                        break;
                    }
                    _ = try self.expect(.rparen, "')'");
                }
                return self.makeExpr(.{ .new = .{ .class = cname, .args = args.items, .line = line } });
            },
            .kw_parse => {
                const line = t.line;
                _ = self.next();
                _ = try self.expect(.lparen, "'(' after PARSE");
                const v = try self.parseExpression();
                _ = try self.expect(.kw_as, "AS");
                const ty = try self.expectTypeName();
                _ = try self.expect(.rparen, "')'");
                return self.makeExpr(.{ .parse_expr = .{ .value = v, .ty = ty, .line = line } });
            },
            else => {
                self.fail("expected an expression");
                return error.ParseFailed;
            },
        }
    }

    fn parseSubExpression(self: *Parser, src: []const u8, line: u32) anyerror!*const ast.Expr {
        var lex = @import("lexer.zig").Lexer.init(self.alloc, src);
        const sub_tokens = lex.tokenize() catch {
            self.fail("invalid interpolation expression");
            return error.ParseFailed;
        };
        var sub = Parser.init(self.alloc, sub_tokens);
        sub.loader = self.loader;
        const e = sub.parseExpression() catch {
            self.fail(try std.fmt.allocPrint(self.alloc, "invalid interpolation expression on line {d}", .{line}));
            return error.ParseFailed;
        };
        return e;
    }
};
