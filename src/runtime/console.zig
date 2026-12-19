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

/// Maps the classic 16-colour QBASIC palette to ANSI SGR codes.
const ansi_fg = [_]u8{ 30, 34, 32, 36, 31, 35, 33, 37, 90, 94, 92, 96, 91, 95, 93, 97 };

pub fn fgSequence(buf: []u8, n: u8) []const u8 {
    return std.fmt.bufPrint(buf, "\x1b[{d}m", .{ansi_fg[n]}) catch "";
}

pub fn bgSequence(buf: []u8, n: u8) []const u8 {
    return std.fmt.bufPrint(buf, "\x1b[{d}m", .{ansi_fg[n] + 10}) catch "";
}

pub const reset_sequence = "\x1b[0m";
pub const clear_sequence = "\x1b[2J\x1b[H";

/// Classic VGA RGB values for the 16-colour palette (as COLORREF: 0x00BBGGRR).
const vga_palette = [_]u32{
    0x000000, 0x0000AA, 0x00AA00, 0x00AAAA, 0xAA0000, 0xAA00AA, 0xAA5500, 0xAAAAAA,
    0x555555, 0x5555FF, 0x55FF55, 0x55FFFF, 0xFF5555, 0xFF55FF, 0xFFFF55, 0xFFFFFF,
};

pub fn rgb(index: u8) u32 {
    return vga_palette[index % vga_palette.len];
}
