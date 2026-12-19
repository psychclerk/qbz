INCLUDE "mathutil.bas"

MODULE Greetings
    SUB Hello(who AS STRING)
        PRINT "Hi ${who}"
    END SUB
END MODULE

PRINT Double(21)
PRINT MAGIC
Greetings.Hello("QBZ")

CONST LIMIT = 100
PRINT LIMIT

DIM total = 10 + _
            20 + _
            30
PRINT "continued total: ${total}"

FOR i = 10 TO 1 STEP -3
    PRINT i
NEXT i

DIM nums AS LIST = [5, 3, 9, 1]
nums.REVERSE()
PRINT nums
nums.SORT()
PRINT nums
PRINT nums.CONTAINS(9)
PRINT nums.INDEXOF(1)
PRINT nums[1]
