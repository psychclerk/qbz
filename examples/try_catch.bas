' Structured error handling
TRY
    DIM x = 10 / 0
CATCH err
    PRINT "caught: ${err.MESSAGE}"
END TRY

TRY
    DIM n = PARSE("nope" AS INTEGER)
CATCH err
    PRINT "caught: ${err.MESSAGE}"
END TRY
