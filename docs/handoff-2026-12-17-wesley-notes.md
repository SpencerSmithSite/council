# Handoff: Wesley's Notes on the New Testament, 2026-12-17

Written for the next Claude Code session so the work isn't done twice. Done
in a claude.ai thread while Claude Code usage was out, on branch
`claude/project-thread-3fpkx7`. TODO item 6a.

## Done

**One new work, appended, replacing nothing published.**

| Work | Units | Source |
|---|---|---|
| Explanatory Notes upon the New Testament (John Wesley, 1755) | 349 | CCEL `wesley/notes`, New Testament half |

- `tools/ingest_wesley_notes.py` (fetch, parse) writes
  `tools/data/wesley_notes_units.json`. Tradition Methodist, kind Commentary,
  so it falls into the existing `f-methodist` fragment.
- Units: the preface, each book's introduction and outline
  ("Matthew: introduction"), and one unit per chapter ("Matthew 5"). A chapter
  over 9,000 characters is split at paragraphs into even parts
  ("Matthew 5 (1 of 3)"). 1.75 M characters; smallest unit 220, largest 8,958.
- The source row's notes tell the reader that the transcription has the notes
  only, without Wesley's revised translation of the text.
- `tools/data/packs.json`: the Methodist & Wesleyan description names the
  Notes again.
- `SOURCES.md` and `TODO.md` updated.
- Tests in `tools/test_ingesters.py` (`test_wesley_notes`): the New Testament
  cut, the running-head drop, dot leaders, even splitting, all 260 chapters
  present, and the work replaces nothing readers hold. All pass.

## Source choice

CCEL's export is the only clean text layer reachable. It holds the whole
Bible; only the New Testament half is taken (the 1765 Old Testament notes are
a different book and not part of the doctrinal standard). Every section was
checked by word-triple containment against archive.org's OCR of three
printings: Eaton & Mains (New York), Cordeux (London, 1813), Lane & Tippett
(New York, 1846). Lowest section 0.73, median 0.89. Controls, Wesley's own Old
Testament notes and his Sermons, scored at most 0.41. The ingester refuses
below 0.6.

The Wesley Center copy (wesley.nnu.edu, opened later the same day) was
compared against CCEL across the whole New Testament. It is the same e-text,
Sulu Kelley and Bill Brown's, but its editors cut the chapter numbers out of
Wesley's cross-references, and the printed editions sided with CCEL 811 times
to 224 over Matthew, Romans and Revelation. Its pages say "All Rights
Reserved". So CCEL stays the source. The comparison did find five places where
CCEL lost words; those are restored (`ERRATA` in the ingester), and each is
checked against the printed editions before it is applied, so none rests on
the Wesley Center's text.

## Known defects in the text (left as CCEL has them)

- Five dropped passages restored (Matthew's outline, Matthew 12:30, Acts'
  outline, 1 John 4:21, Revelation 2:2). Other slips stay, e.g. "Gnornon"
  for Bengel's *Gnomon* in the Revelation introduction (the Wesley Center has
  it too), "truth!Have" in the last line.
- Revelation 15:3's two-column table is scrambled; the Wesley Center and the
  scans scramble it differently, so it is left as CCEL has it.
- The chronological tables in Revelation 13 and at the end of Revelation 22
  are flattened into running text by CCEL; the dot leaders are removed, the
  words kept. The ages table at the end of Revelation 22 lacks its first row.
- Three chapters' verse-one notes have no verse number in CCEL (Mark 3,
  Luke 16, Acts 26).
- `audit_corpus.py` marks three units "mechanical phrase repetition" (Mark
  13, Mark 15, Revelation 1 (4 of 4)): lists of parallel-passage references
  like "Matt. xxiv, 1; Luke xxi, 5". Genuine text.

## Not linked to verses

The app has no place to attach commentary to a verse, so the Notes go in as a
readable work. Each note opens with its verse number ("1, 2. This short,
weighty, artless, candid dedication...", Luke 1), so a verse link can be built
from the text later. That's a feature
for the roadmap, not done here.

## To finish the release (needs the full database, not in the repo)

    python3 tools/ingest_wesley_notes.py fetch
    python3 tools/ingest_wesley_notes.py parse
    python3 tools/load_ccel.py --units tools/data/wesley_notes_units.json --write

then the usual corpus build (`build_chunks.py --write`, `build_embeddings.py
--write`, `build_packs.py`, id ledger, pack catalogue).

Checked on a copy of the sample `assets/theology.db.gz` only: the load
inserted 1 source and 349 units at ids 188115-188463 (above the published mark
188114); every existing unit and source was byte-for-byte unchanged; and
`build_packs.check_id_space` reports id space 4 unchanged, "this build only
appends".

## Not tested

- The full-database load, chunking, embeddings and `build_packs.py` on the
  real corpus. `f-methodist` grows by about 1.75 M characters; if that makes
  the Methodist download too large, the Notes could be given their own
  fragment by author or title, but that is a choice for the pack layout.
- Either app build (Apple or Flutter) reading the new units, and how the
  reader's paragraph segmentation handles long verse notes.
- CHANGELOG.md: the entry is in the PR description, left out of the PR so it
  doesn't conflict with other open branches.
