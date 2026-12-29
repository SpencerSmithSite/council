# Bible page layout

`layout.json` holds chapters, the breaks a layout file gives for them, and the
blocks both apps cut them into: paragraphs and lines of poetry (issue 307).

- **Written by** `test/bible_layout_golden_test.dart`, from
  `lib/src/reader/bible_layout.dart`:
  `flutter test test/bible_layout_golden_test.dart --dart-define=UPDATE_GOLDENS=true`.
  The inputs in the file (`id`, `why`, `content`, `check`, `breaks`, `title`,
  `text`) are kept as they are; everything else is rewritten. Add a case by
  adding its inputs: a chapter needs `id`, `why`, `content`, `check` and `breaks`.
- **Checked by** the same test, and by `BibleLayoutGoldenTests` in
  `apple/CouncilCore`.

The files the apps ship are `assets/layout/<source slug>.json`, written by
`tools/build_bible_layout.py`, which documents the format of `breaks`.

A block is `[kind, gap, [segment, from, to], …]`: `from` and `to` are UTF-16
offsets into the segment's text (`shared/golden/segments`). Between one piece
and the next of the same verse there is always exactly one space in the text,
and the offsets leave it out. That space is what a break is drawn in place of,
so no highlight or note moves.

The breaks of Ruth 1, Psalms 23 and 24 and Luke 2 were read by hand from the
Cambridge Paragraph Bible (1873), in two separate machine readings of the
printed page.

Traps: offsets count UTF-16 units; a break inside a verse counts only while the
checksum matches the chapter's text; "Psalms 23" opens as "Psalm".
