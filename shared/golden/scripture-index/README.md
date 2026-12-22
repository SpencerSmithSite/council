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
| `titles` | A Bible chapter's title and a verse number, and the `key` they make (`[book, chapter, verse]`, or null) with its `display`. |
| `lookups` | A verse's `key`, and the works `expected` for it, in order. |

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

## Regenerating and verifying

```sh
flutter test test/scripture_index_golden_test.dart                                   # verify
flutter test test/scripture_index_golden_test.dart --dart-define=UPDATE_GOLDENS=true # rewrite outputs
```
