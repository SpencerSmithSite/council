#!/usr/bin/env python3
"""Split the corpus into a bundled core and downloadable packs.

The app is 101 MB on Android and 119 MB on iOS, and 54 MB of that is the
corpus. Almost all of it is patristic: 56.3 of 58.8 million characters are
early-church, so a reader who only wants the confessions of their own tradition
currently downloads the complete works of Chrysostom to get them.

Two layers. **Fragments** are the physical unit: a disjoint partition of one
corpus build, one file each, no source in more than one. **Collections** are
what the reader chooses — named, overlapping groupings that reference fragments
and own no text of their own.

That separation is what makes overlapping packs work at all. Augustine belongs
to "Augustine of Hippo", "Church Fathers", "Nicene & Post-Nicene Writers" and
"Catholic"; if those were each a file, his works would be published four times
and a reader who installed two of them would download him twice. As fragment
references they cost nothing, and installing a second overlapping collection
fetches only what is genuinely new.

**Fragments are a partition of one corpus build, not separately-built databases.**
That is the whole reason this is safe. Every row keeps the id it already has,
so ids are disjoint across packs by construction and nothing has to be
renumbered on install. The alternative — building each pack independently and
offsetting ids into reserved ranges — is how you get the failure this project
has already had once: chunk ids are derived from unit ids, embeddings are keyed
on chunk ids, and a renumbering that goes wrong does not raise an error, it
just silently points vectors at unrelated text.

The corollary used to be stated as a rule — *packs and the core must always be
built together, and `corpusVersion` bumped when they are* — and the app refused
any catalogue whose version differed from its own. That was stricter than the
thing it protected, and the cost was concrete: a corpus correction could not
reach a single reader until the app itself was released again, however careful
the rebuild had been.

What actually has to hold is narrower. **No id a fragment carries may already
mean something else on the reader's device.** A rebuild that only appends
satisfies that against every app built since the last renumbering, because
every id already in the field still holds exactly what it held. So the id space
is numbered separately from the corpus, and `check_id_space` decides per build
whether this one appended or reassigned — comparing against a ledger of what
was last published, rather than trusting anyone to remember. Only a reassigning
build advances the number and forces readers to update.

Packs carry no FTS index. The index lives in the app's database and is appended
to on install, which costs a little install time and saves shipping a second
copy of every byte of text.

    python3 tools/build_packs.py            # report the split, write nothing
    python3 tools/build_packs.py --write    # build core + packs
"""

import argparse
import gzip
import hashlib
import json
import os
import re
import shutil
import sqlite3
import subprocess
import sys
import tempfile
import zlib
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

from unit_id_migrations import migration_entries, replacement_sources

ROOT = Path(__file__).resolve().parent.parent
DB_PATH = ROOT / "assets" / "theology.db"
CORE_GZ = ROOT / "assets" / "theology.db.gz"
CONFIG_PATH = ROOT / "tools" / "data" / "packs.json"
CATALOGUE_PATH = ROOT / "assets" / "pack_catalogue.json"
# Where the Fathers' dates come from: see `author_dates`.
AUTHOR_DATES_PATH = ROOT / "tools" / "data" / "newadvent_manifest.json"
# Council's own notes on the authors: see `author_descriptions`.
AUTHOR_DESCRIPTIONS_PATH = (
    ROOT / "tools" / "data" / "author_descriptions.json")
# Credits the apps give no page, so they need no note. The apps' own list is
# LibraryAuthor's.
NOT_AUTHORS = {
    "American Standard Version", "Anonymous", "Berean Standard Bible",
    "Geneva Bible", "Miscellaneous", "World English Bible"}
MIGRATIONS_PATH = ROOT / "assets" / "unit_id_migrations.json"
LEDGER_PATH = ROOT / "tools" / "data" / "id_ledger.json"

# Set by --unpublished: see `baseline`.
UNPUBLISHED = False

DIST = ROOT / "dist" / "packs"

# Which model produced every vector in these packs, and therefore which model a
# query must be encoded with to be comparable to them.
#
# Vectors from two different embedding models are not interchangeable — cosine
# similarity between them is noise, not a weak signal — so an app holding one
# model's vectors must refuse a pack built with another's. Nothing recorded this
# until now, which made replacing the embedding model unsafe in a way that would
# not have surfaced as an error: retrieval would simply have started returning
# irrelevant passages, with every count and checksum still correct.
#
# Recording it does not make the switch cheap. Changing this value invalidates
# all 445,445 stored vectors and requires a full re-embed. It makes the switch
# *safe*, which is the part that has to exist first.
EMBEDDING_MODEL = "all-MiniLM-L6-v2-int8-384"

# Must match DatabaseService.corpusVersion. This governs the *bundled* database:
# the app throws away its installed copy and unpacks the new one when this
# changes. It ships inside the binary, so it can only ever change with a release.
CORPUS_VERSION = 17

# What packs are actually gated on. See `read_ledger` below.
#
# This used to be CORPUS_VERSION, which meant every corpus change — however
# small, however careful — required an app release before any of it could reach
# a reader, because the app refused a manifest whose version differed from its
# own. That is stricter than the thing being protected. Ids only have to be
# *disjoint*; they do not have to come from the same build. A rebuild that only
# appends leaves every existing id meaning exactly what it meant before, and its
# packs merge safely into an app built against the previous corpus.
#
# So the id space gets its own number, bumped only when a rebuild reassigns an
# id that is already in the field. `check_id_space` decides that from the
# ledger rather than from anyone remembering to.
ID_SPACE_START = 1

# Reference tables are small, shared, and copied whole into every pack, so that
# installing a pack cannot leave a source pointing at a tradition the app has
# never heard of. They are inserted with OR IGNORE, so overlap is free.
# `branches` leads `traditions` because a tradition row carries a branch_id.
# SQLite does not enforce that by default, so the order is free rather than
# necessary — but a pack that carried families and not the branches they name
# would leave the shelf unable to group what it had just installed.
REFERENCE_TABLES = ["branches", "traditions", "source_types", "tags",
                    "authors", "works"]

# Copied per-pack, in dependency order.
CONTENT_TABLES = [
    "sources",
    "content_units",
    "content_tags",
    "content_chunks",
    "chunk_embeddings",
]


def load_config():
    with open(CONFIG_PATH) as handle:
        config = json.load(handle)
    fragments = config["fragments"]
    collections = config["collections"]
    withdrawn = config.get("withdrawn", [])

    known = {f["id"] for f in fragments}
    for collection in collections:
        unknown = set(collection["fragments"]) - known
        if unknown:
            sys.exit(f"collection {collection['id']!r} references unknown "
                     f"fragments {sorted(unknown)}")
    clash = known & {w["id"] for w in withdrawn}
    if clash:
        sys.exit(f"fragments both published and withdrawn: {sorted(clash)}")
    return fragments, collections, withdrawn


def check_withdrawn(conn, withdrawn):
    """Refuse to build while the corpus still holds a withdrawn tradition.

    A withdrawn fragment is no longer declared, so its sources would match
    nothing and fall through to core: the text taken out of the library would
    ship inside the app instead. `withdraw_sources.py` deletes them first.
    """
    if not withdrawn:
        return
    still = assign_sources(conn, withdrawn)
    held = sorted(f for f in still.values() if f != "core")
    if held:
        counts = {f: held.count(f) for f in sorted(set(held))}
        sys.exit(f"The corpus still holds sources of withdrawn fragments "
                 f"{counts}. Run: python3 tools/withdraw_sources.py --write")


def assign_sources(conn, packs):
    """Map every source id to exactly one fragment, defaulting to core.

    A fragment selects by title prefix, exact author name or tradition slug.
    First match wins, in declaration order, which is what lets a broad fragment
    sit after narrow ones: `f-fathers-rest` claims all of early-church, but
    Augustine and Chrysostom are pulled out ahead of it.

    Exactly one is the whole point. Overlap belongs to collections, which are
    lists of fragment ids; if it leaked down to this layer the same text would
    be published in several files.
    """
    rows = conn.execute(
        """SELECT s.id, s.author, COALESCE(t.slug, ''), COALESCE(s.title, '')
           FROM sources s LEFT JOIN traditions t ON s.tradition_id = t.id"""
    ).fetchall()

    assignment = {}
    for source_id, author, tradition, title in rows:
        for pack in packs:
            # A series by many hands (the Expositor's Bible has thirty
            # authors) is told apart by its title, not by who wrote it.
            if any(title.startswith(p) for p in pack.get("title_prefixes", [])):
                assignment[source_id] = pack["id"]
                break
            if author and author in pack.get("authors", []):
                assignment[source_id] = pack["id"]
                break
            if tradition and tradition in pack.get("traditions", []):
                assignment[source_id] = pack["id"]
                break
        else:
            assignment[source_id] = "core"
    return assignment


def pack_stats(conn, source_ids):
    if not source_ids:
        return {"sources": 0, "units": 0, "chunks": 0, "chars": 0}
    marks = ",".join("?" * len(source_ids))
    units, chars = conn.execute(
        f"SELECT COUNT(*), COALESCE(SUM(LENGTH(content)), 0) "
        f"FROM content_units WHERE source_id IN ({marks})",
        source_ids,
    ).fetchone()
    chunks = conn.execute(
        f"""SELECT COUNT(*) FROM content_chunks
            WHERE content_unit_id IN
              (SELECT id FROM content_units WHERE source_id IN ({marks}))""",
        source_ids,
    ).fetchone()[0]
    return {
        "sources": len(source_ids),
        "units": units,
        "chunks": chunks,
        "chars": chars,
    }


def schema_statements(conn, include_fts):
    """DDL for a fresh pack database.

    FTS tables and their shadow tables are excluded: a pack's text is indexed
    into the app's existing index on install, so shipping an index here would
    duplicate the entire corpus a second time.
    """
    statements = []
    for name, sql in conn.execute(
        "SELECT name, sql FROM sqlite_master WHERE sql IS NOT NULL"
    ):
        if name in {'search_embedding_inputs', 'spelling_index_state'} or name.startswith('spelling_fts'):
            continue  # Build bookkeeping / disposable on-device indexes.
        if not include_fts and (name.startswith("content_fts")):
            continue
        statements.append(sql)
    return statements


def scratch_database(path):
    """A connection to a file that is thrown away if the build stops.

    Nothing would ever be rolled back into it, so it keeps no rollback journal
    and waits for no disk. For the core that journal is every row deleted from
    the copy, which is the corpus over again. The file made is the same.
    """
    db = sqlite3.connect(path)
    db.execute("PRAGMA journal_mode = OFF")
    db.execute("PRAGMA synchronous = OFF")
    return db


def build_pack(conn, pack_id, source_ids, out_path):
    """Write a data-only database holding exactly this pack's sources."""
    if out_path.exists():
        out_path.unlink()

    out = scratch_database(out_path)
    for sql in schema_statements(conn, include_fts=False):
        out.execute(sql)

    out.execute("ATTACH DATABASE ? AS src", (str(DB_PATH),))
    marks = ",".join("?" * len(source_ids))

    for table in REFERENCE_TABLES:
        out.execute(f"INSERT OR IGNORE INTO {table} SELECT * FROM src.{table}")

    out.execute(
        f"INSERT INTO sources SELECT * FROM src.sources WHERE id IN ({marks})",
        source_ids,
    )
    out.execute(
        f"""INSERT INTO content_units SELECT * FROM src.content_units
            WHERE source_id IN ({marks})""",
        source_ids,
    )
    out.execute(
        """INSERT INTO content_tags SELECT * FROM src.content_tags
           WHERE content_unit_id IN (SELECT id FROM content_units)"""
    )
    out.execute(
        """INSERT INTO content_chunks SELECT * FROM src.content_chunks
           WHERE content_unit_id IN (SELECT id FROM content_units)"""
    )
    out.execute(
        """INSERT INTO chunk_embeddings SELECT * FROM src.chunk_embeddings
           WHERE chunk_id IN (SELECT id FROM content_chunks)"""
    )

    out.commit()
    out.execute("DETACH DATABASE src")
    out.execute("VACUUM")
    out.commit()
    out.close()


def build_core(conn_path, keep_source_ids, out_path):
    """Copy the corpus and delete everything the core does not keep.

    Built by subtraction rather than by copying rows into a fresh database so
    that the core keeps its FTS index, its shadow tables and its page layout
    exactly as the app expects to open them.
    """
    if out_path.exists():
        out_path.unlink()
    shutil.copyfile(conn_path, out_path)

    db = scratch_database(out_path)
    for table in ('spelling_fts', 'spelling_index_state', 'search_embedding_inputs'):
        db.execute(f'DROP TABLE IF EXISTS {table}')
    marks = ",".join("?" * len(keep_source_ids))

    db.execute(
        f"""DELETE FROM chunk_embeddings WHERE chunk_id IN (
              SELECT c.id FROM content_chunks c
              JOIN content_units u ON c.content_unit_id = u.id
              WHERE u.source_id NOT IN ({marks}))""",
        keep_source_ids,
    )
    db.execute(
        f"""DELETE FROM content_chunks WHERE content_unit_id IN (
              SELECT id FROM content_units WHERE source_id NOT IN ({marks}))""",
        keep_source_ids,
    )
    db.execute(
        f"""DELETE FROM content_tags WHERE content_unit_id IN (
              SELECT id FROM content_units WHERE source_id NOT IN ({marks}))""",
        keep_source_ids,
    )
    db.execute(
        f"DELETE FROM content_units WHERE source_id NOT IN ({marks})",
        keep_source_ids,
    )
    db.execute(f"DELETE FROM sources WHERE id NOT IN ({marks})", keep_source_ids)

    # External-content FTS5 has no sync triggers: deleting the underlying rows
    # leaves the index describing text that is no longer there, and searches
    # return matches that cannot be opened. Rebuilding is the only fix.
    db.execute("INSERT INTO content_fts(content_fts) VALUES('rebuild')")
    db.commit()
    db.execute("VACUUM")
    db.commit()
    db.close()


def pack_catalogue(conn, source_ids):
    """What a pack contains, described well enough to reason about it absent.

    This is the whole point: without it the app cannot tell a reader that the
    question they just asked is answered mainly by material they have not
    installed. It can only search text it has, so a library missing the fathers
    answers a question about the Eucharist confidently from confessions alone
    and says nothing about the omission.

    Authors and titles support naming a person the corpus cannot currently see;
    tag counts support the vaguer case where nobody is named but the subject is
    one a pack covers heavily.

    Traditions are carried for a case neither of those can reach. Tag counts
    measure volume, and volume says a question about believer's baptism is best
    served by the fathers, who have 1,063 passages tagged `baptism` against the
    Baptist confession's 8. That is true and useless: the reason to install the
    Baptist pack is not that it is large, it is that without it the tradition
    has no voice at all. Absence is a different question from scarcity and
    needs its own evidence.
    """
    marks = ",".join("?" * len(source_ids))

    authors = [
        row[0]
        for row in conn.execute(
            f"SELECT DISTINCT author FROM sources "
            f"WHERE id IN ({marks}) AND author IS NOT NULL",
            source_ids,
        )
    ]
    titles = [
        row[0]
        for row in conn.execute(
            f"SELECT title FROM sources WHERE id IN ({marks})", source_ids
        )
    ]
    tags = {
        slug: count
        for slug, count in conn.execute(
            f"""SELECT t.slug, COUNT(*) FROM content_tags ct
                JOIN tags t ON ct.tag_id = t.id
                JOIN content_units cu ON ct.content_unit_id = cu.id
                WHERE cu.source_id IN ({marks})
                GROUP BY t.slug""",
            source_ids,
        )
    }
    traditions = [
        row[0]
        for row in conn.execute(
            f"""SELECT DISTINCT t.name FROM sources s
                JOIN traditions t ON s.tradition_id = t.id
                WHERE s.id IN ({marks})""",
            source_ids,
        )
    ]
    works = sorted(
        {
            (source_id, title, author)
            for source_id, title, author in conn.execute(
                f"SELECT id, title, author FROM sources WHERE id IN ({marks})",
                source_ids,
            )
        },
        key=lambda work: (work_sort_key(work[1]), work[0]),
    )
    return {
        "authors": sorted(authors),
        "titles": sorted(titles),
        "tags": tags,
        "traditions": sorted(traditions),
        # Each work with its author, in reading order, for the list a reader
        # sees on a pack's page before downloading it. Titles alone can't say
        # whose a work is once fragments are merged into a collection, and a
        # list of 338 titles with no names beside them is no help in choosing.
        # Only fragments carry it (`merge_catalogues` leaves it out): a
        # collection's works are its fragments' works, so storing them twice
        # would only make the bundled file larger.
        #
        # The id is what tells an author's page whether the device already has
        # a work: it outlasts a new title or credit, and a reader's copy of
        # the fragment may date from before the work was added to it.
        "works": [{"id": source_id, "title": title, "author": author}
                  for source_id, title, author in works],
    }


def work_sort_key(title):
    """Sort titles as a reader would: past a leading article, and with
    "Volume 2" before "Volume 10"."""
    text = re.sub(r"^(the|a|an)\s+", "", title.strip().lower())
    return [(0, int(part), "") if part.isdigit() else (1, 0, part)
            for part in re.split(r"(\d+)", text) if part]


def author_dates(authors):
    """When each of `authors` lived, for those whose own source prints it.

    For the author pages. New Advent gives dates beside some of the Fathers
    ("c. 265-c. 340", "d. c. 450"), and those are carried as printed: the
    corpus's `authors` table has them as bare years, which drops every "c."
    and files Vincent of Lerins' death as his birth. Nothing is added for an
    author whose source gives none. A year looked up elsewhere would need a
    source of its own before it could be shown as the library's.
    """
    printed = {}
    for work in json.loads(AUTHOR_DATES_PATH.read_text(encoding="utf-8")):
        dates = work.get("author_dates")
        if not dates or work["author"] not in authors:
            continue
        if printed.setdefault(work["author"], dates) != dates:
            raise SystemExit(f"{work['author']} has two sets of dates: "
                             f"{printed[work['author']]} and {dates}")
    return {author: re.sub(r"\s*-\s*", "\u2013", dates)
            for author, dates in sorted(printed.items())}


def author_descriptions(authors):
    """Council's brief note on each of `authors`: who they were, and what was
    special about them.

    The one thing on an author's page that was written for Council, so the
    apps label it as Council's. Captain asked for them, as the exception to
    rule 5 in AGENTS.md. They go in the catalogue and nowhere else: they are
    not library text, and Search and Ask never see them.
    """
    notes = json.loads(
        AUTHOR_DESCRIPTIONS_PATH.read_text(encoding="utf-8"))["authors"]
    return {author: note["text"] for author, note in sorted(notes.items())
            if author in authors}


def merge_catalogues(name, parts):
    """Fold several fragments' catalogues into one collection's.

    The coverage notice reasons about collections, because those are what a
    reader can act on — being told that fragment `f-augustine` is missing is
    not a useful thing to read.
    """
    authors, titles, tags, traditions = [], [], {}, []
    for part in parts:
        authors.extend(part["authors"])
        titles.extend(part["titles"])
        traditions.extend(part["traditions"])
        for slug, count in part["tags"].items():
            tags[slug] = tags.get(slug, 0) + count
    return {
        "name": name,
        "authors": sorted(set(authors)),
        "titles": sorted(set(titles)),
        "tags": tags,
        "traditions": sorted(set(traditions)),
    }


def gzip_file(path):
    """Compress reproducibly.

    `mtime=0` matters more than it looks. gzip stamps the current time into its
    header, so rebuilding unchanged content produces different bytes and a
    different checksum — and checksums are what the app trusts to decide a
    download is intact. Without this, "did the corpus actually change?" cannot
    be answered by comparing manifests, and every rebuild forces a re-upload of
    35 MB of identical data.
    """
    out = path.with_suffix(path.suffix + ".gz")
    with open(path, "rb") as raw, open(out, "wb") as handle:
        with gzip.GzipFile(fileobj=handle, mode="wb", compresslevel=9, mtime=0) as gz:
            shutil.copyfileobj(raw, gz)
    return out


def read_pack_cache():
    """What each fragment's file in DIST was compressed from: {id: [raw, gz]}.

    Beside DIST, not in it, because DIST is what gets uploaded. It only ever
    saves work: with it gone, or made by another zlib, everything is compressed.
    """
    try:
        cache = json.loads((DIST.parent / "pack_cache.json").read_text(encoding="utf-8"))
    except (OSError, ValueError):
        return {}
    return cache["packs"] if cache.get("zlib") == zlib.ZLIB_RUNTIME_VERSION else {}


def write_pack_cache(packs):
    (DIST.parent / "pack_cache.json").write_text(json.dumps(
        {"zlib": zlib.ZLIB_RUNTIME_VERSION, "packs": packs}, indent=1) + "\n", encoding="utf-8")


def pack_workers():
    """How many packs to build at once. Compressing is nearly all of the work and
    runs outside Python's lock, so threads do; each holds one pack's scratch
    files, so not one for every core. COUNCIL_PACK_WORKERS overrides it."""
    return int(os.environ.get("COUNCIL_PACK_WORKERS", 0)) or min(4, os.cpu_count() or 1)


def publish_fragment(fragment_id, source_ids, tmp, cached):
    """Build, compress and place one fragment. Returns its manifest entry, and
    what it was made from for the cache: [raw, gz].

    Runs on a thread, so it reads the corpus over a connection of its own. Its
    scratch files go as soon as it is placed: together they are the corpus over
    again.
    """
    db_path = tmp / f"{fragment_id}.db"
    final = DIST / f"{fragment_id}.db.gz"
    conn = sqlite3.connect(DB_PATH)
    try:
        build_pack(conn, fragment_id, source_ids, db_path)
        stats = pack_stats(conn, source_ids)
    finally:
        conn.close()
    # Most builds change a few fragments. One whose database comes out the same,
    # byte for byte, would compress to the file already here.
    raw = sha256(db_path)
    packed = sha256(final) if final.exists() else None
    if packed is None or cached != [raw, packed]:
        shutil.move(gzip_file(db_path), final)
        packed = sha256(final)
    db_path.unlink()
    return {
        "id": fragment_id,
        "file": final.name,
        "bytes": final.stat().st_size,
        "sha256": packed,
        "sources": stats["sources"],
        "units": stats["units"],
        "chunks": stats["chunks"],
    }, [raw, packed]


def sha256(path):
    digest = hashlib.sha256()
    with open(path, "rb") as handle:
        for block in iter(lambda: handle.read(1 << 20), b""):
            digest.update(block)
    return digest.hexdigest()


# --------------------------------------------------------------------------
# id space
#
# The property a downloadable fragment needs is not "same build as the app". It
# is: **no id it carries already means something else on the reader's device.**
# Those are different, and the second one survives a rebuild that the first one
# does not.
#
# The ledger records, per source, the id range its units occupy and a hash of
# their text. That is enough to decide the question, because units are inserted
# in one contiguous run per source, so "same range and same text" means every
# individual id in it still holds what it held.
#
# Keyed by source id. It was keyed by source_url until format 2, which quietly
# lost every source that shared a url with another: the query groups by s.id and
# the loop wrote each row into sources[url], so the last row of a group won and
# the rest vanished. Eight of 653 sources went unmonitored that way — the five
# parts of the Summa, three of Brannan's confessions, three of Schaff's — and
# nothing reported it, because a dictionary that collapses keys does not raise.
# Source id is the better key regardless: it is the identity the packs and the
# reader's bookmarks already carry, so a *source* id being reused is a fault
# this can now see, and no source needs a url to be watched.

# Ledger format. Bumped when the shape of the file changes, so that a ledger
# this code cannot read stops the build instead of being misread as a corpus
# full of faults. See `read_ledger`.
LEDGER_FORMAT = 2


def current_ledger(conn):
    """Per-source id footprint of the corpus as it stands."""
    sources = {}
    rows = conn.execute(
        """SELECT s.id, s.source_url, s.title, MIN(u.id), MAX(u.id), COUNT(u.id),
                  GROUP_CONCAT(u.content, char(30))
           FROM sources s JOIN content_units u ON u.source_id = s.id
           GROUP BY s.id"""
    )
    for sid, url, title, low, high, count, text in rows:
        sources[str(sid)] = {
            "url": url or "",
            "title": title,
            "min": low,
            "max": high,
            "count": count,
            "hash": hashlib.sha256((text or "").encode()).hexdigest()[:16],
        }

    # Sources in, entries out. The url-keyed ledger lost eight of them for
    # months, and it stayed invisible because nothing ever compared these two
    # numbers. Any keying that collapses rows fails here on the next build
    # rather than in a reader's half-finished install.
    expected = conn.execute(
        """SELECT COUNT(*) FROM sources s
           WHERE EXISTS (SELECT 1 FROM content_units u WHERE u.source_id = s.id)"""
    ).fetchone()[0]
    if len(sources) != expected:
        sys.exit(f"Ledger covers {len(sources)} sources but the corpus has "
                 f"{expected} with units. Some are going unmonitored.")

    top = conn.execute("SELECT MAX(id) FROM content_units").fetchone()[0] or 0
    return {"format": LEDGER_FORMAT, "maxUnitId": top, "sources": sources,
            "tables": packed_columns(conn)}


def packed_columns(conn):
    """The column list of every table a pack carries, in declaration order.

    The app merges a pack with `INSERT INTO t SELECT * FROM pack.t`, which is
    positional: a pack whose table has a column the reader's copy does not is
    refused outright ("table traditions has 5 columns but 9 values were
    supplied"). Ids can be untouched and the packs still uninstallable, so the
    shape is recorded beside the ids and checked the same way.
    """
    return {
        table: [row[1] for row in conn.execute(f"PRAGMA table_info({table})")]
        for table in REFERENCE_TABLES + CONTENT_TABLES
    }


def baseline(path):
    """The JSON at `path` as the last published build left it.

    That is the file itself, except under --unpublished. A build writes its
    ledger and migrations over the ones readers' packs came from; when it is
    then not published, the next build would measure itself against packs nobody
    has, and raise the id space for ids that never went out. The committed copy
    is the last one that did.
    """
    if not UNPUBLISHED:
        return json.loads(path.read_text(encoding="utf-8"))
    shown = subprocess.run(
        ["git", "-C", str(ROOT), "show", f"HEAD:{path.relative_to(ROOT).as_posix()}"],
        capture_output=True)
    if shown.returncode != 0:
        sys.exit(f"--unpublished needs the committed {path.name}: "
                 f"{shown.stderr.decode(errors='replace').strip()}")
    return json.loads(shown.stdout)


def read_ledger():
    """The ledger of the packs readers have, or None if there has never been one.

    Fails closed on a format it does not recognise. That matters more than it
    looks: an unreadable baseline makes every key look new, every settled source
    read as `occupied`, and the id space bump — telling every reader to update
    the app for a build that changed nothing. The right answer to "I do not
    recognise this" is to stop, never to cry wolf.
    """
    if not LEDGER_PATH.exists():
        return None
    ledger = baseline(LEDGER_PATH)
    if ledger.get("format") != LEDGER_FORMAT:
        sys.exit(
            f"{LEDGER_PATH.name} is format {ledger.get('format', 1)}; this build "
            f"reads format {LEDGER_FORMAT}.\n"
            "Run: python3 tools/migrate_id_ledger.py --write")
    return ledger


def vanished_sources(before, after):
    """Works the last build had and this one has neither kept nor replaced
    (one whose replacement can't be told counts too): [(source id, title)]. A withdrawal looks like this, and so does a load that
    went wrong, so it has to be said which it is."""
    replaced = replacement_sources(before["sources"], after["sources"])
    return [(key, entry["title"]) for key, entry in before["sources"].items()
            if key not in after["sources"] and replaced.get(key) is None]


def check_id_space(conn, assignment=None):
    """Decide this build's id-space number, and say why it is what it is.

    A source is *settled* if it sits entirely at or below the previous build's
    high-water mark — meaning some reader out there may already hold those ids.
    Anything above the mark is new ground and cannot collide with anything.

    A build is compatible when every settled id still holds the text it held.
    Three things break that, and all three are reported by name rather than
    collapsed into a bump:

      moved     a source changed its unit ID range or was loaded under a new source ID
      rewritten a source kept its ids and changed its text
      occupied  new content landed on ids the previous build had already used
      regrouped a source went from one fragment to another

    The first two are what a careless rebuild does. The third is what reusing
    freed ids does, and it is the genuinely dangerous one: the reader's copy
    would keep the old text under an id the new pack expects to insert, and the
    merge fails on a primary-key collision halfway through. The last is the same
    collision by another road: a reader who has the old fragment and adds the new
    one is given the same rows twice.

    `assignment` is each source's fragment, recorded beside its ids.
    """
    now = current_ledger(conn)
    for sid, fragment in (assignment or {}).items():
        if str(sid) in now["sources"]:
            now["sources"][str(sid)]["fragment"] = fragment
    before = read_ledger()

    if before is None:
        print(f"id space: {ID_SPACE_START} (no ledger yet — first recorded build)")
        return ID_SPACE_START, now

    mark = before["maxUnitId"]
    was = before["sources"]
    replacements = replacement_sources(was, now["sources"])
    moved = [f"{was[key]['title']} (source {key})" for key in replacements]
    rewritten, occupied, regrouped = [], [], []

    def label(key, entry):
        """What to call a faulting source in the report.

        Its title, because that is what a person recognises; the id after it,
        because that is what identifies it in the corpus and in the ledger, and
        two sources may well share a title.
        """
        return f"{entry['title'][:56]}  (source {key})"

    for key, entry in now["sources"].items():
        old = was.get(key)
        settled = entry["min"] <= mark
        if old is None:
            if settled:
                occupied.append(label(key, entry))
            continue
        same_ids = (old["min"], old["max"], old["count"]) == (
            entry["min"], entry["max"], entry["count"])
        same_text = old["hash"] == entry["hash"]
        if old.get("fragment", entry.get("fragment")) != entry.get("fragment"):
            regrouped.append(f"{label(key, entry)}  {old['fragment']} -> "
                             f"{entry['fragment']}")
        if same_ids and same_text:
            continue
        if same_ids and not same_text:
            rewritten.append(label(key, entry))

    unrecorded = sum("fragment" not in entry for entry in was.values())
    if assignment and unrecorded:
        print(f"  (the ledger records no fragment for {unrecorded} of its "
              f"{len(was)} works, so whether those changed fragment cannot be "
              f"checked on this build)")

    # A table the previous build did not carry is no fault: an app that predates
    # it never names it in its merge, so it is not read. A table both builds
    # carry with different columns is, because the merge is positional.
    reshaped = []
    if "tables" not in before:
        print("  (the ledger records no table shapes yet, so column changes "
              "cannot be checked on this build)")
    for table, columns in now["tables"].items():
        old_columns = before.get("tables", {}).get(table)
        if old_columns and old_columns != columns:
            added = [c for c in columns if c not in old_columns]
            dropped = [c for c in old_columns if c not in columns]
            change = ", ".join([f"+{c}" for c in added] + [f"-{c}" for c in dropped])
            reshaped.append(f"{table}  ({change or 'reordered'})")

    faults = [("moved", moved), ("rewritten", rewritten), ("occupied", occupied),
              ("regrouped", regrouped), ("reshaped", reshaped)]
    if not any(items for _, items in faults):
        space = before.get("idSpace", ID_SPACE_START)
        print(f"id space: {space} (unchanged — this build only appends, so its "
              f"packs install into any app already on space {space})")
        return space, now

    space = before.get("idSpace", ID_SPACE_START) + 1
    print(f"id space: {space} (BUMPED — apps in the field could not merge "
          f"these packs safely)")
    for kind, items in faults:
        for item in items[:6]:
            print(f"    {kind:10} {item}")
        if len(items) > 6:
            print(f"    {kind:10} … and {len(items) - 6} more")
    print("  Readers must update the app before they can install these packs.")
    return space, now


def report_vanished(before, after, removed):
    """Prints the works that have gone without being named in `removed`, and
    returns whether there are any."""
    gone = [(key, title) for key, title in vanished_sources(before, after)
            if key not in removed] if before else []
    if gone:
        print(f"\n{len(gone)} works in the last build are not in this one:")
        for key, title in gone[:20]:
            print(f"    {title[:56]}  (source {key})")
        print("If they were taken out on purpose, pass --removed "
              + ",".join(key for key, _ in gone))
    return bool(gone)


def unwithdrawn_fragments(by_fragment, withdrawn):
    """Fragments the last build published that hold nothing now and aren't
    withdrawn. The apps keep a fragment that is merely missing, so its text would
    stay on readers' devices for good."""
    if not CATALOGUE_PATH.exists():
        return []
    published = baseline(CATALOGUE_PATH).get("fragments", {})
    return sorted(set(published) - {f for f, held in by_fragment.items() if held}
                  - {w["id"] for w in withdrawn})


def regrouped_sources(before, after):
    """Works that went from one fragment to another."""
    return [key for key, entry in after["sources"].items()
            if (old := before["sources"].get(key)) and "fragment" in old
            and old["fragment"] != entry.get("fragment")]


def rewritten_sources(before, after):
    """Works that kept their ids and changed their text."""
    return [key for key, entry in after["sources"].items()
            if (old := before["sources"].get(key)) and old["hash"] != entry["hash"]]


def prepare_migrations(conn, before, after, id_space, previous_path):
    """The transition the apps need out of the last id space, if any.

    One with no moves in it is still needed when works changed fragment: it is
    what makes an app put its library back to the bundled one. Without that, a
    reader who has the old fragment is given the same rows twice by the new one.
    """
    if before is None:
        return None
    replacements = replacement_sources(before["sources"], after["sources"])
    # With the published corpus to hand, works corrected in place are looked at
    # too: a passage that is now under another's id stops the build.
    looked_at = {**({key: key for key in rewritten_sources(before, after)}
                    if previous_path else {}), **replacements}

    def unmoved():
        return add_transition(before, id_space, []) if regrouped_sources(before, after) else None

    if not looked_at:
        return unmoved()
    if previous_path is None:
        sys.exit("Reassigned unit ids need --previous-db pointing to the corpus matching the published ledger")
    with sqlite3.connect(previous_path.resolve().as_uri() + "?mode=ro", uri=True) as previous:
        snapshot = current_ledger(previous)
        # A corpus on its own doesn't say which fragment a work was put in.
        recorded = {key: {field: value for field, value in before["sources"][key].items()
                          if field != "fragment"} for key in looked_at}
        if any(snapshot["sources"].get(key) != recorded[key] for key in looked_at):
            sys.exit("--previous-db does not match the published ledger for the affected works")
        try:
            entries = migration_entries(previous, conn, before["sources"], looked_at,
                                        before["maxUnitId"])
        except ValueError as error:
            sys.exit(str(error))
    return add_transition(before, id_space, entries) if replacements else unmoved()


def add_transition(before, id_space, entries):
    data = baseline(MIGRATIONS_PATH)
    start = before.get("idSpace", ID_SPACE_START)
    transition = {"fromIdSpace": start, "toIdSpace": id_space, "units": entries}
    for prior in data["transitions"]:
        if prior["fromIdSpace"] == start:
            if prior != transition:
                sys.exit(f"Conflicting annotation migrations out of id space {start}")
            return data
    data["transitions"].append(transition)
    data["transitions"].sort(key=lambda item: item["fromIdSpace"])
    return data


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--write", action="store_true", help="build the packs")
    parser.add_argument("--previous-db", type=Path, help="published corpus for matching reassigned units")
    parser.add_argument("--removed", type=lambda ids: set(ids.split(",")), default=set(),
                        metavar="IDS", help="source ids taken out on purpose, comma-separated")
    parser.add_argument("--unpublished", action="store_true",
                        help="the last build was never published: measure against the "
                             "committed ledger, not the one it left")
    args = parser.parse_args()
    global UNPUBLISHED
    UNPUBLISHED = args.unpublished

    if not DB_PATH.exists():
        sys.exit(f"No corpus at {DB_PATH}")

    fragments, collections, withdrawn = load_config()
    conn = sqlite3.connect(DB_PATH)
    check_withdrawn(conn, withdrawn)
    assignment = assign_sources(conn, fragments)

    by_fragment = {}
    for source_id, fragment_id in assignment.items():
        by_fragment.setdefault(fragment_id, []).append(source_id)

    declared = {f["id"] for f in fragments}
    unknown = set(by_fragment) - declared - {"core"}
    if unknown:
        sys.exit(f"Sources assigned to undeclared fragments: {sorted(unknown)}")

    print(f"{'fragment':24} {'sources':>8} {'units':>8} {'chunks':>8} {'chars':>10}")
    for fragment_id in ["core"] + [f["id"] for f in fragments]:
        stats = pack_stats(conn, by_fragment.get(fragment_id, []))
        print(f"{fragment_id:24} {stats['sources']:8} {stats['units']:8} "
              f"{stats['chunks']:8} {stats['chars'] / 1e6:9.1f}M")

    print(f"\n{len(collections)} collections over "
          f"{len(by_fragment) - 1} published fragments")
    for collection in collections:
        missing = [f for f in collection["fragments"]
                   if not by_fragment.get(f)]
        note = f"  (empty fragments: {missing})" if missing else ""
        print(f"  {collection['id']:26} {collection['kind']:10} "
              f"{len(collection['fragments'])} fragments{note}")

    if not args.write:
        # Reported on a dry run too, because whether this build's packs can
        # reach readers without an app release is the thing worth knowing
        # *before* spending ten minutes compressing 74 MB.
        print()
        _, now = check_id_space(conn, assignment)
        report_vanished(read_ledger(), now, args.removed)
        for fragment in unwithdrawn_fragments(by_fragment, withdrawn):
            print(f"\n{fragment} holds nothing now: list it under `withdrawn` in "
                  f"packs.json.")
        print("\nDry run. Pass --write to build.")
        return

    previous = read_ledger()
    published_space = (previous or {}).get("idSpace", ID_SPACE_START)
    id_space, ledger = check_id_space(conn, assignment)
    if report_vanished(previous, ledger, args.removed):
        sys.exit("Nothing was built.")
    emptied = unwithdrawn_fragments(by_fragment, withdrawn)
    if emptied:
        sys.exit(f"{', '.join(emptied)} were published and hold nothing now. The "
                 f"apps only remove a fragment listed under `withdrawn` in "
                 f"packs.json. Nothing was built.")
    migrations = prepare_migrations(conn, previous, ledger, id_space, args.previous_db)

    DIST.mkdir(parents=True, exist_ok=True)
    built = {}
    cache = read_pack_cache()

    with tempfile.TemporaryDirectory() as tmp:
        tmp = Path(tmp)

        print("\nBuilding core...")
        build_core(DB_PATH, by_fragment.get("core", []), tmp / "core.db")
        shutil.copyfile(gzip_file(tmp / "core.db"), CORE_GZ)
        (tmp / "core.db").unlink()
        print(f"  {CORE_GZ.name}  {CORE_GZ.stat().st_size / 1e6:.1f} MB")

        with ThreadPoolExecutor(pack_workers()) as pool:
            building = {}
            for fragment in fragments:
                source_ids = by_fragment.get(fragment["id"], [])
                if source_ids:
                    building[fragment["id"]] = pool.submit(
                        publish_fragment, fragment["id"], source_ids, tmp,
                        cache.get(fragment["id"]))
                else:
                    print(f"  skipping empty fragment {fragment['id']}")
            try:
                for fragment_id, job in building.items():
                    built[fragment_id], made = job.result()
                    kept = cache.get(fragment_id) == made
                    cache[fragment_id] = made
                    print(f"  {built[fragment_id]['file']:28} "
                          f"{built[fragment_id]['bytes'] / 1e6:6.1f} MB"
                          f"{'  unchanged' if kept else ''}", flush=True)
            except BaseException:
                pool.shutdown(cancel_futures=True)
                raise

    write_pack_cache(cache)

    # A collection lists fragment ids only. Its size is the sum of the
    # fragments a reader does not already have, so it is computed in the app
    # rather than fixed here — the same collection costs different amounts to
    # different people.
    manifest = {
        "corpusVersion": CORPUS_VERSION,
        "idSpace": id_space,
        "embeddingModel": EMBEDDING_MODEL,
        "fragments": [built[f["id"]] for f in fragments if f["id"] in built],
        "collections": [
            {
                "id": c["id"],
                "kind": c["kind"],
                "name": c["name"],
                "description": c["description"],
                "fragments": [f for f in c["fragments"] if f in built],
            }
            for c in collections
            if any(f in built for f in c["fragments"])
        ],
        # Fragments taken out of the library on purpose. The apps remove any
        # copy a reader installed earlier, and any collection left with
        # nothing in it; a fragment merely missing from `fragments` is left
        # alone, so this has to be said rather than implied.
        "withdrawn": [w["id"] for w in withdrawn],
        # The traditions they were filed under. Every fragment carries the
        # whole tradition list, so the apps delete these names themselves
        # once nothing on the device is filed under them.
        "withdrawnTraditions": sorted(
            {t for w in withdrawn for t in w.get("traditions", [])}),
    }

    with open(DIST / "manifest.json", "w") as handle:
        json.dump(manifest, handle, indent=2)
        handle.write("\n")

    # Written only on a real build, and only after the manifest it describes.
    # The ledger is the record of what is *published*; writing it on a dry run
    # would move the high-water mark for a build nobody can install, and the
    # next real build would then measure itself against fiction.
    ledger["idSpace"] = id_space
    # The high-water mark never falls. Deleting a withdrawn tradition can lower
    # MAX(id), and the next ingest would then reuse ids that readers on an
    # older app still hold for the withdrawn text; kept at the old mark, that
    # reuse is reported as `occupied` instead of passing silently.
    if previous:
        ledger["maxUnitId"] = max(ledger["maxUnitId"], previous["maxUnitId"])
    if migrations is not None:
        MIGRATIONS_PATH.write_text(json.dumps(migrations, indent=2, ensure_ascii=False) + "\n",
                                   encoding="utf-8")
        print(f"Wrote {MIGRATIONS_PATH.name} for the app bundle")
    part = LEDGER_PATH.with_name(LEDGER_PATH.name + ".part")
    part.write_text(json.dumps(ledger, indent=1) + "\n", encoding="utf-8")
    part.replace(LEDGER_PATH)

    total = sum(f["bytes"] for f in manifest["fragments"])
    naive = sum(
        sum(built[f]["bytes"] for f in c["fragments"] if f in built)
        for c in collections)
    print(f"\npublished {len(manifest['fragments'])} fragments, "
          f"{total / 1e6:.1f} MB total")
    print(f"the same collections as standalone files would be "
          f"{naive / 1e6:.1f} MB")

    # Bundled, not published: the app needs to know what it is missing before
    # it has any network connection, and offline is the normal case here.
    # Core's tag counts let the app judge what a *missing* collection would add
    # relative to everything that exists, rather than relative to itself: the
    # Eucharist is 0.2% of Augustine, which says nothing, while the fragments
    # together hold most of the corpus's Eucharist material, which is exactly
    # what a reader needs told.
    # Tag counts are recorded per *fragment*, not per collection, because
    # collections overlap. Summing them per collection counts Augustine once
    # for "Augustine of Hippo", again for "Church Fathers", again for "Nicene &
    # Post-Nicene Writers" and again for "Catholic" — which makes the library
    # look several times larger than it is and every subject look almost
    # entirely missing.
    catalogue = {
        "corpusVersion": CORPUS_VERSION,
        "core": pack_catalogue(conn, by_fragment.get("core", []))["tags"],
        # Authors and titles per fragment, not only tags. A suggestion needs
        # to know whether *this author's text* is present, which is a property
        # of fragments; asking whether a collection is complete answers a
        # different question and answers it wrongly.
        "fragments": {
            f["id"]: pack_catalogue(conn, by_fragment[f["id"]])
            for f in fragments
            if by_fragment.get(f["id"])
        },
        "packs": {
            c["id"]: {
                **merge_catalogues(
                    c["name"],
                    [pack_catalogue(conn, by_fragment[f])
                     for f in c["fragments"] if by_fragment.get(f)],
                ),
                "fragments": [f for f in c["fragments"] if by_fragment.get(f)],
            }
            for c in collections
            if any(by_fragment.get(f) for f in c["fragments"])
        },
    }
    authors = {author for part in catalogue["fragments"].values()
               for author in part["authors"]}
    catalogue["authorDates"] = author_dates(authors)
    catalogue["authorDescriptions"] = author_descriptions(authors)
    unnoted = authors - NOT_AUTHORS - set(catalogue["authorDescriptions"])
    if unnoted:
        print("No note in author_descriptions.json, so none on the page of: "
              + ", ".join(sorted(unnoted)))
    with open(CATALOGUE_PATH, "w") as handle:
        json.dump(catalogue, handle, indent=2)
        handle.write("\n")
    print(f"Wrote {CATALOGUE_PATH.name}  "
          f"{CATALOGUE_PATH.stat().st_size / 1024:.0f} KB")

    print(f"\nWrote {DIST / 'manifest.json'}")
    print(f"\nDatabaseService.corpusVersion must be {CORPUS_VERSION} "
          f"and idSpace must be {id_space}.")
    # Against the space read before the ledger was rewritten above: reading it
    # here would compare this build with itself and always say "publish".
    if id_space == published_space:
        print("These packs install into any app already on id space "
              f"{id_space} — publish them whenever you like.")
    else:
        print("This build bumped the id space, so these packs need the app "
              "release to go out first. Publish them together.")


if __name__ == "__main__":
    main()
