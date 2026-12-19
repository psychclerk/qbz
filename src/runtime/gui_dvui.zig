const std = @import("std");
const builtin = @import("builtin");
const value = @import("../value.zig");
const gui = @import("gui.zig");
const interp_mod = @import("../interp.zig");
const dvui = @import("dvui");
const Backend = dvui.backend;

const Interp = interp_mod.Interp;
const Control = value.Control;
const Form = gui.Form;

var g_interp: ?*Interp = null;

const ControlState = struct {
    text_buf: []u8 = &.{},
    choice: usize = 0,
    select: i64 = -1,
    fraction: f32 = 0.4,
};

var g_states: ?std.AutoHashMap(*Control, *ControlState) = null;

fn stateFor(alloc: std.mem.Allocator, ctrl: *Control) !*ControlState {
    if (g_states == null) {
        g_states = std.AutoHashMap(*Control, *ControlState).init(alloc);
    }
    if (g_states.?.get(ctrl)) |st| return st;
    const st = try alloc.create(ControlState);
    st.* = .{};
    if (ctrl.text.len > 0) {
        st.text_buf = try alloc.dupe(u8, ctrl.text);
    }
    try g_states.?.put(ctrl, st);
    return st;
}

fn dvuiColor(colorref: u32) dvui.Color {
    return .{
        .r = @intCast(colorref & 0xFF),
        .g = @intCast((colorref >> 8) & 0xFF),
        .b = @intCast((colorref >> 16) & 0xFF),
        .a = 255,
    };
}

const white_color = dvui.Color{ .r = 255, .g = 255, .b = 255, .a = 255 };
const statusbar_gray = dvui.Color{ .r = 217, .g = 217, .b = 217, .a = 255 };

pub fn runForm(it: *Interp, form: *Form) void {
    runFormInner(it, form) catch |err| {
        std.io.getStdErr().writer().print("GUI error: {s}\n", .{@errorName(err)}) catch {};
    };
}

fn runFormInner(it: *Interp, form: *Form) !void {
    g_interp = it;
    g_states = std.AutoHashMap(*Control, *ControlState).init(it.alloc);

    var backend = try Backend.initWindow(.{
        .allocator = it.alloc,
        .size = .{ .w = 520.0, .h = 680.0 },
        .min_size = .{ .w = 300.0, .h = 300.0 },
        .vsync = true,
        .title = try it.alloc.dupeZ(u8, form.title),
    });
    defer backend.deinit();

    var win = try dvui.Window.init(@src(), it.alloc, backend.backend(), .{});
    defer win.deinit();

    setupFonts(it.alloc, &win) catch {};

    main_loop: while (true) {
        const nstime = win.beginWait(backend.hasEvent());
        try win.begin(nstime);

        const quit = try backend.addAllEvents(&win);
        if (quit) break :main_loop;

        const end_micros = try frame(&win, form);

        backend.setCursor(win.cursorRequested());
        backend.textInputRect(win.textInputRequested());
        backend.renderPresent();

        const wait_event_micros = win.waitTime(end_micros, null);
        backend.waitEventTimeout(wait_event_micros);
    }
}

/// Registers Arial (10pt) from the system fonts directory when available,
/// falls back to dvui's bundled Noto Sans at 10pt.
fn setupFonts(alloc: std.mem.Allocator, win: *dvui.Window) !void {
    const candidates = [_][]const u8{
        "C:\\Windows\\Fonts\\arial.ttf",
        "/System/Library/Fonts/Supplemental/Arial.ttf",
        "/usr/share/fonts/truetype/msttcorefonts/Arial.ttf",
    };
    var registered = false;
    for (candidates) |path| {
        const bytes = std.fs.cwd().readFileAlloc(alloc, path, 32 * 1024 * 1024) catch continue;
        try win.font_bytes.put("Arial", .{ .ttf_bytes = bytes, .allocator = alloc });
        registered = true;
        break;
    }
    if (registered) {
        win.theme.font_body = .{ .size = 10, .name = "Arial" };
        win.theme.font_heading = .{ .size = 10, .name = "Arial" };
    } else {
        win.theme.font_body = win.theme.font_body.resize(10);
        win.theme.font_heading = win.theme.font_heading.resize(10);
    }
}

fn colorTextOpts(colorref: u32) dvui.Options {
    return .{ .color_text = .{ .color = dvuiColor(colorref) } };
}

fn frame(win: *dvui.Window, form: *Form) !?u32 {
    try buildUi(form);
    return try win.end(.{});
}

/// Builds one frame of widgets. All widget deinits must complete before
/// win.end() runs, because end() clears dvui's current window.
fn buildUi(form: *Form) !void {
    const it = g_interp.?;

    var scroll = try dvui.scrollArea(@src(), .{}, .{ .expand = .both, .color_fill = .{ .name = .fill_window } });
    defer scroll.deinit();

    var vbox = try dvui.box(@src(), .vertical, .{ .expand = .horizontal, .margin = .{ .x = 10, .w = 10, .y = 10 } });
    defer vbox.deinit();

    var current_group: usize = 0;
    var group_box: ?*dvui.BoxWidget = null;
    var row_box: ?*dvui.BoxWidget = null;
    var row_open = false;

    for (form.entries.items) |e| {
        if (e.group != current_group or (row_open and e.kind != .prompt)) {
            if (row_box) |r| {
                r.deinit();
                row_box = null;
            }
            row_open = false;
        }
        if (e.group != current_group) {
            if (group_box) |h| {
                h.deinit();
                group_box = null;
            }
            current_group = e.group;
            if (e.group != 0) {
                group_box = try dvui.box(@src(), .horizontal, .{ .expand = .horizontal });
            }
        }

        const parent_opts = dvui.Options{ .expand = .horizontal };

        switch (e.kind) {
            .label => {
                const text = if (e.ctrl) |c| c.text else e.text;
                const fg = if (e.ctrl) |c| c.fg_color else null;
                const bg = if (e.ctrl) |c| c.bg_color else null;
                if (fg != null or bg != null) {
                    var b = try dvui.box(@src(), .horizontal, .{
                        .background = true,
                        .expand = .horizontal,
                        .color_fill = .{ .color = if (bg) |x| dvuiColor(x) else white_color },
                        .margin = .{ .x = 0, .w = 0, .y = 2, .h = 2 },
                    });
                    defer b.deinit();
                    try dvui.labelNoFmt(@src(), text, if (fg) |x| colorTextOpts(x) else dvui.Options{});
                } else {
                    try dvui.labelNoFmt(@src(), text, parent_opts);
                }
            },
            .statusbar => {
                const c = e.ctrl.?;
                var b = try dvui.box(@src(), .horizontal, .{
                    .background = true,
                    .expand = .horizontal,
                    .color_fill = .{ .color = if (c.bg_color) |x| dvuiColor(x) else statusbar_gray },
                    .margin = .{ .x = 0, .w = 0, .y = 4, .h = 4 },
                });
                defer b.deinit();
                try dvui.labelNoFmt(@src(), c.text, if (c.fg_color) |x| colorTextOpts(x) else dvui.Options{});
            },
            .prompt => {
                row_box = try dvui.box(@src(), .horizontal, .{ .expand = .horizontal });
                row_open = true;
                try dvui.labelNoFmt(@src(), e.text, .{ .gravity_x = 0.0, .min_size_content = .{ .w = 90 } });
            },
            .textbox, .numberbox => {
                const c = e.ctrl.?;
                const st = try stateFor(it.alloc, c);
                var te = try dvui.textEntry(@src(), .{
                    .text = .{ .buffer_dynamic = .{ .backing = &st.text_buf, .allocator = it.alloc } },
                }, .{ .expand = .horizontal, .min_size_content = .{ .w = 140 } });
                c.text = try it.alloc.dupe(u8, te.getText());
                if (e.kind == .numberbox and c.text.len > 0) {
                    c.number = std.fmt.parseFloat(f64, c.text) catch c.number;
                }
                if (row_open) {
                    row_box.?.deinit();
                    row_box = null;
                    row_open = false;
                }
            },
            .textarea => {
                const c = e.ctrl.?;
                const st = try stateFor(it.alloc, c);
                var te = try dvui.textEntry(@src(), .{
                    .text = .{ .buffer_dynamic = .{ .backing = &st.text_buf, .allocator = it.alloc } },
                    .multiline = true,
                }, .{ .expand = .horizontal, .min_size_content = .{ .h = 110, .w = 140 } });
                c.text = try it.alloc.dupe(u8, te.getText());
                if (row_open) {
                    row_box.?.deinit();
                    row_box = null;
                    row_open = false;
                }
            },
            .checkbox => {
                const c = e.ctrl.?;
                _ = try dvui.checkbox(@src(), &c.checked, if (e.text.len > 0) e.text else null, .{});
                if (row_open) {
                    row_box.?.deinit();
                    row_box = null;
                    row_open = false;
                }
            },
            .dropdown => {
                const c = e.ctrl.?;
                const st = try stateFor(it.alloc, c);
                if (c.items != null and c.items.?.items.items.len > 0) {
                    const arena = dvui.currentWindow().arena();
                    const entries = try arena.alloc([]const u8, c.items.?.items.items.len);
                    for (c.items.?.items.items, 0..) |item, i| {
                        entries[i] = try it.formatValue(item);
                    }
                    if (st.choice >= entries.len) st.choice = 0;
                    if (try dvui.dropdown(@src(), entries, &st.choice, .{ .expand = .horizontal, .gravity_x = 1.0 })) {
                        c.text = try it.alloc.dupe(u8, entries[st.choice]);
                    }
                } else {
                    try dvui.labelNoFmt(@src(), "(no choices)", parent_opts);
                }
                if (row_open) {
                    row_box.?.deinit();
                    row_box = null;
                    row_open = false;
                }
            },
            .listbox, .table => {
                const c = e.ctrl.?;
                var lb = try dvui.scrollArea(@src(), .{}, .{
                    .expand = .horizontal,
                    .min_size_content = .{ .h = 110, .w = 140 },
                    .border = dvui.Rect.all(1),
                    .background = true,
                });
                defer lb.deinit();
                if (c.items) |items| {
                    const st = try stateFor(it.alloc, c);
                    for (items.items.items, 0..) |item, i| {
                        const text = try it.formatValue(item);
                        if (try dvui.labelClick(@src(), "{s}", .{text}, .{ .expand = .horizontal })) {
                            c.text = text;
                            st.select = @intCast(i);
                        }
                    }
                }
                if (row_open) {
                    row_box.?.deinit();
                    row_box = null;
                    row_open = false;
                }
            },
            .progress => {
                const c = e.ctrl.?;
                try dvui.progress(@src(), .{ .dir = .horizontal, .percent = @floatCast(@max(0, @min(100, c.number)) / 100.0) }, .{ .expand = .horizontal });
                if (row_open) {
                    row_box.?.deinit();
                    row_box = null;
                    row_open = false;
                }
            },
            .slider => {
                const c = e.ctrl.?;
                const st = try stateFor(it.alloc, c);
                st.fraction = @floatCast(@max(0, @min(100, c.number)) / 100.0);
                _ = try dvui.slider(@src(), .horizontal, &st.fraction, .{ .expand = .horizontal });
                c.number = st.fraction * 100.0;
                if (row_open) {
                    row_box.?.deinit();
                    row_box = null;
                    row_open = false;
                }
            },
            .button => {
                if (try dvui.button(@src(), e.text, .{}, .{ .expand = .horizontal })) {
                    if (e.handler) |handler| {
                        runHandler(it, handler);
                    }
                }
                if (row_open) {
                    row_box.?.deinit();
                    row_box = null;
                    row_open = false;
                }
            },
        }
    }

    if (row_box) |r| r.deinit();
    if (group_box) |h| h.deinit();
}

fn runHandler(it: *Interp, handler: []const u8) void {
    const f = it.funcs.get(handler) orelse {
        std.io.getStdErr().writer().print("unknown handler SUB '{s}'\n", .{handler}) catch {};
        return;
    };
    _ = it.callFunc(f, &.{}, null, it.globals) catch {
        std.io.getStdErr().writer().print("runtime error in handler '{s}': {s}\n", .{ handler, it.err_msg }) catch {};
    };
}

pub fn getText(alloc: std.mem.Allocator, ctrl: *Control) []const u8 {
    _ = alloc;
    if (g_states) |m| {
        if (m.get(ctrl)) |st| return st.text_buf;
    }
    return ctrl.text;
}

pub fn setText(ctrl: *Control, text: []const u8) void {
    const it = g_interp orelse {
        ctrl.text = text;
        return;
    };
    ctrl.text = it.alloc.dupe(u8, text) catch text;
    if (g_states) |m| {
        if (m.get(ctrl)) |st| {
            st.text_buf = it.alloc.dupe(u8, text) catch return;
        }
    }
}

pub fn getChecked(ctrl: *Control) bool {
    return ctrl.checked;
}

pub fn setChecked(ctrl: *Control, checked: bool) void {
    ctrl.checked = checked;
}

pub fn getValue(ctrl: *Control) f64 {
    return ctrl.number;
}

pub fn setValue(ctrl: *Control, val: f64) void {
    ctrl.number = val;
}

pub fn getSelect(ctrl: *Control) i64 {
    if (g_states) |m| {
        if (m.get(ctrl)) |st| {
            return if (ctrl.kind == .dropdown) @intCast(st.choice) else st.select;
        }
    }
    return -1;
}

pub fn setSelect(ctrl: *Control, index: i64) void {
    const it = g_interp orelse return;
    if (index < 0) return;
    if (ctrl.items) |lv| {
        if (index >= @as(i64, @intCast(lv.items.items.len))) return;
        if (g_states) |m| {
            if (m.get(ctrl)) |st| {
                if (ctrl.kind == .dropdown) {
                    st.choice = @intCast(index);
                } else {
                    st.select = index;
                }
                ctrl.text = it.formatValue(lv.items.items[@intCast(index)]) catch return;
            }
        }
    }
}

pub fn addItem(ctrl: *Control, text: []const u8) void {
    const it = g_interp orelse return;
    if (ctrl.items) |lv| {
        const dup = it.alloc.dupe(u8, text) catch return;
        lv.items.append(.{ .string = dup }) catch return;
    }
}

pub fn removeItemAt(ctrl: *Control, index: i64) void {
    if (ctrl.items) |lv| {
        if (index < 0 or index >= @as(i64, @intCast(lv.items.items.len))) return;
        _ = lv.items.orderedRemove(@intCast(index));
        if (g_states) |m| {
            if (m.get(ctrl)) |st| {
                if (st.choice >= lv.items.items.len and st.choice > 0) st.choice -= 1;
                if (st.select == index) st.select = -1;
            }
        }
    }
}

pub fn clearItems(ctrl: *Control) void {
    if (ctrl.items) |lv| lv.items.clearRetainingCapacity();
    if (g_states) |m| {
        if (m.get(ctrl)) |st| {
            st.choice = 0;
            st.select = -1;
        }
    }
}
