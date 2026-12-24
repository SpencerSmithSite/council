# Handoff: four more English Bibles, 2026-12-22

Prepared in a cloud session, which doesn't have the full corpus (issue 214).
Loaded and packed on Captain's Mac the same day, and **published 2026-12-23
(04:07 UTC) as `corpus-v23`**, the latest release, on Captain's approval.

## Done

| Work | Units file | Source |
|---|---|---|
| Young's Literal Translation | `engylt_units.json` | <https://ebible.org/Scriptures/engylt_usfm.zip> |
| Darby Translation | `engDBY_units.json` | <https://ebible.org/Scriptures/engDBY_usfm.zip> |
| Webster's Revision | `engwebster_units.json` | <https://ebible.org/Scriptures/engwebster_usfm.zip> |
| Geneva Bible (1599) | `enggnv_units.json` | <https://ebible.org/Scriptures/enggnv_usfm.zip> |

- Each is 1,189 chapters, in the same units, titles and order as the King James.
- `tools/data/packs.json`: a fragment and a collection each. The fragments claim
  their work by title, so another work by Darby or Webster isn't drawn in.
- *About this verse* is offered in Webster from the next app release
  (`kjvNumberedBibles`, both apps). Not in the Geneva, which divides parts of Job
  and a few other chapters differently, nor in Young or Darby, which have the King
  James's numbers but not always its verses (see *After the review*).
- What was taken out of the text, and what is inferred about the editions:
  *Scripture* in `SOURCES.md`.

## Loaded and packed, 2026-12-22

Built in `~/Programming/council/more-bibles` from a copy of the corpus behind
`corpus-v22`, with the 16 text corrections in.

| Work | Source id | Unit ids | Chunks | Pack |
|---|---|---|---|---|
| Young's Literal Translation | 1801 | 216590 to 217778 | 3,932 | 2,476,938 bytes |
| Darby Translation | 1802 | 217779 to 218967 | 3,903 | 2,486,796 bytes |
| Webster's Revision | 1803 | 218968 to 220156 | 3,900 | 2,472,678 bytes |
| Geneva Bible (1599) | 1804 | 220157 to 221345 | 3,980 | 2,523,241 bytes |

- The corpus is now 914 works and 142,986 units. All 15,715 new chunks have
  vectors, and there are 4,419 new tags. All 16 corrected verses read right.
- **Existing text is untouched:** no earlier row of the sources, units, tags,
  chunks or vectors is missing or changed. `--replace-published` was not used.
- **Id space 4, only appended; the migration map is empty.** 60 fragments, 49
  collections.
- `audit_corpus.py`: 125,319 units primary text (87.6%). One earlier verdict
  changed: King James Psalm 150 went from "unknown" to "summary", because
  Webster's has the same words. `audit_completeness.py`: 0 of 914 (its New
  Advent part was skipped, with no download cache). `prune_unprovenanced.py`:
  nothing to remove.
- The bundled core is unchanged. The build rewrote `assets/theology.db.gz` with
  the same King James text, a longer genre list and two vectors that differ by
  rounding, so the committed file was restored.
- The build also reordered works that share a title in the catalogue's
  `f-fathers-rest` entry. The committed order was put back, so the catalogue
  only gains the four Bibles.
- **Release folder: `dist/corpus-v23`** (git-ignored), 60 fragments and
  `manifest.json`, whose sha256 starts `47181268`. The 56 `corpus-v22` files are
  there byte for byte with their old manifest entries, checked against the
  published manifest. Every file matches by size and sha256.

### Checked in the iPhone simulator

In a separate test copy reading `dist/corpus-v23`:

- all four are offered and install; only their four files were fetched, and no
  installed collection was offered an update;
- Genesis 1, Psalm 3, Psalm 119, John 1 and Romans 3 look right in each (about a
  screen of each chapter, not every verse);
- Young's Romans 8:39, Darby's Numbers 16:27, Webster's Luke 5:4 and the Geneva's
  Psalm 75:1 read right, and a word-for-word search finds a verse in each;
- About This Verse opens in Young's, Darby and Webster, and is not offered in the
  Geneva;
- a King James highlight made before the install is still in place.

Once in six tries, search showed results for slightly less than the line typed,
with Return pressed straight after typing. Typing it again was right. Cause not
found.

## Left to do

- Merge the website's catalogue (914 works), a pull request in the website
  repository. The verse sheet's index needs no rebuild: Bibles have no rows in it.

- **The Geneva's corrections** (*After the review*, below) go out with the text
  corrections that follow, in the same build and app release.
- **The text corrections** (`docs/handoff-2026-12-22-text-corrections.md`, on
  pull request 317) come next. They start from a copy of this corpus
  (`~/Programming/council/more-bibles/assets/theology.db`) and this id ledger, so
  their first new id is 221346. They change published text, so they need an app
  release.

## After the review, 2026-12-23

A second reviewer read this work after the packs were published. What it found,
and what changed. **None of these changes has reached readers.** The corrected
Geneva is only in `tools/data/enggnv_units.json`, and the app changes wait for the
next release. The last column says who has the fault meanwhile. What was checked
above, in the simulator and against the source file, was the text as published.

| Finding | What was done | Do readers have the fault today? |
|---|---|---|
| The Geneva has lost letters, and has typing slips | 1,032 corrections in 963 verses, each read in print (`tools/data/enggnv_corrections.json`; see `SOURCES.md`) | yes, in `corpus-v23` |
| Fourteen notes on where a letter was written sat in its last verse | taken out by `tools/ingest_usfm.py` | yes, in `corpus-v23` |
| *About this verse* could show another verse's commentaries in Young and Darby | no longer offered in either; issue 323 for mapping the verses, and for a few in Bibles already offered | no, the sheet isn't released |
| "Noah", "young" or "Geneva" in a question named a Bible | a Bible is named by consecutive words of its name or by its translator's surname (`EntityRecogniser`, both apps) | yes, in the released app |
| A passage named with a Bible comes from the King James | issue 324; it was so before this work | yes |
| The tests passed empty and surplus verses | `bible_gaps` reports both, and the Geneva's own numbers are pinned | no |
| The test missed some corrections being undone | it now sees every one | no |
| The README's totals were old | taken from the `corpus-v23` manifest | no |

**Publishing the corrected Geneva.** `enggnv_units.json` is ahead of the published
pack. The change rewrites published text under its own ids, so:

1. On a copy of the corpus, with the text corrections:
   `python3 tools/correct_in_place.py --units tools/data/enggnv_units.json`, read
   the report (the text of 580 of the 1,189 chapters changes, and none is added or
   removed), then again with `--write`.
   Then the remaining steps of *Publishing a corpus change* in `TODO.md`.
2. `build_packs.py` will ask for a new id space (4 to 5). The packs ship with an
   app release that has it, and only on Captain's approval.
3. That release must also have the anchoring by verse number (issue 325, rule 4 in
   `shared/golden/anchors/README.md`). Marks were made on the published text of
   the changed chapters and looked for in the corrected one: every pair of verses,
   however far apart (304,797), every verse and every run of verses (322,046), and
   476,113 marks on three or more scattered verses. All come back on their own
   verses. By their quotes alone, 594 of the first 626,843 would not.
   An earlier check of 65,426 marks took only neighbours and pairs with exactly
   one verse between, and so missed 20 on verses far apart that the rule of the
   time lost. `test/geneva_marks_test.dart` now makes every pair on each run of the
   tests, on the published text of all 580 chapters: `test/geneva_v23.json` has the
   977 lines that differ. After any new correction run `python3
   tools/geneva_v23.py`, which writes that file, and then the test.

## Tested

- Each units file has the source file's words, all of them and no others, apart
  from the 22 Hebrew letters of Psalm 119, "god[dess]" joined in Young,
  "toAsaph" mended in the Geneva, and the 16 slips listed next.
- **Slips in the source files.** 93 suspicious words in Young, Darby and Webster
  were looked up in scans of the printed Bibles. The print differs in 16, which
  `MISPRINTS` in `tools/ingest_usfm.py` corrects. It has the same word in the
  other 77, so those stay. The scans are named under *Scripture* in `SOURCES.md`.
- Verse numbers against the King James: Young and Webster have every one. Darby
  lacks three verses that his translation leaves out. The Geneva numbers 39
  differently.
- Loaded onto a copy of the bundled core: 4,756 units appended after the
  published mark, every King James unit unchanged, then tagged and chunked, each
  assigned to its own pack.
- `tools/test_ingesters.py` (`test_plain_bibles`).

## Not tested

- Reading them on a real device, in the Mac app or in the Flutter app.
- The Geneva's words against a printed copy, beyond the corrections described
  next.

## Left open

- **Old spelling in the Geneva.** Search's table of spellings knows 378 words.
  With it, 88% of the Geneva's words match a modern Bible's; "dauid", "downe"
  and "shalbe" are among those that don't, so a modern phrase finds a Geneva
  verse less often than it should. Adding words means a new table version in
  both apps.
- The Clementine Vulgate and the Geneva text of 1560: see `SOURCES.md`.
