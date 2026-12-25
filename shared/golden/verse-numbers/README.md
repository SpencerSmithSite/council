# Verse number fixtures

`verse-numbers.json` holds both apps to one answer to "which King James verse
is this?" (issue 323). The Flutter side is
`lib/src/services/verse_numbers.dart`, checked by
`test/verse_numbers_golden_test.dart`; the Swift one is
`apple/CouncilCore/Sources/CouncilCore/Reading/VerseNumbers.swift`, checked by
`VerseNumbersGoldenTests.swift`. The table itself is `shared/verse-numbers.json`,
which `tools/verse_numbers.py` checks against the Bibles' words and generates
into both apps.

Verses are `[book, chapter, verse]`, books 1 to 66 in the King James order, and
Bibles are source slugs.

| Field | Meaning |
|---|---|
| `bibles` | Whether the verse sheet is `offered` in a work: only in a Bible whose every verse has been matched. |
| `verses` | A Bible's verse, the `kingJames` verses it is, and how the sheet's second line writes them (`display`, null where the number is the same). |
| `kingJames` | A King James verse, and the Bible's verses that have its words (`here`), none where it hasn't got them. |
| `references` | A King James reference as it is written, and where the Bible has it (`here`, or null). |

The rules the fixture shows:

- A verse with the words of two King James verses is both, in order.
- A King James verse divided between two verses is found in both.
- A number the Bible hasn't got is never given as a place in it.
- A run runs from the first to the last verse that has any of it. Where part of
  a run has moved to an earlier chapter (Romans 16:25-27 in the World English),
  the run is what is left where it begins.

## Regenerating and verifying

```sh
flutter test test/verse_numbers_golden_test.dart                                   # verify
flutter test test/verse_numbers_golden_test.dart --dart-define=UPDATE_GOLDENS=true # rewrite outputs
```
