#!/usr/bin/env python3
"""Load ingested confessional documents into assets/theology.db.

Takes any units file produced by an ingester (`ingest_ccel.py`,
`ingest_gutenberg.py`) — they share a record shape deliberately, so adding a
source does not mean adding a loader.

Inserts each document as a source with real provenance — source_url, rights,
and the collection it came from — and replaces the unprovenanced legacy entry
of the same tradition where one exists.

Dry run by default.

    python3 tools/load_ccel.py
    python3 tools/load_ccel.py --write
"""

import argparse
import json
import re
import shutil
import sqlite3
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
DB_PATH = ROOT / "assets" / "theology.db"
UNITS = ROOT / "tools" / "data" / "ccel_units.json"
LEDGER = ROOT / "tools" / "data" / "id_ledger.json"
PACKS = ROOT / "tools" / "data" / "packs.json"


def slugify(text, taken):
    base = re.sub(r"[^a-z0-9]+", "-", text.lower()).strip("-")[:80] or "source"
    slug, n = base, 2
    while slug in taken:
        slug = f"{base}-{n}"
        n += 1
    taken.add(slug)
    return slug


def lookup(conn, table, name):
    row = conn.execute(f"SELECT id FROM {table} WHERE name = ?", (name,)).fetchone()
    if row is None:
        raise SystemExit(f"no {table} row named {name!r}")
    return row[0]


def ensure_source_types(conn, records):
    """Create genre rows the records need but the database has not got yet.

    The eight original genres were enough while the corpus was creeds, councils
    and the Fathers. They are not enough for a library that holds Calvin on
    Genesis and the Orthodox rite of baptism: filing a commentary as a
    "Treatise" is a small lie that shows up in every citation of it.

    Only `source_types` is opened up this way. `traditions` deliberately keeps
    the hard `lookup` — a typo'd genre is a cosmetic wrong label, whereas a
    typo'd tradition silently creates a new branch of Christianity.
    """
    existing = {r[0] for r in conn.execute("SELECT name FROM source_types")}
    wanted = {r["kind"] for r in records} - existing
    for name in sorted(wanted):
        conn.execute(
            "INSERT INTO source_types (name, slug) VALUES (?, ?)",
            (name, re.sub(r"[^a-z0-9]+", "-", name.lower()).strip("-")),
        )
        print(f"  created source_type {name!r}")
    return wanted


# Readers' highlights, notes and conversations are stored against content-unit
# ids. A loaded source must therefore never take an id a published pack has
# carried, and must never delete a source whose ids readers may hold: either
# one leaves those annotations pointing at nothing, or at the wrong text.
# `build_packs.py` catches new text landing on old ids, but not a published
# source that has simply gone, so the loader refuses that itself.

def published_mark(path=None):
    """The highest content-unit id any published pack has carried.

    Stops without the ledger. Taking its absence to mean that nothing was ever
    published would switch off both guards above at once.
    """
    path = path or LEDGER
    if not path.exists():
        raise SystemExit(f"no {path}: it says which ids readers may hold, and "
                         f"nothing can be loaded safely without it")
    return json.loads(path.read_text(encoding="utf-8")).get("maxUnitId", 0)


def first_free_id(conn, mark):
    """The id the first new unit takes: above everything in the database and
    above everything ever published, so a pruned source's old ids are never
    handed to new text."""
    top = conn.execute("SELECT coalesce(max(id), 0) FROM content_units").fetchone()[0]
    return max(top, mark) + 1


def withdrawn_traditions(path=None):
    """The slugs of the traditions taken out of the library on purpose."""
    config = json.loads((path or PACKS).read_text(encoding="utf-8"))
    return {slug for entry in config.get("withdrawn", [])
            for slug in entry.get("traditions", [])}


def without_withdrawn(records, withdrawn):
    """`records` less any filed under a withdrawn tradition, saying which. Some
    units files still carry them beside works that are in."""
    kept = [r for r in records
            if re.sub(r"[^a-z0-9]+", "-", r["tradition"].lower()) not in withdrawn]
    for record in records:
        if record not in kept:
            print(f"  left out {record['title']}: {record['tradition']} works were "
                  f"withdrawn (packs.json)")
    return kept


def delete_source(conn, source_id):
    """Deletes a source, its units, and everything made from them."""
    have = {r[0] for r in conn.execute("SELECT name FROM sqlite_master")}
    units = "SELECT id FROM content_units WHERE source_id = ?"
    chunks = f"SELECT id FROM content_chunks WHERE content_unit_id IN ({units})"
    for table, column, within in (
            ("chunk_embeddings", "chunk_id", chunks),
            ("search_embedding_inputs", "chunk_id", chunks),
            ("content_chunks", "content_unit_id", units),
            ("content_tags", "content_unit_id", units)):
        if table in have and (within is units or "content_chunks" in have):
            conn.execute(f"DELETE FROM {table} WHERE {column} IN ({within})",
                         (source_id,))
    conn.execute("DELETE FROM content_units WHERE source_id = ?", (source_id,))
    conn.execute("DELETE FROM sources WHERE id = ?", (source_id,))


def published_replacements(conn, records, mark):
    """Sources these records would replace whose units readers may hold: any
    with a unit at or below the published mark. [(source id, title)]"""
    hits = []
    for record in records:
        titles = [record["title"], *record.get("supersedes", [])]
        marks = ",".join("?" * len(titles))
        rows = conn.execute(
            f"""SELECT s.id, s.title, min(u.id) FROM sources s
                JOIN content_units u ON u.source_id = s.id
                WHERE s.title IN ({marks}) GROUP BY s.id""",
            titles,
        ).fetchall()
        hits += [(sid, title) for sid, title, low in rows if low <= mark]
    return hits


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--db", type=Path, default=DB_PATH)
    parser.add_argument("--units", type=Path, default=UNITS)
    parser.add_argument("--write", action="store_true")
    parser.add_argument(
        "--replace-published", action="store_true",
        help="allow replacing a source readers may already hold; their "
             "highlights and notes on it will no longer be found")
    args = parser.parse_args()

    records = without_withdrawn(
        json.loads(args.units.read_text(encoding="utf-8")), withdrawn_traditions())
    if not records:
        raise SystemExit("nothing to load")
    for record in records:
        if not record["units"]:
            raise SystemExit(f"No units for {record['title']!r}; refusing to load.")
    total = sum(len(r["units"]) for r in records)
    print(f"{len(records)} documents, {total} units")
    for record in records:
        print(f"  {record['title']:<30} {len(record['units']):>4} units  "
              f"{record['tradition']}")

    mark = published_mark()
    check = sqlite3.connect(args.db)
    try:
        published = published_replacements(check, records, mark)
        print(f"first new unit id: {first_free_id(check, mark)} "
              f"(published mark {mark})")
    finally:
        check.close()
    if published and not args.replace_published:
        names = "\n".join(f"  {sid}  {title}" for sid, title in published)
        raise SystemExit(
            "These sources are already published, and replacing them would "
            "orphan readers' highlights and notes on them:\n" + names +
            "\nCorrect their text in place (tools/correct_in_place.py) "
            "instead, or pass --replace-published if that is really meant.")

    if not args.write:
        print("\ndry run — pass --write to load")
        return

    backup = args.db.with_suffix(".db.bak")
    shutil.copy2(args.db, backup)
    print(f"\nbackup -> {backup}")

    conn = sqlite3.connect(args.db)
    ensure_source_types(conn, records)
    taken = {r[0] for r in conn.execute("SELECT slug FROM sources")}
    next_unit_id = first_free_id(conn, mark)

    inserted_sources = inserted_units = 0

    for record in records:
        tradition_id = lookup(conn, "traditions", record["tradition"])
        type_id = lookup(conn, "source_types", record["kind"])

        # Drop any existing source this one replaces — the legacy entries are
        # unprovenanced paraphrase and this replaces them outright.
        #
        # Matching on title alone was not enough. It only works when a real
        # edition happens to be filed under the same name the paraphrase used,
        # and it usually is not: Wesley's sermons were here as "Wesleys
        # Standard Sermons" (6 units, no author, no URL) while the actual
        # collection is titled *Sermons on Several Occasions*. Loading it left
        # both, and the corpus quietly gained a second Wesley that no longer
        # had the excuse of being the only one. An ingester therefore names
        # what it supersedes.
        titles = [record["title"], *record.get("supersedes", [])]
        marks = ",".join("?" * len(titles))
        stale = conn.execute(
            f"SELECT id, title, slug FROM sources WHERE title IN ({marks})", titles
        ).fetchall()
        for source_id, stale_title, slug in stale:
            delete_source(conn, source_id)
            # The work that replaces it can have its name.
            taken.discard(slug)
            print(f"  replaced stale source {source_id} ({stale_title})")

        origin = record["url"].split("/")[2] if "//" in record["url"] else "unknown"
        notes = " | ".join(x for x in (
            f"From {record['collection']}" if record.get("collection") else None,
            f"Translated by {record['translator']}" if record.get("translator") else None,
            f"Edited by {record['editor']}" if record.get("editor") else None,
            # An ingester's own caveat about the edition — which questions a
            # transcription drops, which chapters a translator omitted. This is
            # the only place a reader can see it, so it must not be silently
            # discarded on the way into the database.
            record.get("notes"),
            f"Rights: {record['rights']}",
            f"Ingested from {origin}",
        ) if x)

        cursor = conn.execute(
            """INSERT INTO sources
               (source_type_id, tradition_id, title, slug, author,
                date_composed, date_composed_approx, language_source,
                source_url, license, public_domain, notes)
               VALUES (?, ?, ?, ?, ?, ?, 0, 'en', ?, ?, 1, ?)""",
            (
                type_id,
                tradition_id,
                record["title"],
                slugify(record["title"], taken),
                # Honoured when the ingester supplies it. Without an author a
                # work is invisible to entity scoping — "what did Aquinas say
                # about x" cannot be narrowed to his writing — and its
                # citations cannot say who wrote it.
                record.get("author") or None,
                record["date"],
                record["url"],
                record.get("rights") or "public domain",
                notes,
            ),
        )
        source_id = cursor.lastrowid
        inserted_sources += 1

        for sequence, unit in enumerate(record["units"], 1):
            conn.execute(
                """INSERT INTO content_units
                   (id, source_id, unit_type, unit_number, title, content,
                    sequence, provenance)
                   VALUES (?, ?, ?, ?, ?, ?, ?, 'primary_text')""",
                (next_unit_id, source_id,
                 "qa" if record["kind"] == "Catechism" else "article",
                 unit["number"], unit["title"], unit["content"], sequence),
            )
            next_unit_id += 1
            inserted_units += 1

    # With the units, not after them: interrupted between the two, search would
    # go on finding text that has gone.
    conn.execute("INSERT INTO content_fts(content_fts) VALUES('rebuild')")
    conn.commit()

    print(f"inserted {inserted_sources} sources, {inserted_units} units")
    print("now re-run: tag_units.py --write && build_chunks.py --write && "
          "build_embeddings.py --incremental --write")
    conn.close()


if __name__ == "__main__":
    main()
