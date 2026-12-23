# Handoff: four more English Bibles, 2026-12-22

Prepared in a cloud session, which doesn't have the full corpus (issue 214).
**Not loaded and not published:** see *Left to do*.

## Done

| Work | Units file | Source |
|---|---|---|
| Young's Literal Translation | `engylt_units.json` | <https://ebible.org/Scriptures/engylt_usfm.zip> |
| Darby Translation | `engDBY_units.json` | <https://ebible.org/Scriptures/engDBY_usfm.zip> |
| Webster's Revision | `engwebster_units.json` | <https://ebible.org/Scriptures/engwebster_usfm.zip> |
| Geneva Bible (1599) | `enggnv_units.json` | <https://ebible.org/Scriptures/enggnv_usfm.zip> |

- Each is 1,189 chapters, in the same units, titles and order as the King James.
- `tools/data/packs.json`: a fragment and a collection each. The fragments claim
  their work by title, so another work by Darby or Webster isn't drawn in.
- *About this verse* is offered in Young, Darby and Webster from the next app
  release (`kjvNumberedBibles`, both apps). Not in the Geneva, which divides
  parts of Job and a few other chapters differently.
- What was taken out of the text, and what is inferred about the editions:
  *Scripture* in `SOURCES.md`.

## Left to do

On Captain's Mac, in a new worktree with a **copy** of
`~/Programming/council/berean-bible/assets/theology.db` (910 works, 138,230
units; the corpus behind `corpus-v22`):

```bash
for b in engylt engDBY engwebster enggnv; do
  python3 tools/load_ccel.py --units tools/data/${b}_units.json --write
done
python3 tools/tag_units.py --write
python3 tools/build_chunks.py --write
.venv/bin/python tools/build_embeddings.py --incremental --write
python3 tools/audit_corpus.py && python3 tools/audit_completeness.py
python3 tools/prune_unprovenanced.py
python3 tools/build_packs.py            # report first
python3 tools/build_packs.py --write
```

Expect 914 works, 142,986 units, new ids 216590 to 221345, and "only appends" at
id space 4. Stop if the build says anything else.

- **The text corrections** (`docs/handoff-2026-12-22-text-corrections.md`, on
  pull request 317) also add new ids after 216589. Whichever is loaded second
  must start from the corpus and the id ledger the first one left, and its ids
  move up. The Bibles only append, so they can be published as packs alone; the
  corrections need an app release.
- Release folder: reuse every `corpus-v22` file byte for byte and add the four
  new ones, as for the Berean.
- Restore the committed `assets/theology.db.gz` if the build rewrites it with
  only shared lists changed (see the Berean's handoff note).
- Then the changelog entry and the website's catalogue. The verse sheet's index
  needs no rebuild: Bibles have no rows in it.

## Tested

- Each units file has the source file's words, all of them and no others, apart
  from the 22 Hebrew letters of Psalm 119, "god[dess]" joined in Young,
  "toAsaph" mended in the Geneva, and the 16 slips below.
- **Slips in the source files.** 93 suspicious words in Young, Darby and Webster
  were looked up in scans of the printed Bibles. The print differs in 16, which
  `MISPRINTS` in `tools/ingest_usfm.py` corrects. It has the same word in the
  other 77, so those stay. The scans are named under *Scripture* in `SOURCES.md`.
- Verse numbers against the King James: Young and Webster have every one. Darby
  lacks three verses that his translation leaves out. The Geneva numbers 39
  differently.
- Loaded onto a copy of the bundled core: 4,756 units appended after the
  published mark, every King James unit unchanged, then tagged and chunked, each
  assigned to its own pack.
- `tools/test_ingesters.py` (`test_plain_bibles`).

## Not tested

- The full corpus, embeddings and packs, and reading them in either app.
- The Geneva's words against a printed copy: its old spelling hides slips from
  the check used on the other three.

## Left open

- **Old spelling in the Geneva.** Search's table of spellings knows 378 words.
  With it, 88% of the Geneva's words match a modern Bible's; "dauid", "downe"
  and "shalbe" are among those that don't, so a modern phrase finds a Geneva
  verse less often than it should. Adding words means a new table version in
  both apps.
- The Clementine Vulgate and the Geneva text of 1560: see `SOURCES.md`.
