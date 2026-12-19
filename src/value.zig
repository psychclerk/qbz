const std = @import("std");
const ast = @import("ast.zig");
const database = @import("runtime/database.zig");

pub const DateVal = struct { year: i32, month: u8, day: u8 };
pub const TimeVal = struct { hour: u8, minute: u8, second: u8 };

pub const ListVal = struct {
    items: std.ArrayList(Value),

    pub fn create(alloc: std.mem.Allocator) !*ListVal {
        const l = try alloc.create(ListVal);
        l.* = .{ .items = std.ArrayList(Value).init(alloc) };
        return l;
    }
};

pub const DictVal = struct {
    map: std.StringArrayHashMap(Value),

    pub fn create(alloc: std.mem.Allocator) !*DictVal {
        const d = try alloc.create(DictVal);
        d.* = .{ .map = std.StringArrayHashMap(Value).init(alloc) };
        return d;
    }
};

pub const Instance = struct {
    class: *const ast.ClassDef,
    fields: *DictVal,
};

pub const FileHandle = struct {
    file: std.fs.File,
    read_mode: bool,
    open: bool = true,
    eof: bool = false,
};

pub const DbHandle = database.DbHandle;

pub const ControlKind = enum {
    label,
    textbox,
    numberbox,
    textarea,
    checkbox,
    radiobutton,
    dropdown,
    listbox,
    table,
    progress,
    slider,
    statusbar,
};

pub const Control = struct {
    kind: ControlKind,
    name: []const u8,
    prompt: []const u8 = "",
    text: []const u8 = "",
    number: f64 = 0,
    checked: bool = false,
    items: ?*ListVal = null,
    handler: ?[]const u8 = null,
    hwnd: usize = 0,
    fg_color: ?u32 = null,
    bg_color: ?u32 = null,
};

pub const Value = union(enum) {
    integer: i64,
    float: f64,
    string: []const u8,
    boolean: bool,
    nul,
    list: *ListVal,
    dict: *DictVal,
    instance: *Instance,
    file: *FileHandle,
    db: *DbHandle,
    control: *Control,
    date: DateVal,
    time: TimeVal,

    pub fn isNumber(self: Value) bool {
        return switch (self) {
            .integer, .float => true,
            else => false,
        };
    }

    /// Converts a float to an i64, returning null when the value is NaN or
    /// outside the i64 range instead of tripping a safety panic.
    pub fn safeIntFromFloat(f: f64) ?i64 {
        if (std.math.isNan(f)) return null;
        if (f >= 9223372036854775808.0 or f < -9223372036854775808.0) return null;
        return @intFromFloat(f);
    }

    pub fn asFloat(self: Value) f64 {
        return switch (self) {
            .integer => |i| @floatFromInt(i),
            .float => |f| f,
            else => 0,
        };
    }

    pub fn typeName(self: Value) []const u8 {
        return switch (self) {
            .integer => "INTEGER",
            .float => "FLOAT",
            .string => "STRING",
            .boolean => "BOOL",
            .nul => "NULL",
            .list => "LIST",
            .dict => "DICT",
            .instance => "OBJECT",
            .file => "FILE",
            .db => "DATABASE",
            .control => "CONTROL",
            .date => "DATE",
            .time => "TIME",
        };
    }

    pub fn equals(self: Value, other: Value) bool {
        return switch (self) {
            .integer => |a| switch (other) {
                .integer => |b| a == b,
                .float => |b| @as(f64, @floatFromInt(a)) == b,
                else => false,
            },
            .float => |a| switch (other) {
                .integer => |b| a == @as(f64, @floatFromInt(b)),
                .float => |b| a == b,
                else => false,
            },
            .string => |a| switch (other) {
                .string => |b| std.mem.eql(u8, a, b),
                else => false,
            },
            .boolean => |a| switch (other) {
                .boolean => |b| a == b,
                else => false,
            },
            .nul => other == .nul,
            else => false,
        };
    }
};
