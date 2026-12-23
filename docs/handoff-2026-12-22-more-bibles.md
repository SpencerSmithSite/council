# Handoff: four more English Bibles, 2026-12-22

Prepared in a cloud session, which doesn't have the full corpus (issue 214).
Loaded and packed on Captain's Mac the same day. **Not published yet, and the app
check is not finished:** see *Left to do*.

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
- *About this verse* is offered in Young, Darby and Webster from the next app
  release (`kjvNumberedBibles`, both apps). Not in the Geneva, which divides
  parts of Job and a few other chapters differently.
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
- Young's Romans 8:39 and Darby's Numbers 16:27 read right, and search finds
  both word for word;
- Darby's Psalm 119, John 1 and Romans 3 look right;
- About This Verse opens in Young's, and is offered in Darby;
- a King James highlight made before the install is unchanged in the app's data.

Once, search showed results for slightly less than the line typed, with Return
pressed straight after typing. Typing it again was right. Cause not looked into.

## Left to do

1. Finish the app check: Webster and the Geneva in the reader and in search,
   About This Verse shown in Webster and **not** in the Geneva, and Young's
   Psalm 119 and John 1.
2. Publish `dist/corpus-v23` as the GitHub release `corpus-v23`, marked latest.
3. Then the changelog entry and the website's catalogue. The verse sheet's index
   needs no rebuild: Bibles have no rows in it.

- **The text corrections** (`docs/handoff-2026-12-22-text-corrections.md`, on
  pull request 317) also add new ids after 216589. Whichever is loaded second
  must start from the corpus and the id ledger the first one left, and its ids
  move up. The Bibles only append, so they can be published as packs alone; the
  corrections need an app release.

## Tested

- Each units file has the source file's words, all of them and no others, apart
  from the 22 Hebrew letters of Psalm 119, "god[dess]" joined in Young,
  "toAsaph" mended in the Geneva, and the 16 slips below.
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

- The full corpus, embeddings and packs, and reading them in either app.
- The Geneva's words against a printed copy: its old spelling hides slips from
  the check used on the other three.

## Left open

- **Old spelling in the Geneva.** Search's table of spellings knows 378 words.
  With it, 88% of the Geneva's words match a modern Bible's; "dauid", "downe"
  and "shalbe" are among those that don't, so a modern phrase finds a Geneva
  verse less often than it should. Adding words means a new table version in
  both apps.
- The Clementine Vulgate and the Geneva text of 1560: see `SOURCES.md`.
