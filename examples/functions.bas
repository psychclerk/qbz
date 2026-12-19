' SUBs, FUNCTIONs, defaults and named arguments
FUNCTION Add(a AS INTEGER, b AS INTEGER) AS INTEGER
    RETURN a + b
END FUNCTION

SUB Greet(name AS STRING, greeting AS STRING = "Hello")
    PRINT "${greeting}, ${name}!"
END SUB

FUNCTION Fib(n AS INTEGER) AS INTEGER
    IF n <= 1 THEN
        RETURN n
    END IF
    RETURN Fib(n - 1) + Fib(n - 2)
END FUNCTION

PRINT "10 + 20 = ${Add(10, 20)}"
Greet("Anika")
Greet(name: "Anika", greeting: "Welcome")
PRINT "Fib(10) = ${Fib(10)}"
