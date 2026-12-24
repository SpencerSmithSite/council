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
words did. The `verses-geneva-*` cases are chapters
of the Geneva Bible as corrected in December 2026, with marks made on the text of
corpus v23 that went to the wrong verse or were lost by an earlier rule: sixteen
of one, two or three neighbouring verses, from when only the quote was gone by
(issue 325), marks with a gap from the same chapters, and marks on verses far
apart in four letters whose end notes were taken out. Their results are also
checked against the page itself. `test/geneva_marks_test.dart` makes every verse
and every pair of verses in every corrected chapter, which is too many to keep
here. To add a case, add its inputs by hand and run the update test.

## Format

`cases` is a list of `{id, why, content, annotations}`. `content` is the
passage as it reads now. Each annotation is `{start, end, quote, reference,
title, result}`: `start`, `end`, `quote` and `reference` as stored (`quote` may be
`null`, as a note's can be, and `reference` is left out where there is none, as is `title`, the title of the
passage), and `result` one of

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
   where the last begins. This settles it at once when a segment without a number
   lies within `start..<end`: such a mark has only a title for a reference.
   Otherwise rule 4 comes first: verses that read exactly as the quote does are
   taken even from here, because a refrain can have come to stand at the stored
   offsets. If rule 4 names no such verses, the mark stays.
4. **Verses.** The reference names verses in a list of numbers as `referenceFor`
   writes them: one to three ASCII digits, or two such numbers joined by an en
   dash (every number from the first to the last), set apart by a comma and a
   space, and always counting up. A list with a range or a number that doesn't
   count up names none. With a title (trimmed as Dart's `trim` does, and not empty)
   the reference must be the title, code unit for code unit, then a colon, then
   the list and nothing else; so the title alone names none, whatever numbers it
   ends in. Without one, the list is the whole reference or what follows its last
   colon. Each number must be that of exactly one segment. The *place* is `[start
   of the first of those segments on the page, end of the last]`.

   Compare the letters of those segments, one after another in the order of the
   page (`now`), with the letters of the pieces, one after another (`then`), by
   their runs of three letters; `shared` counts the runs of one that find an equal
   run of the other not yet taken.
   - If `now` and `then` are the same letters, the result is the place.
   - Otherwise, if rule 3's test holds at the stored offsets, the result is
     `inPlace`.
   - Otherwise they must *read alike*: of the two, `longer` is cut to its first
     `2·shorter` letters, or to its last, if it has more than that, and either way
     `2·shared >= shorter - 2`, with `shorter` at least 3. If they don't, the
     reference says nothing.
   - Look for the quote by rules 5 to 7. If the result passes rule 3's test, so
     that it has the whole quote, call it `whole`. It is the result in two cases.
     First, if it overlaps the place, and the quote has one piece or the named
     segments are neighbours. Second, if `now` and `then` don't *read closely*:
     `4·shared >= 3·(longer − 2)`, with `longer` not cut.
   - Otherwise the result is the place.

   A place or `whole` equal to the stored offsets is `inPlace`. The reader writes
   the reference and the quote together, from the same verses, so they should never
   disagree; the last rules say what happens if they do. The quote decides, except
   against verses that still have three quarters of it, because then the quote's
   other place is a refrain (Psalm 107:6 and 13). Which of the two is nearer the
   stored offsets says little once enough text before them has changed.
5. **Search.** Otherwise every candidate is collected, as letter-index ranges
   in the whole passage: for each occurrence of the first piece, the middle
   pieces each at their earliest after the previous one, then every occurrence
   of the last piece at or after that (for one piece, just the piece itself).
   A candidate is *aligned* when its first letter is the first letter of some
   segment and its end is the end of some segment's letters (segments with no
   letters are skipped). With `near` = the number of letters before the stored
   `start` and before the stored `end`, the best candidate is aligned if any
   is, then has the smallest `|start − near.start| + |end − near.end|`, the
   first in collection order winning ties.
6. **Edges.** With no candidate, take `edge` = 32 when the quote has 64
   letters or more, else half its letters (rounded down) but at least 12.
   `span` is the quote's letters, or for a quote of more than one piece the
   letters between the stored `start` and `end` (`near.end − near.start`) if that
   is more, since the quote leaves out what was skipped.
   `head` is the first `edge` letters of the first piece (all of it if
   shorter) and `tail` the last `edge` of the last piece. Pairs
   of a head occurrence and a tail occurrence at or after it, spanning between
   half the quote's total letters and twice `span`, are candidates chosen between
   as in 5. If there are none, take the best (as in 5) of the head occurrences,
   each with the end `span` letters later (capped at the passage's letters), and
   the best of the tail occurrences, each with the start `span` letters earlier
   (floored at 0). With both, the result is the head's, unless its start is no
   segment's first letter and the tail's shares more runs of three letters with the
   pieces' letters, one piece after another (`shared` in rule 4): then it is the
   tail's. An opening found inside a segment is likely words that were moved, such
   as a footnote that stood at the front of the paragraph.
   Nothing found: `lost`. Collection order: heads outer, tails inner.
7. **Snap.** The letter range becomes UTF-16 offsets (first letter's offset,
   one past the last letter's), then the first and last segments overlapping
   it give `[first.start, last.end]`. None: `lost`. Equal to the stored
   offsets: `inPlace`.
