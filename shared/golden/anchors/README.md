# Golden annotation-anchoring fixture

`anchors.json` records where the Flutter reader's
`lib/src/reader/annotation_anchors.dart` puts saved highlights and notes when a
passage's text may have changed under them. The SwiftUI app ports that file to
`CouncilCore/Reading/AnnotationAnchors.swift` and has to reproduce this file
exactly (`AnchorsGoldenTests`). The Flutter side is held to it by
`test/anchors_golden_test.dart`, which writes it.

Why it matters: highlights and notes are stored as UTF-16 offsets into a content
unit, and `tools/correct_in_place.py` corrects a unit's text keeping its id.
Corpus v19 corrected 27,109 units that way. Run over every one of them, with
911,047 annotations made on the text before (every twelfth segment, alone, in a
run of three and with a gap), the stored offsets alone would have painted the
wrong segments for 717,114 of them. Anchoring by quote put 910,118 of the
911,047 right; nearly all the rest are quotes with a piece that has no letters
at all (`____`, `(5.)`), which can't be looked for.

Both apps write back the offsets they settle on, so they must settle on the
same ones.

## Regenerating and verifying

```sh
flutter test test/anchors_golden_test.dart                                   # verify
flutter test test/anchors_golden_test.dart --dart-define=UPDATE_GOLDENS=true # rewrite outputs
```

The inputs are fixed: hand-written cases first, then (ids `v19-*`) units of the
real corpus as they read after the v19 corrections, each with annotations made
by the segmenter on the same unit as it read before them. The v19 cases were cut
once from the corpus before and after (`assets/theology.pre-v19.db.presafe` and
`assets/theology.db` on the machine that built it): one short unit from each of
24 sources whose letters didn't change, and the first ten short units whose
words did. To add a case, add its inputs by hand and run the update test.

## Format

`cases` is a list of `{id, why, content, annotations}`. `content` is the
passage as it reads now. Each annotation is `{start, end, quote, result}`:
`start`, `end` and `quote` as stored (`quote` may be `null`, as a note's can be),
and `result` one of

| `result` | Meaning |
|---|---|
| `"inPlace"` | The stored offsets are still right. Nothing is written. |
| `[start, end]` | The quote is now here. Painted here and written back. |
| `"lost"` | The quote isn't in the passage. Not painted; the row is left as it is. |

## The rules (what the Swift port must do)

1. **Letters only.** Text is compared as the sequence of its UTF-16 code units
   that are letters: `A–Z`, `a–z`, and any unit from U+00C0 up except `×`
   (U+00D7), `÷` (U+00F7), U+2000–U+2BFF, U+3000–U+303F, U+FE10–U+FE1F,
   U+FE30–U+FE6F, U+FEFF and U+FF00–U+FF20. Decided per code unit, with no
   Unicode tables; both halves of a surrogate pair count. So spacing,
   punctuation, digits (and with them verse numbers) never matter.
2. **Pieces.** The quote is cut at every `…` (U+2026) into pieces, the gaps
   `quoteFor` marks. Pieces with no letters are dropped. No pieces left: the
   result is `inPlace` when `0 <= start < end <= length` and some segment
   overlaps `start..<end`, else `lost`.
3. **In place** when `start` is some segment's `start`, `end` is some segment's
   `end`, `0 <= start < end <= length`, and the letters of `start..<end` are
   exactly the pieces: the first at the beginning, the last at the end, each
   middle one at its earliest after the one before and ending no later than
   where the last begins.
4. **Search.** Otherwise every candidate is collected, as letter-index ranges
   in the whole passage: for each occurrence of the first piece, the middle
   pieces each at their earliest after the previous one, then every occurrence
   of the last piece at or after that (for one piece, just the piece itself).
   A candidate is *aligned* when its first letter is the first letter of some
   segment and its end is the end of some segment's letters (segments with no
   letters are skipped). With `near` = the number of letters before the stored
   `start` and before the stored `end`, the best candidate is aligned if any
   is, then has the smallest `|start − near.start| + |end − near.end|`, the
   first in collection order winning ties.
5. **Edges.** With no candidate, take `edge` = 32 when the quote has 64
   letters or more, else half its letters (rounded down) but at least 12.
   `head` is the first `edge` letters of the first piece (all of it if
   shorter) and `tail` the last `edge` of the last piece. Pairs
   of a head occurrence and a tail occurrence at or after it, spanning between
   half and twice the quote's total letters (`2·span >= total` and
   `span <= 2·total`), are candidates chosen between as in 4. If there are none,
   each head occurrence with the end `total` letters later (capped at the
   passage's letters) is; failing that, each tail occurrence with the start
   `total` letters earlier (floored at 0). Nothing found: `lost`. Collection
   order: heads outer, tails inner.
6. **Snap.** The letter range becomes UTF-16 offsets (first letter's offset,
   one past the last letter's), then the first and last segments overlapping
   it give `[first.start, last.end]`. None: `lost`. Equal to the stored
   offsets: `inPlace`.
