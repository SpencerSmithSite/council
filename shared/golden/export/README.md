# Golden notes-export fixture

`export.json` records the Markdown file the Flutter app's
`lib/src/services/notes_export.dart` writes when the reader exports their
notes, highlights and bookmarks. The SwiftUI app ports it as `NotesExport` in
`CouncilCore/UserData/NotesExport.swift` and has to reproduce each file
exactly (`NotesExportGoldenTests`). The Flutter side is held to it by
`test/notes_export_golden_test.dart`, which writes it.

Why it matters: the file is the reader's only copy of their notes outside the
app, and the same reader may export from a phone and from a laptop. The two
should read the same.

## Regenerating and verifying

```sh
flutter test test/notes_export_golden_test.dart                                   # verify
flutter test test/notes_export_golden_test.dart --dart-define=UPDATE_GOLDENS=true # rewrite outputs
```

The inputs are hand-written. To add a case, add its inputs by hand and run the
update test.

## Format

`cases` is a list of `{id, why, exportedAt, notes, highlights, bookmarks,
filename, markdown}`. `notes` and `highlights` are rows of the user database's
tables, column for column; `bookmarks` are entries as stored under the
`bookmarks` preference. Every timestamp is in the local format both apps
write (no zone), and both tests read it in the device's time zone, so the
dates printed don't depend on where the test runs. `filename` and `markdown`
are the outputs.
