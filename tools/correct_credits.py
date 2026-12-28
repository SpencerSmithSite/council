#!/usr/bin/env python3
"""Correct a work's title and author where it stands in the corpus.

`correct_in_place.py` corrects what a work says; this corrects who the library
says wrote it, and what it is called. The corrections are the ones named in
`tools/data/newadvent_credits.json`, which `ingest_newadvent.py parse` applies to
the units file.

Two columns of one row change for each work: `sources.title` and
`sources.author`. Its id, its slug, its text, its unit ids and its units' titles
stay, and highlights, notes, bookmarks and reading positions hang on the ids.
The `authors` table keeps a name nothing is filed under any more: neither app
reads it, and it is in the bundled core, which would then have to change too.

**A new author can put a work in another pack** (`tools/data/packs.json` picks by
author). The next pack build then raises the id space, and those packs have to
go out with an app release. `build_packs.py` says so.

Dry run by default. It refuses a work that says neither what the correction
expects nor what it would write.

    python3 tools/correct_credits.py
    python3 tools/correct_credits.py --write
"""

import argparse
import sqlite3
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
from ingest_newadvent import BASE, corrected_credits  # noqa: E402

ROOT = Path(__file__).resolve().parent.parent
DB_PATH = ROOT / "assets" / "theology.db"


def plan(conn, corrections):
    """([(source id, was, now)], [what stands in the way])."""
    changes, problems = [], []
    for work_id, entry in corrections.items():
        url = f"{BASE}{work_id}.htm"
        was, now = ((entry[key]["title"], entry[key]["author"]) for key in ("was", "now"))
        rows = conn.execute("SELECT id, title, author FROM sources WHERE source_url = ?",
                            (url,)).fetchall()
        if len(rows) != 1:
            problems.append(f"{url}: {len(rows)} works in the corpus, not one")
            continue
        source_id, *held = rows[0]
        if tuple(held) == now:
            continue
        if tuple(held) != was:
            problems.append(f"{url}: the corpus says {held[0]!r} by {held[1]!r}, "
                            f"not {was[0]!r} by {was[1]!r}")
            continue
        changes.append((source_id, was, now))
    return changes, problems


def main():
    parser = argparse.ArgumentParser(description=__doc__,
                                     formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--db", type=Path, default=DB_PATH)
    parser.add_argument("--write", action="store_true")
    args = parser.parse_args()
    if not args.db.exists():
        sys.exit(f"No corpus at {args.db}")

    conn = sqlite3.connect(args.db)
    changes, problems = plan(conn, corrected_credits())
    for source_id, was, now in changes:
        print(f"source {source_id}: {was[0]!r} by {was[1]!r}\n"
              f"    -> {now[0]!r} by {now[1]!r}")
    if problems:
        conn.close()
        sys.exit("Nothing was written:\n    " + "\n    ".join(problems))
    if not changes:
        print("every credit is corrected already")
    elif not args.write:
        print("\ndry run — pass --write to apply")
    else:
        with conn:
            conn.executemany("UPDATE sources SET title = ?, author = ? WHERE id = ?",
                             [(*now, source_id) for source_id, _, now in changes])
        print("done. Now: build_packs.py")
    conn.close()


if __name__ == "__main__":
    main()
