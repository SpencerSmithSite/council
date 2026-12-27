# Search spelling — implementation and release handoff, 2026-12-18

Branch `codex/old-spelling-search`, based on main after PR 186. Work is in the
existing `/Users/spencer/Programming/council/wesley-notes` worktree to reuse
the corpus and build caches. Draft [PR 189](https://github.com/SpencerSmithSite/council/pull/189)
contains the work; nothing is merged or published. PR 187's code and corpus
data are unchanged; its handoff also receives the pack-description check.

## What changed

`shared/search/spelling.json` is the shared, versioned table of 324 explicit
whole-word equivalents. Generated Dart and Swift tables are checked in CI;
Python reads the same file. This is a bounded spelling table, not a grammar
moderniser or a general spellchecker. Unknown words pass through. Greek,
combining marks, larger words, and modern words such as *true*, *clue*, *bee*
and *doe* are covered by negative tests. See `shared/search/README.md`.

Following BORG's review, version 3 removes the ambiguous *vs* → *us* and
*powre* → *power* pairs. Dart, Swift and Python regression tests preserve
both words, including versus/verses queries and *powre out thy wrath*.
Both generated app tables use version 3; Python reads it from the shared JSON.

Both apps retain the original `content_fts` index. A contentless
`spelling_fts` index holds only units whose content or title changes under
the spelling table. Its `variants` column restricts supplementary matches to
words actually changed in that unit. This prevents one old spelling from
boosting every ordinary word in its passage. The two result lists are fused
by reciprocal rank; literal phrase hits lead spelling-equivalent phrase hits.
Author/work/tradition scopes apply to both indexes.

On first open, candidate units are selected through the existing FTS index.
The code reads only those units, rather than scanning every character in the
library. The index is versioned, built transactionally, and maintained within
pack installation, replacement and removal transactions. It can be discarded
and rebuilt. Results always join back to the original unit, and Ask chooses
its chunk by normalised term overlap while returning the original slice.

Semantic query inputs and build-time document inputs use the same spelling
table, with the same MiniLM model and 384-byte vector format as before.
`build_embeddings.py --incremental` now also refreshes affected existing
vectors; fingerprints in the build-only `search_embedding_inputs` table make
the next incremental run do no work. Missing and affected chunks are selected
through SQL and FTS, so the incremental path does not read the whole corpus
into Python strings. Search tags use the same spelling equivalents.

Quote checking continues to compare original words. Recognised spelling
equivalents count as spelling differences and earn Close, including short
words such as *sin/sinne*. Original wording can still earn Exact. Native
reader hit ranges are found in the original string, preserving UTF-16 offsets.

## Verification

- Flutter **3.44.8**, the CI-pinned toolchain: full analysis clean; **1,908
  tests passed**, with two opt-in release/benchmark tests skipped.
- Swift: **842 tests in 86 suites passed**, including pack, search, anchor,
  reader and prompt goldens. The two pre-existing query-encoder runtime
  tolerance cases (`ent-catholic`, `edge-long`) remain known issues. The full
  local suite needed ordinary macOS audio-component access; a restricted run
  crashed in the unrelated speech tests. It passed with that access.
- New tests replay real EEBO-TCP passages for all five requested examples;
  modern words, phrases and Ask find the old text within the chosen work.
  Literal famous lines lead Close equivalents. Actual pack installation,
  replacement and uninstall exercise both apps' index maintenance. Failed
  transactions restore index entries. Existing goldens are unchanged.
- Python ingester tests, spelling tests, generated-table check and generated
  theme check pass. The real-model spelling test confirms identical embeddings
  for old/modern inputs, refreshes an existing affected vector, keeps an
  unaffected vector byte-for-byte, and verifies incremental idempotence.
- Hosted Flutter analysis and tests pass. The Linux desktop run executes all
  40 queries after updating its recorder to ignore the index-existence probe.
  Its strict comparison remains red only for the documented
  `kw-covenant-abraham` and `edge-long` runtime drift: 766 differences confined
  to their vectors/vector rankings and `edge-long`'s consequent Ask ranking.
  A recursive comparison of the regenerated artifact found **zero unexpected
  differences**, with every lexical stage unchanged and both query inputs
  unchanged by normalisation. The fixture is retained as its README requires.
  See [run 50402472218](https://github.com/SpencerSmithSite/council/actions/runs/50402472218)
  (code commit `468c6ac`) and
  `docs/benchmarks/search-spelling-linux-golden-review-2026-12-18.json`.

Full-corpus checks used copies, never the shared live database. The copies
contain the 733-work Wesley snapshot plus PR 187's nine prepared works:
**742 works, 110,863 units, 487,480,916 characters**. All **733 existing
source rows, 110,104 existing unit rows and 459,632 existing chunk rows**
were compared column for column: none changed or disappeared. The digest of
all 110,863 units also stayed identical through indexing and embedding.
The ID-space check remains **4**. No unit text or id is modified by this PR.

The copy has **462,436 complete vectors**. Normalisation changed **1,307
existing vectors**; these are search-index values, not unit text. Subsequent
incremental embedding reports zero pending chunks. A verification pack of
all nine new works holds 759 units, and both pack and core exporters exclude
the private spelling index and build bookkeeping tables. These verification
files are not an official release's fragment layout.

## Size and speed

The report in `docs/benchmarks/search-spelling-2026-12-18.json` records the
initial version-2 table (326 pairs), before BORG's two removals. Those index
measurements and vector-refresh counts above must be rerun with version 3
when preparing the production packs; they are retained as dated evidence.
The report is generated
from actual Swift and Dart runs. Each search is warmed once, then measured
seven times; the table gives the median in milliseconds. Before runs use the
current query normalisation with the supplementary index absent, isolating
the index's added cost. These are local Mac test/debug measurements, not
phone measurements or timings of the old released binary.

Both engines index **1,023 units**. Their FTS data blocks have the same
SHA-256, and cost **2,828,121 bytes** (2.83 MB) beside the original index's
205,082,442 bytes: **1.38% extra index payload**. SQLite allocation grows
about 3.19 MB including the other index tables and bookkeeping.

| Query | Swift before → after | Dart before → after |
| --- | ---: | ---: |
| virtue | 26.87 → 26.64 | 16.96 → 16.86 |
| heaven | 95.47 → 93.96 | 53.99 → 53.85 |
| sin | 169.09 → 169.07 | 97.19 → 97.77 |
| justify | 7.56 → 8.94 | 5.14 → 6.04 |
| love | 92.18 → 96.36 | 53.97 → 55.45 |
| "all love of virtue" | 13.69 → 14.76 | 13.86 → 14.89 |
| "He was made man that we might be made God" | 87.50 → 91.57 | 86.14 → 87.83 |
| grace | 83.49 → 80.68 | 47.30 → 46.92 |

First-build time on this complete library: **7.33 seconds Swift** and
**1.53 seconds Dart**. Later opens check the version and retain the index.
The index itself still contains only postings; no normalised copy of all
the library's text is stored. The model and vector width do not grow.

## What PR 187 still needs

1. Review and merge this search PR, then rebase PR 187 onto main. Resolve its
   existing ingester-test conflict by keeping both Wesley and EEBO tests.
   The explicit old-spelling-search hold is cleared by the search change
   landing, rather than by changing PR 187's draft flag now.
2. On the production corpus, load the nine works above the current ledger's
   high-water mark. The copy's units are **188464–189222** after Wesley,
   rather than the older sample rehearsal's range. Run the full sequence:

   ```sh
   python3 tools/ingest_eebo.py fetch
   python3 tools/ingest_eebo.py parse
   python3 tools/test_ingesters.py
   python3 tools/load_ccel.py --units tools/data/eebo_units.json --write
   python3 tools/tag_units.py --write
   python3 tools/build_chunks.py --write
   .venv/bin/python tools/build_embeddings.py --incremental --write
   python3 tools/audit_corpus.py
   python3 tools/audit_completeness.py
   python3 tools/prune_unprovenanced.py
   python3 tools/build_packs.py --write
   python3 tools/export_catalogue.py --out <site>/public/council/assets/data/sources.json
   ```

3. Stage the official fragment layout, manifest and catalogue; validate
   fresh installs and upgrades against those actual files in both apps.
   **Check each pack's description against its actual contents**, so it never
   lists a work that the pack does not contain.
   **Compare vectors as well as text before reusing an archive.** In this
   rehearsal, normalisation affects 27 existing published fragments plus the
   core. The earlier eight-new/44-reused archive plan cannot simply be carried
   forward. The benchmark report lists the affected fragment IDs. The new
   works additionally affect Anglican, Reformed, Baptist and Calvin files.
4. Check the bundled core decision with the app release. The rehearsal
   changes two KJV vectors and adds the Church Order reference row, so a
   regenerated core is different even though its unit text/ids are identical.
   **If that regenerated `assets/theology.db.gz` ships, bump `corpusVersion`
   consistently in both apps and the builder**, as AGENTS.md requires. This
   search PR leaves the existing bundle and all version constants unchanged.
5. Read the new works in the apps, especially Prayer Book rubrics, paragraph
   marks and `[…]`, and review PR 187's changelog entry. Publish those packs
   with an app that includes this search feature and accepts their ID space;
   the currently public space-3 app cannot install the prepared space-4 packs.

## Reproducing the measurements

The starting full corpus is `wesley-notes/assets/theology.db`, still 733
works. Only `dist/spelling/` contains the 742-work test copies. The EEBO units
used for the rehearsal are copied from PR 187 into
`dist/spelling/eebo_units.json`; they are not added to this branch's corpus.

```sh
python3 tools/benchmark_search_spelling.py --db assets/theology.db \
  --units dist/spelling/eebo_units.json --out dist/spelling/fresh-swift.db
cp -c dist/spelling/fresh-swift.db dist/spelling/fresh-dart.db  # macOS clone
COUNCIL_SPELLING_BENCH="$PWD/dist/spelling/fresh-swift.db" \
  swift test --package-path apple/CouncilCore --build-system native \
  --filter SearchSpellingBenchmarkTests
COUNCIL_SPELLING_BENCH="$PWD/dist/spelling/fresh-dart.db" \
  flutter test tools/search_spelling_benchmark_test.dart
.venv/bin/python tools/test_search_spelling_embeddings.py
```

The full-corpus and model checks, logs, preservation report and verification
exports are in `dist/spelling/`. No release, sign-in, purchase, hosted AI call,
or live user database migration was performed. Physical phone timing and
visual inspection of the nine new works are not tested here.
