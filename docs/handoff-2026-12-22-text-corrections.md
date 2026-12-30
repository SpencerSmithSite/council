# Handoff: corrections to published texts, 2026-12-22

Branch `claude/library-tools-fixes`, PR 317 (it was part of PR 314, which is
closed). The ingesters on it no longer
take in text that isn't the work's own (a transcriber's note, a publisher's
catalogue, a web page's footer), and they stop when part of a work is missing.
The library readers have was parsed before that. This is what is left to do to
correct it, on Captain's Mac, where the full corpus is.

**All of it has been run, and nothing is published** (2026-12-25). Steps 1 to 6
are done: don't run them again. The Geneva Bible's corrections (PR 328) and the
Council of Trent's (PR 332, issue 331) were written into the same copy.

- The finished corpus is `~/Programming/council/corpus-v24/assets/theology.db` on
  the Mac: 142,962 passages, 915 works, last id 221351. **The next load starts from
  a copy of it.** Leave that checkout alone: it holds the packs, in `dist/packs`,
  and the ledger, migration map, pack catalogue and verse sheet index that go in
  with the release. The databases from before each step are in
  `~/council-corpus-v24-before-write`, `-before-geneva` and `-before-trent`.
- 45 works differ from `corpus-v23`: 37 in their text, 6 in their terms alone, the
  Geneva Bible, and Session 22, which is new. 30 passages go: Trent's 28, and
  a transcriber's note each in *Christian Devotedness* and *Notes on Genesis*. None
  moves.
- The build asks for id space 5, so the packs go out with an app release. 10 packs
  change: `f-bible-geneva`, `f-calvin`, `f-spurgeon`, `f-aquinas`, `f-lutheran`,
  `f-reformed`, `f-catholic`, `f-anglican`, `f-holiness` and `f-brethren`.
  **With Clement's credit corrected it is 12**: `f-clement-alexandria` and
  `f-fathers-rest` too, and those two only together, because a work moves from one
  to the other (`docs/handoff-2026-12-28-clement-credit.md`). The other 48 are
  taken from the live release with their manifest entries.

What follows is the plan as it was written, but for *When they are published*,
which is still to do.

## When

**Steps 1 and 2 before PR 317 merges, on its branch.** They change only units
files in `tools/data/`, so commit those there and they are reviewed with the
rest. They need no corpus. *Done on 2026-12-23*, but for the Spurgeon and Calvin
file, which is not in git and has to be made again (below).

**Steps 3 to 6 can follow on the same branch,** once no other load is under
way: two loads that start from the same corpus give different passages the same
ids. They need the ledger that goes with the live packs. Those are `corpus-v23`,
four more Bibles, whose ledger came with PR 321, merged on 2026-12-23: merge
`main` into this branch first, unless PR 317 has merged by then.

**Work on a copy of the corpus the live packs were built from.** For
`corpus-v23` that is `~/Programming/council/more-bibles/assets/theology.db` on
the Mac (`docs/handoff-2026-12-22-more-bibles.md`, on PR 321). Copy it into
`assets/` of a separate checkout of this branch and leave the original alone:
step 5 also reads it, as the library readers have now. If another release comes
first, use its corpus instead. The steps read the next free id and the totals
from it, so only that path changes (`LIVE`, below).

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

Punctuation comes back in 16 works that had invisible control characters in its
place (issue 322): Müller's *Narrative*, parts 2 to 4, from `brethren`; Hannah
Whitall Smith's *Old Testament Types and Teachings*, from `adventist_holiness`;
and eleven volumes of Spurgeon's sermons and one passage of Calvin on the Psalms,
from `reformation`. That last units file is too big for git and is on the Mac
only, and **the copy made on 2026-12-23 is out of date**: a general repair had
already turned one character of passage 115247 (Spurgeon's Sermon 1042) into a
florin sign, "In formƒ pauperis", before the ingester learned that the printed
volume has "In formâ pauperis". Make it again, as step 2 shows, rather than mend
that copy. Steps 3 to 6 don't start without the file, or while any units file
still has such a character or is missing an erratum.

**Session 22 is a work of its own on purpose.** Put between Sessions 21 and 23,
it would give every later passage of Trent a new id, and readers' notes there
would be lost. For the same reason Article XXI stays in Article XX's passage.

## Commands, in order

`tools/correct_published_texts.sh` runs the work in stages. Each stage stops at
its first failure and returns it, and each one that touches the corpus refuses to
start until the one before it has finished. Between stages, read what is asked
for here, and stop if a report shows something not described above.

```bash
# 1 and 2. Parse again what couldn't be parsed here, and put back the errata.
#    Units files only; no corpus. A parse that finds fewer passages than the file
#    has is refused. If the ones missing are only notes and catalogues, run it
#    again with ALLOW_FEWER=1 in front. (The Summa is refused outright if any
#    question or article is missing, twice there or out of order.) A new checkout
#    has no kept pages, so all of them are fetched afresh.
tools/correct_published_texts.sh parse
#    Spurgeon and Calvin, from the pages CCEL gave when they were first parsed, so
#    that nothing but the repairs differs. PUT THOSE PAGES IN .cache/reformation/ OF
#    THIS CHECKOUT FIRST: this step reads them and fetches nothing, and it stops
#    where a listed work has no page. The list has 224 works and the units file of
#    2026-12-23 has 201: if it stops, check that none of those 201 is among the ones
#    it names, and only then run it again with ALLOW_FEWER=1 in front. The TOTAL it
#    prints has to say 201 works, as before.
python3 tools/ingest_reformation.py parse
python3 tools/apply_errata.py --units tools/data/reformation_units.json --write
#    Has to print "In formâ pauperis", once.
python3 -c "import json, re; print(re.findall('In form. pauperis', json.dumps(
    json.load(open('tools/data/reformation_units.json')), ensure_ascii=False)))"

# 3. The copy must hold what the live corpus holds, and the ledger must know
#    every id in it. For corpus-v23 this prints last id 221345, 142986 passages,
#    914 works. Put LIVE=<path> in front of each stage to use another corpus.
#    The repaired Spurgeon and Calvin file has to be in place by now (above).
tools/correct_published_texts.sh check
#    Every passage that goes is named, and .cache/text-corrections/changes.json
#    has each changed one whole, as it was and as it will be, with its number, and
#    the terms and notes of each work whose terms change. READ BOTH. There should
#    be 13 works "whose units file states other terms", the ones listed under
#    *Terms that change* below, and it stops if there is any other, or one fewer. In `adventist_holiness` and
#    `reformation` only the 13 works above should change, and only in their
#    punctuation, but for "formâ" in Spurgeon's volume 18. The works that "match
#    no source" are withdrawn ones that share those files.
tools/correct_published_texts.sh report
#    Writes them, terms and numbers too, if every one is still as reported and the
#    units files are the same files. Otherwise it writes nothing.
tools/correct_published_texts.sh write

# 4. Add Session 22. It takes the next 6 free ids (221346 to 221351 after
#    corpus-v23, as work 915).
tools/correct_published_texts.sh session-22

# 5. The usual rest: tags, chunks, embeddings, audits, the daily question, and a
#    report of the packs. The audits only report, so READ THEM, and the packs.
tools/correct_published_texts.sh rest
#    Works lose passages here, so the build compares with the library readers have
#    now, to tell the apps which went. It stops if any passage would move, or if
#    Trent's 28 (23188 to 23215) are not among those that go. Of the works in step
#    1, only what the report in step 3 named may be listed.
tools/correct_published_texts.sh packs

# 6. The verse sheet's index keeps places inside the texts corrected here (144
#    rows in Trent, 443 in the Second Helvetic), so it is built again last.
tools/correct_published_texts.sh index
```

### Terms that change

Read each of the 13 in `changes.json` against its source, not only the count.

For six, the corpus records something that isn't so:

| Work | Recorded now | Will say |
|---|---|---|
| Summa Theologiae, five parts | The Benziger edition of 1947 | The second and revised edition of 1920, which its pages name |
| Luther's Small Catechism | The Bente and Dau translation of 1921 | Placed in the public domain by its translator, Robert E. Smith, as the file states |

For the other seven the notes already have the right terms, and only the licence
field beside them is brought into line: the Council of Trent, the Augsburg
Confession, its Apology, the Smalcald Articles, the Westminster Shorter and Larger
Catechisms, and the Thirty-Nine Articles.

Ninety-five more, in `reformation`, state the year of the US cut-off (publication
plus 95 years), which was 1929 when they were parsed and is later now. The terms are
the same, so that year alone is not reported or rewritten.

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

Never pass `--replace` to `correct_in_place.py` to get past a work it reports as "NOT
corrected": that gives the work new ids and loses the notes on it.

## When they are published

Not part of this run: Captain decides when.

- **First, Westminster Larger Catechism Q196 (passage 23518).** Without the footer
  its answer is short enough to be one stretch of text to the apps, where it was
  two. A reader who marked its two sentences separately, in two colours, would then
  see both marks over the whole answer. No mark is lost or moves to other words, but
  settle it, in the text or in how both apps place a mark, before readers get it.
  *Settled 2026-12-29: Captain was told of this and approved releasing it as it is
  with 2026.12.29.*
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
- `--rights` changes the terms only of a work whose text it corrects. One it
  reports as "NOT corrected" keeps its terms with its text.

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
- `tools/test_ingesters.py` and `tools/test_corpus_tools.py` pass. The second
  runs `correct_published_texts.sh` with stand-ins for its commands, fails each
  of them in turn, and checks that nothing after it runs.

## Not checked

- Anything on the full corpus, and the five ingesters above against their live
  pages. The Thirty-Nine Articles' ending and the Summa's page furniture are
  written from the stored text.
- The Summa's edition: the ingester now looks for the page's own statement that
  it is the 1920 translation and stops if it isn't there. If it stops, look at
  the page before changing the check.

## Left

- When the packs are published, say so in `SOURCES.md` and `TODO.md`: they say now
  that Session 22 is loaded and waits for the release.
- The check that a pack's description claims only what it has: the
  Creeds & Confessions one names Trent, and needs no change for Session 22.
