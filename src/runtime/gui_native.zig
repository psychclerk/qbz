const std = @import("std");
const builtin = @import("builtin");
const value = @import("../value.zig");
const gui = @import("gui.zig");
const interp_mod = @import("../interp.zig");

pub const available = builtin.os.tag == .windows;
const Interp = interp_mod.Interp;
const Control = value.Control;

// Minimal Win32 bindings. Handles are declared as usize (pointer-sized in
// the Win64 ABI) to avoid alignment assertions that panic on real handle
// values in safe build modes.
const WndProcFn = *const fn (hwnd: usize, msg: u32, wparam: usize, lparam: isize) callconv(wndproc_cc) isize;

const wndproc_cc: std.builtin.CallingConvention = if (builtin.cpu.arch == .x86) .Stdcall else .C;

const WM_DESTROY: u32 = 0x0002;
const WM_SIZE: u32 = 0x0005;
const WM_CLOSE: u32 = 0x0010;
const WM_SETFONT: u32 = 0x0030;
const WM_COMMAND: u32 = 0x0111;

const WS_CHILD: u32 = 0x40000000;
const WS_VISIBLE: u32 = 0x10000000;
const WS_BORDER: u32 = 0x00800000;
const WS_VSCROLL: u32 = 0x00200000;
const WS_OVERLAPPEDWINDOW: u32 = 0x00CF0000;

const ES_AUTOHSCROLL: u32 = 0x80;
const ES_NUMBER: u32 = 0x2000;
const BS_PUSHBUTTON: u32 = 0x0;
const BS_AUTOCHECKBOX: u32 = 0x3;
const CBS_DROPDOWNLIST: u32 = 0x3;
const LBS_NOTIFY: u32 = 0x1;
const LBS_NOINTEGRALHEIGHT: u32 = 0x100;
const SS_LEFT: u32 = 0x0;

const BM_GETCHECK: u32 = 0x00F0;
const BM_SETCHECK: u32 = 0x00F1;
const BST_CHECKED: usize = 0x1;
const BST_UNCHECKED: usize = 0x0;
const CB_ADDSTRING: u32 = 0x0143;
const LB_ADDSTRING: u32 = 0x0180;

const CW_USEDEFAULT: i32 = @bitCast(@as(u32, 0x80000000));
const SW_SHOW: i32 = 5;
const COLOR_WINDOW: i32 = 5;
const DEFAULT_GUI_FONT: i32 = 17;
const IDC_ARROW: usize = 32512;
const TRUE: i32 = 1;

const POINT = extern struct { x: i32, y: i32 };
const RECT = extern struct { left: i32, top: i32, right: i32, bottom: i32 };

const MSG = extern struct {
    hwnd: usize,
    message: u32,
    wparam: usize,
    lparam: isize,
    time: u32,
    pt: POINT,
};

const WNDCLASSEXW = extern struct {
    cbSize: u32,
    style: u32,
    lpfnWndProc: WndProcFn,
    cbClsExtra: i32,
    cbWndExtra: i32,
    hInstance: usize,
    hIcon: usize,
    hCursor: usize,
    hbrBackground: usize,
    lpszMenuName: ?[*:0]const u16,
    lpszClassName: [*:0]const u16,
    hIconSm: usize,
};

extern "user32" fn RegisterClassExW(wndclass: *const WNDCLASSEXW) u16;
extern "user32" fn CreateWindowExW(
    ex_style: u32,
    class_name: [*:0]const u16,
    window_name: ?[*:0]const u16,
    style: u32,
    x: i32,
    y: i32,
    width: i32,
    height: i32,
    parent: usize,
    menu: usize,
    instance: usize,
    param: ?*anyopaque,
) usize;
extern "user32" fn DefWindowProcW(hwnd: usize, msg: u32, wparam: usize, lparam: isize) isize;
extern "user32" fn GetMessageW(msg: *MSG, hwnd: usize, min: u32, max: u32) i32;
extern "user32" fn TranslateMessage(msg: *const MSG) i32;
extern "user32" fn DispatchMessageW(msg: *const MSG) isize;
extern "user32" fn ShowWindow(hwnd: usize, show: i32) i32;
extern "user32" fn UpdateWindow(hwnd: usize) i32;
extern "user32" fn DestroyWindow(hwnd: usize) i32;
extern "user32" fn PostQuitMessage(code: i32) void;
extern "user32" fn LoadCursorW(instance: usize, name: usize) usize;
extern "user32" fn GetClientRect(hwnd: usize, rect: *RECT) i32;
extern "user32" fn MoveWindow(hwnd: usize, x: i32, y: i32, width: i32, height: i32, repaint: i32) i32;
extern "user32" fn SendMessageW(hwnd: usize, msg: u32, wparam: usize, lparam: isize) isize;
extern "user32" fn SetWindowTextW(hwnd: usize, text: [*:0]const u16) i32;
extern "user32" fn GetWindowTextLengthW(hwnd: usize) i32;
extern "user32" fn GetWindowTextW(hwnd: usize, buf: [*]u16, max: i32) i32;
extern "kernel32" fn GetModuleHandleW(name: ?[*:0]const u16) usize;
extern "gdi32" fn GetStockObject(object: i32) usize;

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
const cls_static = comptimeWide("STATIC");
const cls_edit = comptimeWide("EDIT");
const cls_button = comptimeWide("BUTTON");
const cls_combobox = comptimeWide("COMBOBOX");
const cls_listbox = comptimeWide("LISTBOX");

fn wide(alloc: std.mem.Allocator, s: []const u8) ?[:0]u16 {
    return std.unicode.utf8ToUtf16LeAllocZ(alloc, s) catch null;
}

pub fn runForm(it: *Interp, form: *gui.Form) void {
    g_interp = it;
    g_form = form;

    const hinstance = GetModuleHandleW(null);

    var wc = std.mem.zeroes(WNDCLASSEXW);
    wc.cbSize = @sizeOf(WNDCLASSEXW);
    wc.lpfnWndProc = &wndProc;
    wc.hInstance = hinstance;
    wc.hCursor = LoadCursorW(0, IDC_ARROW);
    wc.hbrBackground = GetStockObject(COLOR_WINDOW + 1);
    wc.lpszClassName = &class_wide;
    _ = RegisterClassExW(&wc);

    const title = wide(it.alloc, form.title) orelse wide(it.alloc, "QBZ").?;
    const hwnd = CreateWindowExW(
        0,
        &class_wide,
        title.ptr,
        WS_OVERLAPPEDWINDOW,
        CW_USEDEFAULT,
        CW_USEDEFAULT,
        440,
        560,
        0,
        0,
        hinstance,
        null,
    );
    if (hwnd == 0) return;
    g_window = hwnd;

    createControls(it, form);
    applyFont();
    relayout();

    _ = ShowWindow(hwnd, SW_SHOW);
    _ = UpdateWindow(hwnd);

    var msg = std.mem.zeroes(MSG);
    while (GetMessageW(&msg, 0, 0, 0) > 0) {
        _ = TranslateMessage(&msg);
        _ = DispatchMessageW(&msg);
    }
    g_window = 0;
}

fn createControls(it: *Interp, form: *gui.Form) void {
    for (form.entries.items) |*e| {
        const hwnd: usize = switch (e.kind) {
            .label, .prompt, .statusbar => createChild(&cls_static, e.text, SS_LEFT),
            .textbox => createChild(&cls_edit, "", ES_AUTOHSCROLL),
            .numberbox => createChild(&cls_edit, "", ES_NUMBER | ES_AUTOHSCROLL),
            .checkbox => createChild(&cls_button, e.text, BS_AUTOCHECKBOX),
            .dropdown => blk: {
                const h = createChild(&cls_combobox, "", CBS_DROPDOWNLIST);
                if (h != 0) {
                    if (e.ctrl) |ctrl| {
                        if (ctrl.items) |items| {
                            for (items.items.items) |item| {
                                const text = it.formatValue(item) catch continue;
                                const w = wide(it.alloc, text) orelse continue;
                                _ = SendMessageW(h, CB_ADDSTRING, 0, @bitCast(@intFromPtr(w.ptr)));
                            }
                        }
                    }
                }
                break :blk h;
            },
            .listbox, .table => blk: {
                const h = createChild(&cls_listbox, "", LBS_NOTIFY | LBS_NOINTEGRALHEIGHT | WS_VSCROLL | WS_BORDER);
                if (h != 0) {
                    if (e.ctrl) |ctrl| {
                        if (ctrl.items) |items| {
                            for (items.items.items) |item| {
                                const text = it.formatValue(item) catch continue;
                                const w = wide(it.alloc, text) orelse continue;
                                _ = SendMessageW(h, LB_ADDSTRING, 0, @bitCast(@intFromPtr(w.ptr)));
                            }
                        }
                    }
                }
                break :blk h;
            },
            .button => createChild(&cls_button, e.text, BS_PUSHBUTTON),
        };
        if (hwnd != 0) {
            e.hwnd = hwnd;
            if (e.ctrl) |ctrl| ctrl.hwnd = hwnd;
        }
    }
}

fn createChild(comptime class: [*:0]const u16, text: []const u8, style: u32) usize {
    if (g_interp == null or g_window == 0) return 0;
    const wtext = wide(g_interp.?.alloc, text);
    return CreateWindowExW(
        0,
        class,
        if (wtext) |t| t.ptr else null,
        style | WS_CHILD | WS_VISIBLE,
        0,
        0,
        10,
        10,
        g_window,
        0,
        GetModuleHandleW(null),
        null,
    );
}

fn applyFont() void {
    const font = GetStockObject(DEFAULT_GUI_FONT);
    if (font == 0) return;
    for (g_form.?.entries.items) |*e| {
        if (e.hwnd != 0) {
            _ = SendMessageW(e.hwnd, WM_SETFONT, font, 1);
        }
    }
}

fn entryHeight(kind: gui.EntryKind) i32 {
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
    var rc = std.mem.zeroes(RECT);
    _ = GetClientRect(g_window, &rc);
    const margin: i32 = 12;
    const width: i32 = @max(40, rc.right - rc.left - 2 * margin);
    var y: i32 = margin;
    for (g_form.?.entries.items) |*e| {
        if (e.hwnd == 0) continue;
        const h = entryHeight(e.kind);
        _ = MoveWindow(e.hwnd, margin, y, width, h, TRUE);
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

fn wndProc(hwnd: usize, msg: u32, wparam: usize, lparam: isize) callconv(wndproc_cc) isize {
    switch (msg) {
        WM_SIZE => {
            relayout();
            return 0;
        },
        WM_COMMAND => {
            const notification: u16 = @truncate(wparam >> 16);
            if (notification == 0) { // BN_CLICKED
                onButtonClicked(@bitCast(lparam));
            }
            return 0;
        },
        WM_CLOSE => {
            _ = DestroyWindow(hwnd);
            return 0;
        },
        WM_DESTROY => {
            PostQuitMessage(0);
            return 0;
        },
        else => return DefWindowProcW(hwnd, msg, wparam, lparam),
    }
}

// ---------- control state access (called from the interpreter) ----------

pub fn getText(alloc: std.mem.Allocator, ctrl: *Control) []const u8 {
    if (ctrl.hwnd == 0) return ctrl.text;
    const len = GetWindowTextLengthW(ctrl.hwnd);
    if (len <= 0) return "";
    const buf = alloc.alloc(u16, @intCast(len + 1)) catch return "";
    _ = GetWindowTextW(ctrl.hwnd, buf.ptr, len + 1);
    return std.unicode.utf16LeToUtf8Alloc(alloc, buf[0..@intCast(len)]) catch "";
}

pub fn setText(ctrl: *Control, text: []const u8) void {
    ctrl.text = text;
    if (ctrl.hwnd == 0 or g_interp == null) return;
    if (wide(g_interp.?.alloc, text)) |w| {
        _ = SetWindowTextW(ctrl.hwnd, w.ptr);
    }
}

pub fn getChecked(ctrl: *Control) bool {
    if (ctrl.hwnd == 0) return ctrl.checked;
    return @as(usize, @bitCast(SendMessageW(ctrl.hwnd, BM_GETCHECK, 0, 0))) == BST_CHECKED;
}

pub fn setChecked(ctrl: *Control, checked: bool) void {
    ctrl.checked = checked;
    if (ctrl.hwnd == 0) return;
    const state: usize = if (checked) BST_CHECKED else BST_UNCHECKED;
    _ = SendMessageW(ctrl.hwnd, BM_SETCHECK, state, 0);
}
