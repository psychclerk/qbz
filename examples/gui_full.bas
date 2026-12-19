' Comprehensive GUI demo: controls, colors, horizontal layout

DIM scores AS LIST = []

WINDOW "QBZ GUI Demo"

GUI.VERTICAL
    GUI.LABEL "Player Registration"
    GUI.LABEL title
    title.TEXTCOLOR = RED

    GUI.HORIZONTAL
        GUI.TEXTBOX name, "Name"
        GUI.NUMBERBOX age, "Age"
    GUI.END

    GUI.DROPDOWN level, ["Beginner", "Advanced"]
    GUI.CHECKBOX active, "Active player"

    GUI.HORIZONTAL
        GUI.PROGRESS bar, 30
        GUI.SLIDER speed, 50
    GUI.END

    GUI.BUTTON "Add", AddPlayer

    GUI.LISTBOX players, []
    GUI.TEXTAREA notes, "Notes"

    GUI.LABEL status
GUI.END

SUB AddPlayer()
    IF name.TEXT = "" THEN
        COLOR RED
        status.TEXT = "Name is required"
        title.TEXT = "Registration incomplete"
        RETURN
    END IF

    scores.ADD(name.TEXT + " (age " + age.TEXT + ", " + level.TEXT + ")")
    players.CLEAR()
    FOR EACH s IN scores
        players.ADD(s)
    NEXT s

    bar.VALUE = bar.VALUE + 20
    title.TEXT = "Players added: ${scores.LENGTH}"
    status.TEXT = "Saved ${name.TEXT}"
    notes.TEXT = "Latest: ${name.TEXT}\r\nActive: ${active.CHECKED}\r\nSpeed: ${speed.VALUE}"
    COLOR GREEN
    COLOR RESET
END SUB
