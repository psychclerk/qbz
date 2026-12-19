const std = @import("std");
const builtin = @import("builtin");
const interp_mod = @import("../interp.zig");
const value = @import("../value.zig");
const json = @import("json.zig");
const console = @import("console.zig");
const http = @import("http.zig");
const database = @import("database.zig");

const Interp = interp_mod.Interp;
const Rand = if (@hasDecl(std, "Random")) std.Random else std.rand;
const Value = value.Value;
const ListVal = value.ListVal;
const DictVal = value.DictVal;

const Builtin = enum {
    string_upper,
    string_lower,
    string_trim,
    string_left,
    string_right,
    string_mid,
    string_length,
    string_find,
    string_replace,
    string_split,
    string_join,
    string_repeat,
    string_reverse,
    string_tostring,
    math_abs,
    math_sqrt,
    math_pow,
    math_floor,
    math_ceil,
    math_round,
    math_min,
    math_max,
    math_sin,
    math_cos,
    math_tan,
    rand_int,
    rand_float,
    rand_seed,
    date_today,
    date_year,
    date_month,
    date_day,
    date_format,
    time_now,
    time_hour,
    time_minute,
    time_second,
    time_format,
    timer_now,
    env_exists,
    env_delete,
    env_all,
    file_read,
    file_write,
    file_append,
    file_exists,
    file_delete,
    file_copy,
    file_move,
    file_size,
    file_mkdir,
    file_list,
    json_parse,
    json_stringify,
    json_validate,
    json_read,
    json_write,
    csv_read,
    csv_write,
    shell_output,
    shell_run,
    url_get,
    url_post,
    url_put,
    url_delete,
    url_encode,
    url_decode,
    url_parse,
    url_download,
    database_open,
    file_open,
    dir_cwd,
    dir_change,
    dir_create,
    dir_delete,
    dir_exists,
    dir_list,
    dir_home,
    dir_temp,
};

const BuiltinEntry = struct { name: []const u8, id: Builtin };

const builtin_table = [_]BuiltinEntry{
    .{ .name = "string.upper", .id = .string_upper },
    .{ .name = "string.lower", .id = .string_lower },
    .{ .name = "string.trim", .id = .string_trim },
    .{ .name = "string.left", .id = .string_left },
    .{ .name = "string.right", .id = .string_right },
    .{ .name = "string.mid", .id = .string_mid },
    .{ .name = "string.length", .id = .string_length },
    .{ .name = "string.find", .id = .string_find },
    .{ .name = "string.replace", .id = .string_replace },
    .{ .name = "string.split", .id = .string_split },
    .{ .name = "string.join", .id = .string_join },
    .{ .name = "string.repeat", .id = .string_repeat },
    .{ .name = "string.reverse", .id = .string_reverse },
    .{ .name = "string.tostring", .id = .string_tostring },
    .{ .name = "math.abs", .id = .math_abs },
    .{ .name = "math.sqrt", .id = .math_sqrt },
    .{ .name = "math.pow", .id = .math_pow },
    .{ .name = "math.floor", .id = .math_floor },
    .{ .name = "math.ceil", .id = .math_ceil },
    .{ .name = "math.round", .id = .math_round },
    .{ .name = "math.min", .id = .math_min },
    .{ .name = "math.max", .id = .math_max },
    .{ .name = "math.sin", .id = .math_sin },
    .{ .name = "math.cos", .id = .math_cos },
    .{ .name = "math.tan", .id = .math_tan },
    .{ .name = "rand.int", .id = .rand_int },
    .{ .name = "rand.float", .id = .rand_float },
    .{ .name = "rand.seed", .id = .rand_seed },
    .{ .name = "date.today", .id = .date_today },
    .{ .name = "date.year", .id = .date_year },
    .{ .name = "date.month", .id = .date_month },
    .{ .name = "date.day", .id = .date_day },
    .{ .name = "date.format", .id = .date_format },
    .{ .name = "time.now", .id = .time_now },
    .{ .name = "time.hour", .id = .time_hour },
    .{ .name = "time.minute", .id = .time_minute },
    .{ .name = "time.second", .id = .time_second },
    .{ .name = "time.format", .id = .time_format },
    .{ .name = "timer.now", .id = .timer_now },
    .{ .name = "env.exists", .id = .env_exists },
    .{ .name = "env.delete", .id = .env_delete },
    .{ .name = "env.all", .id = .env_all },
    .{ .name = "file.read", .id = .file_read },
    .{ .name = "file.write", .id = .file_write },
    .{ .name = "file.append", .id = .file_append },
    .{ .name = "file.exists", .id = .file_exists },
    .{ .name = "file.delete", .id = .file_delete },
    .{ .name = "file.copy", .id = .file_copy },
    .{ .name = "file.move", .id = .file_move },
    .{ .name = "file.size", .id = .file_size },
    .{ .name = "file.mkdir", .id = .file_mkdir },
    .{ .name = "file.list", .id = .file_list },
    .{ .name = "json.parse", .id = .json_parse },
    .{ .name = "json.stringify", .id = .json_stringify },
    .{ .name = "json.validate", .id = .json_validate },
    .{ .name = "json.read", .id = .json_read },
    .{ .name = "json.write", .id = .json_write },
    .{ .name = "csv.read", .id = .csv_read },
    .{ .name = "csv.write", .id = .csv_write },
    .{ .name = "shell.output", .id = .shell_output },
    .{ .name = "shell.run", .id = .shell_run },
    .{ .name = "url.get", .id = .url_get },
    .{ .name = "url.post", .id = .url_post },
    .{ .name = "url.put", .id = .url_put },
    .{ .name = "url.delete", .id = .url_delete },
    .{ .name = "url.encode", .id = .url_encode },
    .{ .name = "url.decode", .id = .url_decode },
    .{ .name = "url.parse", .id = .url_parse },
    .{ .name = "url.download", .id = .url_download },
    .{ .name = "database.open", .id = .database_open },
    .{ .name = "file.open", .id = .file_open },
    .{ .name = "dir.cwd", .id = .dir_cwd },
    .{ .name = "dir.change", .id = .dir_change },
    .{ .name = "dir.create", .id = .dir_create },
    .{ .name = "dir.delete", .id = .dir_delete },
    .{ .name = "dir.exists", .id = .dir_exists },
    .{ .name = "dir.list", .id = .dir_list },
    .{ .name = "dir.home", .id = .dir_home },
    .{ .name = "dir.temp", .id = .dir_temp },
                                    };

fn lookupBuiltin(name: []const u8) ?Builtin {
    for (builtin_table) |e| {
        if (std.mem.eql(u8, e.name, name)) return e.id;
    }
    return null;
}

pub fn call(it: *Interp, name: []const u8, args: []Value) anyerror!Value {
    const b = lookupBuiltin(name) orelse {
        return it.throwErr(try std.fmt.allocPrint(it.alloc, "unknown function '{s}'", .{name}), 0);
    };
    return switch (b) {
        .string_upper => .{ .string = try upperLower(it, args, true) },
        .string_lower => .{ .string = try upperLower(it, args, false) },
        .string_trim => blk: {
            const s = try wantStr(it, args, 0, "STRING.TRIM");
            break :blk Value{ .string = std.mem.trim(u8, s, " \t\r\n") };
        },
        .string_left => blk: {
            const s = try wantStr(it, args, 0, "STRING.LEFT");
            const n = try wantInt(it, args, 1, "STRING.LEFT");
            const count: usize = @intCast(@max(0, @min(n, @as(i64, @intCast(s.len)))));
            break :blk Value{ .string = s[0..count] };
        },
        .string_right => blk: {
            const s = try wantStr(it, args, 0, "STRING.RIGHT");
            const n = try wantInt(it, args, 1, "STRING.RIGHT");
            const len: usize = s.len;
            const count: usize = @intCast(@max(0, @min(n, @as(i64, @intCast(len)))));
            break :blk Value{ .string = s[len - count ..] };
        },
        .string_mid => blk: {
            const s = try wantStr(it, args, 0, "STRING.MID");
            const start = try wantInt(it, args, 1, "STRING.MID");
            const count = try wantInt(it, args, 2, "STRING.MID");
            if (start < 1 or count < 0) break :blk Value{ .string = "" };
            const from: usize = @intCast(start - 1);
            if (from >= s.len) break :blk Value{ .string = "" };
            const to: usize = @intCast(@min(s.len, from + @as(usize, @intCast(count))));
            break :blk Value{ .string = s[from..to] };
        },
        .string_length => blk: {
            const s = try wantStr(it, args, 0, "STRING.LENGTH");
            break :blk Value{ .integer = @intCast(s.len) };
        },
        .string_find => blk: {
            const s = try wantStr(it, args, 0, "STRING.FIND");
            const needle = try wantStr(it, args, 1, "STRING.FIND");
            const idx = std.mem.indexOf(u8, s, needle);
            break :blk Value{ .integer = if (idx) |i| @intCast(i) else -1 };
        },
        .string_replace => blk: {
            const s = try wantStr(it, args, 0, "STRING.REPLACE");
            const old = try wantStr(it, args, 1, "STRING.REPLACE");
            const new = try wantStr(it, args, 2, "STRING.REPLACE");
            break :blk Value{ .string = try replaceAll(it.alloc, s, old, new) };
        },
        .string_split => blk: {
            const s = try wantStr(it, args, 0, "STRING.SPLIT");
            const delim = try wantStr(it, args, 1, "STRING.SPLIT");
            const l = try ListVal.create(it.alloc);
            if (delim.len == 0) {
                try l.items.append(.{ .string = s });
                break :blk Value{ .list = l };
            }
            var iter = std.mem.splitSequence(u8, s, delim);
            while (iter.next()) |part| try l.items.append(.{ .string = part });
            break :blk Value{ .list = l };
        },
        .string_join => blk: {
            const l = try wantList(it, args, 0, "STRING.JOIN");
            const delim = try wantStr(it, args, 1, "STRING.JOIN");
            var out = std.ArrayList(u8).init(it.alloc);
            for (l.items.items, 0..) |item, i| {
                if (i > 0) try out.appendSlice(delim);
                try out.appendSlice(try it.formatValue(item));
            }
            break :blk Value{ .string = out.items };
        },
        .string_repeat => blk: {
            const s = try wantStr(it, args, 0, "STRING.REPEAT");
            const n = try wantInt(it, args, 1, "STRING.REPEAT");
            if (n <= 0) break :blk Value{ .string = "" };
            var out = std.ArrayList(u8).init(it.alloc);
            var i: i64 = 0;
            while (i < n) : (i += 1) try out.appendSlice(s);
            break :blk Value{ .string = out.items };
        },
        .string_reverse => blk: {
            const s = try wantStr(it, args, 0, "STRING.REVERSE");
            const out = try it.alloc.dupe(u8, s);
            std.mem.reverse(u8, out);
            break :blk Value{ .string = out };
        },
        .string_tostring => blk: {
            const v = try wantArg(it, args, 0, "STRING.TOSTRING");
            break :blk Value{ .string = try it.formatValue(v) };
        },
        .math_abs => blk: {
            const v = try wantArg(it, args, 0, "MATH.ABS");
            break :blk switch (v) {
                .integer => |i| blk2: {
                    if (i == std.math.minInt(i64))
                        break :blk2 it.throwErr("integer overflow", 0);
                    break :blk2 Value{ .integer = if (i < 0) -i else i };
                },
                .float => |f| Value{ .float = @abs(f) },
                else => it.throwErr("MATH.ABS requires a number", 0),
            };
        },
        .math_sqrt => floatFn(it, args, "MATH.SQRT", std.math.sqrt),
        .math_sin => floatFn(it, args, "MATH.SIN", std.math.sin),
        .math_cos => floatFn(it, args, "MATH.COS", std.math.cos),
        .math_tan => floatFn(it, args, "MATH.TAN", std.math.tan),
        .math_pow => blk: {
            const pa = try wantNum(it, args, 0, "MATH.POW");
            const pb = try wantNum(it, args, 1, "MATH.POW");
            break :blk Value{ .float = std.math.pow(f64, pa, pb) };
        },
        .math_floor => blk: {
            const v = try wantArg(it, args, 0, "MATH.FLOOR");
            break :blk switch (v) {
                .integer => v,
                .float => |f| blk2: {
                    const i = value.Value.safeIntFromFloat(@floor(f)) orelse
                        break :blk2 it.throwErr("value out of range for INTEGER", 0);
                    break :blk2 Value{ .integer = i };
                },
                else => it.throwErr("MATH.FLOOR requires a number", 0),
            };
        },
        .math_ceil => blk: {
            const v = try wantArg(it, args, 0, "MATH.CEIL");
            break :blk switch (v) {
                .integer => v,
                .float => |f| blk2: {
                    const i = value.Value.safeIntFromFloat(@ceil(f)) orelse
                        break :blk2 it.throwErr("value out of range for INTEGER", 0);
                    break :blk2 Value{ .integer = i };
                },
                else => it.throwErr("MATH.CEIL requires a number", 0),
            };
        },
        .math_round => blk: {
            const v = try wantArg(it, args, 0, "MATH.ROUND");
            break :blk switch (v) {
                .integer => v,
                .float => |f| Value{ .float = @round(f) },
                else => it.throwErr("MATH.ROUND requires a number", 0),
            };
        },
        .math_min => minMax(it, args, true),
        .math_max => minMax(it, args, false),
        .rand_int => blk: {
            const ra = try wantInt(it, args, 0, "RAND.INT");
            const rb = try wantInt(it, args, 1, "RAND.INT");
            if (rb < ra) break :blk Value{ .integer = ra };
            break :blk Value{ .integer = it.prng.random().intRangeAtMost(i64, ra, rb) };
        },
        .rand_float => Value{ .float = it.prng.random().float(f64) },
        .rand_seed => blk: {
            const n = try wantInt(it, args, 0, "RAND.SEED");
            it.prng = Rand.DefaultPrng.init(@bitCast(n));
            break :blk Value.nul;
        },
        .date_today => Value{ .date = todayUtc() },
        .date_year, .date_month, .date_day => blk: {
            const v = try wantArg(it, args, 0, "DATE");
            if (v != .date) break :blk it.throwErr("expected a DATE value", 0);
            const r: i64 = switch (b) {
                .date_year => v.date.year,
                .date_month => v.date.month,
                else => v.date.day,
            };
            break :blk Value{ .integer = r };
        },
        .date_format => blk: {
            const v = try wantArg(it, args, 0, "DATE.FORMAT");
            if (v != .date) break :blk it.throwErr("expected a DATE value", 0);
            const fmt = try wantStr(it, args, 1, "DATE.FORMAT");
            break :blk Value{ .string = try formatDate(it.alloc, v.date, fmt) };
        },
        .time_now => blk: {
            const secs = std.time.timestamp();
            const sod: u64 = @intCast(@mod(secs, 86400));
            break :blk Value{ .time = .{
                .hour = @intCast(sod / 3600),
                .minute = @intCast((sod % 3600) / 60),
                .second = @intCast(sod % 60),
            } };
        },
        .time_hour, .time_minute, .time_second => blk: {
            const v = try wantArg(it, args, 0, "TIME");
            if (v != .time) break :blk it.throwErr("expected a TIME value", 0);
            const r: i64 = switch (b) {
                .time_hour => v.time.hour,
                .time_minute => v.time.minute,
                else => v.time.second,
            };
            break :blk Value{ .integer = r };
        },
        .time_format => blk: {
            const v = try wantArg(it, args, 0, "TIME.FORMAT");
            if (v != .time) break :blk it.throwErr("expected a TIME value", 0);
            const fmt = try wantStr(it, args, 1, "TIME.FORMAT");
            break :blk Value{ .string = try formatTime(it.alloc, v.time, fmt) };
        },
        .timer_now => blk: {
            const elapsed_ns = std.time.nanoTimestamp() - it.start_ns;
            const secs: f64 = @as(f64, @floatFromInt(elapsed_ns)) / 1_000_000_000.0;
            break :blk Value{ .float = secs };
        },
        .env_exists => blk: {
            const k = try wantStr(it, args, 0, "ENV.EXISTS");
            const v = try it.envGet(k);
            break :blk Value{ .boolean = v != .nul };
        },
        .env_delete => blk: {
            const k = try wantStr(it, args, 0, "ENV.DELETE");
            _ = try it.envUnset(k);
            break :blk Value.nul;
        },
        .env_all => blk: {
            const d = try DictVal.create(it.alloc);
            var env = try std.process.getEnvMap(it.alloc);
            var iter = env.iterator();
            while (iter.next()) |entry| {
                try d.map.put(entry.key_ptr.*, .{ .string = entry.value_ptr.* });
            }
            break :blk Value{ .dict = d };
        },
        .file_read => blk: {
            const path = try wantStr(it, args, 0, "FILE.READ");
            const data = std.fs.cwd().readFileAlloc(it.alloc, path, 256 * 1024 * 1024) catch
                break :blk it.throwErr(try std.fmt.allocPrint(it.alloc, "cannot read file '{s}'", .{path}), 0);
            break :blk Value{ .string = data };
        },
        .file_write => blk: {
            const path = try wantStr(it, args, 0, "FILE.WRITE");
            const data = try it.formatValue(try wantArg(it, args, 1, "FILE.WRITE"));
            writeTextFile(path, data) catch
                break :blk it.throwErr(try std.fmt.allocPrint(it.alloc, "cannot write file '{s}'", .{path}), 0);
            break :blk Value.nul;
        },
        .file_append => blk: {
            const path = try wantStr(it, args, 0, "FILE.APPEND");
            const data = try it.formatValue(try wantArg(it, args, 1, "FILE.APPEND"));
            const f = std.fs.cwd().openFile(path, .{ .mode = .write_only }) catch
                break :blk it.throwErr(try std.fmt.allocPrint(it.alloc, "cannot open file '{s}' for appending", .{path}), 0);
            defer f.close();
            f.seekFromEnd(0) catch {};
            f.writeAll(data) catch
                break :blk it.throwErr(try std.fmt.allocPrint(it.alloc, "cannot write to file '{s}'", .{path}), 0);
            break :blk Value.nul;
        },
        .file_exists => blk: {
            const path = try wantStr(it, args, 0, "FILE.EXISTS");
            const found = doesPathExist(path);
            break :blk Value{ .boolean = found };
        },
        .file_delete => blk: {
            const path = try wantStr(it, args, 0, "FILE.DELETE");
            std.fs.cwd().deleteFile(path) catch |e| switch (e) {
                error.FileNotFound => break :blk Value.nul,
                else => break :blk it.throwErr(try std.fmt.allocPrint(it.alloc, "cannot delete file '{s}'", .{path}), 0),
            };
            break :blk Value.nul;
        },
        .file_copy => blk: {
            const src = try wantStr(it, args, 0, "FILE.COPY");
            const dst = try wantStr(it, args, 1, "FILE.COPY");
            std.fs.cwd().copyFile(src, std.fs.cwd(), dst, .{}) catch
                break :blk it.throwErr(try std.fmt.allocPrint(it.alloc, "cannot copy '{s}' to '{s}'", .{ src, dst }), 0);
            break :blk Value.nul;
        },
        .file_move => blk: {
            const src = try wantStr(it, args, 0, "FILE.MOVE");
            const dst = try wantStr(it, args, 1, "FILE.MOVE");
            std.fs.cwd().rename(src, dst) catch
                break :blk it.throwErr(try std.fmt.allocPrint(it.alloc, "cannot move '{s}' to '{s}'", .{ src, dst }), 0);
            break :blk Value.nul;
        },
        .file_size => blk: {
            const path = try wantStr(it, args, 0, "FILE.SIZE");
            const st = std.fs.cwd().statFile(path) catch
                break :blk it.throwErr(try std.fmt.allocPrint(it.alloc, "cannot stat file '{s}'", .{path}), 0);
            break :blk Value{ .integer = @intCast(st.size) };
        },
        .file_mkdir => blk: {
            const path = try wantStr(it, args, 0, "FILE.MKDIR");
            std.fs.cwd().makePath(path) catch
                break :blk it.throwErr(try std.fmt.allocPrint(it.alloc, "cannot create directory '{s}'", .{path}), 0);
            break :blk Value.nul;
        },
        .file_list => blk: {
            const path = try wantStr(it, args, 0, "FILE.LIST");
            var dir = std.fs.cwd().openDir(path, .{ .iterate = true }) catch
                break :blk it.throwErr(try std.fmt.allocPrint(it.alloc, "cannot open directory '{s}'", .{path}), 0);
            defer dir.close();
            const l = try ListVal.create(it.alloc);
            var iter = dir.iterate();
            while (iter.next() catch null) |entry| {
                try l.items.append(.{ .string = try it.alloc.dupe(u8, entry.name) });
            }
            break :blk Value{ .list = l };
        },
        .json_parse => blk: {
            const s = try wantStr(it, args, 0, "JSON.PARSE");
            var jerr: []const u8 = "";
            const v = json.parse(it.alloc, s, &jerr) catch
                break :blk it.throwErr(try std.fmt.allocPrint(it.alloc, "invalid JSON: {s}", .{jerr}), 0);
            break :blk v;
        },
        .json_stringify => blk: {
            const v = try wantArg(it, args, 0, "JSON.STRINGIFY");
            break :blk Value{ .string = try json.stringify(it.alloc, v) };
        },
        .json_validate => blk: {
            const s = try wantStr(it, args, 0, "JSON.VALIDATE");
            break :blk Value{ .boolean = json.validate(it.alloc, s) };
        },
        .json_read => blk: {
            const path = try wantStr(it, args, 0, "JSON.READ");
            const data = std.fs.cwd().readFileAlloc(it.alloc, path, 256 * 1024 * 1024) catch
                break :blk it.throwErr(try std.fmt.allocPrint(it.alloc, "cannot read file '{s}'", .{path}), 0);
            var jerr: []const u8 = "";
            const v = json.parse(it.alloc, data, &jerr) catch
                break :blk it.throwErr(try std.fmt.allocPrint(it.alloc, "invalid JSON in '{s}': {s}", .{ path, jerr }), 0);
            break :blk v;
        },
        .json_write => blk: {
            const path = try wantStr(it, args, 0, "JSON.WRITE");
            const v = try wantArg(it, args, 1, "JSON.WRITE");
            const data = try json.stringify(it.alloc, v);
            writeTextFile(path, data) catch
                break :blk it.throwErr(try std.fmt.allocPrint(it.alloc, "cannot write file '{s}'", .{path}), 0);
            break :blk Value.nul;
        },
        .csv_read => blk: {
            const path = try wantStr(it, args, 0, "CSV.READ");
            const data = std.fs.cwd().readFileAlloc(it.alloc, path, 256 * 1024 * 1024) catch
                break :blk it.throwErr(try std.fmt.allocPrint(it.alloc, "cannot read file '{s}'", .{path}), 0);
            break :blk try parseCsvText(it, data);
        },
        .csv_write => blk: {
            const path = try wantStr(it, args, 0, "CSV.WRITE");
            const rows = try wantList(it, args, 1, "CSV.WRITE");
            const data = try csvStringify(it, rows);
            writeTextFile(path, data) catch
                break :blk it.throwErr(try std.fmt.allocPrint(it.alloc, "cannot write file '{s}'", .{path}), 0);
            break :blk Value.nul;
        },
        .shell_output => blk: {
            const cmd = try wantStr(it, args, 0, "SHELL.OUTPUT");
            break :blk try runShell(it, cmd, true);
        },
        .shell_run => blk: {
            const cmd = try wantStr(it, args, 0, "SHELL.RUN");
            break :blk try runShell(it, cmd, false);
        },
        .url_get, .url_post, .url_put, .url_delete => blk: {
            const method = switch (b) {
                .url_get => "GET",
                .url_post => "POST",
                .url_put => "PUT",
                else => "DELETE",
            };
            const url = try wantStr(it, args, 0, "URL");
            var payload: ?[]const u8 = null;
            if (args.len > 1) {
                const pv = args[1];
                payload = if (pv == .string) pv.string else try json.stringify(it.alloc, pv);
            }
            const resp = http.request(it.alloc, method, url, payload) catch |e| {
                const detail: []const u8 = switch (e) {
                    error.BadUrl => "invalid URL",
                    error.BadMethod => "invalid HTTP method",
                    error.UnknownHostName => "unknown host",
                    else => @errorName(e),
                };
                break :blk it.throwErr(try std.fmt.allocPrint(it.alloc, "request failed: {s}", .{detail}), 0);
            };
            break :blk try http.responseToValue(it.alloc, resp);
        },
        .url_encode => blk: {
            const text = try wantStr(it, args, 0, "URL.ENCODE");
            break :blk Value{ .string = try http.percentEncode(it.alloc, text) };
        },
        .url_decode => blk: {
            const text = try wantStr(it, args, 0, "URL.DECODE");
            break :blk Value{ .string = try http.percentDecode(it.alloc, text) };
        },
        .url_parse => blk: {
            const url = try wantStr(it, args, 0, "URL.PARSE");
            const parts = http.parseUrl(url) catch
                break :blk it.throwErr(try std.fmt.allocPrint(it.alloc, "invalid URL '{s}'", .{url}), 0);
            const d = try DictVal.create(it.alloc);
            try d.map.put("scheme", .{ .string = parts.scheme });
            try d.map.put("host", .{ .string = parts.host });
            try d.map.put("port", .{ .integer = parts.port });
            try d.map.put("path", .{ .string = parts.path });
            try d.map.put("query", .{ .string = parts.query });
            break :blk Value{ .dict = d };
        },
        .url_download => blk: {
            const url = try wantStr(it, args, 0, "URL.DOWNLOAD");
            const path = try wantStr(it, args, 1, "URL.DOWNLOAD");
            const resp = http.request(it.alloc, "GET", url, null) catch |e|
                break :blk it.throwErr(try std.fmt.allocPrint(it.alloc, "download failed: {s}", .{@errorName(e)}), 0);
            writeTextFile(path, resp.body) catch
                break :blk it.throwErr(try std.fmt.allocPrint(it.alloc, "cannot write file '{s}'", .{path}), 0);
            break :blk Value{ .integer = @intCast(resp.body.len) };
        },
        .dir_cwd => blk: {
            const cwd = std.process.getCwdAlloc(it.alloc) catch
                break :blk it.throwErr("cannot determine current directory", 0);
            break :blk Value{ .string = cwd };
        },
        .dir_change => blk: {
            const path = try wantStr(it, args, 0, "DIR.CHANGE");
            std.process.changeCurDir(path) catch
                break :blk it.throwErr(try std.fmt.allocPrint(it.alloc, "cannot change directory to '{s}'", .{path}), 0);
            break :blk Value.nul;
        },
        .dir_create => blk: {
            const path = try wantStr(it, args, 0, "DIR.CREATE");
            std.fs.cwd().makePath(path) catch
                break :blk it.throwErr(try std.fmt.allocPrint(it.alloc, "cannot create directory '{s}'", .{path}), 0);
            break :blk Value.nul;
        },
        .dir_delete => blk: {
            const path = try wantStr(it, args, 0, "DIR.DELETE");
            std.fs.cwd().deleteDir(path) catch |e| switch (e) {
                error.FileNotFound => break :blk Value.nul,
                else => break :blk it.throwErr(try std.fmt.allocPrint(it.alloc, "cannot delete directory '{s}' (must be empty)", .{path}), 0),
            };
            break :blk Value.nul;
        },
        .dir_exists => blk: {
            const path = try wantStr(it, args, 0, "DIR.EXISTS");
            var dir = std.fs.cwd().openDir(path, .{}) catch break :blk Value{ .boolean = false };
            dir.close();
            break :blk Value{ .boolean = true };
        },
        .dir_list => blk: {
            const path = try wantStr(it, args, 0, "DIR.LIST");
            var dir = std.fs.cwd().openDir(path, .{ .iterate = true }) catch
                break :blk it.throwErr(try std.fmt.allocPrint(it.alloc, "cannot open directory '{s}'", .{path}), 0);
            defer dir.close();
            const l = try ListVal.create(it.alloc);
            var iter = dir.iterate();
            while (iter.next() catch null) |entry| {
                try l.items.append(.{ .string = try it.alloc.dupe(u8, entry.name) });
            }
            std.mem.sort(Value, l.items.items, {}, valueLessThan);
            break :blk Value{ .list = l };
        },
        .dir_home => blk: {
            const home = std.process.getEnvVarOwned(it.alloc, "HOME") catch
                std.process.getEnvVarOwned(it.alloc, "USERPROFILE") catch
                break :blk it.throwErr("cannot determine the home directory", 0);
            break :blk Value{ .string = home };
        },
        .dir_temp => blk: {
            const tmp = std.process.getEnvVarOwned(it.alloc, "TMPDIR") catch
                std.process.getEnvVarOwned(it.alloc, "TEMP") catch
                std.process.getEnvVarOwned(it.alloc, "TMP") catch
                (if (builtin.os.tag == .windows) "C:\\Windows\\Temp" else "/tmp");
            break :blk Value{ .string = tmp };
        },
        .database_open => blk: {
            const path = try wantStr(it, args, 0, "DATABASE.OPEN");
            const handle = database.open(it.alloc, path) catch
                break :blk it.throwErr(try std.fmt.allocPrint(it.alloc, "cannot open database '{s}'", .{path}), 0);
            break :blk Value{ .db = handle };
        },
        .file_open => blk: {
            const path = try wantStr(it, args, 0, "FILE.OPEN");
            var mode: []const u8 = "read";
            if (args.len > 1) mode = try wantStr(it, args, 1, "FILE.OPEN");
            var handle: *value.FileHandle = undefined;
            if (std.ascii.eqlIgnoreCase(mode, "read")) {
                const f = std.fs.cwd().openFile(path, .{}) catch
                    break :blk it.throwErr(try std.fmt.allocPrint(it.alloc, "cannot open '{s}' for reading", .{path}), 0);
                handle = try it.alloc.create(value.FileHandle);
                handle.* = .{ .file = f, .read_mode = true };
            } else if (std.ascii.eqlIgnoreCase(mode, "append")) {
                const f = std.fs.cwd().openFile(path, .{ .mode = .write_only }) catch
                    break :blk it.throwErr(try std.fmt.allocPrint(it.alloc, "cannot open '{s}' for appending", .{path}), 0);
                f.seekFromEnd(0) catch {};
                handle = try it.alloc.create(value.FileHandle);
                handle.* = .{ .file = f, .read_mode = false };
            } else if (std.ascii.eqlIgnoreCase(mode, "write")) {
                const f = std.fs.cwd().createFile(path, .{}) catch
                    break :blk it.throwErr(try std.fmt.allocPrint(it.alloc, "cannot open '{s}' for writing", .{path}), 0);
                handle = try it.alloc.create(value.FileHandle);
                handle.* = .{ .file = f, .read_mode = false };
            } else {
                break :blk it.throwErr(try std.fmt.allocPrint(it.alloc, "unknown FILE.OPEN mode '{s}' (read, write, append)", .{mode}), 0);
            }
            break :blk Value{ .file = handle };
        },
    };
}

// ---------- helpers ----------

fn wantArg(it: *Interp, args: []Value, i: usize, who: []const u8) !Value {
    if (i >= args.len) {
        return it.throwErr(try std.fmt.allocPrint(it.alloc, "{s} is missing argument {d}", .{ who, i + 1 }), 0);
    }
    return args[i];
}

fn wantStr(it: *Interp, args: []Value, i: usize, who: []const u8) ![]const u8 {
    const v = try wantArg(it, args, i, who);
    return switch (v) {
        .string => |s| s,
        else => it.formatValue(v),
    };
}

fn wantInt(it: *Interp, args: []Value, i: usize, who: []const u8) !i64 {
    const v = try wantArg(it, args, i, who);
    return switch (v) {
        .integer => |n| n,
        .float => |f| value.Value.safeIntFromFloat(@trunc(f)) orelse
            it.throwErr(try std.fmt.allocPrint(it.alloc, "{s} argument {d} is out of range for an integer", .{ who, i + 1 }), 0),
        else => it.throwErr(try std.fmt.allocPrint(it.alloc, "{s} expects an integer for argument {d}", .{ who, i + 1 }), 0),
    };
}

fn wantNum(it: *Interp, args: []Value, i: usize, who: []const u8) !f64 {
    const v = try wantArg(it, args, i, who);
    if (!v.isNumber()) {
        return it.throwErr(try std.fmt.allocPrint(it.alloc, "{s} expects a number for argument {d}", .{ who, i + 1 }), 0);
    }
    return v.asFloat();
}

fn wantList(it: *Interp, args: []Value, i: usize, who: []const u8) !*ListVal {
    const v = try wantArg(it, args, i, who);
    return switch (v) {
        .list => |l| l,
        else => it.throwErr(try std.fmt.allocPrint(it.alloc, "{s} expects a LIST for argument {d}", .{ who, i + 1 }), 0),
    };
}

fn floatFn(it: *Interp, args: []Value, who: []const u8, comptime f: anytype) !Value {
    const x = try wantNum(it, args, 0, who);
    return Value{ .float = f(x) };
}

fn minMax(it: *Interp, args: []Value, is_min: bool) !Value {
    if (args.len < 2) return it.throwErr("MATH.MIN/MAX take two arguments", 0);
    if (!args[0].isNumber() or !args[1].isNumber()) return it.throwErr("MATH.MIN/MAX require numbers", 0);
    const a = args[0].asFloat();
    const b = args[1].asFloat();
    const result = if (is_min) @min(a, b) else @max(a, b);
    if (args[0] == .integer and args[1] == .integer) {
        const i = value.Value.safeIntFromFloat(result) orelse return Value{ .float = result };
        return Value{ .integer = i };
    }
    return Value{ .float = result };
}

fn valueLessThan(_: void, a: Value, b: Value) bool {
    if (a == .string and b == .string) return std.mem.order(u8, a.string, b.string) == .lt;
    if (a.isNumber() and b.isNumber()) return a.asFloat() < b.asFloat();
    return false;
}

fn upperLower(it: *Interp, args: []Value, to_upper: bool) ![]const u8 {
    const s = try wantStr(it, args, 0, "STRING");
    const out = try it.alloc.dupe(u8, s);
    for (out) |*c| {
        c.* = if (to_upper) std.ascii.toUpper(c.*) else std.ascii.toLower(c.*);
    }
    return out;
}

fn replaceAll(alloc: std.mem.Allocator, s: []const u8, old: []const u8, new: []const u8) ![]const u8 {
    if (old.len == 0) return s;
    var out = std.ArrayList(u8).init(alloc);
    var i: usize = 0;
    while (i < s.len) {
        if (i + old.len <= s.len and std.mem.eql(u8, s[i .. i + old.len], old)) {
            try out.appendSlice(new);
            i += old.len;
        } else {
            try out.append(s[i]);
            i += 1;
        }
    }
    return out.items;
}

fn writeTextFile(path: []const u8, data: []const u8) !void {
    const f = try std.fs.cwd().createFile(path, .{});
    defer f.close();
    try f.writeAll(data);
}

fn doesPathExist(path: []const u8) bool {
    if (std.fs.cwd().statFile(path)) |_| {
        return true;
    } else |_| {}
    var dir = std.fs.cwd().openDir(path, .{}) catch return false;
    dir.close();
    return true;
}

fn todayUtc() value.DateVal {
    const secs = std.time.timestamp();
    const days = @divFloor(secs, 86400);
    return civilFromDays(days);
}

fn civilFromDays(z_in: i64) value.DateVal {
    var z = z_in + 719468;
    const era = @divFloor(z, 146097);
    const doe: i64 = z - era * 146097;
    const yoe = @divFloor(doe - @divFloor(doe, 1460) + @divFloor(doe, 36524) - @divFloor(doe, 146096), 365);
    var y = yoe + era * 400;
    const doy = doe - (365 * yoe + @divFloor(yoe, 4) - @divFloor(yoe, 100));
    const mp = @divFloor(5 * doy + 2, 153);
    const d = doy - @divFloor(153 * mp + 2, 5) + 1;
    const m = if (mp < 10) mp + 3 else mp - 9;
    if (m <= 2) y += 1;
    z = 0;
    return .{ .year = @intCast(y), .month = @intCast(m), .day = @intCast(d) };
}

fn formatDate(alloc: std.mem.Allocator, d: value.DateVal, fmt: []const u8) ![]const u8 {
    var out = std.ArrayList(u8).init(alloc);
    var i: usize = 0;
    while (i < fmt.len) {
        if (i + 4 <= fmt.len and std.mem.eql(u8, fmt[i .. i + 4], "YYYY")) {
            try out.writer().print("{d:0>4}", .{@as(u32, @intCast(d.year))});
            i += 4;
        } else if (i + 2 <= fmt.len and std.mem.eql(u8, fmt[i .. i + 2], "MM")) {
            try out.writer().print("{d:0>2}", .{d.month});
            i += 2;
        } else if (i + 2 <= fmt.len and std.mem.eql(u8, fmt[i .. i + 2], "DD")) {
            try out.writer().print("{d:0>2}", .{d.day});
            i += 2;
        } else {
            try out.append(fmt[i]);
            i += 1;
        }
    }
    return out.items;
}

fn formatTime(alloc: std.mem.Allocator, t: value.TimeVal, fmt: []const u8) ![]const u8 {
    var out = std.ArrayList(u8).init(alloc);
    var i: usize = 0;
    while (i < fmt.len) {
        if (i + 2 <= fmt.len and std.mem.eql(u8, fmt[i .. i + 2], "HH")) {
            try out.writer().print("{d:0>2}", .{t.hour});
            i += 2;
        } else if (i + 2 <= fmt.len and std.mem.eql(u8, fmt[i .. i + 2], "MM")) {
            try out.writer().print("{d:0>2}", .{t.minute});
            i += 2;
        } else if (i + 2 <= fmt.len and std.mem.eql(u8, fmt[i .. i + 2], "SS")) {
            try out.writer().print("{d:0>2}", .{t.second});
            i += 2;
        } else {
            try out.append(fmt[i]);
            i += 1;
        }
    }
    return out.items;
}

pub fn parseCsvText(it: *Interp, text: []const u8) !Value {
    const rows = try ListVal.create(it.alloc);
    var field = std.ArrayList(u8).init(it.alloc);
    var row = std.ArrayList([]const u8).init(it.alloc);
    var in_quotes = false;
    var i: usize = 0;
    const pushField = struct {
        fn go(r: *std.ArrayList([]const u8), fld: *std.ArrayList(u8)) !void {
            try r.append(fld.items);
            fld.clearRetainingCapacity();
        }
    }.go;
    const pushRow = struct {
        fn go(rows_l: *ListVal, r: *std.ArrayList([]const u8)) !void {
            const l = try ListVal.create(rows_l.items.allocator);
            for (r.items) |fld| try l.items.append(.{ .string = fld });
            try rows_l.items.append(.{ .list = l });
            r.clearRetainingCapacity();
        }
    }.go;
    while (i < text.len) {
        const c = text[i];
        if (in_quotes) {
            if (c == '"') {
                if (i + 1 < text.len and text[i + 1] == '"') {
                    try field.append('"');
                    i += 2;
                    continue;
                }
                in_quotes = false;
                i += 1;
                continue;
            }
            try field.append(c);
            i += 1;
            continue;
        }
        switch (c) {
            '"' => {
                in_quotes = true;
                i += 1;
            },
            ',' => {
                try pushField(&row, &field);
                i += 1;
            },
            '\r' => i += 1,
            '\n' => {
                try pushField(&row, &field);
                try pushRow(rows, &row);
                i += 1;
            },
            else => {
                try field.append(c);
                i += 1;
            },
        }
    }
    if (field.items.len > 0 or row.items.len > 0) {
        try pushField(&row, &field);
        try pushRow(rows, &row);
    }
    return Value{ .list = rows };
}

fn csvStringify(it: *Interp, rows: *ListVal) ![]const u8 {
    var out = std.ArrayList(u8).init(it.alloc);
    for (rows.items.items) |row_v| {
        const row: *ListVal = switch (row_v) {
            .list => |l| l,
            else => continue,
        };
        for (row.items.items, 0..) |cell, ci| {
            if (ci > 0) try out.append(',');
            const text = try it.formatValue(cell);
            var needs_quotes = std.mem.indexOfAny(u8, text, ",\"\n\r") != null;
            if (!needs_quotes and text.len > 0 and (text[0] == ' ' or text[text.len - 1] == ' ')) needs_quotes = true;
            if (needs_quotes) {
                try out.append('"');
                for (text) |c| {
                    if (c == '"') try out.append('"');
                    try out.append(c);
                }
                try out.append('"');
            } else {
                try out.appendSlice(text);
            }
        }
        try out.append('\n');
    }
    return out.items;
}

fn splitCommand(alloc: std.mem.Allocator, cmd: []const u8) ![][]const u8 {
    var parts = std.ArrayList([]const u8).init(alloc);
    var iter = std.mem.tokenizeAny(u8, cmd, " \t");
    while (iter.next()) |p| try parts.append(p);
    if (parts.items.len == 0) return error.EmptyCommand;
    return parts.items;
}

fn runShell(it: *Interp, cmd: []const u8, capture: bool) !Value {
    const argv = splitCommand(it.alloc, cmd) catch
        return it.throwErr("SHELL requires a command", 0);
    const result = std.process.Child.run(.{
        .allocator = it.alloc,
        .argv = argv,
        .max_output_bytes = 64 * 1024 * 1024,
    }) catch return it.throwErr(try std.fmt.allocPrint(it.alloc, "cannot run command '{s}'", .{cmd}), 0);
    if (capture) {
        return Value{ .string = result.stdout };
    }
    const code: i64 = switch (result.term) {
        .Exited => |c| @intCast(c),
        else => -1,
    };
    return Value{ .integer = code };
}

pub fn shellExec(it: *Interp, cmd: []const u8) !i64 {
    const v = try runShell(it, cmd, false);
    return v.integer;
}
