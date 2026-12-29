# Pasted passage fixtures

`pasted.json` holds both apps to one reading of a question that has a passage
pasted into it: which passage that is, which words are the reader's own, whom
those name, and what Ask answers from.

The Flutter side is `lib/src/services/search/pasted_text.dart` and
`DatabaseService.searchForRAG`, checked by `test/pasted_text_golden_test.dart`.
The Swift side is `PastedText` and `Retrieval.searchForRAG`, checked by
`PastedTextGoldenTests.swift`.

| Field | Meaning |
|---|---|
| `traditions`, `sources`, `units` | A small library. The words are the works' own, from the bundled King James and the units files in `tools/data/`, cut short; only the lesson of the Baltimore Catechism is made up, to have a later work quote an earlier one. |
| `cases` | A `question` to Ask, `why` it is here, and `within`, the id of the work the reader chose to keep to, if any. |
| `probes` | The FTS5 phrases looked for (`PastedText.probes`). |
| `covers` | For each unit that holds a run of the question: which `words` of it, as inclusive runs of positions counted from 0, which of those are `counted` towards how much it holds, and from where to where in the unit, in UTF-16 code units (`PastedText.cover`). |
| `chosen` | The units that hold what was pasted, best first (`PastedText.choose`). |
| `own`, `all` | What is left of the question without what looks pasted, and without only what certainly is (`PastedText.ownWords`). |
| `names` | Whom those name (`PastedText.named`, its `labels`). |
| `bibles`, `absent` | The Bibles the question is answered from (`biblesAnswering`), and the passages it cites that they haven't got (`passageNotFound`), or null. |
| `ask` | What `searchForRAG(question, limit: 6)` returns, with no semantic ranking: the `unit`, whether it is only `askedAbout`, and the `length` and first 60 code units (`head`) of its text. |

`letters.json` is every character that has a small letter in Dart (`small`: the
first and last of a range, the step between them, and what to add for the small
one) and every one that is part of a word (`words`: ranges). The Dart virtual
machine has the case tables of Unicode 5.1 and the letters of Unicode 16,
whatever the device has, and the Swift side keeps to the same ones.

To add a case, write its `why`, `question` and `within`. Then let the Flutter
side write every `expected`, and read the diff:

```sh
UPDATE_PASTED_GOLDEN=1 flutter test test/pasted_text_golden_test.dart
```
