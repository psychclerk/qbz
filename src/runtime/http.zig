const std = @import("std");
const value = @import("../value.zig");

const Value = value.Value;
const DictVal = value.DictVal;

pub const Response = struct {
    status: u16,
    headers: *DictVal,
    body: []const u8,
};

fn methodFromString(m: []const u8) ?std.http.Method {
    const pairs = .{
        .{ "GET", std.http.Method.GET },
        .{ "HEAD", std.http.Method.HEAD },
        .{ "POST", std.http.Method.POST },
        .{ "PUT", std.http.Method.PUT },
        .{ "DELETE", std.http.Method.DELETE },
        .{ "PATCH", std.http.Method.PATCH },
        .{ "OPTIONS", std.http.Method.OPTIONS },
    };
    inline for (pairs) |p| {
        if (std.ascii.eqlIgnoreCase(p[0], m)) return p[1];
    }
    return null;
}

pub fn request(alloc: std.mem.Allocator, method_name: []const u8, url: []const u8, body: ?[]const u8) !Response {
    const method = methodFromString(method_name) orelse return error.BadMethod;
    const uri = std.Uri.parse(url) catch return error.BadUrl;

    var client = std.http.Client{ .allocator = alloc };
    defer client.deinit();

    var header_buf: [64 * 1024]u8 = undefined;
    var req = try client.open(method, uri, .{
        .server_header_buffer = &header_buf,
        .redirect_behavior = @enumFromInt(5),
        .headers = .{ .user_agent = .{ .override = "QBZ/0.6" } },
    });
    defer req.deinit();

    if (body) |b| {
        req.transfer_encoding = .{ .content_length = b.len };
    }
    try req.send();
    if (body) |b| {
        if (b.len > 0) try req.writeAll(b);
    }
    try req.finish();
    try req.wait();

    const headers = try DictVal.create(alloc);
    var hit = req.response.iterateHeaders();
    while (hit.next()) |h| {
        const lower = try std.ascii.allocLowerString(alloc, h.name);
        try headers.map.put(lower, .{ .string = try alloc.dupe(u8, h.value) });
    }

    const resp_body = try req.reader().readAllAlloc(alloc, 256 * 1024 * 1024);
    return .{
        .status = @intFromEnum(req.response.status),
        .headers = headers,
        .body = resp_body,
    };
}

pub fn responseToValue(alloc: std.mem.Allocator, resp: Response) !Value {
    const d = try DictVal.create(alloc);
    try d.map.put("status", .{ .integer = resp.status });
    try d.map.put("headers", .{ .dict = resp.headers });
    try d.map.put("body", .{ .string = resp.body });
    try d.map.put("ok", .{ .boolean = resp.status >= 200 and resp.status < 300 });
    return Value{ .dict = d };
}

pub fn percentEncode(alloc: std.mem.Allocator, text: []const u8) ![]const u8 {
    var out = std.ArrayList(u8).init(alloc);
    for (text) |c| {
        const unreserved = std.ascii.isAlphanumeric(c) or c == '-' or c == '_' or c == '.' or c == '~';
        if (unreserved) {
            try out.append(c);
        } else {
            try out.writer().print("%{X:0>2}", .{c});
        }
    }
    return out.items;
}

pub fn percentDecode(alloc: std.mem.Allocator, text: []const u8) ![]const u8 {
    var out = std.ArrayList(u8).init(alloc);
    var i: usize = 0;
    while (i < text.len) {
        const c = text[i];
        if (c == '%' and i + 2 < text.len) {
            const byte = std.fmt.parseInt(u8, text[i + 1 .. i + 3], 16) catch {
                try out.append(c);
                i += 1;
                continue;
            };
            try out.append(byte);
            i += 3;
            continue;
        }
        if (c == '+') {
            try out.append(' ');
            i += 1;
            continue;
        }
        try out.append(c);
        i += 1;
    }
    return out.items;
}

pub const UrlParts = struct {
    scheme: []const u8,
    host: []const u8,
    port: u16,
    path: []const u8,
    query: []const u8,
};

pub fn parseUrl(url: []const u8) !UrlParts {
    const uri = std.Uri.parse(url) catch return error.BadUrl;
    const scheme = uri.scheme;
    const host = switch (uri.host orelse return error.BadUrl) {
        .raw => |h| h,
        .percent_encoded => |h| h,
    };
    const default_port: u16 = if (std.ascii.eqlIgnoreCase(scheme, "https")) 443 else 80;
    const port: u16 = if (uri.port) |p| @intCast(p) else default_port;
    const raw_path: []const u8 = switch (uri.path) {
        .raw => |p| p,
        .percent_encoded => |p| p,
    };
    const path: []const u8 = if (raw_path.len > 0) raw_path else "/";
    const raw_query: []const u8 = if (uri.query) |q| switch (q) {
        .raw => |s| s,
        .percent_encoded => |s| s,
    } else "";
    return .{ .scheme = scheme, .host = host, .port = port, .path = path, .query = raw_query };
}
