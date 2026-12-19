' Sequential file access with handles
DIM out = FILE.OPEN("lines.txt", "write")
out.WRITELINE("first line")
out.WRITELINE("second line")
out.WRITELINE("third line")
out.CLOSE()

DIM src = FILE.OPEN("lines.txt")
WHILE NOT src.EOF
    PRINT "read: ${src.READLINE()}"
WEND
src.CLOSE()

DIM app = FILE.OPEN("lines.txt", "append")
app.WRITELINE("appended")
app.CLOSE()

PRINT "lines now: "
DIM src2 = FILE.OPEN("lines.txt")
WHILE NOT src2.EOF
    PRINT src2.READLINE()
WEND
src2.CLOSE()
FILE.DELETE("lines.txt")
