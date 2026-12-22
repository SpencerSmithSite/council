# Handoff: the Berean Standard Bible, 2026-12-22

Prepared in a cloud session, which doesn't have the full corpus. Issue 306, on
pull request 312.

## Done

| Work | Units | Source |
|---|---|---|
| The Holy Bible: Berean Standard Bible | 1,189 chapters | <https://bereanbible.com/bsb_usfm.zip> |

- `tools/ingest_usfm.py bsb` writes `tools/data/bsb_units.json`, in the same
  chapter units, titles and order as the King James. `--fetch` checks that the
  publisher's terms still give the text to the public domain.
- `tools/data/packs.json`: fragment `f-bible-bsb` and collection `bible-bsb`, a
  download of its own.
- Both apps already offer the verse sheet in it (`kjvNumberedBibles`).
- `SOURCES.md` and `TODO.md` updated; tests in `tools/test_ingesters.py`
  (`test_berean_bible`).

## Decided here, and easy to change before it is loaded

A psalm's title ("A Psalm of David.") stays at the head of verse 1, where the
publisher's file puts it. The other Bibles in the library have no psalm titles.

## Left to do, on the Mac

Start from `main` with pull request 202 in it (merged 2026-12-22): its works
hold ids up to 215400, and the ledger now says so.

```bash
python3 tools/load_ccel.py --units tools/data/bsb_units.json --write   # first new id: 215401
python3 tools/tag_units.py --write
python3 tools/build_chunks.py --write
.venv/bin/python tools/build_embeddings.py --incremental --write
python3 tools/audit_corpus.py && python3 tools/audit_completeness.py
python3 tools/prune_unprovenanced.py
python3 tools/build_packs.py --write                                   # must say: only appended
```

Then publish the packs (Captain's step), add the entry below to the changelog,
and regenerate the website's catalogue into a checkout of the website's
repository:

```bash
python3 tools/export_catalogue.py --out <site>/public/council/assets/data/sources.json
```

The verse sheet's index needs no rebuild: Bibles have no rows in it.

> - **The Berean Standard Bible.** A modern English translation, dedicated to
>   the public domain by its publisher in 2023, as a download of its own in
>   Library.

## Tested

- Loaded onto a copy of the bundled core: 1,189 units appended after the
  published mark, every existing unit unchanged, slug
  `the-holy-bible-berean-standard-bible`, then tagged and chunked.
- Every chapter present and in order; the only verses missing are the sixteen
  the translation leaves out; no markup left in the text.

## Not tested

The full corpus load, embeddings, audits and packs; and reading it in either app.
