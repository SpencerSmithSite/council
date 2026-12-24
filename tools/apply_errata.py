#!/usr/bin/env python3
"""Apply the corrections in tools/data/catechism_errata.json.

The catechisms' e-texts carry typing and scanning errors that are not in the
printed editions they reproduce: "dump images" for "dumb images" in Heidelberg
98, "chasity" in Westminster 71, a running head ("VOL. II.--H H") in the middle
of Philaret 186. Each correction is listed in the errata file with the text it
replaces and why, so a reader can check it against the book.

A correction replaces one exact string, which must occur exactly once in its
source (in the units' text, or with "field": "title" in their titles). A string
that is not there but whose replacement already is (or that is simply gone,
for a deletion) counts as applied, so the tool can be run again safely. Anything else stops the run before it writes.

Two targets, either or both:

* ``--units FILE`` corrects ingested units files (``tools/data/*_units.json``),
  matching each source by its url and title, so the next load carries the fix.
* ``--db PATH`` corrects the corpus in place, keeping every unit's id so
  readers' highlights and notes stay where they are. Changed units lose their
  chunks, embeddings and tags, which the usual steps rebuild (see *Publishing
  a corpus change* in TODO.md); `build_daily_catechism.py` then refreshes Home.

Dry run by default.

    python3 tools/apply_errata.py --db assets/theology.db
    python3 tools/apply_errata.py --db assets/theology.db --write
    python3 tools/apply_errata.py --units tools/data/standards_units.json --write

`--check` writes nothing and fails if any correction is still to be made.
"""

import argparse
import json
import sqlite3
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
ERRATA = ROOT / "tools" / "data" / "catechism_errata.json"


def apply_fixes(units, fixes, where):
    """Apply `fixes` to `units` (dicts with "title" and "content"), in place.

    Returns (applied, already) counts. Raises SystemExit on any fix that is
    neither applicable exactly once nor already applied.
    """
    applied = already = 0
    for fix in fixes:
        field = fix.get("field", "content")
        old, new = fix["old"], fix["new"]
        hits = [u for u in units if old in (u.get(field) or "")]
        count = sum((u.get(field) or "").count(old) for u in hits)
        if new and old in new:
            # A fix that only adds words ("thereby" -> "thereby cut off?"):
            # once applied, every match lies inside the new text.
            inside = sum((u.get(field) or "").count(new) for u in units) * new.count(old)
            if count and count == inside:
                already += 1
                continue
        if count == 1:
            unit = hits[0]
            unit[field] = unit[field].replace(old, new)
            unit["_changed"] = True
            applied += 1
        elif count == 0 and (not new or any(new in (u.get(field) or "") for u in units)):
            already += 1  # a deletion leaves nothing to look for
        else:
            raise SystemExit(
                f"{where} Q{fix['q']}: {old!r} found {count} times in {field}")
    return applied, already


def drop_derived(conn, unit_ids):
    """Chunks, embeddings and tags describe the old text; they are rebuilt."""
    tables = {r[0] for r in conn.execute(
        "SELECT name FROM sqlite_master WHERE type = 'table'")}
    marks = ",".join("?" * len(unit_ids))
    if {"chunk_embeddings", "content_chunks"} <= tables:
        conn.execute(
            f"""DELETE FROM chunk_embeddings WHERE chunk_id IN (
                SELECT id FROM content_chunks WHERE content_unit_id IN ({marks}))""",
            unit_ids)
    if "content_chunks" in tables:
        conn.execute(
            f"DELETE FROM content_chunks WHERE content_unit_id IN ({marks})", unit_ids)
    if "content_tags" in tables:
        conn.execute(
            f"DELETE FROM content_tags WHERE content_unit_id IN ({marks})", unit_ids)


def correct_db(path, sources, write):
    conn = sqlite3.connect(path)
    total = 0
    for source in sources:
        row = conn.execute("SELECT id FROM sources WHERE slug = ?",
                           (source["slug"],)).fetchone()
        if row is None:
            print(f"  {source['slug']}: not in this database, skipped")
            continue
        units = [{"id": uid, "title": title, "content": content}
                 for uid, title, content in conn.execute(
                     "SELECT id, title, content FROM content_units "
                     "WHERE source_id = ? ORDER BY sequence", (row[0],))]
        applied, already = apply_fixes(units, source["fixes"], source["slug"])
        changed = [u for u in units if u.get("_changed")]
        print(f"  {source['slug']}: {applied} applied, {already} already in, "
              f"{len(changed)} units changed")
        total += applied
        if write and changed:
            for u in changed:
                conn.execute("UPDATE content_units SET title = ?, content = ? "
                             "WHERE id = ?", (u["title"], u["content"], u["id"]))
            drop_derived(conn, [u["id"] for u in changed])
    if write:
        conn.commit()
    conn.close()
    return total


def correct_units_file(path, sources, write):
    records = json.loads(path.read_text(encoding="utf-8"))
    total = 0
    for source in sources:
        matches = [r for r in records
                   if r.get("url") == source["url"] and r.get("title") == source["title"]]
        if not matches:
            continue
        if len(matches) > 1:
            raise SystemExit(f"{path.name}: {source['title']} appears twice")
        units = matches[0]["units"]
        applied, already = apply_fixes(units, source["fixes"], f"{path.name} {source['slug']}")
        for u in units:
            u.pop("_changed", None)
        print(f"  {path.name} {source['slug']}: {applied} applied, {already} already in")
        total += applied
    if write and total:
        # The ingesters' own format, so the diff is the corrections alone.
        path.write_text(json.dumps(records, indent=2) + "\n", encoding="utf-8")
    return total


def main():
    parser = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    parser.add_argument("--db", type=Path)
    parser.add_argument("--units", type=Path, action="append", default=[])
    parser.add_argument("--errata", type=Path, default=ERRATA)
    parser.add_argument("--write", action="store_true")
    parser.add_argument("--check", action="store_true",
                        help="fail if any correction is still to be made")
    args = parser.parse_args()
    if args.check and args.write:
        parser.error("--check writes nothing; leave out --write")
    if not args.db and not args.units:
        parser.error("give --db, --units or both")
    sources = json.loads(args.errata.read_text(encoding="utf-8"))["sources"]

    total = 0
    if args.db:
        print(f"{args.db}:")
        total += correct_db(args.db, sources, args.write)
    for path in args.units:
        total += correct_units_file(path, sources, args.write)
    verb = "applied" if args.write else "to apply — dry run, pass --write"
    print(f"{total} corrections {verb}")
    if args.db and args.write and total:
        print("next: tag_units.py --write, build_chunks.py --write, "
              "build_embeddings.py --incremental --write, build_packs.py --write, "
              "build_daily_catechism.py")
    return 1 if args.check and total else 0


if __name__ == "__main__":
    sys.exit(main())
