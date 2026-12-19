const std = @import("std");
const builtin = @import("builtin");
const value = @import("../value.zig");
const gui = @import("gui.zig");
const interp_mod = @import("../interp.zig");

pub const available = builtin.os.tag == .windows;
const Interp = interp_mod.Interp;
const Control = value.Control;

const win = if (available) @cImport({
    @cInclude("windows.h");
}) else struct {};

var g_interp: ?*Interp = null;
var g_form: ?*gui.Form = null;
var g_window: usize = 0;

fn comptimeWide(comptime s: []const u8) [s.len:0]u16 {
    var out: [s.len:0]u16 = undefined;
    for (s, 0..) |ch, i| out[i] = ch;
    out[s.len] = 0;
    return out;
}

const class_wide = comptimeWide("QBZWindowClass");

fn wide(alloc: std.mem.Allocator, s: []const u8) ?[:0]u16 {
    return std.unicode.utf8ToUtf16LeAllocZ(alloc, s) catch null;
}

pub fn runForm(it: *Interp, form: *gui.Form) void {
    g_interp = it;
    g_form = form;

    const hinstance = win.GetModuleHandleW(null);

    var wc = std.mem.zeroes(win.WNDCLASSEXW);
    wc.cbSize = @sizeOf(win.WNDCLASSEXW);
    wc.lpfnWndProc = wndProc;
    wc.hInstance = hinstance;
    wc.hCursor = win.LoadCursorW(null, @ptrFromInt(32512)); // IDC_ARROW
    wc.hbrBackground = @ptrCast(@alignCast(win.GetStockObject(win.COLOR_WINDOW + 1)));
    wc.lpszClassName = &class_wide;
    _ = win.RegisterClassExW(&wc);

    const title = wide(it.alloc, form.title) orelse wide(it.alloc, "QBZ").?;
    const hwnd = win.CreateWindowExW(
        0,
        &class_wide,
        title.ptr,
        win.WS_OVERLAPPEDWINDOW,
        win.CW_USEDEFAULT,
        win.CW_USEDEFAULT,
        440,
        560,
        null,
        null,
        hinstance,
        null,
    );
    if (hwnd == null) return;
    g_window = @intFromPtr(hwnd);

    createControls(it, form);
    applyFont();
    relayout();

    _ = win.ShowWindow(hwnd, win.SW_SHOW);
    _ = win.UpdateWindow(hwnd);

    var msg = std.mem.zeroes(win.MSG);
    while (win.GetMessageW(&msg, null, 0, 0) > 0) {
        _ = win.TranslateMessage(&msg);
        _ = win.DispatchMessageW(&msg);
    }
    g_window = 0;
}

fn createControls(it: *Interp, form: *gui.Form) void {
    for (form.entries.items) |*e| {
        const hwnd: ?win.HWND = switch (e.kind) {
            .label, .prompt, .statusbar => createChild("STATIC", e.text, win.SS_LEFT),
            .textbox => createChild("EDIT", "", win.ES_AUTOHSCROLL),
            .numberbox => createChild("EDIT", "", win.ES_NUMBER | win.ES_AUTOHSCROLL),
            .checkbox => createChild("BUTTON", e.text, win.BS_AUTOCHECKBOX),
            .dropdown => blk: {
                const h = createChild("COMBOBOX", "", win.CBS_DROPDOWNLIST);
                if (h) |hw| {
                    if (e.ctrl) |ctrl| {
                        if (ctrl.items) |items| {
                            for (items.items.items) |item| {
                                const text = it.formatValue(item) catch "";
                                const w = wide(it.alloc, text) orelse continue;
                                _ = win.SendMessageW(hw, win.CB_ADDSTRING, 0, @bitCast(@as(usize, @intFromPtr(w.ptr))));
                            }
                        }
                    }
                }
                break :blk h;
            },
            .listbox => blk: {
                const h = createChild("LISTBOX", "", win.LBS_NOTIFY | win.LBS_NOINTEGRALHEIGHT | win.WS_VSCROLL | win.WS_BORDER);
                if (h) |hw| {
                    if (e.ctrl) |ctrl| {
                        if (ctrl.items) |items| {
                            for (items.items.items) |item| {
                                const text = it.formatValue(item) catch "";
                                const w = wide(it.alloc, text) orelse continue;
                                _ = win.SendMessageW(hw, win.LB_ADDSTRING, 0, @bitCast(@as(usize, @intFromPtr(w.ptr))));
                            }
                        }
                    }
                }
                break :blk h;
            },
            .table => blk: {
                const h = createChild("LISTBOX", "", win.LBS_NOINTEGRALHEIGHT | win.WS_VSCROLL | win.WS_BORDER);
                if (h) |hw| {
                    if (e.ctrl) |ctrl| {
                        if (ctrl.items) |items| {
                            for (items.items.items) |item| {
                                const text = it.formatValue(item) catch "";
                                const w = wide(it.alloc, text) orelse continue;
                                _ = win.SendMessageW(hw, win.LB_ADDSTRING, 0, @bitCast(@as(usize, @intFromPtr(w.ptr))));
                            }
                        }
                    }
                }
                break :blk h;
            },
            .button => createChild("BUTTON", e.text, win.BS_PUSHBUTTON),
        };
        if (hwnd) |h| {
            e.hwnd = @intFromPtr(h);
            if (e.ctrl) |ctrl| ctrl.hwnd = e.hwnd;
        }
    }
}

const cls_static = comptimeWide("STATIC");
const cls_edit = comptimeWide("EDIT");
const cls_button = comptimeWide("BUTTON");
const cls_combobox = comptimeWide("COMBOBOX");
const cls_listbox = comptimeWide("LISTBOX");

fn createChild(comptime class: []const u8, text: []const u8, style: c_uint) ?win.HWND {
    if (g_interp == null or g_window == 0) return null;
    const wtext = wide(g_interp.?.alloc, text);
    const wptr: ?[*:0]const u16 = if (wtext) |t| t.ptr else null;
    const cls: [*:0]const u16 = switch (comptime std.mem.eql(u8, class, "STATIC")) {
        true => &cls_static,
        false => switch (comptime std.mem.eql(u8, class, "EDIT")) {
            true => &cls_edit,
            false => switch (comptime std.mem.eql(u8, class, "BUTTON")) {
                true => &cls_button,
                false => switch (comptime std.mem.eql(u8, class, "COMBOBOX")) {
                    true => &cls_combobox,
                    else => &cls_listbox,
                },
            },
        },
    };
    return win.CreateWindowExW(
        0,
        cls,
        wptr,
        style | win.WS_CHILD | win.WS_VISIBLE,
        0,
        0,
        10,
        10,
        @ptrFromInt(g_window),
        null,
        win.GetModuleHandleW(null),
        null,
    );
}

fn applyFont() void {
    const font = win.GetStockObject(win.DEFAULT_GUI_FONT);
    for (g_form.?.entries.items) |*e| {
        if (e.hwnd != 0) {
            _ = win.SendMessageW(@ptrFromInt(e.hwnd), win.WM_SETFONT, @bitCast(@intFromPtr(font)), 1);
        }
    }
}

fn entryHeight(kind: gui.EntryKind) c_int {
    return switch (kind) {
        .label => 22,
        .prompt => 18,
        .textbox, .numberbox => 28,
        .checkbox => 24,
        .dropdown => 140,
        .listbox, .table => 120,
        .button => 32,
        .statusbar => 24,
    };
}

fn relayout() void {
    if (g_window == 0 or g_form == null) return;
    var rc = std.mem.zeroes(win.RECT);
    _ = win.GetClientRect(@ptrFromInt(g_window), &rc);
    const margin: c_int = 12;
    const width: c_int = @max(40, rc.right - rc.left - 2 * margin);
    var y: c_int = margin;
    for (g_form.?.entries.items) |*e| {
        if (e.hwnd == 0) continue;
        const h = entryHeight(e.kind);
        _ = win.MoveWindow(@ptrFromInt(e.hwnd), margin, y, width, h, win.TRUE);
        y += h + 6;
    }
}

fn onButtonClicked(child: usize) void {
    const it = g_interp orelse return;
    const form = g_form orelse return;
    for (form.entries.items) |*e| {
        if (e.kind == .button and e.hwnd == child) {
            const handler = e.handler orelse return;
            const f = it.funcs.get(handler) orelse {
                std.io.getStdErr().writer().print("unknown handler SUB '{s}'\n", .{handler}) catch {};
                return;
            };
            _ = it.callFunc(f, &.{}, null, it.globals) catch {
                std.io.getStdErr().writer().print("runtime error in handler '{s}': {s}\n", .{ handler, it.err_msg }) catch {};
            };
            return;
        }
    }
}

const wndproc_cc: std.builtin.CallingConvention = if (builtin.cpu.arch == .x86) .Stdcall else .C;

fn wndProc(hwnd: win.HWND, msg: win.UINT, wparam: win.WPARAM, lparam: win.LPARAM) callconv(wndproc_cc) win.LRESULT {
    switch (msg) {
        win.WM_SIZE => {
            relayout();
            return 0;
        },
        win.WM_COMMAND => {
            const notification: u16 = @truncate(wparam >> 16);
            if (notification == 0) { // BN_CLICKED
                const child: usize = @bitCast(lparam);
                onButtonClicked(child);
            }
            return 0;
        },
        win.WM_CLOSE => {
            _ = win.DestroyWindow(hwnd);
            return 0;
        },
        win.WM_DESTROY => {
            win.PostQuitMessage(0);
            return 0;
        },
        else => return win.DefWindowProcW(hwnd, msg, wparam, lparam),
    }
}

// ---------- control state access (called from the interpreter) ----------

pub fn getText(alloc: std.mem.Allocator, ctrl: *Control) []const u8 {
    if (ctrl.hwnd == 0) return ctrl.text;
    const hwnd: win.HWND = @ptrFromInt(ctrl.hwnd);
    const len = win.GetWindowTextLengthW(hwnd);
    if (len <= 0) return "";
    const buf = alloc.alloc(u16, @intCast(len + 1)) catch return "";
    _ = win.GetWindowTextW(hwnd, buf.ptr, len + 1);
    return std.unicode.utf16LeToUtf8Alloc(alloc, buf[0..@intCast(len)]) catch "";
}

pub fn setText(ctrl: *Control, text: []const u8) void {
    ctrl.text = text;
    if (ctrl.hwnd == 0 or g_interp == null) return;
    if (wide(g_interp.?.alloc, text)) |w| {
        _ = win.SetWindowTextW(@ptrFromInt(ctrl.hwnd), w.ptr);
    }
}

pub fn getChecked(ctrl: *Control) bool {
    if (ctrl.hwnd == 0) return ctrl.checked;
    return win.SendMessageW(@ptrFromInt(ctrl.hwnd), win.BM_GETCHECK, 0, 0) == win.BST_CHECKED;
}

pub fn setChecked(ctrl: *Control, checked: bool) void {
    ctrl.checked = checked;
    if (ctrl.hwnd == 0) return;
    const state: win.WPARAM = if (checked) win.BST_CHECKED else win.BST_UNCHECKED;
    _ = win.SendMessageW(@ptrFromInt(ctrl.hwnd), win.BM_SETCHECK, state, 0);
}
