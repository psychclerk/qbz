' Student registration (spec section 28) on the console runtime

DIM students AS LIST = []

WINDOW "Student Registration"

GUI.VERTICAL
    GUI.LABEL "Student Registration"

    GUI.TEXTBOX name, "Enter name"
    GUI.NUMBERBOX age, "Enter age"

    GUI.BUTTON "Save", SaveStudent

    GUI.LABEL status
GUI.END

SUB SaveStudent()

    IF name.TEXT = "" THEN
        COLOR RED
        status.TEXT = "Please enter a name"
        COLOR RESET
        RETURN
    END IF

    DIM student AS DICT

    student.ADD("name", name.TEXT)
    student.ADD("age", age.VALUE)

    students.ADD(student)

    COLOR GREEN
    status.TEXT = "Student saved"
    COLOR RESET

END SUB
