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

**Steps 3 to 6 can follow on the same branch,** once no other load is under
way: two loads that start from the same corpus give different passages the same
ids. They need the ledger that goes with the live packs. Those are `corpus-v23`,
four more Bibles, whose ledger comes with PR 321: once that has merged, merge
`main` into this branch.

**Work on a copy of the corpus the live packs were built from.** For
`corpus-v23` that is `~/Programming/council/more-bibles/assets/theology.db` on
the Mac (`docs/handoff-2026-12-22-more-bibles.md`, on PR 321). Copy it into
`assets/` of a separate checkout of this branch and leave the original alone:
step 5 also reads it, as the library readers have now. If another release comes
first, use its corpus instead. The steps read the next free id and the totals
from it, so only the path in step 0 changes.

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

Stop at any step whose report shows something not described above. Each block is
run whole and stops at its first failure; don't go on to the next one after a
"STOP". Use one shell throughout: step 0 sets names that the later steps use.

```bash
# 0. Before step 3 only. LIVE is the corpus the live packs were built from (see
#    above): read, never written. The copy must hold what it holds, and the
#    ledger must know every id in it. For corpus-v23 it prints last id 221345,
#    142986 passages, 914 works.
LIVE=~/Programming/council/more-bibles/assets/theology.db
count() { sqlite3 "$1" "SELECT MAX(id), COUNT(*), (SELECT COUNT(*) FROM sources) FROM content_units"; }
IFS='|' read -r LAST UNITS WORKS <<< "$(count "$LIVE")"
echo "last id $LAST, $UNITS passages, $WORKS works"
[ "$(count assets/theology.db)" = "$LAST|$UNITS|$WORKS" ] || echo "STOP: the copy is not the live corpus"
[ "$(python3 -c "import json; print(json.load(open('tools/data/id_ledger.json'))['maxUnitId'])")" = "$LAST" ] \
  || echo "STOP: the ledger is not the live corpus's; merge main, or find the right corpus"

# 1. Parse again what couldn't be parsed here. A parse that finds fewer
#    passages than the file has is refused. If the ones missing are only notes
#    and catalogues, run it again with ALLOW_FEWER=1 in front.
#    (The Summa is refused outright if any question or article is missing.)
#    A new checkout has no kept pages, so all of them are fetched afresh.
# 2. A fresh parse brings back the typos the errata correct.
( set -e
  for s in gutenberg brethren standards scots summa; do
    python3 tools/ingest_$s.py fetch
    python3 tools/ingest_$s.py parse
  done
  python3 tools/apply_errata.py --units tools/data/gutenberg_units.json --write
  python3 tools/apply_errata.py --units tools/data/standards_units.json --write
)
[ $? -eq 0 ] || echo "STOP: a parse failed; what is in tools/data is not ready to use"
git diff --stat tools/data

# 3. Report, read it, then write. Passages are updated where they stand. The
#    report names every passage that goes, and changes.json has each changed one
#    whole, as it was and as it will be. Read both. The works "whose units file
#    states other terms" should be the five parts of the Summa, from the edition
#    of 1947 to the one of 1920 that its pages name, and no others.
U="--units tools/data/trent_units.json --units tools/data/schaff_units.json \
   --units tools/data/catechisms_units.json --units tools/data/gutenberg_units.json \
   --units tools/data/brethren_units.json --units tools/data/standards_units.json \
   --units tools/data/scots_units.json --units tools/data/summa_units.json"
python3 tools/correct_in_place.py $(echo $U) --changes /tmp/changes.json
python3 tools/correct_in_place.py $(echo $U) --remove --rights --write

# 4. Add Session 22. It takes the next 6 free ids (221346 to 221351 after
#    corpus-v23, as work 915).
AFTER3=$(sqlite3 assets/theology.db "SELECT COUNT(*) FROM content_units")
echo "step 3 removed $((UNITS - AFTER3)): Trent's 28, and what it named in the works of step 1"
python3 tools/load_ccel.py --units tools/data/trent_session_22_units.json --write
[ "$(count assets/theology.db)" = "$((LAST + 6))|$((AFTER3 + 6))|$((WORKS + 1))" ] \
  || echo "STOP: expected 6 new passages after id $LAST, in one new work"

# 5. The usual rest. Works lose passages here, so the build needs the library
#    readers have now, to tell the apps which passages went.
( set -e
  python3 tools/tag_units.py --write
  python3 tools/build_chunks.py --write
  .venv/bin/python tools/build_embeddings.py --incremental --write
  python3 tools/audit_corpus.py
  python3 tools/audit_completeness.py
  python3 tools/prune_unprovenanced.py
  python3 tools/build_daily_catechism.py
  python3 tools/build_packs.py          # report first
)
[ $? -eq 0 ] || echo "STOP"
python3 tools/build_packs.py --write --previous-db "$LIVE"
git checkout -- assets/theology.db.gz   # the build rewrites it; see below

#    What the apps will be told. Of Trent: 28 passages, 23188 to 23215, each
#    going nowhere (newId null). Of the works in step 1: only what step 3 named.
#    Nothing moves, so no line may have a newId.
python3 - <<'EOF'
import json
last = json.load(open("assets/unit_id_migrations.json"))["transitions"][-1]
print(last["fromIdSpace"], "->", last["toIdSpace"], len(last["units"]), "passages")
for u in last["units"]:
    print(u["oldId"], u["newId"], u["work"])
EOF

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

**What the build writes stays uncommitted**: `tools/data/id_ledger.json`,
`assets/unit_id_migrations.json` and `assets/pack_catalogue.json` describe packs
that readers don't have yet, and go in with the release that publishes them.

In step 3, never pass `--replace` to get past a work it reports as "NOT
corrected": that gives the work new ids and loses the notes on it.

## When they are published

Not part of this run: Captain decides when.

- As the next `corpus-vNN`, together with an app release that raises the id space to the
  number the build printed, in both `DatabaseService.idSpace` and
  `CorpusConstants.idSpace`. The apps refuse packs from another id space.
- Upload only the packs whose works, text, tags, chunks or vectors changed.
  Take every other file, and its manifest entry, from the live release byte for
  byte, so that readers aren't offered an update that changes nothing. This is
  sound across the id space, which only the manifest states.
- Afterwards, the website's catalogue: `sources.json`, written by
  `tools/export_catalogue.py`, and the `totals.json` beside it.

## New in the correction tool

- It refuses a work in which a passage looks as much like another passage's new
  text as its own. Pairing those by position could put a reader's note on the
  wrong one. There is no option to override it: say so and stop.

## New in the pack build

- With `--previous-db` it also compares works corrected in place, and stops if a
  published passage is now under another passage's id.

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
