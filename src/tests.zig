const std = @import("std");
const lexer_mod = @import("lexer.zig");
const parser_mod = @import("parser.zig");
const interp_mod = @import("interp.zig");

fn runSource(alloc: std.mem.Allocator, src: []const u8, out: *std.ArrayList(u8)) !void {
    var lex = lexer_mod.Lexer.init(alloc, src);
    const tokens = try lex.tokenize();
    var p = parser_mod.Parser.init(alloc, tokens);
    const program = try p.parseProgram();
    var it = try interp_mod.Interp.init(alloc);
    it.out_buf = out;
    try it.run(program);
}

fn expectOutput(src: []const u8, expected: []const u8) !void {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    var out = std.ArrayList(u8).init(arena_state.allocator());
    try runSource(arena_state.allocator(), src, &out);
    try std.testing.expectEqualStrings(expected, out.items);
}

fn expectError(src: []const u8) !void {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    var out = std.ArrayList(u8).init(arena_state.allocator());
    const result = runSource(arena_state.allocator(), src, &out);
    try std.testing.expectError(error.QBZ, result);
}

test "arithmetic and precedence" {
    try expectOutput("PRINT 2 + 3 * 4\n", "14\n");
    try expectOutput("PRINT (2 + 3) * 4\n", "20\n");
    try expectOutput("PRINT 2 ^ 10\n", "1024\n");
    try expectOutput("PRINT 7 MOD 3\n", "1\n");
    try expectOutput("PRINT 10 / 4\n", "2.5\n");
    try expectOutput("PRINT 10 / 5\n", "2\n");
}

test "string interpolation and concatenation" {
    try expectOutput(
        \\DIM name AS STRING = "QBZ"
        \\PRINT "Hi ${name}#${1 + 1}"
        \\PRINT "a" + "b" + 3
        \\
    , "Hi QBZ#2\nab3\n");
}

test "if elseif else" {
    try expectOutput(
        \\DIM x = 15
        \\IF x > 20 THEN
        \\    PRINT "big"
        \\ELSEIF x > 10 THEN
        \\    PRINT "medium"
        \\ELSE
        \\    PRINT "small"
        \\END IF
        \\
    , "medium\n");
}

test "select case with ranges" {
    try expectOutput(
        \\SELECT CASE 42
        \\    CASE 1 TO 10
        \\        PRINT "low"
        \\    CASE 41, 42, 43
        \\        PRINT "exact"
        \\    CASE ELSE
        \\        PRINT "other"
        \\END SELECT
        \\
    , "exact\n");
}

test "loops and exit" {
    try expectOutput(
        \\FOR i = 1 TO 10
        \\    IF i = 4 THEN
        \\        EXIT FOR
        \\    END IF
        \\    PRINT i
        \\NEXT i
        \\DIM n = 0
        \\DO WHILE TRUE
        \\    n = n + 1
        \\    IF n >= 3 THEN
        \\        EXIT DO
        \\    END IF
        \\LOOP
        \\PRINT "n=${n}"
        \\
    , "1\n2\n3\nn=3\n");
}

test "functions with default and named arguments" {
    try expectOutput(
        \\SUB Show(a AS INTEGER, b AS INTEGER = 2, c AS INTEGER = 3)
        \\    PRINT "${a} ${b} ${c}"
        \\END SUB
        \\Show(1)
        \\Show(1, c: 9)
        \\Show(a: 4, b: 5, c: 6)
        \\FUNCTION Sq(x AS INTEGER) AS INTEGER
        \\    RETURN x * x
        \\END FUNCTION
        \\PRINT Sq(7)
        \\
    , "1 2 3\n1 2 9\n4 5 6\n49\n");
}

test "classes and instances" {
    try expectOutput(
        \\CLASS Counter
        \\    DIM count AS INTEGER = 0
        \\    SUB Bump()
        \\        count = count + 1
        \\    END SUB
        \\    FUNCTION Value() AS INTEGER
        \\        RETURN count
        \\    END FUNCTION
        \\END CLASS
        \\DIM c = NEW Counter()
        \\c.Bump()
        \\c.Bump()
        \\PRINT c.Value()
        \\
    , "2\n");
}

test "lists and dicts" {
    try expectOutput(
        \\DIM l AS LIST = [3, 1, 2]
        \\l.SORT()
        \\PRINT l[0]
        \\l.INSERT(0, 99)
        \\PRINT l.LENGTH
        \\l.REMOVE(1)
        \\PRINT l
        \\DIM d AS DICT
        \\d.ADD("k", "v")
        \\PRINT d.k
        \\PRINT d.CONTAINS("k")
        \\PRINT d.LENGTH
        \\
    , "1\n4\n[99, 2, 3]\nv\nTRUE\n1\n");
}

test "parse keyword" {
    try expectOutput(
        \\PRINT PARSE("25" AS INTEGER) + 1
        \\PRINT PARSE("1.5" AS FLOAT) + 1
        \\PRINT PARSE("TRUE" AS BOOL)
        \\
    , "26\n2.5\nTRUE\n");
}

test "try catch" {
    try expectOutput(
        \\TRY
        \\    DIM x = 1 / 0
        \\CATCH err
        \\    PRINT "err: ${err.MESSAGE}"
        \\END TRY
        \\
    , "err: division by zero\n");
}

test "type mismatch is an error" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    var out = std.ArrayList(u8).init(arena_state.allocator());
    const result = runSource(arena_state.allocator(), "DIM x AS INTEGER = \"nope\"\n", &out);
    try std.testing.expectError(error.QBZ, result);
}

test "const cannot be reassigned" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    var out = std.ArrayList(u8).init(arena_state.allocator());
    const result = runSource(arena_state.allocator(),
        \\CONST X = 1
        \\X = 2
        \\
    , &out);
    try std.testing.expectError(error.QBZ, result);
}

test "line continuation and multiline strings" {
    try expectOutput(
        \\DIM t = 1 + _
        \\        2
        \\PRINT t
        \\DIM m = """
        \\a
        \\b
        \\"""
        \\PRINT STRING.LENGTH(m)
        \\
    , "3\n5\n");
}

test "multiline string content" {
    try expectOutput(
        \\PRINT """
        \\hello
        \\"""
        \\
    , "\nhello\n\n");
}

test "short circuit evaluation" {
    try expectOutput(
        \\FUNCTION Boom() AS BOOL
        \\    RETURN FALSE
        \\END FUNCTION
        \\IF FALSE AND Boom() THEN
        \\    PRINT "yes"
        \\ELSE
        \\    PRINT "no"
        \\END IF
        \\
    , "no\n");
}

test "string functions" {
    try expectOutput(
        \\PRINT STRING.MID("abcdef", 2, 3)
        \\PRINT STRING.LEFT("abcdef", 2)
        \\PRINT STRING.RIGHT("abcdef", 2)
        \\PRINT STRING.FIND("hello", "ll")
        \\PRINT STRING.REVERSE("abc")
        \\PRINT STRING.REPEAT("ab", 3)
        \\PRINT STRING.JOIN(["a", "b"], "+")
        \\PRINT STRING.TOSTRING(12)
        \\
    , "bcd\nab\nef\n2\ncba\nababab\na+b\n12\n");
}

test "modules" {
    try expectOutput(
        \\MODULE M
        \\    SUB Hi()
        \\        PRINT "hi"
        \\    END SUB
        \\END MODULE
        \\M.Hi()
        \\
    , "hi\n");
}

test "named colour constants" {
    try expectOutput("PRINT RED\n", "4\n");
    try expectOutput("PRINT LIGHTGREEN\n", "10\n");
}

test "url helpers" {
    try expectOutput(
        \\PRINT URL.ENCODE("a b&c")
        \\PRINT URL.DECODE("a%20b")
        \\DIM p = URL.PARSE("https://example.com:8443/x?q=1")
        \\PRINT p.host
        \\PRINT p.port
        \\PRINT p.scheme
        \\
    , "a%20b%26c\na b\nexample.com\n8443\nhttps\n");
}

test "sqlite database" {
    try expectOutput(
        \\FILE.DELETE("qbz_test.db")
        \\DIM db = DATABASE.OPEN("qbz_test.db")
        \\db.EXEC("CREATE TABLE t (id INTEGER, name TEXT)")
        \\db.EXEC("INSERT INTO t VALUES (?, ?)", [1, "one"])
        \\db.EXEC("INSERT INTO t VALUES (?, ?)", [2, "two"])
        \\PRINT db.QUERY("SELECT name FROM t ORDER BY id")[1].name
        \\PRINT db.QUERY("SELECT COUNT(*) AS n FROM t")[0].n
        \\db.BEGIN()
        \\db.EXEC("INSERT INTO t VALUES (?, ?)", [3, "three"])
        \\db.ROLLBACK()
        \\PRINT db.QUERY("SELECT COUNT(*) AS n FROM t")[0].n
        \\db.CLOSE()
        \\FILE.DELETE("qbz_test.db")
        \\
    , "two\n2\n2\n");
}

test "file handles" {
    try expectOutput(
        \\DIM w = FILE.OPEN("qbz_test_lines.txt", "write")
        \\w.WRITELINE("alpha")
        \\w.WRITELINE("beta")
        \\w.CLOSE()
        \\DIM r = FILE.OPEN("qbz_test_lines.txt")
        \\WHILE NOT r.EOF
        \\    PRINT r.READLINE()
        \\WEND
        \\r.CLOSE()
        \\FILE.DELETE("qbz_test_lines.txt")
        \\
    , "alpha\nbeta\n");
}

test "json round trip" {
    try expectOutput(
        \\DIM d = PARSE("{\"a\": 1, \"b\": [true, null, \"x\"], \"c\": 1.5}" AS JSON)
        \\PRINT d.a
        \\PRINT d.b[0]
        \\PRINT d.b[1]
        \\PRINT d.b[2]
        \\PRINT d.c
        \\PRINT JSON.STRINGIFY(d)
        \\PRINT JSON.VALIDATE("{\"ok\": 1}")
        \\PRINT JSON.VALIDATE("{broken")
        \\
    , "1\nTRUE\nNULL\nx\n1.5\n{\"a\":1,\"b\":[true,null,\"x\"],\"c\":1.5}\nTRUE\nFALSE\n");
}

test "type conversions" {
    try expectOutput(
        \\PRINT INT(3.7)
        \\PRINT INT(-3.7)
        \\PRINT INT("42")
        \\PRINT INT("3.9")
        \\PRINT INT(TRUE)
        \\PRINT FLOAT(7)
        \\PRINT FLOAT("2.5")
        \\PRINT STR(42) + "!"
        \\PRINT STR(2.5)
        \\PRINT VAL("3.5") + 1
        \\PRINT VAL("100") + 1
        \\PRINT BOOL(0)
        \\PRINT BOOL(5)
        \\PRINT BOOL("TRUE")
        \\PRINT TYPE(42)
        \\PRINT TYPE("x")
        \\PRINT TYPE(1.5)
        \\PRINT TYPE(TRUE)
        \\PRINT TYPE([1])
        \\PRINT TYPE(NULL)
        \\
    , "3\n-3\n42\n3\n1\n7\n2.5\n42!\n2.5\n4.5\n101\nFALSE\nTRUE\nTRUE\nINTEGER\nSTRING\nFLOAT\nBOOL\nLIST\nNULL\n");
}

test "conversion errors are catchable" {
    try expectOutput(
        \\TRY
        \\    DIM x = VAL("abc")
        \\CATCH err
        \\    PRINT "caught: ${err.MESSAGE}"
        \\END TRY
        \\TRY
        \\    DIM y = INT("nope")
        \\CATCH err
        \\    PRINT "caught: ${err.MESSAGE}"
        \\END TRY
        \\
    , "caught: cannot parse 'abc' as a number\ncaught: cannot parse 'nope' as INTEGER\n");
}

test "numeric edge cases produce errors not crashes" {
    try expectError("PRINT MATH.FLOOR(1e300)\n");
    try expectError("PRINT MATH.ABS(0 - 9223372036854775807 - 1)\n");
    try expectOutput("PRINT (0 - 9223372036854775807 - 1) / (0 - 1)\n", "9223372036854776000\n");
    try expectError("DIM f = 1e300\nPRINT PARSE(f AS INTEGER)\n");
    try expectError("PRINT STRING.LEFT(\"abc\", 1e300)\n");
    try expectError("DIM x = 0 - 9223372036854775807 - 1\nPRINT -x\n");
    try expectOutput("PRINT 2 ^ 64\n", "18446744073709552000\n");
}


test "dir functions" {
    try expectOutput(
        \\DIR.CREATE("qbz_t_dir/sub")
        \\PRINT DIR.EXISTS("qbz_t_dir/sub")
        \\FILE.WRITE("qbz_t_dir/a.txt", "x")
        \\DIM names = DIR.LIST("qbz_t_dir")
        \\PRINT names.LENGTH
        \\PRINT names[0]
        \\PRINT names[1]
        \\FILE.DELETE("qbz_t_dir/a.txt")
        \\DIR.DELETE("qbz_t_dir/sub")
        \\DIR.DELETE("qbz_t_dir")
        \\PRINT DIR.EXISTS("qbz_t_dir")
        \\
    , "TRUE\n2\na.txt\nsub\nFALSE\n");
}
