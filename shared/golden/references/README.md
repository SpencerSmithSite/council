# Bible reference fixtures

`references.json` holds both apps to one reading of a typed Bible reference
("Romans 3:28", "Ps 23", "1 Cor 13:4-7"). The Flutter parser is
`lib/src/services/scripture_reference.dart`, checked by
`test/scripture_reference_test.dart`; the Swift one is
`apple/CouncilCore/Sources/CouncilCore/Reading/ScriptureReference.swift`,
checked by `ScriptureReferenceTests.swift`.

| Field | Meaning |
|---|---|
| `pattern` | The regular expression's core, as both apps build it from the book table: aliases longest first, then alphabetical, spaces as `\s+`. Both apps wrap it the same way (a letter-or-digit boundary each side for `findAll`, `^\s*` … `[.?!]?\s*$` for `parse`) and match case-insensitively. |
| `books` | The 66 books in order: the name the bundled KJV titles its chapters with, the number in front (`1 Samuel`), the chapter count, and the aliases a reader may type. A numbered book's aliases are its stem's and need the number. |
| `parse` | A string, and what `parse` makes of it as a whole: the reference, or `null`. |
| `findAll` | A sentence, and every reference `findAll` finds in it, in order. |

Each reference is `book`, `chapter`, `verse` (null for a whole chapter),
`endChapter` (set only for a run into a later chapter), `endVerse` (set only
when the run ends elsewhere than it starts) and `display`, the reference as it
is written back to the reader (en dash in ranges, "Psalm" for one psalm, a
lone number in a one-chapter book is a verse: "Jude 5").

Edit the cases by hand, or regenerate the whole file from the Dart parser and
read the diff. A change to the parser changes both apps and this file
together.
