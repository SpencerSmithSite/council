# Handoff: the Project Gutenberg library, 2026-12-21

Written for the session that does the next corpus build, so nothing is done
twice. Branch `claude/project-thread-37i0vv`. TODO item *Load the Project
Gutenberg library*.

## Done

Captain asked on 2026-12-20 for every entry on the Gutenberg shortlist
(about forty entries, several of them multi-volume). Gutenberg is unreachable
from the cloud sandbox, so the fetch and parse ran on Captain's Mac.

**165 works, 25,670 units, about 119.6 million characters. Nothing loaded.**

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
by tradition), so nothing falls into core. A collection whose fragments are
all empty is left out of the manifest, so building packs before the load
publishes no empty Commentaries entries.

The loader will create genres the database lacks, for example Discipline,
Church Order, Hymnal, Letters, Dictionary, Reference, Harmony, Catechism
Exposition and Conference Minutes; the full set is in
`gutenberg_library_works.py`.

## Remaining, in order (on the Mac, after the 2026.12.20 release)

```bash
cd ~/Programming/council/gutenberg-library   # or a fresh worktree of this branch
python3 tools/ingest_gutenberg_library.py fetch   # skips cached files
python3 tools/ingest_gutenberg_library.py parse
for f in gutenberg_library expositors_bible maclaren_expositions wesley_works whitefield_works; do
  python3 tools/load_ccel.py --units tools/data/${f}_units.json --write
done
python3 tools/tag_units.py --write
python3 tools/build_chunks.py --write
.venv/bin/python tools/build_embeddings.py --incremental --write   # long: about 25,000 new units
python3 tools/audit_corpus.py && python3 tools/audit_completeness.py
python3 tools/prune_unprovenanced.py
python3 tools/build_packs.py --write   # must say "only appended"
```

Then check each affected pack's description in `packs.json` so it names
what it now holds, regenerate the website's `sources.json` with
`export_catalogue.py`, and add a CHANGELOG entry.

## Tested and not tested

- Tested: the ingester tests; on the three tracked files, no Gutenberg header,
  footer or licence text, no unit over 9,000 characters, units numbered in
  order.
- Not tested: the load, even on a copy; the two untracked files were checked
  on the Mac only. The duplicate check against Council is by title and author
  plus shared-wording spot checks, not a full text comparison.

## Known gaps and judgement calls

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
