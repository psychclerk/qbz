# QBZ

**QBZ** is a statically typed, structured BASIC language that combines the
simplicity of QBASIC with selected features from Python and modern languages.
It is implemented in Zig as a small compiler frontend plus a tree-walking
interpreter (bytecode VM planned).

- Source extension: `.bas`
- No `GOTO`, `GOSUB`, or line numbers
- Case-insensitive keywords and identifiers
- Comments start with `'`

## Quick start

A complete **Rust implementation with an egui GUI** lives in
[`rust/`](rust/) — same language, same examples, same standard library,
native egui rendering on desktop platforms:

```bash
cd rust
cargo build --release          # rust/target/release/qbz
cargo test                     # 25 language tests
./run_tests.sh                 # unit tests + every example
```

On machines without a display (or with `QBZ_CONSOLE=1`) GUI forms fall
back to the console form runtime, which is what the test suite uses.
The original Zig implementation below is kept in `src/` for reference.


```bash
zig build -Doptimize=ReleaseSafe
./zig-out/bin/qbz run examples/hello.bas
./zig-out/bin/qbz run examples/classes.bas
./zig-out/bin/qbz repl
```

```basic
' hello.bas
DIM name AS STRING = "World"
PRINT "Hello, ${name}!"
```

## Language tour

### Variables, constants, types

```basic
DIM age AS INTEGER = 25
DIM height AS FLOAT = 175.5
DIM name AS STRING = "Aarav"
DIM active AS BOOL = TRUE
LET score = 95            ' type inferred
CONST PI = 3.14159
```

Types: `INTEGER` (i64), `FLOAT` (f64), `STRING` (UTF-8), `BOOL`, `LIST`,
`DICT`, `OBJECT`. Declared types are checked at assignment.

### Strings

```basic
PRINT "Name: ${name}"         ' interpolation: variables, calls, expressions
PRINT "literal \${not interpolated}"
DIM doc = """                 ' triple-quoted multiline strings
line one
line two
"""
PRINT STRING.UPPER("quiet")   ' namespaces: STRING, MATH, DATE, TIME, ...
PRINT 10 + _                  ' line continuation
      20
```

### Control flow

```basic
IF age >= 18 THEN
    PRINT "Adult"
ELSEIF age >= 13 THEN
    PRINT "Teenager"
ELSE
    PRINT "Child"
END IF

SELECT CASE age
    CASE 18 TO 25 : PRINT "Young adult"
    CASE ELSE : PRINT "Other"
END SELECT

FOR i = 1 TO 10 STEP 2
    PRINT i
NEXT i

FOR EACH item IN items
    PRINT item
NEXT item

WHILE running
    EXIT WHILE
WEND

DO WHILE running
    EXIT DO
LOOP
```

### SUB and FUNCTION

```basic
SUB Greet(name AS STRING, greeting AS STRING = "Hello")
    PRINT "${greeting}, ${name}"
END SUB

Greet("Anika")
Greet(name: "Anika", greeting: "Welcome")   ' named arguments

FUNCTION Add(a AS INTEGER, b AS INTEGER) AS INTEGER
    RETURN a + b
END FUNCTION
```

### Collections

```basic
DIM names AS LIST = ["Anika", "Aarav"]
names.ADD("Kabir")
names.SORT()
PRINT names[0]
PRINT names.LENGTH

DIM person AS DICT
person.ADD("name", "Anika")
PRINT person["name"]
PRINT person.age        ' dot access = string-key access
```

### Classes

```basic
CLASS Person
    DIM name AS STRING
    DIM age AS INTEGER

    SUB Init(personName AS STRING, personAge AS INTEGER)
        name = personName
        age = personAge
    END SUB

    SUB Introduce()
        PRINT "I am ${name}, age ${age}"
    END SUB
END CLASS

DIM student = NEW Person("Anika", 10)
student.Introduce()
```

### PARSE and errors

```basic
DIM age = PARSE("25" AS INTEGER)
DIM data = PARSE(text AS JSON)
DIM rows = PARSE(text AS CSV)

TRY
    DIM x = 10 / 0
CATCH err
    PRINT err.MESSAGE
END TRY
```

`PARSE AS` supports `INTEGER`, `FLOAT`, `BOOL`, `STRING`, `JSON`, `CSV`.
Invalid input raises a catchable runtime error (never a silent zero).

### Type conversion

`INT`, `FLOAT`, `STR`, `VAL`, `BOOL` and `TYPE` convert between the scalar
types. Invalid conversions raise the same catchable runtime errors as
`PARSE AS`:

```basic
PRINT INT(3.7)        ' 3 (truncates; string values are parsed first)
PRINT FLOAT(7)        ' 7
PRINT STR(42) + "!"   ' "42!" (same as STRING.TOSTRING)
PRINT VAL("3.5") + 1  ' 4.5 (INTEGER if the text is integral, else FLOAT)
PRINT BOOL(0)         ' FALSE (numbers: non-zero is TRUE; strings: TRUE/FALSE)
PRINT TYPE(42)        ' INTEGER, FLOAT, STRING, BOOL, LIST, DICT, OBJECT, ...
```

### Console

```basic
PRINT "a"; "b"        ' semicolons separate; trailing ; suppresses newline
INPUT "Age: ", age
CLS
LOCATE 5, 10
COLOR YELLOW, BLUE
PRINT "warning"
COLOR RESET
```

Named colours: `BLACK` `BLUE` `GREEN` `CYAN` `RED` `MAGENTA` `BROWN`
`LIGHTGRAY` `DARKGRAY` `LIGHTBLUE` `LIGHTGREEN` `LIGHTCYAN` `LIGHTRED`
`LIGHTMAGENTA` `YELLOW` `WHITE` — plus the classic numeric palette `0`-`15`.
Colours are also usable as constants (`PRINT YELLOW` renders `14`).

### Standard library

| Namespace | Functions |
| --------- | --------- |
| `STRING`  | `UPPER LOWER TRIM LEFT RIGHT MID LENGTH FIND REPLACE SPLIT JOIN REPEAT REVERSE TOSTRING` |
| `MATH`    | `ABS SQRT POW FLOOR CEIL ROUND MIN MAX SIN COS TAN` + `PI`, `E` |
| `DATE`    | `TODAY YEAR MONTH DAY FORMAT` |
| `TIME`    | `NOW HOUR MINUTE SECOND FORMAT` |
| `RAND`    | `INT FLOAT SEED` |
| `TIMER`   | `NOW` (monotonic seconds) |
| `ENV`     | `ENV(name)`, `ENV(name) = value`, `ENV.EXISTS ENV.DELETE ENV.ALL` |
| `FILE`    | `READ WRITE APPEND EXISTS DELETE COPY MOVE SIZE MKDIR LIST` |
| `JSON`    | `PARSE STRINGIFY VALIDATE READ WRITE` |
| `CSV`     | `READ WRITE` (quoted fields, embedded newlines) |
| `SHELL`   | `SHELL "cmd" [WAIT]`, `SHELL.OUTPUT`, `SHELL.RUN` |
| `URL`     | `GET POST PUT DELETE PARSE ENCODE DECODE DOWNLOAD` |

Notes: `STRING.MID` is 1-based (BASIC convention); `STRING.FIND` and list
indices are 0-based. `ENV` writes affect the current session. HTTP response
headers are exposed with lower-case names.

### HTTP

```basic
DIM r = URL.GET("https://example.com")
PRINT r.status          ' 200
PRINT r.ok              ' TRUE
PRINT r.body
FOR EACH name IN r.headers.KEYS()
    PRINT "${name}: ${r.headers[name]}"
NEXT name

DIM resp = URL.POST("https://example.org/api", "{\"x\": 1}")
URL.DOWNLOAD("https://example.org/img.png", "img.png")
```

Responses are DICTs with `status`, `ok`, `headers` and `body`. TLS (https)
is supported through the standard library.

### Directories

```basic
PRINT DIR.CWD()
DIR.CHANGE("data")          ' change process working directory
DIR.CREATE("logs/archive")  ' creates parents
IF DIR.EXISTS("logs") THEN
    DIM names = DIR.LIST("logs")   ' sorted LIST of entry names
END IF
DIR.DELETE("logs/archive")  ' removes an empty directory
PRINT DIR.HOME()
PRINT DIR.TEMP()
```

Missing directories report errors; `DIR.DELETE` of an absent directory is
a no-op.

### Database (SQLite)

```basic
DIM db = DATABASE.OPEN("students.db")

db.EXEC("CREATE TABLE students (id INTEGER, name TEXT)")
db.EXEC("INSERT INTO students VALUES (?, ?)", [1, "Anika"])

DIM rows = db.QUERY("SELECT * FROM students ORDER BY id")
FOR EACH row IN rows
    PRINT "${row.id}: ${row.name}"
NEXT row

db.BEGIN()
db.ROLLBACK()   ' or db.COMMIT()
db.CLOSE()
```

Parameterized queries are mandatory style: `?` placeholders bind LIST
arguments (or separate arguments). Rows come back as DICTs keyed by column
name. The SQLite amalgamation is vendored in `vendor/sqlite` and compiled
into the interpreter (builds link libc).

### File handles

```basic
DIM out = FILE.OPEN("log.txt", "write")   ' read | write | append
out.WRITELINE("entry")
out.CLOSE()

DIM src = FILE.OPEN("log.txt")
WHILE NOT src.EOF
    PRINT src.READLINE()
WEND
src.CLOSE()
```

### GUI

The declarative GUI API has two backends:

- **DVUI (Windows, default):** `WINDOW` opens a GPU-accelerated window
  through the [dvui](https://github.com/david-vanderson/dvui) immediate-mode
  toolkit (SDL2, compiled from source and vendored under `vendor/dvui`).
  Controls get automatic layout that reflows on resize, dvui's default
  font and theme apply, and `.BGCOLOR`/`.TEXTCOLOR` are honored per
  control. This backend is built with Zig 0.13.x, which the DVUI vendor
  tree requires.
- **Console (other platforms):** a form runtime that lays controls out in
  source order, prompts on the console, and runs button handlers in
  sequence.

Control state is read and written through `.TEXT`, `.VALUE`, `.CHECKED`,
`.ITEMS` and `.SELECT` in both backends. Every control name in a GUI
block is registered before the block runs, so handlers can reference
controls declared after the button. Invalid numeric input re-prompts
instead of aborting.

#### Controls

| Statement | Widget | Members |
| --------- | ------------- | ------- |
| `GUI.LABEL name` / `GUI.LABEL "text"` | STATIC | `.TEXT`, `.TEXTCOLOR`, `.BGCOLOR` (background blends with the window; custom colors repaint live) |
| `GUI.TEXTBOX name, "prompt"` | EDIT | `.TEXT` |
| `GUI.NUMBERBOX name, "prompt"` | EDIT (numeric) | `.TEXT`, `.VALUE` |
| `GUI.TEXTAREA name, "prompt"` | multiline EDIT | `.TEXT` (multi-line) |
| `GUI.CHECKBOX name, "prompt"` | AUTOCHECKBOX | `.CHECKED` |
| `GUI.DROPDOWN name, [items]` | COMBOBOX | `.TEXT`, `.SELECT`, `.ITEMS`, `.ADD .CLEAR .REMOVEAT` |
| `GUI.RADIOBUTTON name, [items]` | COMBOBOX | as DROPDOWN |
| `GUI.LISTBOX name, [items]` | LISTBOX | as DROPDOWN |
| `GUI.TABLE name, rows` | LISTBOX | as LISTBOX |
| `GUI.PROGRESS name, initial` | progress bar (0-100) | `.VALUE` |
| `GUI.SLIDER name, initial` | trackbar (0-100) | `.VALUE` |
| `GUI.STATUSBAR name` | STATIC | `.TEXT` |
| `GUI.BUTTON "text", Handler` | BUTTON | runs `Handler` on click |

#### Layout

`GUI.VERTICAL ... GUI.END` stacks controls in source order and reflows
on resize. `GUI.HORIZONTAL ... GUI.END` lays its direct children
side-by-side in one row (equal widths), and nests inside vertical
blocks. `PANEL` and `TABS` parse as vertical containers; `MENU` is
accepted and ignored.

#### Colors

`.TEXTCOLOR` and `.BGCOLOR` accept the QBASIC palette names
(`RED`, `LIGHTBLUE`, ...) or an `RRGGBB` integer (`0xFF8000`), and are
honored live by the native backend:

```basic
GUI.LABEL title
title.TEXTCOLOR = RED
title.BGCOLOR = LIGHTGRAY
title.TEXT = "Records loaded"
```

A complete showcase of every control, container, color and handler is in
[`examples/demogui.bas`](examples/demogui.bas).

```basic
WINDOW "Student Registration"

GUI.VERTICAL
    GUI.LABEL "Student Registration"
    GUI.TEXTBOX name, "Enter name"
    GUI.NUMBERBOX age, "Enter age"
    GUI.DROPDOWN grade, ["A", "B", "C"]
    GUI.CHECKBOX active, "Active?"
    GUI.BUTTON "Save", SaveStudent
    GUI.LABEL status
GUI.END

SUB SaveStudent()
    IF name.TEXT = "" THEN
        COLOR RED
        status.TEXT = "Please enter a name"
        COLOR RESET
        RETURN
    END IF
    COLOR GREEN
    status.TEXT = "Student saved: ${name.TEXT}, age ${age.VALUE}"
    COLOR RESET
END SUB
```

`PANEL`, `TABS` and `MENU` parse as containers/no-ops in this runtime. A
native windowing backend remains a roadmap item.

### Modules and includes

```basic
INCLUDE "modules/math.bas"   ' source inclusion, relative path, .bas default

MODULE StudentModule
    SUB AddStudent(name AS STRING)
        PRINT "Added ${name}"
    END SUB
END MODULE

StudentModule.AddStudent("Anika")
```

Circular includes are detected; duplicate includes are loaded once.

## Not yet implemented

- Bytecode compiler + VM (currently a tree-walking interpreter)
- Full static type checker (declared types are checked dynamically)
- Native GUI backends for Linux/macOS (Windows has the DVUI backend)
- `DATE`/`TIME` literal types beyond the namespace functions

## Project layout

```
qbz/
├── build.zig
├── src/
│   ├── main.zig          CLI (run, repl, version)
│   ├── token.zig         token kinds
│   ├── lexer.zig         scanner: interpolation, triple strings, continuation
│   ├── ast.zig           AST types
│   ├── parser.zig        recursive-descent parser + INCLUDE expansion
│   ├── value.zig         runtime values
│   ├── interp.zig        tree-walking interpreter
│   ├── tests.zig         end-to-end language tests
│   └── runtime/
│       ├── builtins.zig  standard library namespaces
│       ├── console.zig   console/colour abstraction
│       ├── http.zig      HTTP client (std.http based, 0.13/0.14)
│       ├── database.zig  SQLite bindings (vendored amalgamation)
│       └── json.zig      JSON parser/stringifier
├── examples/
└── tests/run_tests.sh
```

## Development

```bash
zig build            # build the interpreter
zig build test       # unit + end-to-end tests
./tests/run_tests.sh # run every example program
```

Requires Zig 0.13.x (Windows, Linux and macOS). On Zig 0.14.x the same
sources build after changing `build.zig.zon` to `.name = .qbz`; the DVUI
GUI backend itself requires 0.13.x, and other platforms fall back to the
console form runtime.
