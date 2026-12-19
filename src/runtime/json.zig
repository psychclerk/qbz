const std = @import("std");
const value = @import("../value.zig");
const Value = value.Value;

pub const JsonError = struct {
    msg: []const u8,
};

pub fn parse(alloc: std.mem.Allocator, text: []const u8, err_out: *[]const u8) !Value {
    var p = JsonParser{ .alloc = alloc, .src = text };
    p.skipWs();
    const v = p.parseValue() catch {
        err_out.* = p.err orelse "invalid JSON";
        return error.JsonParse;
    };
    p.skipWs();
    if (p.pos != text.len) {
        err_out.* = "trailing characters after JSON value";
        return error.JsonParse;
    }
    return v;
}

const JsonParser = struct {
    alloc: std.mem.Allocator,
    src: []const u8,
    pos: usize = 0,
    depth: usize = 0,
    err: ?[]const u8 = null,

    fn skipWs(self: *JsonParser) void {
        while (self.pos < self.src.len) {
            switch (self.src[self.pos]) {
                ' ', '\t', '\n', '\r' => self.pos += 1,
                else => return,
            }
        }
    }

    fn fail(self: *JsonParser, msg: []const u8) anyerror {
        if (self.err == null) self.err = msg;
        return error.JsonParse;
    }

    fn parseValue(self: *JsonParser) anyerror!Value {
        if (self.depth > 128) return self.fail("JSON nesting too deep");
        self.skipWs();
        if (self.pos >= self.src.len) return self.fail("unexpected end of JSON");
        const c = self.src[self.pos];
        switch (c) {
            '{' => return self.parseObject(),
            '[' => return self.parseArray(),
            '"' => return .{ .string = try self.parseString() },
            't' => {
                if (std.mem.startsWith(u8, self.src[self.pos..], "true")) {
                    self.pos += 4;
                    return .{ .boolean = true };
                }
                return self.fail("invalid JSON literal");
            },
            'f' => {
                if (std.mem.startsWith(u8, self.src[self.pos..], "false")) {
                    self.pos += 5;
                    return .{ .boolean = false };
                }
                return self.fail("invalid JSON literal");
            },
            'n' => {
                if (std.mem.startsWith(u8, self.src[self.pos..], "null")) {
                    self.pos += 4;
                    return .nul;
                }
                return self.fail("invalid JSON literal");
            },
            else => return self.parseNumber(),
        }
    }

    fn parseObject(self: *JsonParser) anyerror!Value {
        self.depth += 1;
        defer self.depth -= 1;
        self.pos += 1; // {
        const dict = try value.DictVal.create(self.alloc);
        self.skipWs();
        if (self.peek() == '}') {
            self.pos += 1;
            return .{ .dict = dict };
        }
        while (true) {
            self.skipWs();
            if (self.peek() != '"') return self.fail("expected string key in JSON object");
            const key = try self.parseString();
            self.skipWs();
            if (self.peek() != ':') return self.fail("expected ':' in JSON object");
            self.pos += 1;
            const v = try self.parseValue();
            try dict.map.put(try self.alloc.dupe(u8, key), v);
            self.skipWs();
            const c = self.peek();
            if (c == ',') {
                self.pos += 1;
                continue;
            }
            if (c == '}') {
                self.pos += 1;
                return .{ .dict = dict };
            }
            return self.fail("expected ',' or '}' in JSON object");
        }
    }

    fn parseArray(self: *JsonParser) anyerror!Value {
        self.depth += 1;
        defer self.depth -= 1;
        self.pos += 1; // [
        const list = try value.ListVal.create(self.alloc);
        self.skipWs();
        if (self.peek() == ']') {
            self.pos += 1;
            return .{ .list = list };
        }
        while (true) {
            const v = try self.parseValue();
            try list.items.append(v);
            self.skipWs();
            const c = self.peek();
            if (c == ',') {
                self.pos += 1;
                continue;
            }
            if (c == ']') {
                self.pos += 1;
                return .{ .list = list };
            }
            return self.fail("expected ',' or ']' in JSON array");
        }
    }

    fn peek(self: *JsonParser) u8 {
        if (self.pos >= self.src.len) return 0;
        return self.src[self.pos];
    }

    fn parseString(self: *JsonParser) anyerror![]const u8 {
        self.pos += 1; // opening quote
        var out = std.ArrayList(u8).init(self.alloc);
        while (self.pos < self.src.len) {
            const c = self.src[self.pos];
            if (c == '"') {
                self.pos += 1;
                return out.items;
            }
            if (c == '\\') {
                self.pos += 1;
                if (self.pos >= self.src.len) break;
                const e = self.src[self.pos];
                switch (e) {
                    '"' => try out.append('"'),
                    '\\' => try out.append('\\'),
                    '/' => try out.append('/'),
                    'b' => try out.append(8),
                    'f' => try out.append(12),
                    'n' => try out.append('\n'),
                    'r' => try out.append('\r'),
                    't' => try out.append('\t'),
                    'u' => {
                        if (self.pos + 4 >= self.src.len) return self.fail("bad \\u escape");
                        const hex = self.src[self.pos + 1 .. self.pos + 5];
                        const cp = std.fmt.parseInt(u21, hex, 16) catch return self.fail("bad \\u escape");
                        var utf8_buf: [4]u8 = undefined;
                        const n = std.unicode.utf8Encode(cp, &utf8_buf) catch return self.fail("bad \\u escape");
                        try out.appendSlice(utf8_buf[0..n]);
                        self.pos += 4;
                    },
                    else => return self.fail("bad escape in JSON string"),
                }
                self.pos += 1;
                continue;
            }
            try out.append(c);
            self.pos += 1;
        }
        return self.fail("unterminated JSON string");
    }

    fn parseNumber(self: *JsonParser) anyerror!Value {
        const start = self.pos;
        if (self.peek() == '-') self.pos += 1;
        var is_float = false;
        while (self.pos < self.src.len) {
            const c = self.src[self.pos];
            if (std.ascii.isDigit(c)) {
                self.pos += 1;
            } else if (c == '.' or c == 'e' or c == 'E' or c == '+' or c == '-') {
                is_float = is_float or c == '.' or c == 'e' or c == 'E';
                self.pos += 1;
            } else break;
        }
        const text = self.src[start..self.pos];
        if (text.len == 0 or (text.len == 1 and text[0] == '-')) return self.fail("invalid JSON number");
        if (is_float) {
            const f = std.fmt.parseFloat(f64, text) catch return self.fail("invalid JSON number");
            return .{ .float = f };
        }
        const i = std.fmt.parseInt(i64, text, 10) catch {
            const f = std.fmt.parseFloat(f64, text) catch return self.fail("invalid JSON number");
            return .{ .float = f };
        };
        return .{ .integer = i };
    }
};

pub fn stringify(alloc: std.mem.Allocator, v: Value) ![]const u8 {
    var out = std.ArrayList(u8).init(alloc);
    try writeValue(&out, v);
    return out.items;
}

fn writeValue(out: *std.ArrayList(u8), v: Value) !void {
    const w = out.writer();
    switch (v) {
        .nul => try w.writeAll("null"),
        .boolean => |b| try w.writeAll(if (b) "true" else "false"),
        .integer => |i| try w.print("{d}", .{i}),
        .float => |f| try w.print("{d}", .{f}),
        .string => |s| try writeString(out, s),
        .list => |l| {
            try w.writeByte('[');
            for (l.items.items, 0..) |item, i| {
                if (i > 0) try w.writeByte(',');
                try writeValue(out, item);
            }
            try w.writeByte(']');
        },
        .dict => |d| {
            try w.writeByte('{');
            var it = d.map.iterator();
            var first = true;
            while (it.next()) |entry| {
                if (!first) try w.writeByte(',');
                first = false;
                try writeString(out, entry.key_ptr.*);
                try w.writeByte(':');
                try writeValue(out, entry.value_ptr.*);
            }
            try w.writeByte('}');
        },
        .instance => try w.writeAll("null"),
        .file => try w.writeAll("null"),
        .db => try w.writeAll("null"),
        .control => |ctrl| try writeString(out, ctrl.text),
        .date, .time => try w.writeAll("null"),
    }
}

fn writeString(out: *std.ArrayList(u8), s: []const u8) !void {
    const w = out.writer();
    try w.writeByte('"');
    for (s) |c| {
        switch (c) {
            '"' => try w.writeAll("\\\""),
            '\\' => try w.writeAll("\\\\"),
            '\n' => try w.writeAll("\\n"),
            '\r' => try w.writeAll("\\r"),
            '\t' => try w.writeAll("\\t"),
            else => {
                if (c < 0x20) {
                    try w.print("\\u{x:0>4}", .{c});
                } else {
                    try w.writeByte(c);
                }
            },
        }
    }
    try w.writeByte('"');
}

pub fn validate(alloc: std.mem.Allocator, text: []const u8) bool {
    var ignore: []const u8 = "";
    _ = parse(alloc, text, &ignore) catch return false;
    return true;
}
