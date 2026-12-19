const std = @import("std");
const lexer_mod = @import("lexer.zig");
const parser_mod = @import("parser.zig");
const interp_mod = @import("interp.zig");

const usage_text =
    \\QBZ - a structured BASIC language (working name), implemented in Zig
    \\
    \\Usage:
    \\  qbz run <file.bas>    Run a QBZ program
    \\  qbz repl              Start an interactive session
    \\  qbz version           Print the version
    \\
;

pub fn main() !void {
    var gpa_state = std.heap.GeneralPurposeAllocator(.{}){};
    const gpa = gpa_state.allocator();
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const alloc = arena_state.allocator();

    const args = try std.process.argsAlloc(alloc);
    const stderr = std.io.getStdErr().writer();

    if (args.len < 2) {
        try stderr.writeAll(usage_text);
        std.process.exit(1);
    }
    const cmd = args[1];
    if (std.mem.eql(u8, cmd, "run")) {
        if (args.len < 3) {
            try stderr.writeAll("error: 'run' needs a .bas file\n");
            std.process.exit(1);
        }
        try runFile(alloc, args[2]);
    } else if (std.mem.eql(u8, cmd, "repl")) {
        try repl(alloc);
    } else if (std.mem.eql(u8, cmd, "version")) {
        try std.io.getStdOut().writer().print("QBZ 0.6.0 (Zig implementation)\n", .{});
    } else if (std.mem.endsWith(u8, cmd, ".bas")) {
        try runFile(alloc, cmd);
    } else {
        try stderr.writeAll(usage_text);
        std.process.exit(1);
    }
}

var parse_msg: ?[]const u8 = null;

fn loadProgram(alloc: std.mem.Allocator, path: []const u8, err_line: *u32) ![]const @import("ast.zig").Stmt {
    err_line.* = 0;
    const src = std.fs.cwd().readFileAlloc(alloc, path, 256 * 1024 * 1024) catch |e| {
        return e;
    };
    var lex = lexer_mod.Lexer.init(alloc, src);
    const tokens = lex.tokenize() catch |e| {
        if (lex.err) |le| err_line.* = le.line;
        return e;
    };
    var included = std.StringHashMap(void).init(alloc);
    const abs = std.fs.cwd().realpathAlloc(alloc, path) catch path;
    const dir = std.fs.path.dirname(abs) orelse ".";
    const loader = try alloc.create(parser_mod.Loader);
    loader.* = .{ .alloc = alloc, .included = &included, .from_dir = dir, .load = loadFileRel };
    var p = parser_mod.Parser.init(alloc, tokens);
    p.loader = loader;
    const result = p.parseProgram();
    if (p.err) |pe| {
        err_line.* = pe.line;
        parse_msg = pe.msg;
    }
    return result;
}

fn loadFileRel(alloc: std.mem.Allocator, from_dir: []const u8, rel: []const u8) anyerror!parser_mod.LoadedFile {
    var path = rel;
    if (!std.fs.path.isAbsolute(rel) and from_dir.len > 0 and !std.mem.eql(u8, from_dir, ".")) {
        path = try std.fs.path.join(alloc, &.{ from_dir, rel });
    }
    if (std.fs.path.extension(path).len == 0) {
        path = try std.fmt.allocPrint(alloc, "{s}.bas", .{path});
    }
    const src = std.fs.cwd().readFileAlloc(alloc, path, 256 * 1024 * 1024) catch {
        return error.IncludeNotFound;
    };
    const canon = std.fs.cwd().realpathAlloc(alloc, path) catch path;
    const dir = std.fs.path.dirname(canon) orelse ".";
    return .{ .src = src, .canon = canon, .dir = dir };
}

fn runFile(alloc: std.mem.Allocator, path: []const u8) !void {
    const stderr = std.io.getStdErr().writer();
    var err_line: u32 = 0;
    const program = loadProgram(alloc, path, &err_line) catch |e| {
        switch (e) {
            error.FileNotFound => try stderr.print("error: cannot open '{s}'\n", .{path}),
            error.IncludeNotFound => try stderr.print("error: INCLUDE file not found in '{s}'\n", .{path}),
            error.LexFailed => try stderr.print("error: lexical error in '{s}' (line {d})\n", .{ path, err_line }),
            error.ParseFailed => try stderr.print("error: syntax error in '{s}' (line {d}): {s}\n", .{ path, err_line, parse_msg orelse "unknown" }),
            else => try stderr.print("error: failed to load '{s}'\n", .{path}),
        }
        std.process.exit(1);
    };

    var it = try interp_mod.Interp.init(alloc);
    it.run(program) catch |e| switch (e) {
        error.QBZ => {
            try stderr.print("Runtime error (line {d}): {s}\n", .{ it.err_line, it.err_msg });
            std.process.exit(1);
        },
        else => {
            try stderr.print("Internal error: {s}\n", .{@errorName(e)});
            std.process.exit(1);
        },
    };
}

fn repl(alloc: std.mem.Allocator) !void {
    const out = std.io.getStdOut().writer();
    const in = std.io.getStdIn().reader();
    try out.print("QBZ 0.6.0 repl - type statements, Ctrl-D to exit\n", .{});

    var it = try interp_mod.Interp.init(alloc);
    var line_buf = std.ArrayList(u8).init(alloc);
    while (true) {
        try out.writeAll("qbz> ");
        line_buf.clearRetainingCapacity();
        in.streamUntilDelimiter(line_buf.writer(), '\n', 1 << 20) catch |e| switch (e) {
            error.EndOfStream => {
                try out.writeAll("\n");
                return;
            },
            else => return e,
        };
        const line = line_buf.items;
        if (std.mem.trim(u8, line, " \t\r\n").len == 0) continue;

        var lex = lexer_mod.Lexer.init(alloc, line);
        const tokens = lex.tokenize() catch continue;
        var p = parser_mod.Parser.init(alloc, tokens);
        const program = p.parseProgram() catch {
            if (p.err) |pe| {
                try out.print("Syntax error (line {d}): {s}\n", .{ pe.line, pe.msg });
            }
            continue;
        };
        it.run(program) catch |e| switch (e) {
            error.QBZ => try out.print("Error: {s}\n", .{it.err_msg}),
            else => try out.print("Error: {s}\n", .{@errorName(e)}),
        };
    }
}

test {
    _ = @import("tests.zig");
    _ = @import("lexer.zig");
    _ = @import("parser.zig");
    _ = @import("interp.zig");
    _ = @import("value.zig");
    _ = @import("runtime/builtins.zig");
    _ = @import("runtime/json.zig");
    _ = @import("runtime/console.zig");
}
