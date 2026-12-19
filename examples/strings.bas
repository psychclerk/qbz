' Strings and the STRING namespace
DIM text AS STRING = "  Hello, QBZ!  "
PRINT STRING.TRIM(text)
PRINT STRING.UPPER("quiet")
PRINT STRING.LENGTH("abcd")
PRINT STRING.REPLACE("a-b-c", "-", "+")
PRINT STRING.SPLIT("a,b,c", ",")[1]
PRINT STRING.JOIN(["x", "y", "z"], "-")

DIM multiline AS STRING = """
line one
line two
"""
PRINT multiline
PRINT "PARSE: ${PARSE("42" AS INTEGER) + 1}"
PRINT "PARSE: ${PARSE("3.5" AS FLOAT) * 2}"
PRINT "PARSE: ${PARSE("true" AS BOOL)}"
