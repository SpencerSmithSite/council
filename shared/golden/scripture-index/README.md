# Verse sheet fixtures

`scripture-index.json` holds both apps to one answer to "what does the library
say about this verse?". The Flutter look-up is
`lib/src/services/scripture_index.dart`, checked by
`test/scripture_index_golden_test.dart`; the Swift one is
`apple/CouncilCore/Sources/CouncilCore/Reading/ScriptureIndex.swift`, checked
by `ScriptureIndexGoldenTests.swift`. How the index itself is made from the
corpus is `tools/build_scripture_index.py`, checked by
`tools/test_ingesters.py`.

| Field | Meaning |
|---|---|
| `sources`, `units` | A small library. `type` is a source type's slug, null for none. |
| `refs` | The index: chapter key (book × 1000 + chapter), first verse, last verse, kind (0 comments on it, 1 cites it), unit, UTF-16 offset. One names unit 999, which isn't installed. |
| `links` | Related verses: verse (book × 1000000 + chapter × 1000 + verse), rank, and the first and last verse it links to. |
| `titles` | A Bible chapter's title and a verse number, and the `key` they make (`[book, chapter, verse]`, or null) with its `display`. With `numbers`, a Bible's slug, a chapter past the King James's last counts where that Bible's table has it: Joel 4 in the Septuagint. |
| `lookups` | A verse's `key`, and the works `expected` for it, in order. With `numbers`, a Bible's slug, the `key` is counted as that Bible counts (`shared/golden/verse-numbers`); without, as the King James does. |
| `related` | A verse's `key` and the source id of the `bible` it is read in, and the related verses `expected`, strongest first. One the Bible hasn't got is left out; a run gives whole verses until 240 UTF-16 units are reached. `numbers` as for `lookups`, for the `key` and the references both. |

The rules the expected lists show:

- A work appears once. If any section comments on the verse, the work is a
  commentary and only those sections count.
- `best` is the section nearest the point: on verses rather than the whole
  chapter, then on the fewest verses, then the latest start, then the first in
  reading order.
- Groups come in the order commentaries, standards (creed, confession,
  catechism, council), Fathers, others. Standards sort by type then title,
  commentaries by title, the rest by the number of sections, most first, then
  title. Titles compare by UTF-16 code unit.
- A verse that the King James hasn't got has neither works nor related verses,
  and a psalm's title has the works on the whole psalm.
- A line with a letter ("21a. ...") goes with the verse before it in a related
  verse's words. In a passage that is cited it doesn't: Joshua 9:2 is verse 2
  alone (`shared/golden/bibles`).
- A verse with the words of two King James verses has the works and the related
  verses of both, the strongest of each first and none of them twice.

## Regenerating and verifying

```sh
flutter test test/scripture_index_golden_test.dart                                   # verify
flutter test test/scripture_index_golden_test.dart --dart-define=UPDATE_GOLDENS=true # rewrite outputs
```
