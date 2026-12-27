# Handoff: a heading at the end of Malachi, 2026-12-25

Branch `claude/project-thread-6mfvez`. The King James ended Malachi 4:6 with
"\*\*\* The New Testament of the King James Bible", which is a heading of Project
Gutenberg's e-text, not Scripture. `tools/ingest_kjv.py` looked for another
wording of it. It now leaves the heading out and refuses anything else that isn't
the text of a verse, and `tools/data/kjv_units.json` is corrected. No other
chapter had anything like it: every one of the 31,102 verses was checked for
characters and headings that aren't its text.

**The apps still have the line.** They read the bundled library,
`assets/theology.db.gz`, and making that again needs the embedding model and the
full library, which are on Captain's Mac. Nothing here is published.

## On the Mac

Together with the next app release, after the corrections of
`docs/handoff-2026-12-22-text-corrections.md`. In a checkout of its own, with this
branch merged, start from a **copy** of
`~/Programming/council/corpus-v24/assets/theology.db` (or of a later corpus, if one
was built since) as `assets/theology.db`. Leave the original alone.

```bash
python3 tools/correct_in_place.py --units tools/data/kjv_units.json \
    --changes .cache/kjv-changes.json
```

It has to say **1 units updated, 0 removed**, and name Malachi 4 alone. It also
lists the King James's terms as stated otherwise than recorded: leave them, so no
`--rights`. Then:

```bash
python3 tools/correct_in_place.py --units tools/data/kjv_units.json \
    --approved .cache/kjv-changes.json --write
python3 tools/tag_units.py --write
python3 tools/build_chunks.py --write
.venv/bin/python tools/build_embeddings.py --incremental --write   # 1 vector
python3 tools/audit_corpus.py
```

Then only the bundled library is made again. The packs don't hold the King James,
so the finished ones in `corpus-v24` stay as they are:

```bash
python3 - <<'PY'
import shutil, sqlite3, sys, tempfile
from pathlib import Path
sys.path.insert(0, "tools")
import build_packs as b
conn = sqlite3.connect(b.DB_PATH)
core = [s for s, f in b.assign_sources(conn, b.load_config()[0]).items() if f == "core"]
assert len(core) == 1, core
with tempfile.TemporaryDirectory() as tmp:
    b.build_core(b.DB_PATH, core, Path(tmp) / "core.db")
    shutil.copyfile(b.gzip_file(Path(tmp) / "core.db"), b.CORE_GZ)
PY
python3 tools/build_segment_goldens.py
flutter test test/speech_golden_test.dart --dart-define=UPDATE_GOLDENS=true
tools/search_goldens.sh --update
git checkout pubspec.lock
```

In `shared/golden`, only Malachi 4 should change in `segments` and `speech`. In
`search`, Malachi 4 has 946 characters where it had 992, and it can rank lower for
questions with "King James Bible" in them. Commit the new `theology.db.gz` and the
goldens together.

`tools/data/id_ledger.json` keeps a checksum of the King James's text too. The
ledger that goes in with the release is the one in `corpus-v24`; take the King
James's new `hash` (source 970) from
`build_packs.current_ledger(conn)["sources"]["970"]["hash"]`, or the next build
reports it as rewritten.

## To decide at the release: `corpusVersion`

The rule is to raise it whenever the bundled library changes. But both apps then
put the new one in place of the installed one, **and every collection a reader has
downloaded goes with it** (`DatabaseService._reinstall`, `Corpus.reinstall`): they
would all have to be downloaded again, for one line.

- **Leave it at 16** (suggested): new readers get the corrected chapter, and those
  who have the app keep the line until the number next goes up for a better reason.
- **Raise it to 17**, in all three places: everyone gets it, and downloads their
  collections again.

## What was checked

- On a copy of the bundled library, `correct_in_place.py` changed Malachi 4 and
  nothing else: the same 1,189 ids, tags, and chunks, but for the end of that one
  chunk, whose vector is dropped to be made again.
- Highlights and notes: every selection of verses in Malachi 4, made on the old
  text, is found on the same verses of the new one (`test/kjv_marks_test.dart`).
- The bundled library and the `segments` and `speech` goldens were made that way
  here once, without the vector, and their tests passed. They were put back.
- `tools/test_ingesters.py` parses the whole Bible again from an e-text put
  together from its verses, with the heading worded three ways.

## Not checked

- The ingester against Gutenberg's own file: its host can't be reached from the
  cloud sandbox. The file's wording is taken from the line it left behind.
  `python3 tools/ingest_kjv.py fetch && python3 tools/ingest_kjv.py parse` should
  leave `kjv_units.json` as it is.
- Anything on the full library, and the search goldens.
