# Handoff: Clarke, and Keil and Delitzsch, 2026-12-25

Prepared in a cloud session, which doesn't have the full corpus (issue 309).
Nothing is loaded, packed or published. John Gill is not in it: no good text was
found (`SOURCES.md`, *John Gill's Exposition*).

## Done

| | works | units | characters | source |
|---|---|---|---|---|
| Adam Clarke, *Commentary and Critical Notes on the Bible* | 6 | 4,744 | 19.7 M | English Wikisource |
| Keil and Delitzsch, *Biblical Commentary on the Old Testament* | 15 | 10,991 | 26.9 M | English Wikisource |

- `tools/ingest_clarke.py`, `tools/ingest_keil_delitzsch.py`, and what they
  share, `tools/wikisource_commentary.py`. `parse` checks every section against
  archive.org's scans of the printed volumes and stops at one they don't bear out.
- `tools/data/wikisource_commentary_counts.json`: the units and characters of
  each work as checked here. `parse` says so if Wikisource has changed since.
- `tools/data/packs.json`: fragments `f-clarke` and `f-keil-delitzsch`, each a
  collection of its own beside the Expositor's Bible and Maclaren.
- `tools/data/commentaries.json`: how the verse sheet reads their titles.
- `SOURCES.md`, `TODO.md`, and `test_wikisource_commentaries` in
  `tools/test_ingesters.py`.

## Order

Load after the text corrections and Trent's Session 22
(`docs/handoff-2026-12-22-text-corrections.md`), which end at unit 221351. The new
ids then run from 221352. The loader takes the number from the ledger, so
another order is safe too: nothing here fixes an id.

## Left to do, on the Mac

From the folder that holds the current full corpus, on the branch:

```bash
python3 tools/test_ingesters.py

python3 tools/ingest_clarke.py fetch && python3 tools/ingest_clarke.py parse
python3 tools/ingest_keil_delitzsch.py fetch && python3 tools/ingest_keil_delitzsch.py parse
```

Stop if either `parse` prints "NOT the text that was checked": Wikisource has
changed, and somebody has to look at what. `fetch` reads about 9,000 pages and
150 MB of scans and waits when Wikimedia asks it to. Run it again if it stops;
it keeps what it has.

```bash
cp assets/theology.db assets/theology.db.before-309
python3 tools/load_ccel.py --units tools/data/clarke_units.json                 # report
python3 tools/load_ccel.py --units tools/data/clarke_units.json --write
python3 tools/load_ccel.py --units tools/data/keil_delitzsch_units.json --write
python3 tools/tag_units.py --write
python3 tools/build_chunks.py --write
.venv/bin/python tools/build_embeddings.py --incremental --write
python3 tools/audit_corpus.py && python3 tools/audit_completeness.py
python3 tools/prune_unprovenanced.py
python3 tools/build_packs.py --write
```

- The loader should say 6 sources and 4,744 units, then 15 and 10,991, with the
  first new id one above the ledger's mark. `--replace-published` isn't needed.
- About 48,900 new chunks to embed. At the rate of the full build (458,717 in
  136 minutes) that is some 15 minutes.
- `build_packs.py` should end with "install into any app already on id space".
  If it says ids were reassigned, stop.
- If `assets/theology.db.gz` changes, restore it: these works aren't in the core.

Then, **before the next app release**, the verse sheet's index, which ships in the
apps. Raise `INDEX_VERSION` in `tools/build_scripture_index.py` and `version` in
both apps' `ScriptureIndex` by one from what `main` has then:

```bash
python3 tools/build_scripture_index.py --db assets/theology.db
python3 tools/build_scripture_index.py --db assets/theology.db --write
```

And the website's catalogue, once the packs are published:

```bash
python3 tools/export_catalogue.py --out <site>/public/council/assets/data/sources.json
```

Publishing the packs, and an app release, wait for Captain.

## Sizes

| pack | download, about | on the device, about |
|---|---|---|
| Clarke | 16 MB | 33 MB |
| Keil and Delitzsch | 22 MB | 47 MB |

The text, search tables and chunks were built and measured here (8.0 and 11.1 MB
compressed). The vectors were not: they are reckoned at 384 bytes a chunk. For
comparison, the Expositor's Bible is 22 MB, Henry 24 and Calvin 31. All the
packs together are 394 MB now.

## Tested

- Both loaded onto a copy of the bundled core: 21 works and 15,735 units added
  from 221346 up (that ledger's mark is 221345). Every row that was there before,
  in `content_units` and `sources`, is still there and unchanged, so no
  highlight, note or bookmark is touched.
- Then tagged (Clarke 3,380 units, Keil and Delitzsch 4,220) and chunked.
- `audit_corpus.py`: no boilerplate. It marks 884 of the 16,900 units "unknown",
  nearly all for repeated phrases, which are references and Hebrew forms.
  `audit_completeness.py` and `prune_unprovenanced.py`: nothing to fix.
- The verse index built from the copy: 34,460 rows of commentary from the 21
  works. Genesis 1:3, Psalm 23:4, Isaiah 53:5 and Luke 1:35 each open the right
  sections.
- Every chapter of the Old Testament is there in Keil and Delitzsch, and every
  chapter of the Bible but Joshua's in Clarke.

## Not tested

- Embeddings, and so semantic search and Ask: huggingface.co, where the search
  model is, is closed to the cloud session.
- The packs in either app, and how long Hebrew words sit in a line of English.
- The Hebrew and Greek, against print. Both texts have slips in them.

## Known and left

- Four mirrored words after Hebrew that the rule can't be sure of (Judges, Jeremiah,
  Lamentations, Isaiah 64).
- A table of the kings' dates in Keil's *Kings* was never typed on Wikisource, and
  shows as "[…]". So does one Hebrew word at Genesis 21:7.
- A few headings keep a slip of the scan they came from ("Issachab").
