#!/usr/bin/env python3
"""Take a withdrawn tradition's works out of the corpus.

`tools/data/packs.json` lists, under `withdrawn`, the fragments taken out of
the library on purpose and the tradition slugs that selected them. This
deletes every source those selectors still match, with everything hanging off
it: units, tags, chunks and vectors, then the tradition rows themselves and
any author row filed under them. Dry run by default.

    python3 tools/withdraw_sources.py           # report what would go
    python3 tools/withdraw_sources.py --write   # back up, then delete

Why delete rather than leave the text unpublished: a fragment that is no longer
declared matches nothing in `build_packs.py`, so its sources would fall through
to core and ship inside the app. `build_packs.py` refuses to build while any
remain, so this has to run first.

Afterwards, in order:

    python3 tools/build_traditions.py           # the families now sit under `excluded`
    python3 tools/build_packs.py --write

Deleting moves no other id, so the build should report the id space unchanged.
`build_packs.py` keeps the ledger's high-water mark where it was, so the next
ingest cannot quietly reuse the ids readers on an older app still hold for the
withdrawn text.
"""

import argparse
import json
import shutil
import sqlite3
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
DB_PATH = ROOT / "assets" / "theology.db"
CONFIG_PATH = ROOT / "tools" / "data" / "packs.json"


def tables(conn):
    return {row[0] for row in conn.execute(
        "SELECT name FROM sqlite_master WHERE type IN ('table', 'view')")}


def columns(conn, table):
    return {row[1] for row in conn.execute(f"PRAGMA table_info({table})")}


def main():
    parser = argparse.ArgumentParser(description=__doc__,
                                     formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--db", type=Path, default=DB_PATH)
    parser.add_argument("--write", action="store_true")
    args = parser.parse_args()

    withdrawn = json.loads(CONFIG_PATH.read_text(encoding="utf-8")).get("withdrawn", [])
    slugs = sorted({slug for w in withdrawn for slug in w.get("traditions", [])})
    if any(w.get("authors") for w in withdrawn):
        # Selection by author would need the same first-match logic as
        # build_packs.assign_sources; nothing withdrawn uses it yet.
        sys.exit("withdrawn fragments selected by author are not supported yet")
    if not slugs:
        print("Nothing is withdrawn in packs.json.")
        return
    if not args.db.exists():
        sys.exit(f"No corpus at {args.db}")

    mode = "" if args.write else "?mode=ro"
    conn = sqlite3.connect(f"file:{args.db}{mode}", uri=True)
    have = tables(conn)
    marks = ",".join("?" * len(slugs))

    traditions = conn.execute(
        f"SELECT id, slug, name FROM traditions WHERE slug IN ({marks})", slugs
    ).fetchall()
    tradition_ids = [t[0] for t in traditions]
    missing = sorted(set(slugs) - {t[1] for t in traditions})
    if missing:
        print(f"Already gone from traditions: {missing}")

    sources = []
    if tradition_ids:
        sources = conn.execute(
            f"""SELECT s.id, s.title, COALESCE(s.author, ''),
                       (SELECT COUNT(*) FROM content_units u WHERE u.source_id = s.id)
                  FROM sources s
                 WHERE s.tradition_id IN ({",".join("?" * len(tradition_ids))})
                 ORDER BY s.id""",
            tradition_ids,
        ).fetchall()

    print(f"Withdrawn traditions: {', '.join(f'{t[2]} ({t[1]})' for t in traditions) or 'none left'}")
    print(f"{len(sources)} sources, {sum(s[3] for s in sources)} units:")
    for sid, title, author, units in sources:
        print(f"  {sid:6}  {title[:60]:60}  {author[:24]:24}  {units:6} units")

    # Anything else keyed to those sources or traditions: the legacy `authors`
    # and `works` reference tables, which every pack copies whole, would
    # otherwise carry the withdrawn names to every reader.
    handled = {"sources", "content_units", "content_tags", "content_chunks",
               "chunk_embeddings", "traditions"}
    by_source, by_tradition = [], []
    for table in sorted(have - handled):
        if table.startswith("content_fts") or table.startswith("sqlite_"):
            continue
        cols = columns(conn, table)
        if "source_id" in cols and sources:
            n = conn.execute(
                f"SELECT COUNT(*) FROM {table} WHERE source_id IN "
                f"(SELECT value FROM json_each(?))",
                [json.dumps([s[0] for s in sources])]).fetchone()[0]
            if n:
                by_source.append(table)
                print(f"  {table}: {n} rows for these sources")
        if "tradition_id" in cols and tradition_ids:
            n = conn.execute(
                f"SELECT COUNT(*) FROM {table} WHERE tradition_id IN "
                f"(SELECT value FROM json_each(?))",
                [json.dumps(tradition_ids)]).fetchone()[0]
            if n:
                by_tradition.append(table)
                print(f"  {table}: {n} rows filed under these traditions")

    if not args.write:
        print("\nDry run. Pass --write to delete.")
        return
    if not traditions and not sources:
        print("Nothing to do.")
        return

    conn.close()
    backup = args.db.with_suffix(".pre-withdraw.db.bak")
    shutil.copy2(args.db, backup)
    print(f"\nbackup -> {backup}")
    conn = sqlite3.connect(args.db)

    source_ids = [s[0] for s in sources]
    scope = "SELECT value FROM json_each(?)"
    ids_json = json.dumps(source_ids)
    with conn:
        if "chunk_embeddings" in have:
            conn.execute(f"""DELETE FROM chunk_embeddings WHERE chunk_id IN (
                SELECT c.id FROM content_chunks c
                JOIN content_units u ON c.content_unit_id = u.id
                WHERE u.source_id IN ({scope}))""", [ids_json])
        if "content_chunks" in have:
            conn.execute(f"""DELETE FROM content_chunks WHERE content_unit_id IN (
                SELECT id FROM content_units WHERE source_id IN ({scope}))""", [ids_json])
        if "content_tags" in have:
            conn.execute(f"""DELETE FROM content_tags WHERE content_unit_id IN (
                SELECT id FROM content_units WHERE source_id IN ({scope}))""", [ids_json])
        conn.execute(f"DELETE FROM content_units WHERE source_id IN ({scope})", [ids_json])
        conn.execute(f"DELETE FROM sources WHERE id IN ({scope})", [ids_json])
        for table in by_source:
            conn.execute(f"DELETE FROM {table} WHERE source_id IN ({scope})", [ids_json])
        for table in by_tradition:
            conn.execute(f"DELETE FROM {table} WHERE tradition_id IN ({scope})",
                         [json.dumps(tradition_ids)])
        conn.execute(f"DELETE FROM traditions WHERE id IN ({scope})",
                     [json.dumps(tradition_ids)])
        if "content_fts" in have:
            # External-content FTS has no sync triggers: rebuilt, not patched,
            # or searches return passages that no longer exist.
            conn.execute("INSERT INTO content_fts(content_fts) VALUES('rebuild')")

    left = conn.execute(
        f"SELECT COUNT(*) FROM content_units WHERE source_id IN ({scope})",
        [ids_json]).fetchone()[0]
    conn.close()
    if left:
        sys.exit(f"{left} units survived the delete — restore {backup}")
    print(f"Deleted {len(source_ids)} sources and the traditions {slugs}.")
    print("Next: python3 tools/build_traditions.py, then build_packs.py --write")


if __name__ == "__main__":
    main()
