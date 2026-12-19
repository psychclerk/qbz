const std = @import("std");
const c = @cImport({
    @cInclude("sqlite3.h");
});
const value = @import("../value.zig");

const Value = value.Value;
const ListVal = value.ListVal;
const DictVal = value.DictVal;

pub const DbHandle = struct {
    db: ?*c.sqlite3 = null,
    open: bool = true,
};

pub fn open(alloc: std.mem.Allocator, path: []const u8) !*DbHandle {
    const handle = try alloc.create(DbHandle);
    handle.* = .{};
    const cpath = try std.fmt.allocPrint(alloc, "{s}\x00", .{path});
    const rc = c.sqlite3_open_v2(cpath.ptr, &handle.db, c.SQLITE_OPEN_READWRITE | c.SQLITE_OPEN_CREATE, null);
    if (rc != c.SQLITE_OK) {
        handle.open = false;
        return error.DbOpenFailed;
    }
    return handle;
}

pub fn close(handle: *DbHandle) void {
    if (handle.open) {
        _ = c.sqlite3_close_v2(handle.db);
        handle.open = false;
    }
}

pub fn lastError(handle: *DbHandle) []const u8 {
    const msg = c.sqlite3_errmsg(handle.db);
    if (msg == null) return "unknown database error";
    return std.mem.span(msg);
}

fn transientDestructor() c.sqlite3_destructor_type {
    const bits: usize = @bitCast(@as(isize, -1));
    return @ptrFromInt(bits);
}

fn bindParams(handle: *DbHandle, stmt: ?*c.sqlite3_stmt, params: []Value) !void {
    for (params, 1..) |p, i| {
        const rc = switch (p) {
            .nul => c.sqlite3_bind_null(stmt, @intCast(i)),
            .integer => |n| c.sqlite3_bind_int64(stmt, @intCast(i), n),
            .float => |f| c.sqlite3_bind_double(stmt, @intCast(i), f),
            .string => |s| c.sqlite3_bind_text(stmt, @intCast(i), s.ptr, @intCast(s.len), transientDestructor()),
            .boolean => |b| c.sqlite3_bind_int(stmt, @intCast(i), if (b) 1 else 0),
            else => return error.UnbindableValue,
        };
        if (rc != c.SQLITE_OK) {
            _ = c.sqlite3_finalize(stmt);
            return error.BindFailed;
        }
    }
    _ = handle;
}

/// Runs a statement that produces no rows; returns the number of changed rows.
pub fn exec(handle: *DbHandle, sql: []const u8, params: []Value) !i64 {
    var stmt: ?*c.sqlite3_stmt = null;
    var rc = c.sqlite3_prepare_v2(handle.db, sql.ptr, @intCast(sql.len), &stmt, null);
    if (rc != c.SQLITE_OK) return error.SqlPrepare;
    defer _ = c.sqlite3_finalize(stmt);

    try bindParams(handle, stmt, params);

    rc = c.sqlite3_step(stmt);
    while (rc == c.SQLITE_ROW) {
        rc = c.sqlite3_step(stmt);
    }
    if (rc != c.SQLITE_DONE) return error.SqlStep;
    return c.sqlite3_changes(handle.db);
}

/// Runs a query and returns the rows as a LIST of DICTs.
pub fn query(alloc: std.mem.Allocator, handle: *DbHandle, sql: []const u8, params: []Value) !Value {
    var stmt: ?*c.sqlite3_stmt = null;
    var rc = c.sqlite3_prepare_v2(handle.db, sql.ptr, @intCast(sql.len), &stmt, null);
    if (rc != c.SQLITE_OK) return error.SqlPrepare;
    defer _ = c.sqlite3_finalize(stmt);

    try bindParams(handle, stmt, params);

    const col_count: usize = @intCast(c.sqlite3_column_count(stmt));
    const col_names = try alloc.alloc([]const u8, col_count);
    for (0..col_count) |i| {
        const name = c.sqlite3_column_name(stmt, @intCast(i));
        col_names[i] = if (name == null) "" else try alloc.dupe(u8, std.mem.span(name));
    }

    const rows = try ListVal.create(alloc);
    rc = c.sqlite3_step(stmt);
    while (rc == c.SQLITE_ROW) : (rc = c.sqlite3_step(stmt)) {
        const row = try DictVal.create(alloc);
        for (0..col_count) |i| {
            const v: Value = switch (c.sqlite3_column_type(stmt, @intCast(i))) {
                c.SQLITE_INTEGER => .{ .integer = c.sqlite3_column_int64(stmt, @intCast(i)) },
                c.SQLITE_FLOAT => .{ .float = c.sqlite3_column_double(stmt, @intCast(i)) },
                c.SQLITE_TEXT => blk: {
                    const ptr = c.sqlite3_column_text(stmt, @intCast(i));
                    const len: usize = @intCast(c.sqlite3_column_bytes(stmt, @intCast(i)));
                    break :blk Value{ .string = try alloc.dupe(u8, ptr[0..len]) };
                },
                c.SQLITE_NULL => .nul,
                else => blk: {
                    const ptr = c.sqlite3_column_blob(stmt, @intCast(i));
                    const len: usize = @intCast(c.sqlite3_column_bytes(stmt, @intCast(i)));
                    if (ptr == null) break :blk Value.nul;
                    break :blk Value{ .string = try alloc.dupe(u8, @as([*]const u8, @ptrCast(ptr))[0..len]) };
                },
            };
            try row.map.put(col_names[i], v);
        }
        try rows.items.append(.{ .dict = row });
    }
    if (rc != c.SQLITE_DONE) return error.SqlStep;
    return Value{ .list = rows };
}
