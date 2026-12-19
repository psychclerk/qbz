' SQLite database demo
FILE.DELETE("students.db")

DIM db = DATABASE.OPEN("students.db")

db.EXEC("CREATE TABLE students (id INTEGER, name TEXT, score REAL)")
db.EXEC("INSERT INTO students VALUES (?, ?, ?)", [1, "Anika", 92.5])
db.EXEC("INSERT INTO students VALUES (?, ?, ?)", [2, "Aarav", 88.0])

db.BEGIN()
db.EXEC("INSERT INTO students VALUES (?, ?, ?)", [3, "Riya", 95.0])
db.COMMIT()

DIM rows = db.QUERY("SELECT id, name FROM students ORDER BY id")
FOR EACH row IN rows
    PRINT "${row.id}: ${row.name}"
NEXT row

db.EXEC("UPDATE students SET name = ? WHERE id = ?", ["Anika B", 1])
PRINT "count: ${db.QUERY("SELECT COUNT(*) AS n FROM students")[0].n}"

DIM total = 0
FOR EACH row IN db.QUERY("SELECT id FROM students")
    total = total + row.id
NEXT row
PRINT "id total: ${total}"

db.CLOSE()
FILE.DELETE("students.db")
