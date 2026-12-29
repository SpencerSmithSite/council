# Golden author pages

What an author's page holds: the Flutter app's `LibraryAuthor`
(`lib/src/services/search/library_author.dart`) and the Apple app's port of it
(`apple/CouncilCore/Sources/CouncilCore/Search/LibraryAuthor.swift`), held to
the same answers so that both apps list the same authors with the same works.

- `catalogue.json`: **input.** A small catalogue in the shape of
  `assets/pack_catalogue.json`, written by hand. Its works are arranged to make
  the awkward cases and are not a record of what the library holds.
- `authors.json`: the cases. Each `result` and the `comment` at the top are
  **generated**; everything else is input.

| Kind | Input | Result |
|---|---|---|
| `pageNames` | an author as a source credits them | the name their page has, or null where there is none (a collection's placeholder, "Anonymous", a Bible credited to itself) |
| `writers` | a work's `sources.id` and the author a source credits it to (`title` is for the reader; nothing goes by it) | whose page it belongs on: that author, or for a work with none recorded, the one `LibraryScope.uncredited` gives it, or null |
| `names` | the shelf | everyone with a page, in order |
| `matching` | what a reader types, and the `names` to look among (those of the catalogue, if none are given) | the authors it names |
| `authors` | an author, the shelf | their page: dates, Council's note, traditions, the ids of the works on the shelf in order, and the works that aren't under the collections that would bring them; or null |

A work in `elsewhere` with a null `pack` is in no collection.

## Regenerating and verifying

Add a case with its input fields only, then:

```sh
flutter test test/library_author_golden_test.dart                                   # verify
flutter test test/library_author_golden_test.dart --dart-define=UPDATE_GOLDENS=true # rewrite results
```

Never edit a result by hand. The Apple side reads the same files in
`LibraryAuthorTests`. Both sides also check the catalogue the app ships: every
work it credits to an author with a page is on that page, in a collection that
holds it, every work in the table of those with no author recorded is still in
the library without one, and every work the library records no author for is
among `writers`: a new one fails until somebody adds a case for it, saying whose
page it is on or that it is on none.
