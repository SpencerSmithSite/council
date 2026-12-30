# Handoff: the Westminster and Heidelberg proofs, 2026-12-28, revised 2026-12-29

Prepared in a cloud session, which doesn't have the full corpus. Nothing is
loaded, packed or published. Captain asked for the draft on 2026-12-28.

## Done

| | where | citations |
|---|---|---|
| Heidelberg Catechism | under 124 of 129 answers | 1,107 |
| Westminster Shorter Catechism | under 106 of 107 answers | 398 |
| Westminster Larger Catechism | under 194 of 196 answers | 2,340 |
| The Westminster Confession with Proofs (1647), a new work | under all 172 sections | 1,582 |

- In the catechisms the proofs are one new paragraph at the end of an answer.
  Nothing before it changes, not a letter or a space.
- The Confession already in the library (the 1690 text) isn't touched. The new
  one stands beside it.
- `tools/scripture_refs.py` reads and writes the lists, and stops at anything it
  can't be sure of: a list run together, a numeral that isn't one, a citation
  with a stop missing.
- `tools/ingest_ccel.py` (Heidelberg), `tools/ingest_standards.py` with
  `tools/ingest_westminster_proofs.py` (the Westminster catechisms), and
  `tools/ingest_westminster_1647.py`. Their units files are committed.
- `tools/build_daily_catechism.py` leaves the proofs out, so Home's question and
  the widgets read as they do now. `assets/daily_catechism.json` doesn't change.
- `python3 tools/ingest_westminster_proofs.py check` holds all three Westminster
  works to four scans of the printed books, verse by verse, by the question
  numbers printed beside the proofs. A proof moved to the next question fails it.
- **Ask, in both apps:** a question that names one edition of the Westminster
  Confession ("with Proofs", "1647"; "1690", "without the proofs") is answered from
  that one alone, and one that names neither gets the older text as it does now. A
  section that is in both takes one place in an answer.
- Where each text comes from, and the misprints corrected: `SOURCES.md`,
  *Reformed*.

## Order

1. PR 383, which makes the citations open, is in `main` since 2026-12-29.
2. **Not in the 2026.12.29 release**, which has `corpus-v24` (id space 5, last id
   221351). This goes on top of what that release published.
3. The catechisms' text changes under kept ids, so the packs go out **with an app
   release**, never on their own. They can share a release with other text
   corrections.

## Left to do, on the Mac

Work in a scratch checkout of this branch (or of `main`, once it is merged), on
copies. **The database is not enough.** The pack build measures against the
published id ledger, so it needs the ledger, the pack catalogue and the migration
map that were written with that same database. With an older ledger it refuses, with
"Reassigned unit ids need --previous-db". (Found in review on 2026-12-29 by running
these steps.)

```bash
# LIVE is the folder the published packs were built in: corpus-v24, or the draft of it
# that the 2026.12.29 release published, or a later one if there has been one.
LIVE=~/Programming/council/corpus-v24
cp "$LIVE/assets/theology.db" assets/theology.db
cp "$LIVE/tools/data/id_ledger.json" tools/data/id_ledger.json
cp "$LIVE/assets/pack_catalogue.json" "$LIVE/assets/unit_id_migrations.json" assets/
git diff --stat      # nothing: main has had the files of 2026.12.29 since 2026-12-30
```

Check that the four belong together before changing anything. This has to print the
same number twice (221351 for `corpus-v24`), and that corpus's id space (5):

```bash
sqlite3 assets/theology.db "SELECT MAX(id) FROM content_units"
python3 -c "import json; l = json.load(open('tools/data/id_ledger.json')); print(l['maxUnitId'], l['idSpace'])"
```

Keep `$LIVE/assets/theology.db` as it is: if the build asks for `--previous-db`,
that is the one to give it. With the right ledger it has no reason to ask.

Then:

```bash
python3 tools/test_ingesters.py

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
  ledger's mark: 221352 to 221523 on `corpus-v24`. `--replace-published` isn't
  needed.
- About 600 chunks to embed: a minute or so.
- `build_daily_catechism.py --check` should say nothing.
- `build_packs.py` will ask for the next id space, since text changed under kept
  ids: 6 after `corpus-v24`'s 5. Raise it in both apps
  (`DatabaseService.idSpace`, `CorpusConstants.idSpace`).
- Only `f-reformed` should differ from the published packs. If another does, find out
  why before using it.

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

On a copy of the live Reformed pack (`corpus-v23`) with the bundled core, on
2026-12-28:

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
- The review ran the steps on a copy of `corpus-v24`, with that corpus's ledger,
  catalogue and migration map: 424 units changed, each beginning with its old text,
  172 added, 59 of the 60 packs byte for byte as they were, and `f-reformed` changed.

Since then only the citations have changed: under seven Heidelberg answers and one of
the Shorter Catechism, and in six sections of the Confession. On the committed files,
each answer still begins with exactly the words it has now.

- The scans' check passes. Tried with one proof of the Shorter Catechism moved to the
  next question or the one before, 80 times: found every time. A proof left out is
  found when two scans can be read there: 37 times of 40.
- `tools/test_ingesters.py` and `tools/test_corpus_tools.py`, with new tests for all of
  this, and both apps' tests on GitHub.

## Not tested

- Embeddings, and so Ask and semantic search over these texts: the search model can't
  be downloaded from the cloud session. Ask's choice of edition is tested on a small
  library made for it. Put to the built library, "What does the Westminster Confession
  with Proofs say about justification?" should bring that work only, and "What is the
  law of God?" no section twice.
- Either app with the new packs. Look at a long list (Larger 151, 1,458
  characters of citations) on a phone.
- The Thirty-Nine Articles share a units file with the catechisms, and
  Gutenberg, where they come from, is closed to the cloud session. So `parse` in
  `ingest_standards.py` wasn't run whole; its `proofs` command was, on the file as
  it stood. The Articles' record is unchanged.

## Known and left

- **Read Aloud** speaks the citations at the end of an answer.
- **About this verse** lists these works under many more verses. The words it shows
  there are the list the verse stands in and not the answer above it.
- **No proof-text golden cases yet.** Add one from each work once they are loaded, and
  regenerate `shared/golden/proof-texts` from the Flutter side.
- **Whole chapters of Job and Mark** are written with their verses ("Job 38:1-41"). The
  apps leave a bare "Job 38" plain on purpose, since both names are words too.
