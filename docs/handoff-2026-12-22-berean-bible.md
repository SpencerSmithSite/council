# Handoff: the Berean Standard Bible, 2026-12-22

Prepared in a cloud session, which doesn't have the full corpus (issue 306, pull
request 312), then loaded and packed on Captain's Mac the same day.
**Published on 2026-12-22** as `corpus-v22`, which Captain approved. Only the
website's catalogue is left: see *Left to do*.

## Done

| Work | Units | Source |
|---|---|---|
| The Holy Bible: Berean Standard Bible | 1,189 chapters | <https://bereanbible.com/bsb_usfm.zip> |

- `tools/ingest_usfm.py bsb` writes `tools/data/bsb_units.json`, in the same
  chapter units, titles and order as the King James. `--fetch` checks that the
  publisher's terms still give the text to the public domain.
- `tools/data/packs.json`: fragment `f-bible-bsb` and collection `bible-bsb`, a
  download of its own.
- Both apps already offer the verse sheet in it (`kjvNumberedBibles`).
- `SOURCES.md` and `TODO.md` updated; tests in `tools/test_ingesters.py`
  (`test_berean_bible`).

## Decided here

A psalm's title ("A Psalm of David.") stays at the head of verse 1, where the
publisher's file puts it. The other Bibles in the library have no psalm titles.

## Loaded and packed, 2026-12-22

Built in `~/Programming/council/berean-bible` from a copy of the corpus that
corpus-v21 was built from, which matched `id_ledger.json` for all 909 works.

| | |
|---|---|
| Source id | 1800 |
| Unit ids | 215401 to 216589 (1,189) |
| Search chunks | 3,655, all with vectors |
| Tags | 1,178, on 656 chapters |
| Corpus now | 910 works, 138,230 units |

- **Existing text is untouched.** Every earlier row of `sources`,
  `content_units`, `content_tags`, `content_chunks` and `chunk_embeddings` is
  still there, unchanged. `--replace-published` was not used.
- **Id space 4, only appended; the migration map is empty.** The new pack
  installs into any app already on space 4.
- `audit_corpus.py`: 120,922 of 138,230 units primary text (87.5%; 87.4%
  before), and no earlier unit's verdict changed. It marks 105 Berean chapters
  "unknown" for repeated phrases; the other Bibles have 82 to 120 each.
  `audit_completeness.py`: no contents pages; its New Advent part was skipped,
  as there was no download cache. `prune_unprovenanced.py`: nothing to remove.
- **The bundled core is unchanged.** The build rewrote `assets/theology.db.gz`
  with the same King James text, a longer genre list and two search vectors
  that differ by rounding. A core built from the corpus before this load is
  the same, so the Berean didn't cause it. The committed file was restored, as
  after the last load, and `corpusVersion` stays 16.

Where things are, all git-ignored, in `~/Programming/council/berean-bible`:

- corpus: `assets/theology.db`. The corpus before the load is
  `~/Programming/council/gutenberg-library/assets/theology.db`. The
  `theology.db.bak` beside the new one is not that: a later step overwrote it;
- the build: `dist/packs` (56 fragments, 384.2 MB). Don't publish this folder;
- **published as `corpus-v22`: `dist/corpus-v22`** (56 fragments, 384.2 MB, and
  `manifest.json`, whose sha256 starts `9788e5a9`).

### What corpus-v22 holds

- `f-bible-bsb.db.gz` (2.4 MB), new, in its own collection `bible-bsb`.
- The 55 corpus-v21 files byte for byte, with their v21 manifest entries. In
  this build 20 of them came out identical. The other 35 differ only in the
  shared genre list and, in some, the traditions list; their works, text, tags,
  chunks and vectors are the same. They are the 35 that v21 reused from v20.
  The rebuilt files are not used, so readers aren't offered an update that
  changes nothing.
- The manifest is v21's with the new fragment and collection added, and nothing
  else changed. The *Creeds and Confessions* description was reworded in
  `packs.json` after v21 was built, so the manifest still has v21's wording.

Every file matches the manifest by size and sha256, and every collection's
fragments are there.

## Published

`corpus-v22` is the repository's latest release: 57 files, compared with the
folder by size and checksum while it was still a draft. Afterwards the manifest,
the Berean and one unchanged pack were downloaded through the public link and
matched.

## Left to do

Merge the website's catalogue, spencersmith.site pull request 73. It was written
with:

```bash
python3 tools/export_catalogue.py --out <site>/public/council/assets/data/sources.json
```

The verse sheet's index needs no rebuild: Bibles have no rows in it.

The changelog entry is in `[Unreleased]`.

## Tested

- Loaded onto a copy of the bundled core: 1,189 units appended after the
  published mark, every existing unit unchanged, slug
  `the-holy-bible-berean-standard-bible`, then tagged and chunked.
- Every chapter present and in order; the only verses missing are the sixteen
  the translation leaves out; no markup left in the text.
- In the built pack: every unit has chunks and every chunk a vector. The opening
  and closing verses of Genesis 1, Psalm 23, John 3, Romans 3 and Revelation 22
  read cleanly, and a full-text search for "justified by faith" finds Romans 3,
  where it is in verse 28.
- Installed from `dist/corpus-v22` in the iPhone simulator, over an app that had
  three corpus-v21 collections: the Berean was the only download offered, and a
  highlight made in the King James beforehand stayed on its words. It reads like
  the other Bibles, *About this verse* on Romans 3:28 shows related verses in its
  own words, and Search finds a phrase quoted from it.

## Not tested

Installing it in the Mac app (which builds, starts and reads the manifest) or in
the Flutter app. A reference typed into Search ("Romans 3:28") opens the King
James, as before, whichever Bibles are installed.
