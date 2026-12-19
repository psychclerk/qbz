const std = @import("std");
const tok = @import("token.zig");

pub const Kind = tok.Kind;
pub const Token = tok.Token;
pub const Segment = tok.Segment;

pub const Error = struct {
    msg: []const u8,
    line: u32,
};

pub const Lexer = struct {
    alloc: std.mem.Allocator,
    src: []const u8,
    pos: usize = 0,
    line: u32 = 1,
    tokens: std.ArrayList(Token),
    err: ?Error = null,

    pub fn init(alloc: std.mem.Allocator, src: []const u8) Lexer {
        return .{ .alloc = alloc, .src = src, .tokens = std.ArrayList(Token).init(alloc) };
    }

    pub fn tokenize(self: *Lexer) ![]Token {
        while (self.err == null) {
            self.skipSpaceAndContinuation();
            if (self.pos >= self.src.len) break;
            const c = self.src[self.pos];
            switch (c) {
                '\n' => {
                    self.advance();
                    try self.emit(.newline, "\n");
                },
                '\r' => self.advance(),
                '"' => {
                    if (self.startsWith("\"\"\"")) {
                        try self.scanTripleString('"');
                    } else {
                        try self.scanDoubleString();
                    }
                },
                '\'' => {
                    if (self.startsWith("'''")) {
                        try self.scanTripleString('\'');
                    } else {
                        while (self.pos < self.src.len and self.src[self.pos] != '\n') self.advance();
                    }
                },
                '0'...'9' => try self.scanNumber(),
                'a'...'z', 'A'...'Z', '_' => try self.scanIdent(),
                '+' => try self.single(.plus),
                '-' => try self.single(.minus),
                '*' => try self.single(.star),
                '/' => try self.single(.slash),
                '^' => try self.single(.caret),
                '(' => try self.single(.lparen),
                ')' => try self.single(.rparen),
                '[' => try self.single(.lbracket),
                ']' => try self.single(.rbracket),
                ',' => try self.single(.comma),
                '.' => try self.single(.dot),
                ':' => try self.single(.colon),
                ';' => try self.single(.semi),
                '=' => try self.single(.eq),
                '<' => {
                    if (self.matchNext('>')) {
                        try self.emit(.neq, "<>");
                    } else if (self.matchNext('=')) {
                        try self.emit(.le, "<=");
                    } else {
                        try self.single(.lt);
                    }
                },
                '>' => {
                    if (self.matchNext('=')) {
                        try self.emit(.ge, ">=");
                    } else {
                        try self.single(.gt);
                    }
                },
                else => {
                    self.err = .{ .msg = try std.fmt.allocPrint(self.alloc, "unexpected character '{c}'", .{c}), .line = self.line };
                },
            }
        }
        if (self.err != null) return error.LexFailed;
        try self.emit(.eof, "");
        return self.tokens.items;
    }

    fn peek(self: *Lexer) ?u8 {
        if (self.pos >= self.src.len) return null;
        return self.src[self.pos];
    }

    fn peekAt(self: *Lexer, off: usize) ?u8 {
        if (self.pos + off >= self.src.len) return null;
        return self.src[self.pos + off];
    }

    fn advance(self: *Lexer) void {
        if (self.pos < self.src.len) {
            if (self.src[self.pos] == '\n') self.line += 1;
            self.pos += 1;
        }
    }

    fn startsWith(self: *Lexer, s: []const u8) bool {
        return self.pos + s.len <= self.src.len and std.mem.eql(u8, self.src[self.pos .. self.pos + s.len], s);
    }

    fn matchNext(self: *Lexer, c: u8) bool {
        if (self.peekAt(1)) |n| {
            if (n == c) {
                self.pos += 2;
                return true;
            }
        }
        return false;
    }

    fn single(self: *Lexer, kind: Kind) !void {
        const start = self.pos;
        self.advance();
        try self.emit(kind, self.src[start..self.pos]);
    }

    fn emit(self: *Lexer, kind: Kind, text: []const u8) !void {
        try self.tokens.append(.{ .kind = kind, .text = text, .line = self.line });
    }

    fn skipSpaceAndContinuation(self: *Lexer) void {
        while (self.pos < self.src.len) {
            const c = self.src[self.pos];
            if (c == ' ' or c == '\t' or c == '\r') {
                self.pos += 1;
                continue;
            }
            if (c == '\'') {
                while (self.pos < self.src.len and self.src[self.pos] != '\n') self.pos += 1;
                continue;
            }
            if (c == '_' and self.lineEndsWithWhitespace(self.pos + 1)) {
                self.pos += 1;
                while (self.pos < self.src.len and (self.src[self.pos] == ' ' or self.src[self.pos] == '\t' or self.src[self.pos] == '\r')) self.pos += 1;
                if (self.pos < self.src.len and self.src[self.pos] == '\n') {
                    self.pos += 1;
                    self.line += 1;
                    continue;
                }
                continue;
            }
            break;
        }
    }

    fn lineEndsWithWhitespace(self: *Lexer, from: usize) bool {
        var i = from;
        while (i < self.src.len) : (i += 1) {
            switch (self.src[i]) {
                ' ', '\t', '\r' => {},
                '\n' => return true,
                else => return false,
            }
        }
        return true;
    }

    fn scanNumber(self: *Lexer) !void {
        const start = self.pos;
        var is_float = false;
        while (self.pos < self.src.len and std.ascii.isDigit(self.src[self.pos])) self.pos += 1;
        if (self.pos < self.src.len and self.src[self.pos] == '.' and
            self.pos + 1 < self.src.len and std.ascii.isDigit(self.src[self.pos + 1]))
        {
            is_float = true;
            self.pos += 1;
            while (self.pos < self.src.len and std.ascii.isDigit(self.src[self.pos])) self.pos += 1;
        }
        if (self.pos < self.src.len and (self.src[self.pos] == 'e' or self.src[self.pos] == 'E')) {
            var j = self.pos + 1;
            if (j < self.src.len and (self.src[j] == '+' or self.src[j] == '-')) j += 1;
            if (j < self.src.len and std.ascii.isDigit(self.src[j])) {
                is_float = true;
                self.pos = j;
                while (self.pos < self.src.len and std.ascii.isDigit(self.src[self.pos])) self.pos += 1;
            }
        }
        const text = self.src[start..self.pos];
        if (is_float) {
            const f = std.fmt.parseFloat(f64, text) catch {
                self.err = .{ .msg = "invalid number", .line = self.line };
                return error.LexFailed;
            };
            try self.tokens.append(.{ .kind = .float, .text = text, .line = self.line, .num_float = f });
        } else {
            const n = std.fmt.parseInt(i64, text, 10) catch {
                self.err = .{ .msg = "integer literal too large", .line = self.line };
                return error.LexFailed;
            };
            try self.tokens.append(.{ .kind = .int, .text = text, .line = self.line, .num_int = n });
        }
    }

    fn scanIdent(self: *Lexer) !void {
        const start = self.pos;
        while (self.pos < self.src.len and (std.ascii.isAlphanumeric(self.src[self.pos]) or self.src[self.pos] == '_')) self.pos += 1;
        const raw = self.src[start..self.pos];
        const lower = try std.ascii.allocLowerString(self.alloc, raw);
        const kind = keywordKind(lower) orelse .ident;
        try self.tokens.append(.{ .kind = kind, .text = lower, .line = self.line });
    }

    fn scanDoubleString(self: *Lexer) !void {
        const open_line = self.line;
        self.pos += 1; // opening quote
        var segs = std.ArrayList(Segment).init(self.alloc);
        var lit = std.ArrayList(u8).init(self.alloc);
        while (true) {
            const c = self.peek() orelse {
                self.err = .{ .msg = "unterminated string", .line = open_line };
                return error.LexFailed;
            };
            if (c == '"') {
                self.pos += 1;
                break;
            }
            if (c == '\n') {
                self.err = .{ .msg = "unterminated string", .line = open_line };
                return error.LexFailed;
            }
            if (c == '\\') {
                self.pos += 1;
                const e = self.peek() orelse {
                    self.err = .{ .msg = "unterminated string", .line = open_line };
                    return error.LexFailed;
                };
                switch (e) {
                    'n' => try lit.append('\n'),
                    't' => try lit.append('\t'),
                    'r' => try lit.append('\r'),
                    '\\' => try lit.append('\\'),
                    '"' => try lit.append('"'),
                    '$' => try lit.append('$'),
                    else => {
                        try lit.append('\\');
                        try lit.append(e);
                    },
                }
                self.pos += 1;
                continue;
            }
            if (c == '$' and self.peekAt(1) != null and self.peekAt(1).? == '{') {
                if (lit.items.len > 0) {
                    try segs.append(.{ .text = try lit.toOwnedSlice() });
                    lit = std.ArrayList(u8).init(self.alloc);
                }
                try self.scanInterpolation(&segs);
                continue;
            }
            try lit.append(c);
            self.pos += 1;
        }
        if (lit.items.len > 0) try segs.append(.{ .text = try lit.toOwnedSlice() });
        if (segs.items.len == 0) {
            try self.tokens.append(.{ .kind = .str, .text = "", .line = open_line });
        } else if (segs.items.len == 1 and segs.items[0] == .text) {
            try self.tokens.append(.{ .kind = .str, .text = segs.items[0].text, .line = open_line });
        } else {
            try self.tokens.append(.{ .kind = .interp_str, .text = "", .segs = segs.items, .line = open_line });
        }
    }

    fn scanInterpolation(self: *Lexer, segs: *std.ArrayList(Segment)) !void {
        const start = self.pos + 2; // after ${
        self.pos += 2;
        var depth: usize = 1;
        while (self.pos < self.src.len) {
            const c = self.src[self.pos];
            if (c == '{') depth += 1;
            if (c == '}') {
                depth -= 1;
                if (depth == 0) break;
            }
            self.advance();
        }
        if (self.pos >= self.src.len) {
            self.err = .{ .msg = "unterminated ${...} interpolation", .line = self.line };
            return error.LexFailed;
        }
        const expr_src = self.src[start..self.pos];
        self.pos += 1; // closing }
        try segs.append(.{ .expr = expr_src });
    }

    fn scanTripleString(self: *Lexer, quote: u8) !void {
        const open_line = self.line;
        self.pos += 3;
        const closing = [_]u8{ quote, quote, quote };
        const start = self.pos;
        while (self.pos < self.src.len) {
            if (self.pos + 3 <= self.src.len and
                self.src[self.pos] == closing[0] and
                self.src[self.pos + 1] == closing[1] and
                self.src[self.pos + 2] == closing[2])
            {
                const content = self.src[start..self.pos];
                self.pos += 3;
                try self.tokens.append(.{ .kind = .str, .text = content, .line = open_line });
                return;
            }
            self.advance();
        }
        self.err = .{ .msg = "unterminated triple-quoted string", .line = open_line };
        return error.LexFailed;
    }
};

const KeywordEntry = struct { name: []const u8, kind: Kind };

const keywords = [_]KeywordEntry{
    .{ .name = "dim", .kind = .kw_dim },
    .{ .name = "let", .kind = .kw_let },
    .{ .name = "const", .kind = .kw_const },
    .{ .name = "if", .kind = .kw_if },
    .{ .name = "then", .kind = .kw_then },
    .{ .name = "elseif", .kind = .kw_elseif },
    .{ .name = "else", .kind = .kw_else },
    .{ .name = "end", .kind = .kw_end },
    .{ .name = "select", .kind = .kw_select },
    .{ .name = "case", .kind = .kw_case },
    .{ .name = "to", .kind = .kw_to },
    .{ .name = "step", .kind = .kw_step },
    .{ .name = "for", .kind = .kw_for },
    .{ .name = "each", .kind = .kw_each },
    .{ .name = "next", .kind = .kw_next },
    .{ .name = "while", .kind = .kw_while },
    .{ .name = "wend", .kind = .kw_wend },
    .{ .name = "do", .kind = .kw_do },
    .{ .name = "loop", .kind = .kw_loop },
    .{ .name = "exit", .kind = .kw_exit },
    .{ .name = "sub", .kind = .kw_sub },
    .{ .name = "function", .kind = .kw_function },
    .{ .name = "return", .kind = .kw_return },
    .{ .name = "print", .kind = .kw_print },
    .{ .name = "input", .kind = .kw_input },
    .{ .name = "cls", .kind = .kw_cls },
    .{ .name = "locate", .kind = .kw_locate },
    .{ .name = "color", .kind = .kw_color },
    .{ .name = "and", .kind = .kw_and },
    .{ .name = "or", .kind = .kw_or },
    .{ .name = "not", .kind = .kw_not },
    .{ .name = "mod", .kind = .kw_mod },
    .{ .name = "new", .kind = .kw_new },
    .{ .name = "class", .kind = .kw_class },
    .{ .name = "try", .kind = .kw_try },
    .{ .name = "catch", .kind = .kw_catch },
    .{ .name = "include", .kind = .kw_include },
    .{ .name = "import", .kind = .kw_import },
    .{ .name = "true", .kind = .kw_true },
    .{ .name = "false", .kind = .kw_false },
    .{ .name = "null", .kind = .kw_null },
    .{ .name = "as", .kind = .kw_as },
    .{ .name = "in", .kind = .kw_in },
    .{ .name = "reset", .kind = .kw_reset },
    .{ .name = "parse", .kind = .kw_parse },
    .{ .name = "shell", .kind = .kw_shell },
    .{ .name = "window", .kind = .kw_window },
    .{ .name = "module", .kind = .kw_module },
    .{ .name = "gui", .kind = .kw_gui },
};

fn keywordKind(lower: []const u8) ?Kind {
    for (keywords) |e| {
        if (std.mem.eql(u8, e.name, lower)) return e.kind;
    }
    return null;
}

test "basic tokens" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const alloc = arena_state.allocator();
    var lex = Lexer.init(alloc, "DIM x AS INTEGER = 42\nPRINT x");
    const tokens = try lex.tokenize();
    try std.testing.expectEqual(Kind.kw_dim, tokens[0].kind);
    try std.testing.expectEqualStrings("x", tokens[1].text);
    try std.testing.expectEqual(@as(i64, 42), tokens[5].num_int);
    try std.testing.expectEqual(Kind.eof, tokens[tokens.len - 1].kind);
}

test "interpolated string" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const alloc = arena_state.allocator();
    var lex = Lexer.init(alloc, "\"Hi ${name}, ${1 + 2}\"");
    const tokens = try lex.tokenize();
    try std.testing.expectEqual(Kind.interp_str, tokens[0].kind);
    try std.testing.expectEqual(@as(usize, 4), tokens[0].segs.len);
    try std.testing.expectEqualStrings("Hi ", tokens[0].segs[0].text);
    try std.testing.expectEqualStrings("name", tokens[0].segs[1].expr);
    try std.testing.expectEqualStrings(", ", tokens[0].segs[2].text);
    try std.testing.expectEqualStrings("1 + 2", tokens[0].segs[3].expr);
}
