//! Language tests, ported from the Zig implementation's src/tests.zig.
use qbz::errors::Abort;
use qbz::interp::Interp;
use qbz::lexer::Lexer;
use qbz::parser::Parser;

fn run_source(src: &str) -> Result<String, Abort> {
    let toks = Lexer::new(src).tokenize().map_err(|e| {
        Abort::Err(qbz::errors::QbzErr::new(e.msg.clone(), e.line))
    })?;
    let mut p = Parser::new(toks, None);
    let program = p
        .parse_program()
        .map_err(|pe| Abort::Err(qbz::errors::QbzErr::new(pe.msg.clone(), pe.line)))?;
    let mut it = Interp::new();
    let mut out = String::new();
    it.out_buf = Some(out);
    let r = it.run(&program);
    out = it.out_buf.take().unwrap();
    r.map(|_| out)
}

fn expect_output(src: &str, expected: &str) {
    match run_source(src) {
        Ok(out) => assert_eq!(out, expected, "output mismatch for:\n{}", src),
        Err(e) => panic!("unexpected error for:\n{}: {:?}", src, e),
    }
}

fn expect_error(src: &str) {
    match run_source(src) {
        Ok(out) => panic!("expected an error but got output:\n{}\n{}", src, out),
        Err(Abort::Err(_)) => {}
        Err(e) => panic!("expected a QBZ error, got {:?}", e),
    }
}

#[test]
fn arithmetic_and_precedence() {
    expect_output("PRINT 2 + 3 * 4\n", "14\n");
    expect_output("PRINT (2 + 3) * 4\n", "20\n");
    expect_output("PRINT 2 ^ 10\n", "1024\n");
    expect_output("PRINT 7 MOD 3\n", "1\n");
    expect_output("PRINT 10 / 4\n", "2.5\n");
    expect_output("PRINT 10 / 5\n", "2\n");
}

#[test]
fn string_interpolation_and_concatenation() {
    expect_output(
        "DIM name AS STRING = \"QBZ\"\nPRINT \"Hi ${name}#${1 + 1}\"\nPRINT \"a\" + \"b\" + 3\n",
        "Hi QBZ#2\nab3\n",
    );
}

#[test]
fn if_elseif_else() {
    expect_output(
        "DIM x = 15\nIF x > 20 THEN\n    PRINT \"big\"\nELSEIF x > 10 THEN\n    PRINT \"medium\"\nELSE\n    PRINT \"small\"\nEND IF\n",
        "medium\n",
    );
}

#[test]
fn select_case_with_ranges() {
    expect_output(
        "SELECT CASE 42\n    CASE 1 TO 10\n        PRINT \"low\"\n    CASE 41, 42, 43\n        PRINT \"exact\"\n    CASE ELSE\n        PRINT \"other\"\nEND SELECT\n",
        "exact\n",
    );
}

#[test]
fn loops_and_exit() {
    expect_output(
        "FOR i = 1 TO 10\n    IF i = 4 THEN\n        EXIT FOR\n    END IF\n    PRINT i\nNEXT i\nDIM n = 0\nDO WHILE TRUE\n    n = n + 1\n    IF n >= 3 THEN\n        EXIT DO\n    END IF\nLOOP\nPRINT \"n=${n}\"\n",
        "1\n2\n3\nn=3\n",
    );
}

#[test]
fn functions_with_default_and_named_arguments() {
    expect_output(
        "SUB Show(a AS INTEGER, b AS INTEGER = 2, c AS INTEGER = 3)\n    PRINT \"${a} ${b} ${c}\"\nEND SUB\nShow(1)\nShow(1, c: 9)\nShow(a: 4, b: 5, c: 6)\nFUNCTION Sq(x AS INTEGER) AS INTEGER\n    RETURN x * x\nEND FUNCTION\nPRINT Sq(7)\n",
        "1 2 3\n1 2 9\n4 5 6\n49\n",
    );
}

#[test]
fn classes_and_instances() {
    expect_output(
        "CLASS Counter\n    DIM count AS INTEGER = 0\n    SUB Bump()\n        count = count + 1\n    END SUB\n    FUNCTION Value() AS INTEGER\n        RETURN count\n    END FUNCTION\nEND CLASS\nDIM c = NEW Counter()\nc.Bump()\nc.Bump()\nPRINT c.Value()\n",
        "2\n",
    );
}

#[test]
fn lists_and_dicts() {
    expect_output(
        "DIM l AS LIST = [3, 1, 2]\nl.SORT()\nPRINT l[0]\nl.INSERT(0, 99)\nPRINT l.LENGTH\nl.REMOVE(1)\nPRINT l\nDIM d AS DICT\nd.ADD(\"k\", \"v\")\nPRINT d.k\nPRINT d.CONTAINS(\"k\")\nPRINT d.LENGTH\n",
        "1\n4\n[99, 2, 3]\nv\nTRUE\n1\n",
    );
}

#[test]
fn parse_keyword() {
    expect_output(
        "PRINT PARSE(\"25\" AS INTEGER) + 1\nPRINT PARSE(\"1.5\" AS FLOAT) + 1\nPRINT PARSE(\"TRUE\" AS BOOL)\n",
        "26\n2.5\nTRUE\n",
    );
}

#[test]
fn try_catch() {
    expect_output(
        "TRY\n    DIM x = 1 / 0\nCATCH err\n    PRINT \"err: ${err.MESSAGE}\"\nEND TRY\n",
        "err: division by zero\n",
    );
}

#[test]
fn type_mismatch_is_an_error() {
    expect_error("DIM x AS INTEGER = \"nope\"\n");
}

#[test]
fn const_cannot_be_reassigned() {
    expect_error("CONST X = 1\nX = 2\n");
}

#[test]
fn line_continuation_and_multiline_strings() {
    expect_output(
        "DIM t = 1 + _\n        2\nPRINT t\nDIM m = \"\"\"\na\nb\n\"\"\"\nPRINT STRING.LENGTH(m)\n",
        "3\n5\n",
    );
}

#[test]
fn multiline_string_content() {
    expect_output("PRINT \"\"\"\nhello\n\"\"\"\n", "\nhello\n\n");
}

#[test]
fn short_circuit_evaluation() {
    expect_output(
        "FUNCTION Boom() AS BOOL\n    RETURN FALSE\nEND FUNCTION\nIF FALSE AND Boom() THEN\n    PRINT \"yes\"\nELSE\n    PRINT \"no\"\nEND IF\n",
        "no\n",
    );
}

#[test]
fn string_functions() {
    expect_output(
        "PRINT STRING.MID(\"abcdef\", 2, 3)\nPRINT STRING.LEFT(\"abcdef\", 2)\nPRINT STRING.RIGHT(\"abcdef\", 2)\nPRINT STRING.FIND(\"hello\", \"ll\")\nPRINT STRING.REVERSE(\"abc\")\nPRINT STRING.REPEAT(\"ab\", 3)\nPRINT STRING.JOIN([\"a\", \"b\"], \"+\")\nPRINT STRING.TOSTRING(12)\n",
        "bcd\nab\nef\n2\ncba\nababab\na+b\n12\n",
    );
}

#[test]
fn modules() {
    expect_output(
        "MODULE M\n    SUB Hi()\n        PRINT \"hi\"\n    END SUB\nEND MODULE\nM.Hi()\n",
        "hi\n",
    );
}

#[test]
fn named_colour_constants() {
    expect_output("PRINT RED\n", "4\n");
    expect_output("PRINT LIGHTGREEN\n", "10\n");
}

#[test]
fn url_helpers() {
    expect_output(
        "PRINT URL.ENCODE(\"a b&c\")\nPRINT URL.DECODE(\"a%20b\")\nDIM p = URL.PARSE(\"https://example.com:8443/x?q=1\")\nPRINT p.host\nPRINT p.port\nPRINT p.scheme\n",
        "a%20b%26c\na b\nexample.com\n8443\nhttps\n",
    );
}

#[test]
fn sqlite_database() {
    expect_output(
        "FILE.DELETE(\"qbz_test.db\")\nDIM db = DATABASE.OPEN(\"qbz_test.db\")\ndb.EXEC(\"CREATE TABLE t (id INTEGER, name TEXT)\")\ndb.EXEC(\"INSERT INTO t VALUES (?, ?)\", [1, \"one\"])\ndb.EXEC(\"INSERT INTO t VALUES (?, ?)\", [2, \"two\"])\nPRINT db.QUERY(\"SELECT name FROM t ORDER BY id\")[1].name\nPRINT db.QUERY(\"SELECT COUNT(*) AS n FROM t\")[0].n\ndb.BEGIN()\ndb.EXEC(\"INSERT INTO t VALUES (?, ?)\", [3, \"three\"])\ndb.ROLLBACK()\nPRINT db.QUERY(\"SELECT COUNT(*) AS n FROM t\")[0].n\ndb.CLOSE()\nFILE.DELETE(\"qbz_test.db\")\n",
        "two\n2\n2\n",
    );
}

#[test]
fn file_handles() {
    expect_output(
        "DIM w = FILE.OPEN(\"qbz_test_lines.txt\", \"write\")\nw.WRITELINE(\"alpha\")\nw.WRITELINE(\"beta\")\nw.CLOSE()\nDIM r = FILE.OPEN(\"qbz_test_lines.txt\")\nWHILE NOT r.EOF\n    PRINT r.READLINE()\nWEND\nr.CLOSE()\nFILE.DELETE(\"qbz_test_lines.txt\")\n",
        "alpha\nbeta\n",
    );
}

#[test]
fn json_round_trip() {
    expect_output(
        "DIM d = PARSE(\"{\\\"a\\\": 1, \\\"b\\\": [true, null, \\\"x\\\"], \\\"c\\\": 1.5}\" AS JSON)\nPRINT d.a\nPRINT d.b[0]\nPRINT d.b[1]\nPRINT d.b[2]\nPRINT d.c\nPRINT JSON.STRINGIFY(d)\nPRINT JSON.VALIDATE(\"{\\\"ok\\\": 1}\")\nPRINT JSON.VALIDATE(\"{broken\")\n",
        "1\nTRUE\nNULL\nx\n1.5\n{\"a\":1,\"b\":[true,null,\"x\"],\"c\":1.5}\nTRUE\nFALSE\n",
    );
}

#[test]
fn type_conversions() {
    expect_output(
        "PRINT INT(3.7)\nPRINT INT(-3.7)\nPRINT INT(\"42\")\nPRINT INT(\"3.9\")\nPRINT INT(TRUE)\nPRINT FLOAT(7)\nPRINT FLOAT(\"2.5\")\nPRINT STR(42) + \"!\"\nPRINT STR(2.5)\nPRINT VAL(\"3.5\") + 1\nPRINT VAL(\"100\") + 1\nPRINT BOOL(0)\nPRINT BOOL(5)\nPRINT BOOL(\"TRUE\")\nPRINT TYPE(42)\nPRINT TYPE(\"x\")\nPRINT TYPE(1.5)\nPRINT TYPE(TRUE)\nPRINT TYPE([1])\nPRINT TYPE(NULL)\n",
        "3\n-3\n42\n3\n1\n7\n2.5\n42!\n2.5\n4.5\n101\nFALSE\nTRUE\nTRUE\nINTEGER\nSTRING\nFLOAT\nBOOL\nLIST\nNULL\n",
    );
}

#[test]
fn conversion_errors_are_catchable() {
    expect_output(
        "TRY\n    DIM x = VAL(\"abc\")\nCATCH err\n    PRINT \"caught: ${err.MESSAGE}\"\nEND TRY\nTRY\n    DIM y = INT(\"nope\")\nCATCH err\n    PRINT \"caught: ${err.MESSAGE}\"\nEND TRY\n",
        "caught: cannot parse 'abc' as a number\ncaught: cannot parse 'nope' as INTEGER\n",
    );
}

#[test]
fn numeric_edge_cases_produce_errors_not_crashes() {
    expect_error("PRINT MATH.FLOOR(1e300)\n");
    expect_error("PRINT MATH.ABS(0 - 9223372036854775807 - 1)\n");
    expect_output("PRINT (0 - 9223372036854775807 - 1) / (0 - 1)\n", "9223372036854776000\n");
    expect_error("DIM f = 1e300\nPRINT PARSE(f AS INTEGER)\n");
    expect_error("PRINT STRING.LEFT(\"abc\", 1e300)\n");
    expect_error("DIM x = 0 - 9223372036854775807 - 1\nPRINT -x\n");
    expect_output("PRINT 2 ^ 64\n", "18446744073709552000\n");
}

#[test]
fn dir_functions() {
    expect_output(
        "DIR.CREATE(\"qbz_t_dir/sub\")\nPRINT DIR.EXISTS(\"qbz_t_dir/sub\")\nFILE.WRITE(\"qbz_t_dir/a.txt\", \"x\")\nDIM names = DIR.LIST(\"qbz_t_dir\")\nPRINT names.LENGTH\nPRINT names[0]\nPRINT names[1]\nFILE.DELETE(\"qbz_t_dir/a.txt\")\nDIR.DELETE(\"qbz_t_dir/sub\")\nDIR.DELETE(\"qbz_t_dir\")\nPRINT DIR.EXISTS(\"qbz_t_dir\")\nPRINT DIR.CWD() <> \"\"\nPRINT DIR.TEMP() <> \"\"\n",
        "TRUE\n2\na.txt\nsub\nFALSE\nTRUE\nTRUE\n",
    );
}

#[test]
fn dir_delete_missing_is_ok() {
    expect_output("DIR.DELETE(\"no_such_dir_qbz\")\nPRINT \"ok\"\n", "ok\n");
}
