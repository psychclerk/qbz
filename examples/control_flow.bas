' Control flow demo
FOR i = 1 TO 5
    IF i MOD 2 = 0 THEN
        PRINT "${i} is even"
    ELSE
        PRINT "${i} is odd"
    END IF
NEXT i

DIM grade AS STRING = "B"
SELECT CASE grade
    CASE "A"
        PRINT "Excellent"
    CASE "B"
        PRINT "Good"
    CASE ELSE
        PRINT "Other"
END SELECT

SELECT CASE 24
    CASE 18 TO 25
        PRINT "Young adult"
    CASE 26 TO 60
        PRINT "Adult"
    CASE ELSE
        PRINT "Other"
END SELECT

DIM count = 0
WHILE count < 3
    count = count + 1
WEND
PRINT "count = ${count}"

DO WHILE count > 0
    count = count - 1
LOOP
PRINT "count = ${count}"
