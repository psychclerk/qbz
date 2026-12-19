' Files and JSON
FILE.WRITE("qbz_demo.json", "{\"name\": \"Anika\", \"scores\": [10, 20, 30]}")
IF FILE.EXISTS("qbz_demo.json") THEN
    DIM data = JSON.READ("qbz_demo.json")
    PRINT "name: ${data.name}"
    PRINT "first score: ${data.scores[0]}"
END IF
FILE.DELETE("qbz_demo.json")

DIM rows = PARSE("a,\"b\"\"c\"\n1,2" AS CSV)
PRINT "csv rows: ${rows.LENGTH}, cell: ${rows[0][1]}"

FILE.WRITE("notes.txt", "Hello")
FILE.APPEND("notes.txt", " world")
PRINT FILE.READ("notes.txt")
FILE.DELETE("notes.txt")
