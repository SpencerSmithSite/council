# Handoff: official texts from the andcross open library, 2026-12-18

Written for the next Claude Code session so the work isn't done twice. Done
in a claude.ai thread while Claude Code usage was out, on branch
`claude/project-thread-rcovxg`. Captain's ask: from the andcross open library
(`andcross-studio/open-library`), add everything Council can add.

## What came out of the open library

The library catalogues about 12,150 items. Council's scope (councils, and the
official teaching of the whole church or of a creedal tradition, or a pivotal
figure of one) and its text standard (keyed, not OCR; public domain or
openly licensed) leave one group: **the official formularies keyed by the
Text Creation Partnership (EEBO-TCP)**. Nine are ready here. The rest of the
library is general Christian reading, uncorrected archive.org OCR, or
Wikisource text under CC BY-SA.

Per `SOURCES.md` ("take every work from the archive that holds it"), each
text was fetched from the TCP's own GitHub repository for it, not from the
open library's copy.

## Done

`tools/ingest_eebo.py` (`fetch`, `parse`) writes `tools/data/eebo_units.json`.
Nine new works, appended, replacing nothing published:

| Work | TCP | Tradition, kind | Units | Characters |
|---|---|---|---|---|
| The Book of Common Prayer (1662), 1693 printing | A28758 | Anglican, Liturgy | 255 | 938 K |
| The Books of Homilies (1547-1571), 1687 printing | A32977 | Anglican, Sermon | 199 | 1,213 K |
| The Canons of 1604, 1678 printing | A32989 | Anglican, Church Order | 143 | 149 K |
| Jewel, An Apology of the Church of England (Anne Bacon, 1564) | A04459 | Anglican, Treatise | 32 | 239 K |
| The Savoy Declaration of Faith (1659) | A52591 | Reformed, Confession | 38 | 112 K |
| The Directory for the Public Worship of God (1644) | A36061 | Reformed, Liturgy | 19 | 76 K |
| The Cambridge Platform, 1671 printing | N00105 | Reformed, Church Order | 21 | 93 K |
| Calvin, The Genevan Catechism (English, 1556) | A17610 | Reformed, Catechism | 49 | 146 K |
| The Standard Confession (1660) | A77414 | Baptist, Confession | 3 | 22 K |

- **Rights.** Each file's `<availability>` carries the CC0 1.0 waiver, and
  `parse` refuses a file without it. Public domain by date as well. The
  rights and collection fields credit the TCP and give the TCP id and the
  Wing, STC or Evans number of the printing keyed.
- **Text in the December 18 build.** Glyphs only are modernised (long s, `ʋ`, `Ʋ`); spelling, *u/v*
  and *i/j* stay as printed. Line-end hyphens are joined. The keyers'
  unreadable places stay as `[…]`; each work's count is asserted, so a TCP
  re-keying fails loudly. Pages the printer set twice and marginal notes
  (scripture references, running summaries) are left out.
- **Left out on purpose.** Title pages, contents, errata, colophons; the
  Prayer Book's tables of lessons, calendar and tables of feasts (the
  apparatus-that-reads-as-text problem `TODO.md` names); Jewel's list of sees
  and colleges; the Savoy Platform of Discipline (in from Schaff, and this
  printing lacks its last pages).
- **Units.** By the book's own divisions, under 9,000 characters each; a
  longer division is cut at its subdivisions or split at paragraphs into
  "(part n)". Canons one per canon; the Psalter one per morning or evening
  ("Psalms 1-5 (Morning Prayer)"; Psalm 119's days by their Latin section
  heads); Calvin's catechism one per Sunday from its marginal marks, with
  the printer's misnumbering (36 set as 26) read in order. The Admonition
  printed before each book of Homilies is titled for the second book the
  second time, so no two units share a title.
- **Checked.** Every word of each kept text is present in its units, and no
  word was added. `tools/test_ingesters.py` has `test_eebo_formularies`
  (counts, credit, glyphs, gap counts, Calvin's Sundays, refusal without the
  waiver, nothing replaced). All tests pass.
- **Append only.** See the pipeline rehearsal below.

## December 18 build: draft PR 187, rebased and built

PR 189 is merged. This branch is rebased onto `279110f` (main after that
merge), with both Wesley and EEBO tests retained in `tools/test_ingesters.py`.
The TODO conflict keeps the completed spelling-search item. Spelling table
**version 3, 324 pairs** is used throughout this build; *vs* and *powre* are
not rewritten. The search hold is cleared. Captain still reviews and merges
PR 187; no release has been published, signed or uploaded.

### Corpus and annotation preservation

The main checkout's older live database still has 732 works. The preserved
production snapshot including the already merged Wesley work has **733 works,
110,104 units and 459,632 chunks**, ending at **188463**, and matches main's
pre-EEBO ID ledger at space 4. That snapshot is the build baseline:

`/Users/spencer/Programming/council/council/assets/theology.wesley-2026-12-18.db.presafe`

The tools, configuration, ledger and a clone of that database are isolated in:

`/Users/spencer/Programming/council/wesley-notes/dist/eebo-v3/stage/`

Neither the older live corpus nor the preserved snapshot was modified. The
staged build contains **742 works, 110,863 units and 487,480,916 characters**.
Its nine new sources are 1624–1632; their **759 units occupy 188464–189222**.
Nothing is replaced. SQL `EXCEPT` comparisons prove every pre-existing source,
unit and chunk row is unchanged **column for column**, with none missing.
The real installers' upgrade checks independently compare those same three
tables against a snapshot taken before replacement. Annotation unit IDs,
original quotes, text and UTF-16 offsets therefore stay valid within this
space-4 baseline; this does not claim to migrate older space-3 annotations.

The per-work ID ranges and checks are recorded in
`docs/benchmarks/eebo-v3-2026-12-18.json`. The committed ledger is generated
from the completed build and advances the mark to 189222. **Do not load these
works again using that advanced ledger**, or they would be allocated a second
range. Promote the reviewed staged corpus, or reproduce from the preserved
baseline with the pre-EEBO ledger from `279110f`.

### Pipeline completed, in order

The following commands ran against the isolated stage, with the worktree's
`.venv/bin/python` as the Python interpreter. All exited zero:

```sh
python tools/load_ccel.py --units tools/data/eebo_units.json --write
python tools/tag_units.py --write
python tools/build_chunks.py --write
python tools/build_embeddings.py --incremental --write
python tools/audit_corpus.py
python tools/audit_completeness.py
python tools/prune_unprovenanced.py
python tools/build_packs.py --write
python tools/export_catalogue.py --out website/sources.json
```

The new units have **2,804 chunks and complete 384-byte vectors**. The whole
corpus has **462,436 vectors**, none missing or malformed. A second
`build_embeddings.py --incremental` reports **zero chunks**.

Version 3 refreshes **1,232 existing vectors**, affecting **25 existing
published fragments plus the core** (1,230 downloadable vectors and two KJV
vectors). This replaces the version-2 figure of 1,307/27. The report lists
counts per fragment. New EEBO units additionally change Anglican and Baptist
archives, giving 27 downloadable archives with vector-table differences from
the previous candidate. Calvin and Reformed already appear in the refresh
list.

The audit classifies 738 new units as primary text and 21 as unknown (19
repetition flags and two relative-clause flags); those are repeated primary
formulary wording, not generated replacements. The ingester's verbatim-word
and gap-count tests pass. The full-corpus warnings for *On the Soul and the
Resurrection*, *Eshcol* and *Apostolic Constitutions, Book VIII, Chapter 47*
also occur in the baseline audit. Completeness finds zero contents-only
sources. Its optional New Advent cache check is unavailable here.
`prune_unprovenanced.py` reports **zero removals**, so no pruning write ran.

### Actual packs, catalogue and descriptions

`build_packs.py --write` writes **52 fragments, 304,491,459 compressed bytes**
and 41 collections. It reports:

> id space: 4 (unchanged — this build only appends)

The complete log is `dist/eebo-v3/logs/08-build-packs.log`; its closing message
confirms these packs install into any app already on ID space 4. The public
space-3 app must be updated to the matching app first.

Every archive's bytes, checksum, SQLite integrity and table contents were
checked against the previous 733-work candidate in `dist/corpus-v20/`.
The comparison includes **vectors, tags, source text and reference tables**.
All 52 have a changed source-types table (Church Order); 44 also differ in
tradition metadata from the older reused archives. **No old archive is reused**
in this candidate. In particular, do not carry the old eight-new/44-reused
plan forward or substitute files merely because their unit text matches.

All **41 collection descriptions were checked against the source inventory
read from the built archives**, not just a proposed assignment. Numeric
claims (five Summa parts, six Henry volumes, 63 Spurgeon sermon volumes,
31 Owen works and 30 Leo XIII documents) are also checked. The Anglican,
Reformed, Baptist and Calvin descriptions now name the new works they hold.
The complete description/inventory evidence is in the local verification
report. Recheck descriptions if any fragment is substituted before release.

The generated catalogue exposed a recommendation regression: the new
collective author **General Baptists** was shortened to *Baptists* or
*General* as if those were personal names. Both apps now retain the full
name for a byline that names a tradition. General Baptist questions again
offer the Baptist collection, while explicitly naming General Baptists still
finds that author. The original author metadata is preserved, and both
catalogue test suites cover the regression.

Files prepared for Captain:

- Packs and manifest: `dist/eebo-v3/stage/dist/packs/`.
- Full 742-work database: `dist/eebo-v3/stage/assets/theology.db`.
- Website export: `dist/eebo-v3/stage/website/sources.json` (742 sources,
  41 collections). It has not been copied into or published from the site repo.
- Generated text metadata is committed: `assets/pack_catalogue.json`,
  `tools/data/id_ledger.json`, and the four descriptions in `tools/data/packs.json`.
- Full verification, per-collection inventories and logs:
  `dist/eebo-v3/verification.json` and `dist/eebo-v3/logs/`.

### Core decision and versions

This is a **pack-only preparation**. The repository's existing
`assets/theology.db.gz` is unchanged and remains the selected bundled core;
`DatabaseService.corpusVersion`, `CorpusConstants.corpusVersion` and
`build_packs.CORPUS_VERSION` remain **16**, and both app ID spaces remain 4.
No EEBO work belongs in the core.

The builder also produces a candidate core at
`dist/eebo-v3/stage/assets/theology.db.gz`. It differs in two KJV search
vectors (Matthew 1 and Luke 19) and the Church Order reference row, although
its unit text and IDs are identical. **That candidate is not selected to
ship in this PR.** If Captain chooses it for a later app release, bump all
three corpusVersion constants to **17**, build matching metadata and
regenerate/verify the affected goldens using the documented Flutter process.
Do not replace the bundled archive without that version bump. No database,
archive, model weight or release binary is committed in this PR.

### Both apps: automated checks and what they establish

- Ingester self-tests pass, including both Wesley and EEBO.
- Full Flutter suite: **1,909 tests pass**, with four opt-in tests skipped;
  full Swift suite: **844 tests in 87 suites pass**, with the same two known
  encoder runtime-tolerance issues. Flutter analysis is clean. The opt-in
  EEBO release scenarios were run separately against the actual files below.
- New opt-in tests install **all 52 actual fragments** through each app's
  normal manifest, checksum, download, merge and spelling-index paths. They
  exercise fresh installs and upgrades from the preceding 733-work space-4
  candidate, retain every old source/unit/chunk row and verify every installed
  fragment checksum. Fresh and upgrade scenarios pass in both apps.
- Both readers' segmentation code processes **all 759 new units** and retains
  every non-whitespace character at its original UTF-16 offsets, including
  **386 paragraph marks and 509 `[…]` gaps**. Exact original text is compared
  with the ingester output, including Prayer Book rubrics. Search, scoped Ask,
  Exact/Close labels and both FTS integrity checks pass against the installed
  new works.

These are real installer and reader-code checks, **not a visual read-through
of the app windows**. Desktop-control tools are unavailable in this chat.
There was no phone/device timing, physical-device test or public space-3 to
space-4 annotation migration test.

To repeat just the release checks on this Mac:

```sh
export COUNCIL_EEBO_PACKS="$PWD/dist/eebo-v3/stage/dist/packs"
export COUNCIL_EEBO_BASELINE_PACKS="$PWD/dist/corpus-v20"
flutter test test/eebo_release_test.dart
swift test --package-path apple/CouncilCore --build-system native --filter EeboReleaseTests
python3 tools/verify_eebo_release.py \
  --db dist/eebo-v3/stage/assets/theology.db \
  --baseline-db ../council/assets/theology.wesley-2026-12-18.db.presafe \
  --packs "$COUNCIL_EEBO_PACKS" --baseline-packs "$COUNCIL_EEBO_BASELINE_PACKS" \
  --out dist/eebo-v3/verification.json
```

### Left for Captain's Mac

1. Review draft PR 187, especially the transcription omissions, the 21
   audit flags, pack descriptions and the staged artifact inventory. The
   data/code checks above are complete; do not repeat the ingest on top of
   the advanced ledger.
2. In **both apps**, read representative units of all nine works, especially
   Prayer Book rubrics, the 386 paragraph marks and the 509 `[…]` places.
   Check layout, typography, selection and an actual note/highlight. That
   visual check remains open and is required before calling the reader
   verification complete. Flutter needs an Android, Linux or Windows build;
   never recreate its removed macOS/iOS targets.
   The report's `readerSamples` lists one unit from each new work with a
   gap marker, including Prayer Book unit **188482** (Evening Prayer, with
   both `¶` and `[…]`) for a concrete starting point.
3. After review, decide when to merge and publish. Keep the original
   space-4 production backup, promote the reviewed staged 742-work database
   deliberately, and use the staged manifest with its exact 52 archives.
   The old 732-work live file is not the build baseline. Copy the staged
   website export into the site repo only as part of the approved release.
4. Ship these packs only with an app that includes PR 189 and accepts ID
   space 4. If the optional regenerated core is selected instead of the
   retained bundle, do the version-17/core/golden steps above first. Signing,
   uploading, publishing and release promotion remain Captain's actions.

## 2026-12-19: fixes from Captain's read of the review app (BORG)

SHRAN was out of usage, so these were done in a claude.ai thread and
need SHRAN's review and a rebuild on the Mac. Nothing was published.

**1. Spelling table version 4.** A search for *magnify* didn't reach the
Prayer Book's Benedicite ("praise him, and magnifie him for ever") in the
top 40, though *magnifie* found it first: the table had *glorifie*,
*sanctifie*, *iustifie* and *testifie*, but not *magnifie*.
`shared/search/spelling.json` now has 54 more old *-ie* forms (378 pairs):
every one in the nine works whose modern *-y* form is in the WEB or ASV
Bible and whose old form never is, seen at least twice, plus the verbs
*supplie*, *specifie*, *notifie*, *applie* and *praie* seen once. *Carrie*
is left out because it is a name. None occurs in the bundled KJV, so the
core is unaffected. Both apps' tables are regenerated, and
`shared/search/cases.json` has two new real passages (the Benedicite, and
*crucifie* in the Homily of Obedience), so both apps' spelling tests and
the release tests now search for *magnify* and *crucify* in those works.
The two tests that used the last case now name the Jewel case (index 4)
they were written around.

The version bump changes the embedding input of every existing chunk that
holds one of the 54 words, so **the staged v3 packs are stale.** On the Mac,
against the staged database:

```sh
.venv/bin/python tools/build_embeddings.py --incremental --write   # refreshes changed inputs
python3 tools/build_packs.py --write                              # expect id space 4 unchanged
```

then rerun `tools/verify_eebo_release.py`, the two opt-in release tests,
`flutter test`, `swift test`, and rebuild the review app.

**2. Title bar named the wrong section (Apple app).** The native reader
learned which section is at the top only from the moment a section began
to cross the line under the bar. A section already across that line when
its neighbours changed height (text arriving for sections shown at an
estimated height) never reported, so the bar kept an earlier name, such as
"Morning Prayer (part 2)" over Evening Prayer. Each section now reports
every move, and `ReadingLine.section(at:in:)` (CouncilCore, with
`ReadingLineTests`) picks the section across the line from all their
current positions. The Flutter reader has no such label: its bar shows the
work's name, and each page carries its own section heading, so there is
nothing to fix there.

**3. Unreadable places break words: a proposal for Captain.** No unit text
or id was changed. Of the 509 `[…]` places, the TCP's own `extent` says:

| Kind | Count | Example now |
|---|---|---|
| Letters, number known | 374 | "Mol[…]ch", "co[…]s and charges" |
| Letters, number uncertain ("3+ letters") | 14 | "my sin is […]e me" (Psalm 51.3) |
| Whole words | 81 | "Counsel to the […] of the Church" |
| Longer spans | 30 | "thy servant […], that he" |
| Not in Latin letters (Greek the keyers didn't type) | 10 | "the Greek word […], an Idol" |

By where they fall: 177 inside a word, 107 at a word's start, 95 at its
end, 130 between words. Proposed, before these works are first published
(no reader holds them yet, so their text can still change at no cost to
anyone's notes; after release it is frozen):

- **Known letters:** one `·` per missing letter, joined to the word as
  printed: "Mol·ch", "co··s". The word keeps its shape and its length,
  as the TCP's own reading view shows it.
- **Uncertain letters, words and spans:** keep `[…]`, so nothing pretends
  to know how much is lost.
- **Not in Latin letters:** the TCP describes these only as "in
  non-Latin alphabet", not as Greek, so use its wording:
  `〈in non-Latin alphabet〉`. They are not damage, and `[…]` says they are.

It is an ingester change (`inline` in `tools/ingest_eebo.py` reads
`reason` and `extent`), the gap counts per work stay the same, the units
and their ids stay the same, and only those 384 places' characters change;
it then needs the same rebuild as item 1. Search is unaffected either way:
a `·` or `[…]` matches no word. If Captain prefers to keep `[…]`
everywhere, nothing more is needed.

### Captain’s gap decision and spelling review

Captain chose the dot display. The ingester now writes one `·` per known
missing letter (374 places), keeps `[…]` for uncertain letters, words and
spans (125), and writes `〈in non-Latin alphabet〉` for TCP's foreign gaps
(10). Its per-work checks still count 509 body gaps. Parsing measures gaps
at their former width for unit division. Replacing the new markers with
`[…]` reproduces the v3 titles and bodies exactly for all 759 units.
The staged corpus was corrected in place, using the copy of the 742-work
v3 database and the published, pre-EEBO ledger for the ID-space check.

The v4 table has 54 additions, for 378 pairs. Both generated tables match
the shared source. The Benedicite and Homily fixtures cover `magnify` and
`crucify`; both literal-line tests still use their original Jewel fixture.
The new keys matched no English words or proper names in the Mac's word
lists and none in the corpus's work titles or author metadata. Some are
valid modern French forms, such as `Italie`, `hypocrisie`, `modestie` and
`signifie`, so global folding can change a literal French query. Also,
`prophesie → prophesy` is ambiguous in these editions. The Prayer Book uses
it as a verb, whereas the Homilies and Jewel also use it as the noun
`prophecy`. Both caveats are for Captain's review. The v4 table still
matches BORG's commit.

### Version 4 rebuild and Mac review

The new stage is `dist/eebo-v4/candidate/`. Its `assets/theology.db` is a
copy of the v3 742-work stage corrected in place. The 124 affected EEBO
units include three headings with gap characters. All 759 EEBO units
keep IDs **188464–189222**. Column-by-column comparison against the
pre-EEBO corpus finds zero changes or omissions across 733 source rows,
110,104 unit rows and 459,632 chunk rows.

The combined build computed **1,377 vectors** over v3, of which **409**
belong to existing works and **968** to the nine EEBO works. Spelling
alone would recompute 721 on the uncorrected v3 corpus. Rechunking the
corrected text leaves 2,803 EEBO chunks and one fewer than v3. The full
corpus now has **462,435** complete vectors. A repeat incremental run
found zero work. Compared with the 733-work baseline, **1,310** existing
vector payloads differ across 25 downloadable fragments and the core
(the core accounts for the same two changes as v3). See
`docs/benchmarks/eebo-v4-2026-12-19.json` for both comparisons by fragment.

The builder reports **ID space 4 unchanged**. All 52 archives and 41
collections were checked by `verify_eebo_release.py`. Seven archive
payloads differ from v3: Anglican, Baptist, Calvin and Reformed have
revised text, chunks and vectors, and Hodge, Knox and Spurgeon have
vector changes. The bundled core remains the committed version 16.
Fresh installs and upgrades pass with the actual version 4 packs in both
apps. Both installer suites find the Benedicite within 40 results for an
unscoped `magnify` search and check all three kinds of gap markers. The
full Flutter suite passes 1,909 tests (four opt-in tests skipped); the
full Swift suite passes 849 tests in 88 suites (two known encoder issues).
The audits report zero contents-only works and zero unprovenanced removals.

On Captain's Mac, the rebuilt app is
`dist/eebo-v4/Council EEBO Review.app`. Whole-library Search for
`magnify` showed the Benedicite in Morning Prayer (part 2), with
`magnifie` printed in the excerpt. Scrolling down and back in the Prayer
Book changed the title bar from Evening Prayer (part 1) to (part 2) and
back. The Prayer Book is left open on unit 188482, with *The Books of
Homilies* in a second window. Psalm 51.3 shows `[…]e me` because the TCP
does not give an exact letter count there.

Captain's remaining work is the wider visual pass over the nine works,
including Flutter on a supported platform, review of the spelling
ambiguities above, and the merge and release decision. Use the version 4
manifest and archives in `dist/eebo-v4/candidate/dist/packs/`.

## Already in Council

The Thirty-Nine Articles, the Church Catechism, the Savoy Platform and the
Westminster Confession and catechisms are in from modern-spelling editions;
the TCP copies are no better for reading and are not taken. The Prayer
Book's own Catechism is in the 1662 book as printed; it is a separate text
from the Schaff copy, so nothing is replaced. Wesley's Notes on the New
Testament are in merged PR 186 from CCEL and are part of this build baseline.

## Not taken, and why

- **Hooker, *Laws of Ecclesiastical Polity*.** Being handled on its own task;
  the research file (section 12) prefers the Keble 1888 edition, modern
  spelling, with TCP A44334 as a second witness.
- **Odes of Solomon.** Not in any included tradition's canon.
- **Peshitta New Testament.** Syriac; adds no books to the canons Council
  carries.
- **Wikisource texts (CC BY-SA).** Captain's rule is to flag CC BY-SA, not to
  add it silently; none of these was in scope and of better text than what
  Council has.
- **archive.org OCR.** Below the text standard; usable only as a second
  witness.
- **The 1649 Cambridge Platform (A55001/N00008).** Far more unreadable places
  than the 1671 printing taken.
- **The Orthodox Creed (1679).** Not in EEBO-TCP.

## Could not be opened from here

The open library's GitHub release archives and andcross.studio returned 403.
The repository itself (catalogue and text files) was read from a public
clone.

## Follow-ups worth a look

- CCEL works the open library also lists, in modern spelling and so not
  held by search: Luther's *Bondage of the Will* (the open library names
  Cole, 1823; `TODO.md` asks for an edition that says so, so check the CCEL
  text against a Cole printing first), Ignatius's *Spiritual Exercises* (Mullan, 1914; research file
  section 8), Teresa's *Interior Castle* (Stanbrook, 1921).
- More formularies on `SOURCES.md`'s wanted list that the same ingester
  could take, one manifest entry each, if the TCP has a clean copy (not
  checked): the Westminster Form of Church Government, the Directory for
  Family Worship, the First Book of Discipline (1560), Beza's Confession.

## Not tested

The full nine-work visual read-through, physical-device timing and public
space-3 annotation migration remain untested. Full-corpus embeddings, actual pack
writes, fresh installs, upgrades and both readers' segmentation have now
been checked as detailed above. The changelog entry remains in the PR
body to avoid conflicts with other open release entries.
