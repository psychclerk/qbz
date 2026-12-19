const std = @import("std");
const builtin = @import("builtin");
const value = @import("../value.zig");
const interp_mod = @import("../interp.zig");

const Control = value.Control;
const Interp = interp_mod.Interp;

const gui_config = @import("gui_config");
const gui_native = @import("gui_native.zig");
pub const dvui_active = builtin.os.tag == .windows and gui_config.use_dvui;
const gui_dvui = if (dvui_active) @import("gui_dvui.zig") else struct {};

pub const native_backend = builtin.os.tag == .windows;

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

/// A windowed backend exists for this build (DVUI on Zig 0.13 + Windows,
/// raw Win32 otherwise; the console form runtime covers other platforms).
pub fn windowed() bool {
    return dvui_active or native_backend;
}

pub fn runForm(it: *Interp, form: *Form) void {
    if (comptime dvui_active) {
        gui_dvui.runForm(it, form);
        return;
    }
    if (comptime native_backend) {
        gui_native.runForm(it, form);
    }
}

pub fn getText(alloc: std.mem.Allocator, ctrl: *Control) []const u8 {
    if (comptime dvui_active) {
        return gui_dvui.getText(alloc, ctrl);
    }
    if (comptime native_backend) {
        return gui_native.getText(alloc, ctrl);
    }
    return ctrl.text;
}

pub fn setText(ctrl: *Control, text: []const u8) void {
    if (comptime dvui_active) {
        gui_dvui.setText(ctrl, text);
        return;
    }
    if (comptime native_backend) {
        gui_native.setText(ctrl, text);
    }
}

pub fn getChecked(ctrl: *Control) bool {
    if (comptime dvui_active) {
        return gui_dvui.getChecked(ctrl);
    }
    if (comptime native_backend) {
        return gui_native.getChecked(ctrl);
    }
    return ctrl.checked;
}

pub fn setChecked(ctrl: *Control, checked: bool) void {
    if (comptime dvui_active) {
        gui_dvui.setChecked(ctrl, checked);
        return;
    }
    if (comptime native_backend) {
        gui_native.setChecked(ctrl, checked);
    }
}

pub fn getValue(ctrl: *Control) f64 {
    if (comptime dvui_active) {
        return gui_dvui.getValue(ctrl);
    }
    if (comptime native_backend) {
        return gui_native.getValue(ctrl);
    }
    return ctrl.number;
}

pub fn setValue(ctrl: *Control, val: f64) void {
    if (comptime dvui_active) {
        gui_dvui.setValue(ctrl, val);
        return;
    }
    if (comptime native_backend) {
        gui_native.setValue(ctrl, val);
    }
}

pub fn getSelect(ctrl: *Control) i64 {
    if (comptime dvui_active) {
        return gui_dvui.getSelect(ctrl);
    }
    if (comptime native_backend) {
        return gui_native.getSelect(ctrl);
    }
    return -1;
}

pub fn setSelect(ctrl: *Control, index: i64) void {
    if (comptime dvui_active) {
        gui_dvui.setSelect(ctrl, index);
        return;
    }
    if (comptime native_backend) {
        gui_native.setSelect(ctrl, index);
    }
}

pub fn addItem(ctrl: *Control, text: []const u8) void {
    if (comptime dvui_active) {
        gui_dvui.addItem(ctrl, text);
        return;
    }
    if (comptime native_backend) {
        gui_native.addItem(ctrl, text);
    }
}

pub fn removeItemAt(ctrl: *Control, index: i64) void {
    if (comptime dvui_active) {
        gui_dvui.removeItemAt(ctrl, index);
        return;
    }
    if (comptime native_backend) {
        gui_native.removeItemAt(ctrl, index);
    }
}

pub fn clearItems(ctrl: *Control) void {
    if (comptime dvui_active) {
        gui_dvui.clearItems(ctrl);
        return;
    }
    if (comptime native_backend) {
        gui_native.clearItems(ctrl);
    }
}
