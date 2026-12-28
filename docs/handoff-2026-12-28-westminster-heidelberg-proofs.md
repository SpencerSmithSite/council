# Handoff: the Westminster and Heidelberg proofs, 2026-12-28

Prepared in a cloud session, which doesn't have the full corpus. Nothing is
loaded, packed or published. Captain asked for the draft on 2026-12-28.

## Done

| | where | citations |
|---|---|---|
| Heidelberg Catechism | under 124 of 129 answers | 1,106 |
| Westminster Shorter Catechism | under 106 of 107 answers | 398 |
| Westminster Larger Catechism | under 194 of 196 answers | 2,340 |
| The Westminster Confession with Proofs (1647), a new work | under all 172 sections | 1,581 |

- In the catechisms the proofs are one new paragraph at the end of an answer.
  Nothing before it changes, not a letter or a space.
- The Confession already in the library (the 1690 text) isn't touched. The new
  one stands beside it.
- `tools/scripture_refs.py` reads and writes the lists, and stops at anything it
  can't be sure of.
- `tools/ingest_ccel.py` (Heidelberg), `tools/ingest_standards.py` with
  `tools/ingest_westminster_proofs.py` (the Westminster catechisms), and
  `tools/ingest_westminster_1647.py`. Their units files are committed.
- `tools/build_daily_catechism.py` leaves the proofs out, so Home's question and
  the widgets read as they do now. `assets/daily_catechism.json` doesn't change.
- Where each text comes from, and the misprints corrected: `SOURCES.md`,
  *Reformed*.

## Order

1. After PR 383, which makes the citations open. Without it they are plain text.
2. On top of the corpus that is current then. At the time of writing that is
   `corpus-v24` on the Mac (`docs/handoff-2026-12-22-text-corrections.md`), last
   id 221351. Work on a copy of it.
3. The catechisms' text changes under kept ids, so the packs go out **with an app
   release**, never on their own. They can share a release with other text
   corrections.

## Left to do, on the Mac

From a checkout of this branch (or of `main`, once it is merged) that holds a copy
of the current full corpus in `assets/`:

```bash
python3 tools/test_ingesters.py
cp assets/theology.db assets/theology.db.before-proofs

# The three catechisms, in place
python3 tools/correct_in_place.py --units tools/data/ccel_units.json \
    --units tools/data/standards_units.json                     # report
python3 tools/correct_in_place.py --units tools/data/ccel_units.json \
    --units tools/data/standards_units.json --write

# The Confession of 1647, added
python3 tools/load_ccel.py --units tools/data/westminster_1647_units.json    # report
python3 tools/load_ccel.py --units tools/data/westminster_1647_units.json --write

python3 tools/tag_units.py --write
python3 tools/build_chunks.py --write
.venv/bin/python tools/build_embeddings.py --incremental --write
python3 tools/audit_corpus.py && python3 tools/audit_completeness.py
python3 tools/prune_unprovenanced.py
python3 tools/build_daily_catechism.py --check
python3 tools/build_packs.py --write
```

- The correction's report should say 424 units: Heidelberg 124, Larger 194,
  Shorter 106. **Stop if it says more, or names another work.**
- The loader should say 1 source and 172 units, the first new id one above the
  ledger's mark. `--replace-published` isn't needed.
- About 600 chunks to embed: a minute or so.
- `build_daily_catechism.py --check` should say nothing.
- `build_packs.py` will ask for the next id space, since text changed under kept
  ids. Only `f-reformed` should differ.

Then the verse sheet's index, before that release. Raise `INDEX_VERSION` in
`tools/build_scripture_index.py` and `version` in both apps' `ScriptureIndex` by
one from what `main` has then:

```bash
python3 tools/build_scripture_index.py --db assets/theology.db
python3 tools/build_scripture_index.py --db assets/theology.db --write
```

And the website's catalogue once the packs are published
(`tools/export_catalogue.py`). Publishing waits for Captain.

## Tested

On a copy of the live Reformed pack (`corpus-v23`) with the bundled core:

- No unit goes or moves, and 3,463 of the 3,887 are unchanged. In 422 of the 424
  that change, the old text is the start of the new, so every highlight keeps its
  place and its words. The other two are Shorter 107 and Larger 196. Their old
  text ended in a web page's footer, which PR 317 took out; the answers' own words
  are the same there too.
- The new work's ids run from one above the ledger's mark.
- It tags and chunks. No chunk is longer than the limit.
- `audit_corpus.py` finds no boilerplate, and `prune_unprovenanced.py` nothing
  to remove.
- Home's Shorter and Heidelberg questions come out the same as the committed file.
- The verse index gains about 7,000 citations.
- `tools/test_ingesters.py`, with new tests for all of this.

## Not tested

- Embeddings, and so Ask and semantic search: the search model can't be
  downloaded from the cloud session.
- Either app with the new packs. Look at a long list (Larger 151, 1,458
  characters of citations) on a phone.
- The Thirty-Nine Articles share a units file with the catechisms, and
  Gutenberg, where they come from, is closed to the cloud session. So `parse` in
  `ingest_standards.py` wasn't run whole; its `proofs` command was, on the file as
  it stood. The Articles' record is unchanged.

## Known and left

- **Two texts of one Confession.** Ask can bring back the same section from both.
- **Read Aloud** speaks the citations at the end of an answer.
- **About this verse** lists these works under many more verses. The words it shows
  there are the list the verse stands in and not the answer above it.
- **No proof-text golden cases yet** (`shared/golden/proof-texts` comes with
  PR 383). Add one from each work once both are in.
- PR 383's `TODO.md` entry lists these four works as having lost their proofs.
  Take out the three catechisms, and say that the 1690 Confession still has none,
  when the second of the two pull requests merges.
