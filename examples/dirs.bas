' Directory functions demo

DIM cwd = DIR.CWD()
PRINT "cwd: ${cwd}"

DIR.CREATE("qbz_demo_dir/sub")
PRINT DIR.EXISTS("qbz_demo_dir/sub")

FILE.WRITE("qbz_demo_dir/notes.txt", "hello")
DIR.CREATE("qbz_demo_dir/empty")

DIM names = DIR.LIST("qbz_demo_dir")
PRINT names.LENGTH
PRINT names[0]
PRINT names[1]

DIR.DELETE("qbz_demo_dir/empty")
DIR.DELETE("qbz_demo_dir/sub")
FILE.DELETE("qbz_demo_dir/notes.txt")
DIR.DELETE("qbz_demo_dir")
PRINT DIR.EXISTS("qbz_demo_dir")

IF DIR.HOME() <> "" THEN
    PRINT "home: yes"
END IF
IF DIR.TEMP() <> "" THEN
    PRINT "temp: yes"
END IF

DIR.CREATE("qbz_moved_demo")
DIR.CHANGE("qbz_moved_demo")
PRINT FILE.EXISTS("marker.txt")
DIR.CHANGE(cwd)
FILE.WRITE("qbz_moved_demo/marker.txt", "x")
PRINT FILE.EXISTS("qbz_moved_demo/marker.txt")
FILE.DELETE("qbz_moved_demo/marker.txt")
DIR.DELETE("qbz_moved_demo")
