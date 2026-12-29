# Named Bible fixtures

`bibles.json` holds both apps to one reading of a question, a search or a pin
that names a Bible: which Bibles it means, which words are left to search with,
and which passages it is shown.

The Flutter side is `_Bible` in `lib/src/services/search/entity_recogniser.dart`,
`lib/src/services/psalm_numbering.dart` and `DatabaseService` (`namedScripture`,
`searchedPassage`, `passageToPin`), checked by `test/bibles_golden_test.dart`. The
Swift side is `NamedBible`, `PsalmNumbering` and the same functions of
`Retrieval`, checked by `BiblesGoldenTests.swift`.

| Field | Meaning |
|---|---|
| `sources`, `units` | A small library: the ten English Bibles with a few chapters each, and two other works. The Bibles' words are their own, from the bundled King James and the units files in `tools/data/`; most chapters hold only the verses that the cases need, and the Psalms are whole, because their verses are counted. |
| `ask` | A question to Ask, and `within`, the id of the work the reader chose to keep to, if any. `bibles` is `RecognisedEntities.bibles`, in the question's order; `sourceIds` what the answer is kept to, ascending; `words` what is searched for (`scopedTerms`); `passages` what leads the passages; `lacking` what Ask says that a Bible named hasn't got, or nothing. |
| `search` | What is typed into Search, and the passage it goes straight to, or `null` when it is searched for as words. |
| `pin` | A question being typed, and the passage that its first reference pins. |

A passage is its `unit`, the `reference` as its own Bible numbers it, and the
`verses` it is cut to (`null` where the whole of the unit is shown, which here may
be only a few verses of its chapter).

To add a case, write its `query` (or `text`, or `question`) and `within`. Then let
the Flutter side write every `expected`, and read the diff:

```sh
UPDATE_BIBLES_GOLDEN=1 flutter test test/bibles_golden_test.dart
```

Both tests also ask every question with a curly apostrophe, which has to give the
same answer.
