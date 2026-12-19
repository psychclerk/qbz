' Type conversion examples

PRINT INT(3.7)
PRINT INT(-3.7)
PRINT INT("42")
PRINT INT(TRUE)

PRINT FLOAT(7)
PRINT FLOAT("2.5")

PRINT STR(42)
PRINT STR(2.5)
PRINT STR(TRUE)

PRINT VAL("3.5") + 1
PRINT VAL("100") + 1

PRINT BOOL(0)
PRINT BOOL(5)
PRINT BOOL("TRUE")

PRINT TYPE(42)
PRINT TYPE("x")
PRINT TYPE(1.5)
PRINT TYPE(TRUE)
PRINT TYPE([1, 2])
PRINT TYPE(NULL)

' Invalid conversions raise catchable runtime errors
TRY
    DIM bad = VAL("abc")
CATCH err
    PRINT "caught: ${err.MESSAGE}"
END TRY

' PARSE does the same for declared types
DIM price = PARSE("19.99" AS FLOAT)
DIM count = PARSE("7" AS INTEGER)
PRINT price * count
