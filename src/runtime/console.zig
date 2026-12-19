const std = @import("std");

/// Console abstraction: colours are resolved to codes here rather than being
/// hard-coded as escape sequences throughout the interpreter.
pub const color_names = std.StaticStringMap(u8).initComptime(.{
    .{ "black", 0 },
    .{ "blue", 1 },
    .{ "green", 2 },
    .{ "cyan", 3 },
    .{ "red", 4 },
    .{ "magenta", 5 },
    .{ "brown", 6 },
    .{ "lightgray", 7 },
    .{ "darkgray", 8 },
    .{ "lightblue", 9 },
    .{ "lightgreen", 10 },
    .{ "lightcyan", 11 },
    .{ "lightred", 12 },
    .{ "lightmagenta", 13 },
    .{ "yellow", 14 },
    .{ "white", 15 },
    .{ "darkblue", 1 },
});

pub fn lookupColor(name: []const u8) ?u8 {
    return color_names.get(name);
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
