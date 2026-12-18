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

## Full build completed, 2026-12-18

Worktree: `/Users/spencer/Programming/council/wesley-notes`, branch
`codex/wesley-notes`, based on PR 186 at `a866b1d`. The full database was
copied with SQLite's backup API from `council/assets/theology.db`; the shared
live database and the earlier `withdraw` release candidate were left alone.

For further corpus builds, use `wesley-notes/assets/theology.db`. A complete
copy is also preserved at
`council/assets/theology.wesley-2026-12-18.db.presafe`. The older shared live
database still has 732 works, whereas this branch's ledger records 733:
reloading Wesley into that older database against the new ledger would
allocate different IDs. Continue from the verified snapshot, or bring the
shared database forward from it before the next ingest.

The fetched CCEL text and all three scan witnesses reproduce the committed
units file exactly. All ingester self-tests pass. The full pipeline ran:

```sh
python3 tools/ingest_wesley_notes.py fetch
python3 tools/ingest_wesley_notes.py parse
python3 tools/load_ccel.py --units tools/data/wesley_notes_units.json --write
python3 tools/tag_units.py --write
python3 tools/build_chunks.py --write
.venv/bin/python tools/build_embeddings.py --incremental --write
python3 tools/audit_corpus.py
python3 tools/audit_completeness.py
python3 tools/prune_unprovenanced.py
python3 tools/build_packs.py --write
python3 tools/export_catalogue.py --out dist/sources.json
```

| | Before | After |
| --- | ---: | ---: |
| Works | 732 | 733 |
| Units | 109,755 | 110,104 |
| Chunks and vectors | 457,982 | 459,632 |
| Tag associations | 243,185 | 244,325 |
| Characters | 482,742,477 | 484,493,008 |
| ID space | 4 | 4 |

The Notes are source 1623, units 188115–188463, above the old published mark
188114. Every existing row in `sources`, `content_units`, `content_chunks`,
`chunk_embeddings`, `content_tags`, `traditions`, `source_types`, `authors`,
`tags` and `branches` was compared with the pre-load snapshot: none changed
or disappeared. `PRAGMA quick_check` passes. Evidence is in
`dist/append-verification.json` and the build logs in `dist/`.

The completeness audit finds no contents-only work, missing New Advent part
or missing manifest work. The provenance audit has nothing to remove. The
corpus classifier adds 346 primary-text units and the three already documented
reference-list false positives; its existing summary/boilerplate counts and
three sources with no confidently-primary unit are unchanged. These checks
do not newly certify every older work in the corpus.

The bundled KJV's schema, logical rows and FTS postings match the old core.
Its regenerated SQLite FTS shadow pages differ physically, so the original
`assets/theology.db.gz` is retained. The built-in pack catalogue and ID ledger
are updated, and the changelog entry is now present.

## Checks through both apps

`WesleyNotesReleaseTests.swift` and `test/wesley_notes_release_test.dart`
are opt-in tests of the real built files. Each passed with a fresh core and
again after installing the previous prepared Methodist collection. They run
the app's actual `PackService`, including checksum, decompression, merge and
FTS rebuilding; compare all 349 sections with the units file; check that
segmentation leaves no words inaccessible; require 1,650 vectors covering
every new unit; find the restored Matthew quotation in FTS; and preserve the
old passages under their original IDs. FTS's external-content integrity
check also passes.

Related pack, library and segmentation tests passed: 25 Swift tests and
199 Flutter tests in the selected suites. Flutter analysis of the new test
passes. The local Flutter is 3.50.0 / Dart 3.14.0, newer than CI's 3.44.8;
its temporary dependency/registrant changes are excluded from the change.

To repeat the release smoke tests from this worktree:

```sh
export COUNCIL_WESLEY_PACKS="$PWD/dist/corpus-v20"
# Leave this unset for a fresh installation; set it to test the upgrade:
export COUNCIL_WESLEY_BASELINE_PACKS="$PWD/../withdraw/dist/corpus-v20"
flutter test test/wesley_notes_release_test.dart
swift test --package-path apple/CouncilCore --build-system native \
  --filter WesleyNotesReleaseTests
```

The unit tests run on the Mac. No signed application binaries, physical-device
checks or visual reader inspection were done for this content addition.

## Prepared release files, still unpublished

Use **`wesley-notes/dist/corpus-v20`**, not `dist/packs` and not the older
`withdraw/dist/corpus-v20` without incorporating Wesley. It has all 52 files
and `manifest.json`, totalling **302,665,974 bytes** in 41 collections.
Only `f-methodist.db.gz` differs from the previously prepared v20; the other
51 archives are reused byte for byte. This keeps the decision to reuse 44
published v19 archives: there are still only eight changed fragments against
v19. Every staged file's size and SHA-256 matches the manifest.

New Methodist fragment: 3,475,968 bytes, four works, 529 units, 5,297 chunks;
SHA-256 `eb527329961326986e492536ba8d90c4d9d0a52161087ddc48caec9c652fcc63`.
The whole Methodist & Wesleyan collection includes Whitefield as well:
five works, 4.7 MB. Creeds & Confessions shares this fragment and becomes
63 works, 9.8 MB.

**Publish with the pending app release for ID space 4.** The currently
public packs are still `corpus-v19`, and the latest public app is
2026.12.13, so unchanged space 4 here does not make these packs compatible
with the public space-3 app. Follow `RELEASING.md`: stage the complete folder,
verify the release candidate against it, then make the packs current only
with the matching app release. Keep `withdrawn` and `withdrawnTraditions`
from this manifest. No release has been uploaded or made current by this work.

`dist/sources.json` is the newly exported website catalogue. It still needs
to accompany publication in the website repository. The original text defects
listed above remain; this build makes no additional corrections to Wesley.
