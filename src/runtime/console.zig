const std = @import("std");

const ColorEntry = struct { name: []const u8, code: u8 };

/// Console abstraction: colours are resolved to codes here rather than being
/// hard-coded as escape sequences throughout the interpreter.
const color_table = [_]ColorEntry{
    .{ .name = "black", .code = 0 },
    .{ .name = "blue", .code = 1 },
    .{ .name = "green", .code = 2 },
    .{ .name = "cyan", .code = 3 },
    .{ .name = "red", .code = 4 },
    .{ .name = "magenta", .code = 5 },
    .{ .name = "brown", .code = 6 },
    .{ .name = "lightgray", .code = 7 },
    .{ .name = "darkgray", .code = 8 },
    .{ .name = "lightblue", .code = 9 },
    .{ .name = "lightgreen", .code = 10 },
    .{ .name = "lightcyan", .code = 11 },
    .{ .name = "lightred", .code = 12 },
    .{ .name = "lightmagenta", .code = 13 },
    .{ .name = "yellow", .code = 14 },
    .{ .name = "white", .code = 15 },
    .{ .name = "darkblue", .code = 1 },
};

pub fn lookupColor(name: []const u8) ?u8 {
    for (color_table) |e| {
        if (std.mem.eql(u8, e.name, name)) return e.code;
    }
    return null;
}

pub fn fgSequence(buf: []u8, n: u8) []const u8 {
    const s = if (n < 8) 30 + @as(u16, n) else 90 + (@as(u16, n) - 8);
    return std.fmt.bufPrint(buf, "\x1b[{d}m", .{s}) catch "";
}

pub fn bgSequence(buf: []u8, n: u8) []const u8 {
    const s = if (n < 8) 40 + @as(u16, n) else 100 + (@as(u16, n) - 8);
    return std.fmt.bufPrint(buf, "\x1b[{d}m", .{s}) catch "";
}

pub const reset_sequence = "\x1b[0m";
pub const clear_sequence = "\x1b[2J\x1b[H";
