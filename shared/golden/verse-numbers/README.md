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
- A verse the King James hasn't got (Daniel 3:24-90 in the Douay-Rheims) is no
  King James verse, and has no `display`.
- A psalm's title that is a verse of its own is the King James's verse 0: "The
  title of Psalm 51". What treats the whole psalm is found by it.
- A run goes on from where its first verse is, through the verses that are in it
  and any between them that the Bible adds or skips. Where a part has moved away
  (Romans 16:25-27 in the World English, 1 Kings in the Septuagint), the run is
  what is left where it begins.
- A run goes on into the next chapter where that chapter's first verse is in it:
  Psalm 116 is Psalms 114 and 115 in the Greek numbering.

Both test files also hold this table to the rule that Ask has for the Psalms
(`psalm_numbering.dart`, `PsalmNumbering.swift`): the verses that Ask quotes for
a psalm have to be the ones this table gives. Two halves of verses are not,
Psalm 4:6 and 4:7 in the Douay-Rheims, and the tests name them.

## Regenerating and verifying

```sh
flutter test test/verse_numbers_golden_test.dart                                   # verify
flutter test test/verse_numbers_golden_test.dart --dart-define=UPDATE_GOLDENS=true # rewrite outputs
```
