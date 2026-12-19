' QBZ GUI showcase - exercises every GUI feature
' Run: qzb.exe examples\demogui.bas   (Tab / Shift+Tab moves between controls)

DIM registrations AS LIST = []

WINDOW "QBZ GUI Showcase"

GUI.VERTICAL

    GUI.LABEL headline
    headline.TEXT = "GUI showcase - every control"
    headline.TEXTCOLOR = WHITE
    headline.BGCOLOR = DARKBLUE

    GUI.LABEL "Fill the fields, then press Add:"

    GUI.HORIZONTAL
        GUI.TEXTBOX name, "Name"
        GUI.NUMBERBOX age, "Age"
    GUI.END

    GUI.HORIZONTAL
        GUI.DROPDOWN level, ["Beginner", "Intermediate", "Advanced"]
        GUI.CHECKBOX active, "Active"
    GUI.END

    GUI.LISTBOX players, []
    players.TEXTCOLOR = 0
    players.BGCOLOR = LIGHTCYAN

    GUI.TABLE teams, [["Player", "Level"], ["-", "-"]]

    GUI.HORIZONTAL
        GUI.PROGRESS bar, 0
        GUI.SLIDER speed, 40
    GUI.END

    GUI.TEXTAREA notes, "Notes"

    GUI.BUTTON "Add", AddPlayer
    GUI.BUTTON "Clear", ClearAll

    GUI.LABEL status
    status.TEXTCOLOR = BLACK
    status.BGCOLOR = LIGHTGRAY

GUI.END

SUB AddPlayer()
    IF name.TEXT = "" THEN
        headline.TEXT = "Name is required"
        headline.TEXTCOLOR = WHITE
        headline.BGCOLOR = RED
        status.TEXT = "Add cancelled"
        RETURN
    END IF

    registrations.ADD(name.TEXT)

    players.CLEAR()
    FOR EACH who IN registrations
        players.ADD(who)
    NEXT who

    teams.CLEAR()
    teams.ADD(name.TEXT + ", " + level.TEXT)
    teams.ADD("speed " + STRING.TOSTRING(speed.VALUE))

    bar.VALUE = bar.VALUE + 25
    IF bar.VALUE > 100 THEN
        bar.VALUE = 0
    END IF

    notes.TEXT = "Registered ${name.TEXT}" + STRING.REPEAT("\n-", 20) + "\n"
    notes.TEXT = notes.TEXT + "age ${age.VALUE}, level ${level.TEXT}\n"
    notes.TEXT = notes.TEXT + "active: ${active.CHECKED}, speed: ${speed.VALUE}\n"
    notes.TEXT = notes.TEXT + "total: ${registrations.LENGTH}"

    headline.TEXT = "Players registered: ${registrations.LENGTH}"
    headline.TEXTCOLOR = WHITE
    headline.BGCOLOR = DARKBLUE
    status.TEXT = "Saved ${name.TEXT} (${level.TEXT})"
    status.BGCOLOR = LIGHTGREEN
END SUB

SUB ClearAll()
    registrations.CLEAR()
    players.CLEAR()
    teams.CLEAR()
    teams.ADD("Player, Level")
    teams.ADD("-, -")
    bar.VALUE = 0
    name.TEXT = ""
    age.VALUE = 0
    notes.TEXT = ""
    headline.TEXT = "Cleared"
    headline.BGCOLOR = LIGHTGRAY
    headline.TEXTCOLOR = BLACK
    status.TEXT = "All cleared"
    status.BGCOLOR = LIGHTRED
END SUB
