' Classes
CLASS Person
    DIM name AS STRING
    DIM age AS INTEGER

    SUB Init(personName AS STRING, personAge AS INTEGER)
        name = personName
        age = personAge
    END SUB

    SUB Introduce()
        PRINT "I am ${name}, age ${age}"
    END SUB

    FUNCTION Birthday() AS INTEGER
        age = age + 1
        RETURN age
    END FUNCTION
END CLASS

DIM student = NEW Person("Anika", 10)
student.Introduce()
PRINT "After birthday: ${student.Birthday()}"
student.Introduce()
