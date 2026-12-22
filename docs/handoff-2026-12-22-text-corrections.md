# Handoff: corrections to published texts, 2026-12-22

Branch `claude/library-tools-fixes`, PR 317 (it was part of PR 314, which is
closed). The ingesters on it no longer
take in text that isn't the work's own (a transcriber's note, a publisher's
catalogue, a web page's footer), and they stop when part of a work is missing.
The library readers have was parsed before that. This is what is left to do to
correct it, on Captain's Mac, where the full corpus is.

**Nothing here has been run on the full corpus, and nothing is published.**

## When

**Steps 1 and 2 before PR 317 merges, on its branch.** They change only units
files in `tools/data/`, so commit those there and they are reviewed with the
rest. They need no corpus.

**Steps 3 to 6 can follow on the same branch.** They need the ledger of
`corpus-v22`, which has the Berean Standard Bible at ids 215401 to 216589, and
that came into this branch with `main` once PR 315 had merged.

**Work on a copy of the corpus `corpus-v22` was built from:**
`~/Programming/council/berean-bible/assets/theology.db` on the Mac
(`docs/handoff-2026-12-22-berean-bible.md`; 910 works, 138,230 units), not
`gutenberg-library`'s, which is `corpus-v21`'s. Copy it into
`assets/` of a separate checkout of this branch and leave the original alone.

**Stop before publishing.** Captain asked on 2026-12-22 for the corrections to
be run, not published. They go out with an app release, not as packs alone: they
change the text under kept ids, so `build_packs.py` will ask for the next id
space, 5 (*Publishing a corpus change* in `TODO.md`). See *When they are
published*, below.

## What changes for readers

Parsed here already, in the units files on this branch:

| Work | Change |
|---|---|
| Council of Trent | The last passage ends where the decrees do. 28 passages after it (the list of those present, the index and the publisher's catalogue) go. The 18 before it keep their text, and their titles count 19 parts instead of 47 |
| Council of Trent: Session 22, On the Sacrifice of the Mass | New: 6 passages. The scan misprints its heading, so it was never found |
| Second Helvetic Confession | Chapter XII gets back a line it had lost. Chapter XXX loses an editor's note |
| Reformed Episcopal Articles | Articles XX and XXI, which stand in one passage, are both named in its title. Article XXXV loses the introduction to another document |
| Baltimore Catechism No. 3 | The last answer loses the e-text's closing line |

Still to be fetched and parsed again on the Mac, because their hosts can't be
reached from the cloud: `gutenberg`, `brethren`, `standards`, `scots` and
`summa`. Expect changes to the last passage of a work only, plus page furniture
going from the Summa.

**Session 22 is a work of its own on purpose.** Put between Sessions 21 and 23,
it would give every later passage of Trent a new id, and readers' notes there
would be lost. For the same reason Article XXI stays in Article XX's passage.

## Commands, in order

Stop at any step whose report shows something not described above.

```bash
# 0. Before step 3 only: the ledger must know every id in the corpus.
sqlite3 assets/theology.db "SELECT MAX(id) FROM content_units"    # 216589
python3 -c "import json; print(json.load(open('tools/data/id_ledger.json'))['maxUnitId'])"

# 1. Parse again what couldn't be parsed here. A parse that finds fewer
#    passages than the file has is refused. If the ones missing are only notes
#    and catalogues, run it again with ALLOW_FEWER=1 in front.
#    A new checkout has no kept pages, so all of them are fetched afresh.
for s in gutenberg brethren standards scots summa; do
  python3 tools/ingest_$s.py fetch && python3 tools/ingest_$s.py parse || {
    echo "STOP: $s failed"; break; }
done
git diff --stat tools/data

# 2. A fresh parse brings back the typos the errata correct.
python3 tools/apply_errata.py --units tools/data/gutenberg_units.json --write
python3 tools/apply_errata.py --units tools/data/standards_units.json --write

# 3. Report, read it, then write. Passages are updated where they stand.
U="--units tools/data/trent_units.json --units tools/data/schaff_units.json \
   --units tools/data/catechisms_units.json --units tools/data/gutenberg_units.json \
   --units tools/data/brethren_units.json --units tools/data/standards_units.json \
   --units tools/data/scots_units.json --units tools/data/summa_units.json"
python3 tools/correct_in_place.py $(echo $U)
python3 tools/correct_in_place.py $(echo $U) --remove --write

# 4. Add Session 22. It takes the next free ids, 216590 to 216595.
python3 tools/load_ccel.py --units tools/data/trent_session_22_units.json --write
sqlite3 assets/theology.db "SELECT COUNT(*) FROM sources"         # 911
# 138208, less whatever step 3 reported removing from the five works of step 1.
sqlite3 assets/theology.db "SELECT COUNT(*) FROM content_units"

# 5. The usual rest.
python3 tools/tag_units.py --write
python3 tools/build_chunks.py --write
.venv/bin/python tools/build_embeddings.py --incremental --write
python3 tools/audit_corpus.py && python3 tools/audit_completeness.py
python3 tools/prune_unprovenanced.py
python3 tools/build_daily_catechism.py
python3 tools/build_packs.py            # report first
python3 tools/build_packs.py --write
git checkout -- assets/theology.db.gz   # the build rewrites it; see below

# 6. The verse sheet's index keeps places inside the texts corrected here (144
#    rows in Trent, 443 in the Second Helvetic), so it is built again last.
python3 tools/build_scripture_index.py --db assets/theology.db           # report
python3 tools/build_scripture_index.py --db assets/theology.db --write
```

**The bundled core stays as it is.** It holds only the King James, which nothing
here changes, so the committed `assets/theology.db.gz` is restored and
`corpusVersion` stays 16, as after the Berean load. Keep the rebuilt one only
with a reason, and then raise `corpusVersion` in all three places it is written
(`DatabaseService`, `CorpusConstants` and `build_packs.py`).

**`INDEX_VERSION` stays 1 if no app release has gone out since the index came
in** (it was added on 2026-12-22, after 2026.12.21). If one has, raise it in
`build_scripture_index.py` and `version` in both apps' `ScriptureIndex`, or
readers keep the old copy.

In step 3, never pass `--replace` to get past a work it reports as "NOT
corrected": that gives the work new ids and loses the notes on it.

## When they are published

Not part of this run: Captain decides when.

- As `corpus-v23`, together with an app release that raises the id space to the
  number the build printed, in both `DatabaseService.idSpace` and
  `CorpusConstants.idSpace`. The apps refuse packs from another id space.
- Upload only the packs whose works, text, tags, chunks or vectors changed.
  Take every other file, and its manifest entry, from `corpus-v22` byte for
  byte, so that readers aren't offered an update that changes nothing. This is
  sound across the id space, which only the manifest states.
- Afterwards, the website's catalogue: `sources.json`, written by
  `tools/export_catalogue.py`, and the `totals.json` beside it.

## New in the pack build

- It stops when a published work is missing from the corpus and nothing took its
  place. If the work was taken out on purpose, name it with `--removed <id>`.
- The ledger now records each work's fragment, so a later build notices a work
  that changed fragment. The first build with this has nothing to compare with
  and says so.
- `--unpublished` is for building again when the last build never went out: it
  measures against the committed ledger, not the one that build left behind.

## Checked

- On a copy of the bundled library with the published Trent and the
  Schaff confessions loaded, the corrections in the table changed five passages,
  removed the 28 after Trent's end, and left every other passage and its id as
  it was. Session 22 took new ids.
- `tools/test_ingesters.py` and `tools/test_corpus_tools.py` pass.

## Not checked

- Anything on the full corpus, and the five ingesters above against their live
  pages. The Thirty-Nine Articles' ending and the Summa's page furniture are
  written from the stored text.
- The Summa's edition: the ingester now looks for the page's own statement that
  it is the 1920 translation and stops if it isn't there. If it stops, look at
  the page before changing the check.

## Left

- After the load, say in `SOURCES.md` and `TODO.md` that Session 22 is in the
  corpus: they say now that it waits for it.
- The check that a pack's description claims only what it has: the
  Creeds & Confessions one names Trent, and needs no change for Session 22.
