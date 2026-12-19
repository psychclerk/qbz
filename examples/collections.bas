' Lists and dictionaries
DIM names AS LIST = ["Anika", "Aarav", "Riya"]
names.ADD("Kabir")
names.SORT()
FOR EACH n IN names
    PRINT n
NEXT n
PRINT "length: ${names.LENGTH}"
PRINT "first: ${names[0]}"

DIM person AS DICT
person.ADD("name", "Anika")
person.ADD("age", 10)
PRINT person["name"]
PRINT person.age
PRINT "keys: ${person.LENGTH}"
