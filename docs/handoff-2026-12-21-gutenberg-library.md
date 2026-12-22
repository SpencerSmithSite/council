# Handoff: the Project Gutenberg library, 2026-12-21

Branch `claude/project-thread-37i0vv`, PR 202, issue
[#231](https://github.com/SpencerSmithSite/council/issues/231). First written
for the session that would do the corpus build; the build ran on 2026-12-21 and
is described first. **The packs are built and nothing is published.**

## Loaded and packed, 2026-12-21

Built on Captain's Mac in `~/Programming/council/gutenberg-library`, from the
742-work corpus that corpus-v20 was built from (it matches `id_ledger.json` as
it stood on this branch, entry for entry, and the local v20 files match the
GitHub release by checksum).

| units file | works | units | unit ids |
|---|---|---|---|
| `gutenberg_library` | 77 | 14,555 | 189223–203777 |
| `expositors_bible` | 49 | 5,745 | 203778–209522 |
| `maclaren_expositions` | 15 | 3,418 | 209523–212940 |
| `wesley_works` | 19 | 276 | 212941–213216 |
| `whitefield_works` | 5 | 1,676 | 213217–214892 |
| `catechism_explanations` (Stump and Sverdrup, PR 196) | 2 | 510 | 214893–215402 |
| **Total** | **167** | **26,180** | **189223–215402** |

The corpus is now 909 works and 137,043 units. New source ids are 1633 to 1799.

- **Existing text is untouched.** Every row of `sources`, `content_units`,
  `content_tags`, `content_chunks` and `chunk_embeddings` in the backup is
  still there, unchanged. `--replace-published` was not used.
- 21,774 of the new units have tags; 113,500 new chunks, all with vectors.
- `audit_corpus.py`: 119,841 of 137,043 units primary text (87.4%; 87.0%
  before), and no new work without primary text. `audit_completeness.py`: no
  contents pages. `prune_unprovenanced.py`: nothing to remove. The only exact
  duplicates among the new units are 13 in Sverdrup, whose book prints the
  catechism whole and then again by section.
- **Id space 4, only appended; the migration map is empty.** These packs
  install into any app already on space 4.

Where things are, all git-ignored:

- corpus: `assets/theology.db`; the 742-work corpus before the load:
  `assets/theology.pre-gutenberg-2026-12-22.db.presafe` (sha256 starts
  `ab9933fe`), a copy of
  `~/Programming/council/wesley-notes/dist/eebo-v4/candidate/assets/theology.db`;
- packs: `dist/packs` (55 fragments and `manifest.json`, 381.8 MB; v20 was
  304.5 MB);
- published v20 files: `~/Programming/council/withdraw/dist/corpus-v20-742`.

### Which fragments to publish

Every checksum differs from v20, because the load added 16 genres to
`source_types`, a table copied whole into every fragment. By content, 20 of 55
changed or are new (143.7 MB):

- **New (3):** `f-expositors-bible`, `f-maclaren-expositions`,
  `f-bible-reference`.
- **Gained works (17):** `f-ambrose`, `f-anglican`, `f-baptist`, `f-baxter`,
  `f-bunyan`, `f-calvin`, `f-catholic`, `f-fathers-rest`, `f-knox`, `f-luther`,
  `f-lutheran`, `f-methodist`, `f-moravian`, `f-old-catholic`, `f-orthodox`,
  `f-reformed`, `f-whitefield`.
- **Same works, text, tags, chunks and vectors (35):** all the others. Under
  Captain's reuse rule, publish the v20 file and its v20 manifest entry (bytes
  and sha256) for each of these, so readers aren't offered an update that
  changes nothing.

### The bundled core is unchanged, on purpose

`build_packs.py --write` also rebuilt `assets/theology.db.gz`. It holds the
same single work with the same text; only the genre list and two search
vectors (rounding, already so in the v20 corpus) differed. The committed file
was restored, so `corpusVersion` stays 16 and no app release is needed for it.
Do the same after any rebuild of this corpus.

### Two catalogue tests fail and need a decision

With the new `pack_catalogue.json`, two tests in
`test/pack_catalogue_test.dart` fail. They describe what readers will see, so
the tests were not loosened to pass. Any change belongs in both apps
(`pack_catalogue.dart` and `PackCatalogue.swift`).

- *Wesley is reachable by name*: among packs holding a named author, the apps
  suggest the one with the fewest works. Methodist & Wesleyan grew from 5
  works to 31 (22 of them Wesley's), so a question about Wesley now suggests
  Holiness, which has 11 works and one of his. Counting that author's works
  in each pack would fix it.
- *Installing the main collection quiets most of it*: with only Reformed
  installed, three subjects now bring a notice that most of the library's
  material is missing; the test allows two. The rest of the library grew more
  than Reformed did, so either the 80% threshold or the test's limit has to
  move.

## Before the build: fetched and parsed


Captain asked on 2026-12-20 for every entry on the Gutenberg shortlist
(about forty entries, several of them multi-volume). Gutenberg is unreachable
from the cloud sandbox, so the fetch and parse ran on Captain's Mac.

**165 works, 25,670 units, about 119.6 million characters.**

| units file in `tools/data/` | works | units | in git |
|---|---|---|---|
| `gutenberg_library_units.json` (official teaching, pivotal figures, study aids) | 77 | 14,555 | no (over 25 MB) |
| `expositors_bible_units.json` | 49 | 5,745 | no (over 25 MB) |
| `maclaren_expositions_units.json` | 15 | 3,418 | yes |
| `wesley_works_units.json` | 19 | 276 | yes |
| `whitefield_works_units.json` | 5 | 1,676 | yes |

- `tools/ingest_gutenberg_library.py` (`fetch`, `parse`) with
  `tools/gutenberg_library_works.py` (every work: Gutenberg number, date,
  tradition, kind, the ground for its public-domain claim, and `LEFT_OUT`),
  `tools/gutenberg_library_readers.py` and `tools/gutenberg_structure.py`
  (per-book heading readers). Cache: `.cache/gutenberg-library/<id>.txt`.
- Per-work sizes: `tools/data/gutenberg_library_counts.json`.
- The two untracked units files are on the Mac in
  `~/Programming/council/gutenberg-library/tools/data/`; anywhere else, rebuild
  them with `fetch` (about 15 minutes, 2 s between requests) then `parse`.
- Tests in `tools/test_ingesters.py`; `python3 tools/test_ingesters.py` passes.
- `SOURCES.md` (*The Project Gutenberg library — 2026-12-21*) and `TODO.md`
  updated.

## Rights

Every work is public domain in the US by publication date (before 1931),
except three, which rely on non-renewal. The US Copyright Office renewal
records for 1960 to 1977, as Gutenberg transcribes them (ebooks 11821–11856),
were searched on 2026-12-21:

| Work | Published | Renewal was due | Found |
|---|---|---|---|
| Hippolytus, *Apostolic Tradition*, tr. B. S. Easton (Gutenberg 61614) | 1934, Cambridge | 1961–62 | none (Easton's estate renewed only *The Eternal Word in the Modern World*) |
| Luther, *Commentary on Galatians*, tr. Theodore Graebner (1549) | about 1937–39 | 1964–67 | none |
| *St Benedict's Rule*, tr. Leonard Doyle (50040) | 1948, Order of St Benedict | 1975–76 | none (the Order renewed Virgil Michel's 1937 *Liturgy of the Church*, not this) |

Erdman's *Gospel of Luke* (26881) prints only 1936. The book is 1921, so the
1921 text is public domain by date. Erdman's family renewed his 1932–36
commentaries (Philippians, Colossians, Hebrews, Thessalonians, Revelation),
but no renewal of Luke appears in 1960–77. Checked 2026-12-21.

Left out on rights: *Orthodox Daily Prayers* (34981, a 1982 printing).

## Packs: the Commentaries section (decided)

`build_packs.py` assigns by title prefix, then author, then tradition, first
match wins. Captain decided on 2026-12-21: "Yes, let's add a commentaries
section, then have those as two separately downloadable packs." So this
branch adds:

- two fragments, `f-expositors-bible` (titles starting "The Expositor's
  Bible:") and `f-maclaren-expositions` (titles starting "Expositions of Holy
  Scripture"), placed before every author and tradition fragment so that, for
  example, Maclaren's Psalms volume doesn't fall into `f-baptist` and Marcus
  Dods's John doesn't fall into `f-reformed`. A title prefix is a new match
  rule (`title_prefixes`); the series has some thirty authors, so an
  `authors` list would have claimed their other works too;
- two collections of a new kind, `commentary`, which both apps show under a
  *Commentaries* heading after the authors. An app from before this change
  reads an unknown kind as *More*, so publishing these packs before the app
  release is harmless.

Every other new work has a tradition or author with a fragment (`f-luther`,
`f-calvin`, `f-knox`, `f-baxter`, `f-whitefield`, `f-ambrose`, `f-bunyan` by
author; `f-reformed`, `f-anglican`, `f-catholic`, `f-methodist`, `f-baptist`,
`f-lutheran`, `f-moravian`, `f-old-catholic`, `f-orthodox`, `f-fathers-rest`
by tradition), except two found during the build. Hurlbut's *Bible
Atlas* and Armstrong's *Names and Places in the Old and New Testament and
Apocrypha* are filed under Universal, which no fragment claims, and would have
gone into the app's bundled core beside the King James Version. Captain decided
on 2026-12-22 (UTC): a Bible Reference pack of their own. So `f-bible-reference`
claims both by title, and the collection *Bible Reference* (kind `other`, shown
under *More*) holds it. A collection whose fragments are
all empty is left out of the manifest, so building packs before the load
publishes no empty Commentaries entries.

The loader will create genres the database lacks, for example Discipline,
Church Order, Hymnal, Letters, Dictionary, Reference, Harmony, Catechism
Exposition and Conference Minutes; the full set is in
`gutenberg_library_works.py`.

## Remaining, in order

1. Decide the two catalogue tests above; the PR's checks stay red until then.
2. Optional, and only possible before publishing, since changing published
   text raises the id space: fix the defects listed under *Known gaps*.
   The ledger committed here already counts the new ids as settled, so to
   change units, start again from the `.presafe` corpus with the ledger from
   commit 45c4eae, and repeat the load.
3. After the merge, assemble the release: the 20 fragments above from
   `dist/packs`, the other 35 from corpus-v20, and a manifest that carries the
   v20 entries for those 35. Publishing it as `corpus-v21` is Captain's step.
4. Regenerate the website's `sources.json` with `export_catalogue.py`, run
   against this corpus.
5. Add a CHANGELOG entry. `build_daily_catechism.py` was not run: decide
   whether Home's question should draw on Stump and Sverdrup.

## Tested and not tested

- Tested: the ingester tests (all pass); on the three tracked files, no
  Gutenberg header, footer or licence text, no unit over 9,000 characters,
  units numbered in order; on the load, the checks under *Loaded and packed*;
  the Flutter pack manifest, pack golden and bundled corpus tests (pass) and
  catalogue tests (two fail, above).
- Not tested: installing the new packs in either app, search or Ask over the
  new works, the Swift tests, and the rest of the Flutter suite. The duplicate
  check against Council is by title and author, shared-wording spot checks and
  exact unit text, not a comparison of near-identical wording.

## Known gaps and judgement calls

- **Hengstenberg's *Christology*, vol. I:** all 195 unit titles start "Second
  Edition, Greatly Improved —", a title-page line read as a heading. It shows
  in every citation.
- **Ridgley's *Body of Divinity*, vol. III:** the last unit (196384) is the
  publisher's advertisement for another book.
- **Brownlie's *Hymns from the Greek Office Books*:** the last unit is the
  index of first lines.
- **Creeds & Confessions** is made of whole tradition fragments, so it grew
  from 11.6 to 39.2 MB and now brings Newman, two church dictionaries and a
  hymn-book with the creeds. Its description says so.
- **Wesley's *Works* (1771):** ten volumes skipped as *Sermons on Several
  Occasions* (already in) or his abridgements of other writers. *Directions to
  Children*, *Directions to Servants* and *A Word of Advice to Saints and
  Sinners* were left out as other writers' work from memory, not from the
  volumes; check before relying on it. Undated pieces carry the volume's date
  (1771–72).
- **Whitefield:** 57 of 59 sermons in volumes 5–6 are already in the CCEL
  selection; the two that aren't are kept, and volume 5 contributes nothing.
- **Knox's *Works* vol. 2** continues the *History* in his own spelling;
  Council already has a modernised *History*. Kept as the rest of the Laing
  set, of which vol. 1 is in.
- **Ambrose's *Letters* (1881)** includes the few letters the Nicene Fathers
  series gives, in another translation.
- **Robertson's *Harmony*:** columns rebuilt by verse number; 291 of 329
  passages matched exactly, the other 38 look like single-number misses and
  were not all checked.
- **Hurlbut's *Bible Atlas*:** text only, the maps are not carried.
- About 2,400 printed marginal notes (Lightfoot, Moule's Romans, Knox, Luther,
  Baxter), drawn charts and family trees are not carried over.
- The Missouri Synod hymn-book (76498) prints copyright 1927, not 1912.
