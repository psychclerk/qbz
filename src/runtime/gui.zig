const std = @import("std");
const builtin = @import("builtin");
const value = @import("../value.zig");

const Control = value.Control;

pub const native_available = builtin.os.tag == .windows;

pub const EntryKind = enum {
    label,
    prompt,
    textbox,
    numberbox,
    textarea,
    checkbox,
    dropdown,
    listbox,
    table,
    progress,
    slider,
    statusbar,
    button,
};

pub const Entry = struct {
    kind: EntryKind,
    ctrl: ?*Control = null,
    text: []const u8 = "",
    handler: ?[]const u8 = null,
    hwnd: usize = 0,
    group: usize = 0,
};

pub const Form = struct {
    title: []const u8 = "",
    entries: std.ArrayList(Entry),
    group_counter: usize = 1,

    pub fn create(alloc: std.mem.Allocator) !*Form {
        const f = try alloc.create(Form);
        f.* = .{ .entries = std.ArrayList(Entry).init(alloc) };
        return f;
    }
};
