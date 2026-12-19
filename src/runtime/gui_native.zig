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

const WM_DPICHANGED: u32 = 0x02E0;
const LOGPIXELSY: i32 = 88;
const PROCESS_PER_MONITOR_DPI_AWARE: i32 = 2;
const DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2: usize = @bitCast(@as(isize, -4));
const CLEARTYPE_QUALITY: u32 = 5;
const BKMODE_TRANSPARENT: i32 = 1;
const BKMODE_OPAQUE: i32 = 2;
const COLOR_BTNFACE: i32 = 15;
const WS_EX_CLIENTEDGE: u32 = 0x200;
const WM_CTLCOLORSTATIC: u32 = 0x0138;
const WM_CTLCOLORBTN: u32 = 0x0135;
const FW_NORMAL: i32 = 400;
const CS_HREDRAW: u32 = 0x0001;
const CS_VREDRAW: u32 = 0x0002;
const WS_TABSTOP: u32 = 0x00010000;
const WM_CTLCOLOREDIT: u32 = 0x0133;
const WM_CTLCOLORLISTBOX: u32 = 0x0134;
const CB_GETCURSEL: u32 = 0x0147;
const CB_SETCURSEL: u32 = 0x014E;
const CB_DELETESTRING: u32 = 0x0144;
const CB_RESETCONTENT: u32 = 0x014B;
const LB_GETCURSEL: u32 = 0x0188;
const LB_SETCURSEL: u32 = 0x0186;
const LB_DELETESTRING: u32 = 0x0189;
const LB_RESETCONTENT: u32 = 0x0184;
const PBM_SETRANGE32: u32 = 0x0406;
const PBM_SETPOS: u32 = 0x0402;
const PBM_GETPOS: u32 = 0x0408;
const TBM_GETPOS: u32 = 0x0400;
const TBM_SETPOS: u32 = 0x0405;
const TBM_SETRANGE: u32 = 0x0401;
const ES_MULTILINE: u32 = 0x0004;
const ES_AUTOVSCROLL: u32 = 0x40;
const ES_WANTRETURN: u32 = 0x1000;

const dpi_context_fn = *const fn (usize) callconv(.C) i32;
const dpi_window_fn = *const fn (usize) callconv(.C) u32;
const dpi_awareness_fn = *const fn (i32) callconv(.C) i32;

fn optFn(comptime T: type, module: usize, name: [*:0]const u8) ?T {
    const p = GetProcAddress(module, name);
    if (p == 0) return null;
    return @ptrFromInt(p);
}

const w_user32 = comptimeWide("user32.dll");
const face_gui = comptimeWide("Arial");

extern "user32" fn GetSysColorBrush(index: i32) usize;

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
extern "user32" fn GetDC(hwnd: usize) usize;
extern "user32" fn ReleaseDC(hwnd: usize, hdc: usize) i32;
extern "user32" fn SetProcessDPIAware() i32;
extern "kernel32" fn GetProcAddress(module: usize, name: [*:0]const u8) usize;
extern "kernel32" fn LoadLibraryA(name: [*:0]const u8) usize;
extern "gdi32" fn GetDeviceCaps(hdc: usize, index: i32) i32;
extern "gdi32" fn CreateFontW(
    height: i32,
    width: i32,
    esc: i32,
    orient: i32,
    weight: i32,
    italic: u32,
    underline: u32,
    strikeout: u32,
    charset: u32,
    out_prec: u32,
    clip_prec: u32,
    quality: u32,
    pitch: u32,
    face: ?[*:0]const u16,
) usize;
extern "gdi32" fn DeleteObject(obj: usize) i32;
extern "gdi32" fn SetTextColor(hdc: usize, color: u32) i32;
extern "gdi32" fn SetBkMode(hdc: usize, mode: i32) i32;
extern "gdi32" fn SetBkColor(hdc: usize, color: u32) i32;
extern "gdi32" fn CreateSolidBrush(color: u32) usize;
extern "user32" fn IsDialogMessageW(hwnd: usize, msg: *MSG) i32;
extern "user32" fn GetWindowTextW(hwnd: usize, buf: [*]u16, max: i32) i32;
extern "kernel32" fn GetModuleHandleW(name: ?[*:0]const u16) usize;
extern "gdi32" fn GetStockObject(object: i32) usize;

var g_interp: ?*Interp = null;
var g_form: ?*gui.Form = null;
var g_window: usize = 0;
var g_dpi: u32 = 96;
var g_font: usize = 0;
var dpi_enabled: bool = false;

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
const cls_progress = comptimeWide("msctls_progress32");
const cls_slider = comptimeWide("msctls_trackbar32");

var brush_cache: ?std.AutoHashMap(u32, usize) = null;

fn brushFor(color: u32) usize {
    if (brush_cache == null) {
        brush_cache = std.AutoHashMap(u32, usize).init(g_interp.?.alloc);
    }
    if (brush_cache.?.get(color)) |b| return b;
    const b = CreateSolidBrush(color);
    brush_cache.?.put(color, b) catch {};
    return b;
}

fn findControl(child: usize) ?*Control {
    const form = g_form orelse return null;
    for (form.entries.items) |*e| {
        if (e.ctrl != null and e.hwnd == child) return e.ctrl;
    }
    return null;
}

fn isListControl(ctrl: *Control) bool {
    return ctrl.kind == .dropdown or ctrl.kind == .radiobutton or ctrl.kind == .listbox or ctrl.kind == .table;
}

fn wide(alloc: std.mem.Allocator, s: []const u8) ?[:0]u16 {
    return std.unicode.utf8ToUtf16LeAllocZ(alloc, s) catch null;
}

fn enableDpiAwareness() void {
    if (dpi_enabled) return;
    dpi_enabled = true;
    const user32 = GetModuleHandleW(&w_user32);
    if (user32 != 0) {
        if (optFn(dpi_context_fn, user32, "SetProcessDpiAwarenessContext")) |f| {
            if (f(DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2) != 0) return;
        }
    }
    const shcore = LoadLibraryA("shcore.dll");
    if (shcore != 0) {
        if (optFn(dpi_awareness_fn, shcore, "SetProcessDpiAwareness")) |f| {
            if (f(PROCESS_PER_MONITOR_DPI_AWARE) != 0) return;
        }
    }
    _ = SetProcessDPIAware();
}

fn queryScreenDpi() u32 {
    const hdc = GetDC(0);
    if (hdc != 0) {
        const d: u32 = @intCast(@max(96, GetDeviceCaps(hdc, LOGPIXELSY)));
        _ = ReleaseDC(0, hdc);
        return d;
    }
    return 96;
}

fn queryDpi(hwnd: usize) u32 {
    const user32 = GetModuleHandleW(&w_user32);
    if (user32 != 0) {
        if (optFn(dpi_window_fn, user32, "GetDpiForWindow")) |f| {
            const d = f(hwnd);
            if (d != 0) return d;
        }
    }
    const hdc = GetDC(hwnd);
    if (hdc != 0) {
        const d: u32 = @intCast(@max(96, GetDeviceCaps(hdc, LOGPIXELSY)));
        _ = ReleaseDC(hwnd, hdc);
        return d;
    }
    return 96;
}

fn scale() f32 {
    return @as(f32, @floatFromInt(g_dpi)) / 96.0;
}

fn scaled(base: i32) i32 {
    return @intFromFloat(@round(@as(f32, @floatFromInt(base)) * scale()));
}

/// Logical pixel height for a point size at the current DPI.
fn pointHeight(pt: i32) i32 {
    const dpi: i32 = @intCast(g_dpi);
    return -@divTrunc(pt * dpi + 36, 72);
}

fn createFont() void {
    if (g_font != 0) {
        _ = DeleteObject(g_font);
        g_font = 0;
    }
    g_font = CreateFontW(
        pointHeight(10),
        0,
        0,
        0,
        FW_NORMAL,
        0,
        0,
        0,
        0,
        0,
        0,
        CLEARTYPE_QUALITY,
        0,
        &face_gui,
    );
}

pub fn runForm(it: *Interp, form: *gui.Form) void {
    enableDpiAwareness();
    g_interp = it;
    g_form = form;
    g_dpi = queryScreenDpi();

    const hinstance = GetModuleHandleW(null);

    var wc = std.mem.zeroes(WNDCLASSEXW);
    wc.cbSize = @sizeOf(WNDCLASSEXW);
    wc.style = CS_HREDRAW | CS_VREDRAW;
    wc.lpfnWndProc = &wndProc;
    wc.hInstance = hinstance;
    wc.hCursor = LoadCursorW(0, IDC_ARROW);
    wc.hbrBackground = GetSysColorBrush(COLOR_BTNFACE);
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
        scaled(440),
        scaled(560),
        0,
        0,
        hinstance,
        null,
    );
    if (hwnd == 0) {
        std.io.getStdErr().writer().print("GUI error: could not create window\n", .{}) catch {};
        return;
    }
    g_window = hwnd;
    g_dpi = queryDpi(hwnd);
    createFont();
    createControls(it, form);
    applyFont();
    relayout();

    _ = ShowWindow(hwnd, SW_SHOW);
    _ = UpdateWindow(hwnd);

    var msg = std.mem.zeroes(MSG);
    while (GetMessageW(&msg, 0, 0, 0) > 0) {
        if (IsDialogMessageW(g_window, &msg) == 0) {
            _ = TranslateMessage(&msg);
            _ = DispatchMessageW(&msg);
        }
    }
    if (g_font != 0) {
        _ = DeleteObject(g_font);
        g_font = 0;
    }
    g_window = 0;
}

fn createControls(it: *Interp, form: *gui.Form) void {
    for (form.entries.items) |*e| {
        const hwnd: usize = switch (e.kind) {
            .label, .prompt, .statusbar => createChild(&cls_static, e.text, SS_LEFT),
            .textbox => createChildEx(&cls_edit, "", ES_AUTOHSCROLL | WS_TABSTOP, WS_EX_CLIENTEDGE),
            .numberbox => createChildEx(&cls_edit, "", ES_NUMBER | ES_AUTOHSCROLL | WS_TABSTOP, WS_EX_CLIENTEDGE),
            .textarea => createChildEx(&cls_edit, "", ES_MULTILINE | ES_AUTOVSCROLL | ES_WANTRETURN | WS_TABSTOP | WS_VSCROLL, WS_EX_CLIENTEDGE),
            .checkbox => createChild(&cls_button, e.text, BS_AUTOCHECKBOX | WS_TABSTOP),
            .dropdown => blk: {
                const h = createChildEx(&cls_combobox, "", CBS_DROPDOWNLIST | WS_TABSTOP, WS_EX_CLIENTEDGE);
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
                const h = createChildEx(&cls_listbox, "", LBS_NOTIFY | LBS_NOINTEGRALHEIGHT | WS_VSCROLL | WS_TABSTOP, WS_EX_CLIENTEDGE);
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
            .progress => blk: {
                const h = createChild(&cls_progress, "", WS_VISIBLE);
                if (h != 0) {
                    _ = SendMessageW(h, PBM_SETRANGE32, 0, 100);
                    if (e.ctrl) |ctrl| {
                        _ = SendMessageW(h, PBM_SETPOS, @intFromFloat(@max(0, @min(100, ctrl.number))), 0);
                    }
                }
                break :blk h;
            },
            .slider => blk: {
                const h = createChild(&cls_slider, "", WS_VISIBLE | WS_TABSTOP);
                if (h != 0) {
                    _ = SendMessageW(h, TBM_SETRANGE, TRUE, 100);
                    if (e.ctrl) |ctrl| {
                        _ = SendMessageW(h, TBM_SETPOS, @as(usize, @intCast(TRUE)), @intFromFloat(@max(0, @min(100, ctrl.number))));
                    }
                }
                break :blk h;
            },
            .button => createChild(&cls_button, e.text, BS_PUSHBUTTON | WS_TABSTOP),
        };
        if (hwnd != 0) {
            e.hwnd = hwnd;
            if (e.ctrl) |ctrl| ctrl.hwnd = hwnd;
        }
    }
}

fn createChild(comptime class: [*:0]const u16, text: []const u8, style: u32) usize {
    return createChildEx(class, text, style, 0);
}

fn createChildEx(comptime class: [*:0]const u16, text: []const u8, style: u32, ex_style: u32) usize {
    if (g_interp == null or g_window == 0) return 0;
    const wtext = wide(g_interp.?.alloc, text);
    return CreateWindowExW(
        ex_style,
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
    if (g_font == 0) return;
    for (g_form.?.entries.items) |*e| {
        if (e.hwnd != 0) {
            _ = SendMessageW(e.hwnd, WM_SETFONT, g_font, TRUE);
        }
    }
}

fn entryHeight(kind: gui.EntryKind) i32 {
    return scaled(switch (kind) {
        .label => 22,
        .prompt => 18,
        .textbox, .numberbox => 28,
        .textarea => 120,
        .checkbox => 24,
        .dropdown => 140,
        .listbox, .table => 120,
        .progress => 24,
        .slider => 32,
        .button => 32,
        .statusbar => 24,
    });
}

fn relayout() void {
    if (g_window == 0 or g_form == null) return;
    var rc = std.mem.zeroes(RECT);
    _ = GetClientRect(g_window, &rc);
    const margin = scaled(12);
    const gap = scaled(6);
    const width: i32 = @max(40, rc.right - rc.left - 2 * margin);
    const entries = g_form.?.entries.items;
    var y: i32 = margin;
    var i: usize = 0;
    while (i < entries.len) {
        if (entries[i].hwnd == 0) {
            i += 1;
            continue;
        }
        if (entries[i].group == 0) {
            const h = entryHeight(entries[i].kind);
            _ = MoveWindow(entries[i].hwnd, margin, y, width, h, TRUE);
            y += h + gap;
            i += 1;
            continue;
        }
        const g = entries[i].group;
        var count: usize = 0;
        var row_h: i32 = 0;
        var j = i;
        while (j < entries.len and entries[j].group == g) : (j += 1) {
            count += 1;
            row_h = @max(row_h, entryHeight(entries[j].kind));
        }
        const n: i32 = @intCast(count);
        const cell_w = @max(20, @divTrunc(width - gap * (n - 1), n));
        var x: i32 = margin;
        while (i < j) : (i += 1) {
            if (entries[i].hwnd != 0) {
                _ = MoveWindow(entries[i].hwnd, x, y, cell_w, row_h, TRUE);
            }
            x += cell_w + gap;
        }
        y += row_h + gap;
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
        WM_CTLCOLORSTATIC, WM_CTLCOLORBTN, WM_CTLCOLOREDIT, WM_CTLCOLORLISTBOX => {
            const is_edit_or_list = msg == WM_CTLCOLOREDIT or msg == WM_CTLCOLORLISTBOX;
            const ctrl = findControl(@bitCast(lparam));
            if (ctrl) |c| {
                if (c.fg_color) |fg| _ = SetTextColor(wparam, fg);
            }
            if (ctrl) |c| {
                if (c.bg_color) |bg| {
                    _ = SetBkMode(wparam, BKMODE_OPAQUE);
                    _ = SetBkColor(wparam, bg);
                    return @bitCast(@as(isize, @bitCast(brushFor(bg))));
                }
            }
            if (is_edit_or_list) return DefWindowProcW(hwnd, msg, wparam, lparam);
            _ = SetBkMode(wparam, BKMODE_TRANSPARENT);
            return @bitCast(@as(isize, @bitCast(GetSysColorBrush(COLOR_BTNFACE))));
        },
        WM_DPICHANGED => {
            g_dpi = @as(u16, @truncate(wparam));
            createFont();
            applyFont();
            relayout();
            if (lparam != 0) {
                const suggested: *align(1) const RECT = @ptrFromInt(@as(usize, @bitCast(lparam)));
                _ = MoveWindow(hwnd, suggested.left, suggested.top, suggested.right - suggested.left, suggested.bottom - suggested.top, TRUE);
            }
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
    var final_text = text;
    if (ctrl.kind == .textarea) {
        final_text = std.mem.replaceOwned(u8, g_interp.?.alloc, text, "\n", "\r\n") catch text;
    }
    if (wide(g_interp.?.alloc, final_text)) |w| {
        _ = SetWindowTextW(ctrl.hwnd, w.ptr);
    }
}

pub fn getValue(ctrl: *Control) f64 {
    if (ctrl.hwnd == 0) return ctrl.number;
    const msg: u32 = if (ctrl.kind == .slider) TBM_GETPOS else PBM_GETPOS;
    const pos = SendMessageW(ctrl.hwnd, msg, 0, 0);
    return @floatFromInt(@max(0, pos));
}

pub fn setValue(ctrl: *Control, val: f64) void {
    ctrl.number = val;
    if (ctrl.hwnd == 0) return;
    const pos: isize = @intFromFloat(@max(0, @min(100, @round(val))));
    if (ctrl.kind == .slider) {
        _ = SendMessageW(ctrl.hwnd, TBM_SETPOS, @as(usize, @intCast(TRUE)), pos);
    } else {
        _ = SendMessageW(ctrl.hwnd, PBM_SETPOS, 0, pos);
    }
}

pub fn getSelect(ctrl: *Control) i64 {
    if (ctrl.hwnd == 0) return -1;
    const msg: u32 = if (ctrl.kind == .dropdown or ctrl.kind == .radiobutton) CB_GETCURSEL else LB_GETCURSEL;
    return SendMessageW(ctrl.hwnd, msg, 0, 0);
}

pub fn setSelect(ctrl: *Control, index: i64) void {
    if (ctrl.hwnd == 0) return;
    const msg: u32 = if (ctrl.kind == .dropdown or ctrl.kind == .radiobutton) CB_SETCURSEL else LB_SETCURSEL;
    const wparam: usize = @bitCast(index);
    _ = SendMessageW(ctrl.hwnd, msg, wparam, 0);
}

pub fn addItem(ctrl: *Control, text: []const u8) void {
    if (ctrl.hwnd == 0 or g_interp == null) return;
    const w = wide(g_interp.?.alloc, text) orelse return;
    if (ctrl.kind == .dropdown or ctrl.kind == .radiobutton) {
        _ = SendMessageW(ctrl.hwnd, CB_ADDSTRING, 0, @bitCast(@intFromPtr(w.ptr)));
    } else if (isListControl(ctrl)) {
        _ = SendMessageW(ctrl.hwnd, LB_ADDSTRING, 0, @bitCast(@intFromPtr(w.ptr)));
    }
}

pub fn removeItemAt(ctrl: *Control, index: i64) void {
    if (ctrl.hwnd == 0 or index < 0) return;
    const msg: u32 = if (ctrl.kind == .dropdown or ctrl.kind == .radiobutton) CB_DELETESTRING else LB_DELETESTRING;
    _ = SendMessageW(ctrl.hwnd, msg, @bitCast(index), 0);
}

pub fn clearItems(ctrl: *Control) void {
    if (ctrl.hwnd == 0) return;
    if (ctrl.kind == .textarea) {
        setText(ctrl, "");
        return;
    }
    const msg: u32 = if (ctrl.kind == .dropdown or ctrl.kind == .radiobutton) CB_RESETCONTENT else LB_RESETCONTENT;
    _ = SendMessageW(ctrl.hwnd, msg, 0, 0);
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
