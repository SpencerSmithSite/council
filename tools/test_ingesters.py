#!/usr/bin/env python3
"""Self-tests for the parts of the ingesters that decide things.

Most ingester code is checked by its own assertions at run time: if Philaret
does not yield 611 questions, or a work does not clear its character floor, the
tool refuses to write. That covers the shape of a document. It does not cover
the small functions that make *judgements* — whether a work is public domain,
who its author is, whether a block of text is a title page — because those
return a value rather than crash, and a wrong value ships.

Each case here is one that was actually got wrong, and the comment says how.

    python3 tools/test_ingesters.py
"""

import contextlib
import gzip
import hashlib
import io
import json
import math
import re
import sqlite3
import sys
import tempfile
from collections import Counter
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
ROOT = Path(__file__).resolve().parent.parent

import build_daily_quotes  # noqa: E402
import build_packs  # noqa: E402
import build_scripture_index as scripture_index  # noqa: E402
import html_text  # noqa: E402
import ingest_catechisms as catechisms  # noqa: E402
import ingest_ccel as ccel  # noqa: E402
import ingest_gutenberg_library as library  # noqa: E402
import ingest_kjv  # noqa: E402
import load_ccel  # noqa: E402
import ingest_reformation as reformation  # noqa: E402
import ingest_orthodox as orthodox  # noqa: E402
import ingest_treasury as treasury  # noqa: E402
import ingest_trent  # noqa: E402
import ingest_usfm as usfm  # noqa: E402
import ingest_wesley_notes as wesley_notes  # noqa: E402
import scripture_refs  # noqa: E402
import verse_numbers  # noqa: E402

FAILURES = []


def check(label, got, want):
    if got != want:
        FAILURES.append(f"{label}\n      got  {got!r}\n      want {want!r}")
        print(f"  FAIL  {label}")
    else:
        print(f"  ok    {label}")


# --- CCEL's Creator(s) field -------------------------------------------------

def test_creators():
    print("\nread_creators")

    # The case that filed forty-five Calvin commentary volumes with no author:
    # one man carrying role markers, read as a translator credit because the
    # person-splitter expected "(dates) Surname," and got "(dates) (Alternative)".
    check("role markers on the author himself",
          reformation.read_creators(
              "Calvin, John (1509-1564) (Alternative) (Translator)"),
          ("John Calvin", None, "1509-1564"))

    check("a genuinely separate translator",
          reformation.read_creators(
              "Calvin, John (1509-1564) Beveridge, Henry (Translator)"),
          ("John Calvin", "Henry Beveridge", "1509-1564"))

    # No dates at all. Matthew Henry's export gives only the name, and the
    # rights fallback must therefore not be reachable for him — see below.
    check("name only", reformation.read_creators("Henry, Matthew"),
          ("Matthew Henry", None, None))

    check("no creators at all", reformation.read_creators(""),
          (None, None, None))

    # The five names that shipped wrong, each exactly as CCEL writes it. All of
    # them reached the reader's citation tile and the model's prompt, so the
    # answer could attribute Table Talk to a man who does not exist.

    # Bare life dates are not in brackets, so the parenthesis strip never saw
    # them. "A Body of Divinity" was by "Thomas d. 1686 Watson".
    check("life dates written without brackets",
          reformation.read_creators("Watson, Thomas d. 1686"),
          ("Thomas Watson", None, None))

    # The surname-first swap kept everything after the *first* comma as the
    # forename. "God's Way of Peace" was by "Horatius, D.D. Bonar".
    check("a qualification after the forename",
          reformation.read_creators("Bonar, Horatius, D.D."),
          ("Horatius Bonar", None, None))

    # The person-splitter only starts a new person at "Surname,", so a
    # translator written forename-first was absorbed into the author. Table Talk
    # was by "Martin WILLIAM HAZLITT, Esq. Luther".
    check("a translator whose name is not surname-first",
          reformation.read_creators(
              "Luther, Martin (1483-1546) WILLIAM HAZLITT, Esq. (Translator)"),
          ("Martin Luther", None, "1483-1546"))

    # The same fault without dates: Calvin on prayer was by "John Henry
    # Beveridge Calvin".
    check("an unsplit translator with no dates to separate them",
          reformation.read_creators(
              "Calvin, John (Alternative) Henry Beveridge (Translator)"),
          ("John Calvin", None, None))

    # A real name that carries a bracket of its own must survive: the name ends
    # at CCEL's bookkeeping, not at the first "(".
    check("a parenthesis that belongs to the name",
          reformation.read_creators("Philaret (Drozdov) of Moscow"),
          ("Philaret (Drozdov) of Moscow", None, None))


# --- the rights decision -----------------------------------------------------

def test_public_domain():
    print("\npublic_domain")

    statement, why = reformation.public_domain(
        "calvin", {"Rights": "Public Domain"}, 1564)
    check("an explicit statement is taken at face value",
          (statement is not None, why), (True, None))

    # The ordering bug: the print-basis veto ran first and refused Calvin's
    # commentaries, which CCEL affirmatively clears, on the strength of a
    # photographic reissue's date.
    statement, why = reformation.public_domain(
        "calvin", {"Rights": "Public Domain", "Print Basis": "Baker, 1996"}, 1564)
    check("a modern reissue does not override a clearance",
          (statement is not None, why), (True, None))

    # ...but with nothing stated, a modern print basis is not something to
    # infer past. Owen died in 1683; the edition is Banner of Truth, 1967.
    statement, why = reformation.public_domain(
        "owen", {"Print Basis": "The Banner of Truth Trust, Edinburgh, 1967."},
        1683)
    check("a modern reissue does refuse an inference", statement, None)

    statement, why = reformation.public_domain("owen", {}, 1683)
    check("an English author dead before the cutoff passes",
          statement is not None, True)

    # A translation of unknown date is the whole reason the fallback is
    # restricted to authors who wrote in English.
    statement, why = reformation.public_domain("luther", {}, 1546)
    check("an unstated translation is refused", statement, None)

    statement, why = reformation.public_domain("henry", {}, None)
    check("no dates and no statement is refused", statement, None)

    statement, why = reformation.public_domain("spurgeon", {}, 1950)
    check("an author who died after the cutoff is refused", statement, None)

    statement, why = reformation.public_domain(
        "spurgeon", {"Rights": "Copyrighted; used by permission"}, 1892)
    check("a statement that is not public domain is refused", statement, None)


# --- segment classification --------------------------------------------------

def test_display_matter():
    print("\nis_display_matter")

    # Title pages clear the length floor and then sit in the corpus as
    # retrievable passages that say nothing.
    check("a title page",
          reformation.is_display_matter(
              "CALLED GENESIS BY JOHN CALVIN TRANSLATED FROM THE ORIGINAL "
              "LATIN, AND COMPARED WITH THE FRENCH EDITION, BY THE REV. JOHN "
              "KING, M.A., OF QUEEN'S COLLEGE, CAMBRIDGE"),
          True)

    check("ordinary prose",
          reformation.is_display_matter(
              "Our wisdom, in so far as it ought to be deemed true and solid "
              "wisdom, consists almost entirely of two parts: the knowledge "
              "of God and of ourselves."),
          False)


def test_titles():
    print("\ntitle_and_body")

    # Spurgeon's sermon titles are mixed case, so a capitals test misses every
    # one of them and names nine hundred sermons after their volume.
    title, body = reformation.title_and_body(
        "The Immutability of God\n\nA Sermon\n\n"
        "Delivered on Sabbath Morning, January 7th, 1855, by the Rev. C. H. "
        "Spurgeon at New Park Street Chapel, Southwark.")
    check("a mixed-case sermon title", title, "The Immutability of God — A Sermon")

    # Matthew Henry sets the book in spaced display capitals and the chapter
    # under it.
    title, body = reformation.title_and_body(
        "G E N E S I S\n\nCHAP. I.\n\n"
        "The foundation of all religion being laid in our relation to God as "
        "our Creator, it was fit that the book of divine revelations should "
        "begin, as it does, with a plain account of the creation.")
    check("spaced capitals plus a chapter mark", title, "Genesis — CHAP. I")

    # A segment that is nothing *but* a heading must not consume itself: it is
    # the heading for the next segment, and the caller carries it forward.
    title, body = reformation.title_and_body("ERASMUS' PREFACE REVIEWED.")
    check("a bare heading is left to the caller", (title, body.strip()),
          ("", "ERASMUS' PREFACE REVIEWED."))


# --- corroboration -----------------------------------------------------------

def test_containment():
    print("\ncontainment")

    witness = orthodox.bigrams(
        "we  believe  in  one  God,  true,  almighty,  and  infinite,  the "
        "Father,  the  Son,  and  the  Holy  Spirit  THE SYNOD OF JERUSALEM 23")

    check("a matching passage scores high, OCR junk notwithstanding",
          orthodox.containment(
              "We believe in one God, true, almighty, and infinite, the "
              "Father, the Son, and the Holy Spirit.", witness) > 0.9,
          True)

    # The reason the check is on word *pairs*. Same period, same subject, same
    # vocabulary, completely different sentence — single words would pass it.
    check("same vocabulary in a different order scores low",
          orthodox.containment(
              "The Holy Spirit and the Son believe one Father, almighty and "
              "true, in infinite God.", witness) < 0.4,
          True)

    check("empty text scores zero", orthodox.containment("", witness), 0.0)


def test_reference_apparatus():
    print("\nreference apparatus")

    # The trailing block of every CCEL export. 3,438 units of this shipped,
    # because a page of link targets is long enough to satisfy a floor
    # expressed in characters.
    check("a list of link targets is apparatus",
          reformation.is_reference_apparatus(
              "1. file:///ccel/r/ryle/matthew/cache/matthew.html3?scrBook=Gen"
              "&scrCh=1&scrV=3#vi.ii-p3.1 2. file:///ccel/r/ryle/matthew/cache/"
              "matthew.html3?scrBook=Gen&scrCh=3&scrV=4#xviii.i-p9.1"),
          True)

    check("the CCEL colophon is apparatus",
          reformation.is_reference_apparatus(
              "This document is from the Christian Classics Ethereal Library "
              "at Calvin College, http://www.ccel.org, generated on demand "
              "from ThML source."),
          True)

    # Judged by proportion, not by presence: a sentence that cites a URL is
    # still a sentence, and dropping it would silently edit the author.
    check("a sentence that happens to cite a URL is not apparatus",
          reformation.is_reference_apparatus(
              "Spurgeon's sermons were collected and published weekly for "
              "nearly forty years, and the whole run is now readable at "
              "http://www.ccel.org, which is a mercy to anyone without a "
              "library of Victorian octavos to hand."),
          False)

    check("ordinary prose is not apparatus",
          reformation.is_reference_apparatus(
              "Blessed are they that keep his testimonies."),
          False)


def test_front_matter():
    print("\nfront matter")

    # Front matter is a contiguous prefix. Taking the *last* match inside a
    # window instead meant a short work's closing "Indexes" segment discarded
    # everything before it: Owen's Gospel Grounds and Evidences lost all four
    # of its chapters, and his Review of Grotius was ingested as five units of
    # the index's link table.
    parts = ["Title: A Work", "Table of Contents", "Chapter I. The body of it "
             + "x" * 400, "Indexes", "Index of Scripture References"]
    kept = parts[reformation.first_body_segment(parts):]
    check("the body survives an index later in the file",
          kept[0].startswith("Chapter I."), True)

    check("a contents page ahead of the work is still dropped",
          reformation.first_body_segment(["Title: A Work", "CONTENTS", "Body"]),
          2)

    check("a work with no front matter loses only its header",
          reformation.first_body_segment(["Title: A Work", "Body", "More"]), 1)


def test_psalm_pages():
    print("\ntreasury page attribution")

    # A psalm's opening page carries the running head *and* the heading, both
    # reading "Psalm 119". A greedy strip of anything that looks like furniture
    # swallows the heading too, and every psalm in the book goes undetected.
    check("stripping a page leaves the heading beneath the running head",
          treasury.strip_page("Psalm 119\n\n352\n\nPsalm 119\nPREFACE.\nAt "
                              "length I am able").splitlines()[0],
          "Psalm 119")

    check("stripping an ordinary page leaves the prose",
          treasury.strip_page("Psalm 1\n\n13\n\nby the gospel. He that hopes"),
          "by the gospel. He that hopes")

    # Psalm 119 opens with a preface rather than the usual navigation block, so
    # keying on headings loses the longest psalm in the Psalter. Running heads
    # are the one uniform feature the document has.
    pages = treasury.pages_by_psalm(
        "front matter, no head\x0cPsalm 118\n\n351\n\nlast of it"
        "\x0cPsalm 119\n\n352\n\nPsalm 119\nPREFACE.\x0cPsalm 119\n\n353\n\nmore")
    check("pages group under the psalm in their running head",
          sorted(pages), [118, 119])
    check("a psalm's pages are joined in order",
          "PREFACE." in pages[119] and "more" in pages[119], True)


def test_ledger_keys():
    """Two sources from one document must be two ledger entries.

    They were one for months. `current_ledger` grouped by source id and then
    wrote each row into a dict keyed by `source_url`, so the five parts of the
    Summa collapsed into whichever came last, and eight of 653 sources sat
    outside the check that guards against id reassignment. It shipped because a
    dict that loses keys returns a smaller dict rather than raising, and nothing
    counted. This is the fixed shape and the count that would have caught it.
    """
    conn = sqlite3.connect(":memory:")
    conn.executescript("""
        CREATE TABLE sources (id INTEGER PRIMARY KEY, source_url TEXT, title TEXT);
        CREATE TABLE content_units (id INTEGER PRIMARY KEY, source_id INTEGER,
                                    content TEXT);
        INSERT INTO sources VALUES (1, 'http://one/doc', 'Part I'),
                                   (2, 'http://one/doc', 'Part II'),
                                   (3, '',               'No url at all');
        INSERT INTO content_units VALUES (1, 1, 'alpha'), (2, 2, 'beta'),
                                         (3, 3, 'gamma');
    """)
    ledger = build_packs.current_ledger(conn)

    check("a shared url yields one entry per source",
          sorted(ledger["sources"]), ["1", "2", "3"])
    # Keyed by url, these two were indistinguishable; the hashes differ, so the
    # collapse silently discarded a real fact about ids 1 and 2.
    check("each entry keeps its own footprint",
          ledger["sources"]["1"]["hash"] != ledger["sources"]["2"]["hash"], True)
    # A source with no url used to be skipped outright. Source id needs no url.
    check("a source without a url is still watched",
          ledger["sources"]["3"]["count"], 1)
    check("the format is stamped so an old ledger cannot be misread",
          ledger["format"], build_packs.LEDGER_FORMAT)
    conn.close()


def test_king_james():
    """The King James is its verses: nothing of the e-text around them."""
    print("King James")
    units = json.loads(ingest_kjv.UNITS.read_text(encoding="utf-8"))[0]["units"]
    last = {unit["title"]: unit["content"].split("\n")[-1] for unit in units}
    check("Malachi ends where its last verse does",
          last["Malachi 4"][-29:], "smite the earth with a curse.")

    # The e-text as Gutenberg sets it, from the verses themselves.
    names = {short: name for name, short in ingest_kjv.SHORT_NAMES.items()}

    def etext(between):
        lines, book = [f"{ingest_kjv.START} 10 ***", "", *names.values(), ""], None
        for unit in units:
            title, chapter = unit["title"].rsplit(" ", 1)
            if title != book:
                if title == "Matthew":
                    lines += between
                lines += ["", names[title], ""]
                if title == "1 Samuel":
                    lines += [ingest_kjv.ALTERNATE_MARKER, "",
                              "The First Book of the Kings", ""]
                book = title
            for verse in unit["content"].split("\n"):
                number, words = verse.split(". ", 1)
                lines.append(f"{chapter}:{number} {words}")
        return "\n".join([*lines, "", f"{ingest_kjv.END} 10 ***"])

    for name, between in {
            "as it is": ["***", "", "The New Testament of the King James Bible"],
            "on one line": ["*** The New Testament of the King James Bible"],
            "worded as the first one is": [
                "The New Testament of the King James Version of the Bible"]}.items():
        with contextlib.redirect_stdout(io.StringIO()):
            parsed = ingest_kjv.parse(etext(between))
        check(f"the heading between the Testaments is left out, {name}",
              parsed == units, True)

    for stray in ("* * * The Apocrypha", "End of this Project Gutenberg volume",
                  "The Books called Apocrypha"):
        try:
            with contextlib.redirect_stdout(io.StringIO()):
                ingest_kjv.parse(etext([stray]))
            refused = ""
        except SystemExit as stopped:
            refused = str(stopped)
        check(f"anything else there is refused: {stray}",
              refused[:18], "REFUSED: Malachi 4")


def test_pack_assignment():
    """A series by many hands goes to its own pack by title, ahead of authors.

    The Expositor's Bible has some thirty authors across six traditions, and
    Maclaren's Expositions would otherwise fall into the Baptist pack. Captain
    asked (2026-12-21) for both as their own downloads under Commentaries, so
    their fragments match a title prefix and sit before every author and
    tradition fragment. Checked against the real packs.json, not a copy, so a
    reordering that lets an author fragment claim them first fails here.
    """
    packs = json.loads((ROOT / "tools" / "data" / "packs.json").read_text())["fragments"]
    conn = sqlite3.connect(":memory:")
    conn.executescript("""
        CREATE TABLE traditions (id INTEGER PRIMARY KEY, slug TEXT);
        CREATE TABLE sources (id INTEGER PRIMARY KEY, title TEXT, author TEXT,
                              tradition_id INTEGER);
        INSERT INTO traditions VALUES (1, 'baptist'), (2, 'reformed'), (3, 'anglican'),
                                      (4, 'universal');
        INSERT INTO sources VALUES
          (1, 'The Expositor''s Bible: The Psalms, Vol. 1', 'Alexander Maclaren', 1),
          (2, 'The Expositor''s Bible: The Gospel of St. John', 'Marcus Dods', 2),
          (3, 'Expositions of Holy Scripture: Genesis', 'Alexander Maclaren', 1),
          (4, 'Sermons Preached in Manchester', 'Alexander Maclaren', 1),
          (5, 'Morning and Evening', 'Charles Haddon Spurgeon', 1),
          (6, 'The Book of Common Prayer', NULL, 3),
          (7, NULL, NULL, NULL),
          (8, 'Bible Atlas: A Manual of Biblical Geography and History', 'Jesse Lyman Hurlbut', 4),
          (9, 'Names and Places in the Old and New Testament and Apocrypha', 'George Armstrong', 4),
          (10, 'The Holy Bible: King James Version', NULL, 4);
    """)
    assignment = build_packs.assign_sources(conn, packs)
    check("pack assignment by title prefix, then author, then tradition",
          [assignment[i] for i in range(1, 8)],
          ["f-expositors-bible", "f-expositors-bible", "f-maclaren-expositions",
           "f-baptist", "f-spurgeon", "f-anglican", "core"])
    # Filed under Universal, as the bundled King James is, so nothing but their
    # titles keeps them out of core (Captain, 2026-12-22: a pack of their own).
    check("Bible reference works go to their own pack, and the KJV stays in core",
          [assignment[i] for i in (8, 9, 10)],
          ["f-bible-reference", "f-bible-reference", "core"])
    commentaries = [c for c in json.loads(
        (ROOT / "tools" / "data" / "packs.json").read_text())["collections"]
        if c["kind"] == "commentary"]
    check("each commentary series is its own collection",
          [c["fragments"] for c in commentaries],
          [["f-expositors-bible"], ["f-maclaren-expositions"], ["f-clarke"],
           ["f-keil-delitzsch"]])
    check("Bible Reference is a collection of its own",
          [(c["kind"], c["fragments"]) for c in json.loads(
              (ROOT / "tools" / "data" / "packs.json").read_text())["collections"]
           if c["id"] == "bible-reference"],
          [("other", ["f-bible-reference"])])
    conn.close()


def test_unit_id_migration_build():
    """Use the published work's URL and unique text, even across new source ids."""
    from tempfile import TemporaryDirectory
    import refresh_newadvent

    with TemporaryDirectory() as temporary:
        root = Path(temporary)
        previous_path = root / "previous.db"
        previous = sqlite3.connect(previous_path)
        previous.executescript("""
            CREATE TABLE sources(id INTEGER PRIMARY KEY, source_url TEXT, title TEXT);
            CREATE TABLE content_units(id INTEGER PRIMARY KEY, source_id INTEGER,
                unit_type TEXT, unit_number INTEGER, title TEXT, content TEXT,
                sequence INTEGER, provenance TEXT);
            CREATE TABLE content_chunks(id INTEGER PRIMARY KEY, content_unit_id INTEGER);
            CREATE TABLE chunk_embeddings(chunk_id INTEGER);
            CREATE TABLE content_tags(content_unit_id INTEGER, tag_id INTEGER);
            INSERT INTO sources VALUES (1, 'https://example.test/work', 'Original'),
                                       (2, 'https://example.test/shared', 'Another work');
            INSERT INTO content_units(id,source_id,content) VALUES
                (10,1,'A saved  passage.'),(11,1,'Repeated'),(12,1,'Repeated'),
                (13,1,'Removed'),(2,2,'A saved passage.');
        """)
        ledger = build_packs.current_ledger(previous) | {"idSpace": 4, "maxUnitId": 50}
        current = sqlite3.connect(":memory:")
        previous.backup(current)
        previous.close()

        # The replacement loader must not reuse the work's old top ids even
        # though it deletes them before inserting the new units.
        ledger_path = root / "id_ledger.json"
        ledger_path.write_text(json.dumps(ledger))
        asset_path = root / "unit_id_migrations.json"
        asset_path.write_text('{"transitions":[]}')
        original_ledger, original_path = load_ccel.LEDGER, build_packs.MIGRATIONS_PATH
        original_read = build_packs.read_ledger
        try:
            load_ccel.LEDGER = ledger_path
            build_packs.MIGRATIONS_PATH = asset_path
            build_packs.read_ledger = lambda: ledger
            refresh_newadvent.replace_units(current, 1, [
                {"title": "Introduction", "content": "An inserted passage."},
                {"title": "Kept", "content": "A saved passage."},
                {"title": "Repeated", "content": "Repeated"},
            ], {})
            assert current.execute("SELECT min(id) FROM content_units WHERE source_id=1").fetchone() == (51,)
            current.execute("UPDATE sources SET id=7, title='Revised' WHERE id=1")
            current.execute("UPDATE content_units SET source_id=7 WHERE source_id=1")
            space, candidate = build_packs.check_id_space(current)
            assert space == 5
            try:
                build_packs.prepare_migrations(current, ledger, candidate, space, None)
            except SystemExit as error:
                assert "--previous-db" in str(error)
            else:
                raise AssertionError("A reassigned build accepted no published corpus")
            artifact = build_packs.prepare_migrations(current, ledger, candidate, space, previous_path)
            assert artifact == {"transitions": [{
                "fromIdSpace": 4, "toIdSpace": 5, "units": [
                    {"oldId": 10, "newId": 52, "work": "Original", "newWork": "Revised"},
                    {"oldId": 11, "newId": None, "work": "Original"},
                    {"oldId": 12, "newId": None, "work": "Original"},
                    {"oldId": 13, "newId": None, "work": "Original"},
                ],
            }]}
        finally:
            load_ccel.LEDGER = original_ledger
            build_packs.MIGRATIONS_PATH = original_path
            build_packs.read_ledger = original_read
            current.close()


def test_ledger_shape():
    """A pack whose table gained a column must bump the id space.

    Space 1 ran from July to October 2026 while `traditions` gained four
    columns for the branch taxonomy. Every id stayed where it was, so the ledger
    said "unchanged — publish whenever you like", and publishing would have
    broken pack installs for every reader on the previous app: its merge is
    `INSERT INTO traditions SELECT * FROM pack.traditions`, which is positional
    and refuses 9 values for 5 columns. The ids were never the whole question.
    """
    conn = sqlite3.connect(":memory:")
    conn.executescript("""
        CREATE TABLE sources (id INTEGER PRIMARY KEY, source_url TEXT, title TEXT);
        CREATE TABLE content_units (id INTEGER PRIMARY KEY, source_id INTEGER,
                                    content TEXT);
        CREATE TABLE traditions (id INTEGER PRIMARY KEY, name TEXT, branch_id INT);
        INSERT INTO sources VALUES (1, 'http://one/doc', 'Part I');
        INSERT INTO content_units VALUES (1, 1, 'alpha');
    """)
    now = build_packs.current_ledger(conn)
    real_read = build_packs.read_ledger
    try:
        before = dict(now, idSpace=1)
        build_packs.read_ledger = lambda: before
        check("an identical build keeps its id space",
              build_packs.check_id_space(conn)[0], 1)

        before = dict(now, idSpace=1,
                      tables=dict(now["tables"], traditions=["id", "name"]))
        build_packs.read_ledger = lambda: before
        check("a column added to a packed table bumps the id space",
              build_packs.check_id_space(conn)[0], 2)

        # An app that predates a table never names it in its merge, so a table
        # that is new to the packs reaches nobody who could misread it.
        tables = {t: c for t, c in now["tables"].items() if t != "traditions"}
        before = dict(now, idSpace=1, tables=tables)
        build_packs.read_ledger = lambda: before
        check("a table new to the packs does not bump it",
              build_packs.check_id_space(conn)[0], 1)
    finally:
        build_packs.read_ledger = real_read
    conn.close()


# --- Text left behind by the source's own markup -----------------------------

def test_inline_tags():
    drop = html_text.drop_inline_tags
    # Every tag became a space, so every link put one before the punctuation
    # after it: Confessions read "the witness of his sin , even ... in You ."
    check("a link closing on punctuation leaves no space",
          drop('his <a href="x">sin</a>, even'), "his sin, even")
    check("a run of tags is one boundary",
          drop('in You</span>. <span class="fisk">[cor'), "in You. [cor")
    # New Advent closes some links flush against the next word. A browser shows
    # "ordersby"; the text must not, so two words keep their space.
    check("tags between two words still part them",
          drop('<a href="x">minor orders</a>by way'), "minor orders by way")
    check("<sup> is not inline: a footnote digit must not join its word",
          drop("word<sup>1</sup>"), "word<sup>1</sup>")
    tidy = html_text.tidy_punctuation
    check("printers' spaced punctuation is closed up",
          tidy("out of nothing ; if, which is in him ? Yes ."),
          "out of nothing; if, which is in him? Yes.")
    check("an ellipsis keeps its spaces", tidy("Not many wise . . . are called"),
          "Not many wise . . . are called")


def test_ccel_footnote_lines():
    # Heidelberg's answers wrap so that a line can open with a footnote marker,
    # and dropping every line that did cut words out of the middle of Q1.
    block = """
   That I with body and soul, both in life and death, [5] am not my own,
   [6] but belong unto my faithful Saviour Jesus Christ; [7] who, with his
   precious blood, has fully satisfied for all my sins.

   [5] Rom. 14:7, 8.

   [6] 1 Cor. 6:19.
"""
    check("a wrapped line that opens with a marker is kept; footnote bodies are not",
          ccel.clean(block),
          "That I with body and soul, both in life and death, am not my own, "
          "but belong unto my faithful Saviour Jesus Christ; who, with his "
          "precious blood, has fully satisfied for all my sins.")
    raw = ("\n   Three; [15] the first, how great my sins are.\n"
           "     " + "_" * 66 + "\n\n   [15] Matt. 11:28-30.\n"
           "     " + "_" * 66 + "\n\nThe First Part--Of The Misery Of Man\n"
           "     " + "_" * 66 + "\n\n  Lord's Day 2\n"
           "     " + "_" * 66 + "\n")
    check("a Lord's Day heading between answers is not swept into the one before",
          ccel.clean(ccel.drop_interleaved_headings(raw)),
          "Three; the first, how great my sins are.")


def test_web_edition_leftovers():
    # Morning and Evening: every reading was titled "... — [33]Go To Evening
    # Reading", and the book opened with a note about browser start pages.
    segment = ("Morning, January 1\n\n   [33]Go To Evening Reading\n\n"
               '   "They did eat of the fruit of the land."\n\n  Joshua 5:12\n\n'
               "   Israel's weary wanderings were all over.")
    title, body = reformation.title_and_body(segment)
    check("a navigation link ends the heading and is not part of it",
          title, "Morning, January 1")
    check("the text after a navigation link is the body",
          body.split("\n\n")[0].strip(), '"They did eat of the fruit of the land."')
    note = ("[Here's an idea submitted by a reader: set your browser start page "
            "to [1]http://www.ccel.org/ccel/spurgeon/morneve.today.html.]")
    check("a bracketed note pointing at the website is dropped",
          reformation.clean(note), "")
    check("an author's own bracketed aside is kept",
          reformation.clean("[The Editor adds a word here.]"),
          "[The Editor adds a word here.]")


# --- The Anglican Catechism from Schaff -------------------------------------

def test_anglican_catechism():
    """The Catechist's bidding to say the Creed is a question, an answer runs
    on over several paragraphs, Schaff's footnote markers go, and a
    correction must match exactly once or the run stops."""
    paras = [
        "[The Catechism of the Church of England is found in all editions",
        "of the Prayer Book.]",
        "A Catechism;", "THAT IS TO SAY,",
        "Ques. Who gave you this name?",
        "Ans. My Godfathers and Godmothers [809] in my Baptism.",
        "Catechist. Rehearse the Articles of thy Belief.",
        "Answer. I believe in God the Father Almighty.",
        "I believe in the Holy Ghost.",
        "\u00b6 The Curate of every parish shall diligently instruct.",
    ]
    units = catechisms.parse_anglican(paras)
    check("heading, two questions and the rubrics",
          [u["title"] for u in units],
          ["A Catechism", "Question 1", "Question 2",
           "The rubrics after the Catechism"])
    check("footnote marker removed",
          units[1]["content"],
          "Ques. Who gave you this name?\n\n"
          "Ans. My Godfathers and Godmothers in my Baptism.")
    check("a Catechist's bidding is a question with a long answer",
          units[2]["content"].count("\n\n"), 2)
    check("a correction that matches once is applied",
          catechisms.correct("anglican", "Ques. Dost them not think so?"),
          "Ques. Dost thou not think so?")
    try:
        catechisms.correct("anglican", "Dost thou not think so?")
        check("a correction that no longer matches stops the run", False, True)
    except SystemExit:
        check("a correction that no longer matches stops the run", True, True)


def test_baltimore_three():
    """Baltimore No. 3: the No. 2 numbers in braces go, a question without
    its full stop is still a question, the numbered points of an answer are
    paragraphs, and a brace that is not a cross-reference stops the run. The
    parsed file holds every question once, 1 to 1400, in order."""
    text = ("CATECHISM\n\nTHE LORD'S PRAYER.\n\n"
            "LESSON FIRST.\nON THE END OF MAN.\n\n"
            "Q. 1. Who made the world?\nA. God made the world.\n\n"
            "Q. 2 {1} Who is God?\nA. God is the Creator.\n\n"
            "Q. 3. What are the effects?\nA. The effects are: (1) one; (2) two.\n")
    units = catechisms.parse_baltimore3(text)
    check("one unit per question, under its lesson",
          [u["title"] for u in units],
          ["Lesson First: On the End of Man \u2014 Q. 1",
           "Lesson First: On the End of Man \u2014 Q. 2",
           "Lesson First: On the End of Man \u2014 Q. 3"])
    check("cross-reference removed, missing full stop read",
          units[1]["content"], "Q. Who is God?\n\nA. God is the Creator.")
    try:
        catechisms.parse_baltimore3(text.replace("{1}", "{see 1}"))
        check("an unknown brace stops the run", False, True)
    except SystemExit:
        check("an unknown brace stops the run", True, True)

    records = json.loads(catechisms.UNITS.read_text(encoding="utf-8"))
    three = next(r for r in records if r["title"] == "Baltimore Catechism No. 3")
    check("1,400 questions in order",
          [u["number"] for u in three["units"]], list(range(1, 1401)))
    check("every unit is a question and an answer with no braces left",
          [u["number"] for u in three["units"]
           if not u["content"].startswith("Q. ")
           or "\n\nA. " not in u["content"]
           or "{" in u["content"] or "}" in u["content"]], [])


# The highest unit id the packs carried before the nine works of 2026-12-14
# were loaded (corpus v19).
V19_MARK = 185868


def not_appended(records):
    """Titles of works that were not simply added after corpus v19: ones that
    supersede a source, appear in the ledger more than once, or sit on ids
    readers already held. A work not loaded yet is fine."""
    ledger = json.loads(load_ccel.LEDGER.read_text(encoding="utf-8"))
    wrong = []
    for record in records:
        entries = [entry for entry in ledger["sources"].values()
                   if entry["title"] == record["title"]]
        if (record.get("supersedes") or len(entries) > 1
                or any(entry["min"] <= V19_MARK for entry in entries)):
            wrong.append(record["title"])
    return wrong


def test_schaff_confessions():
    """The five confessions from Schaff III: each has its articles, nothing
    left from the scan's markup, and none replaces a source published
    before them, so loading them only appends."""
    import ingest_schaff_more as more
    records = json.loads(more.UNITS.read_text(encoding="utf-8"))
    counts = {r["title"]: len(r["units"]) for r in records}
    check("five confessions and their units", counts, {
        "The Irish Articles of Religion": 106,
        "The Methodist Articles of Religion": 25,
        "The New Hampshire Baptist Confession": 18,
        "The Declaration of the Congregational Union of England and Wales": 41,
        "The Oberlin Declaration of the National Congregational Council": 1})
    check("no confession replaces a published source", not_appended(records), [])
    check("no scan markup left",
          [u["title"] for r in records for u in r["units"]
           if re.search(r"[\[\]{}\u00a3]|l'[A-Z]", u["content"])], [])


def test_eebo_formularies():
    """The nine formularies keyed by the Text Creation Partnership: each is
    taken whole, glyphs only are modernised, the unreadable places stay
    marked, a file without its CC0 waiver is refused, and none replaces a
    published source, so loading them only appends."""
    import ingest_eebo as eebo
    records = json.loads(eebo.UNITS.read_text(encoding="utf-8"))
    check("nine works", sorted(r["title"] for r in records), sorted(
        w["title"] for w in eebo.WORKS))
    check("no work replaces a published source", not_appended(records), [])
    check("no long s, tags or empty units",
          [u["title"] for r in records for u in r["units"]
           if "\u017f" in u["content"] or "<" in u["content"]
           or not u["content"].strip()], [])
    check("unit numbers run from one",
          [r["title"] for r in records
           if [u["number"] for u in r["units"]] != list(range(1, len(r["units"]) + 1))],
          [])
    check("unreadable places kept",
          {r["title"]: sum(len(eebo.GAP_MARKERS.findall(u["content"])) for u in r["units"])
           for r in records},
          {w["title"]: w["gaps"] for w in eebo.WORKS})
    check("TCP gap extents and reasons", eebo.inline(eebo.ET.fromstring(
        '<p>Mol<gap reason="illegible" extent="1 letter"/>ch; '
        'co<gap reason="illegible" extent="2 letters"/>s; '
        '<gap reason="illegible" extent="3+ letters"/>e; '
        '<gap reason="illegible" extent="1 word"/>; '
        '<gap reason="illegible" extent="1 span"/>; '
        '<gap reason="duplicate" extent="1 page"/>'
        '<gap reason="foreign"/></p>')),
        "Mol·ch; co··s; […]e; […]; […]; 〈in non-Latin alphabet〉")
    check("every work carries its credit",
          [r["title"] for r in records
           if "Text Creation Partnership" not in r["rights"] or "CC0" not in r["rights"]],
          [])
    check("glyphs", eebo.glyphs("\u017fhall \u01b2nto \u028bs"), "shall Unto us")
    check("headings in capitals are set in title case",
          eebo.hooker_case("THE ORDER FOR THE BURIAL OF THE DEAD"),
          "The Order For The Burial Of The Dead")
    calvin = next(r for r in records if r["title"] == "The Genevan Catechism")
    check("Calvin's catechism by its Sundays",
          (calvin["units"][0]["title"], calvin["units"][-2]["title"]),
          ("Sunday 1", "Sunday 55"))
    unwaived = (b'<TEI xmlns="http://www.tei-c.org/ns/1.0"><teiHeader>'
                b'<fileDesc><publicationStmt><availability><p>All rights '
                b'reserved.</p></availability></publicationStmt></fileDesc>'
                b'</teiHeader><text><body><p>x</p></body></text></TEI>')
    try:
        eebo.parse_work(eebo.WORKS[0], unwaived)
        refused = False
    except SystemExit:
        refused = True
    check("a file without the CC0 waiver is refused", refused, True)


def test_loading_keeps_readers_ids():
    """Readers' highlights and notes are stored against content-unit ids, so
    loading new works must only append: new units go above every id the
    published packs have carried, even when the database's own top id has
    fallen below that, and a source readers may hold is never replaced
    without saying so. The catechisms added by ingest_catechisms.py replace
    nothing published."""
    conn = sqlite3.connect(":memory:")
    conn.executescript("""
        CREATE TABLE sources (id INTEGER PRIMARY KEY, title TEXT);
        CREATE TABLE content_units (id INTEGER PRIMARY KEY, source_id INTEGER);
        INSERT INTO sources VALUES (1, 'The Heidelberg Catechism'),
                                   (2, 'A Draft Not Yet Published');
        INSERT INTO content_units VALUES (10, 1), (11, 1), (40, 2);
    """)
    # Everything up to 50 has been published; unit 50 was later pruned.
    assert load_ccel.first_free_id(conn, 50) == 51
    assert load_ccel.first_free_id(conn, 0) == 41

    def replacing(title, supersedes=()):
        record = {"title": title, "supersedes": list(supersedes)}
        return load_ccel.published_replacements(conn, [record], 30)

    assert replacing("The Heidelberg Catechism") == [(1, "The Heidelberg Catechism")]
    assert replacing("New Title", ["The Heidelberg Catechism"]) == [
        (1, "The Heidelberg Catechism")]
    assert replacing("A Draft Not Yet Published") == []
    assert replacing("Baltimore Catechism No. 2") == []

    ledger = json.loads(load_ccel.LEDGER.read_text(encoding="utf-8"))
    assert load_ccel.published_mark() == ledger["maxUnitId"]
    records = json.loads(catechisms.UNITS.read_text(encoding="utf-8"))
    assert not_appended(records) == []


# --- Wesley's Explanatory Notes upon the New Testament ----------------------

def test_wesley_notes():
    """The New Testament half of CCEL's whole-Bible export stops at the Old
    Testament's title page, not its preface; a book's running head is not
    the last paragraph of its outline; long chapters split into parts of
    even length with no stub tail; and loading the work only appends."""
    print("\nwesley_notes")

    check("Roman chapter numerals", [wesley_notes.roman(n) for n in
                                     ("I", "IV", "IX", "XIV", "XXVIII")],
          [1, 4, 9, 14, 28])

    raw = ("PREFACE\n\n   1. For many years.\n\n"
           "NOTES ON THE REVELATION OF JOHN\n\n   Intro.\n\n  I\n\n"
           "   21. The grace - The free love.\n"
           "     " + "_" * 66 + "\n\n"
           "                              JOHN WESLEYS NOTES\n\n"
           "                              ON THE WHOLE BIBLE\n\n"
           "                              THE OLD TESTAMENT\n\n"
           "by John Wesley\n\nPREFACE\n\n   1. Old Testament.\n")
    nt = wesley_notes.new_testament(raw)
    check("the Old Testament's title page is not the tail of Revelation 22",
          wesley_notes.clean(nt).endswith("The grace - The free love."), True)

    intro = ("   The Gospel according to St. Matthew contains,\n\n"
             "   I. The birth of Christ\n"
             "     " + "_" * 66 + "\n\n  ST. MATTHEW\n"
             "     " + "_" * 66 + "\n\n")
    check("the running head before chapter I is dropped",
          wesley_notes.clean(wesley_notes.drop_running_head(intro)),
          "The Gospel according to St. Matthew contains,\n\n"
          "I. The birth of Christ")

    check("the chronology table's dot leaders go, its words stay",
          wesley_notes.clean("   510-589 The first woe, \\...............\n"),
          "510-589 The first woe,")

    # "Luke 1 (3 of 3)" was once a 56-character tail.
    paragraphs = ["x" * 2700] * 4 + ["y" * 40]
    parts = wesley_notes.split_oversized("Luke 1", "\n\n".join(paragraphs))
    check("a long chapter splits into parts of even length",
          [title for title, _ in parts], ["Luke 1 (1 of 2)", "Luke 1 (2 of 2)"])
    check("no part is over the maximum",
          max(len(part) for _, part in parts) <= wesley_notes.MAX_UNIT_CHARS,
          True)
    long_paragraph = ["z" * 3000, "z" * 6500, "z" * 3000]
    parts = wesley_notes.split_oversized("Revelation 13",
                                         "\n\n".join(long_paragraph))
    check("one long paragraph does not carry a part over the maximum",
          max(len(part) for _, part in parts) <= wesley_notes.MAX_UNIT_CHARS,
          True)

    if not wesley_notes.UNITS.exists():
        return
    records = json.loads(wesley_notes.UNITS.read_text(encoding="utf-8"))
    titles = [unit["title"] for unit in records[0]["units"]]
    check("every New Testament chapter is present",
          sum(1 for t in titles if re.fullmatch(r".+ \d+( \(1 of \d+\))?", t)),
          wesley_notes.CHAPTERS)
    check("the work replaces nothing readers hold", not_appended(records), [])

    content = "\n\n".join(unit["content"] for unit in records[0]["units"])
    check("the restored passages are in the built text",
          [phrase in content for phrase in (
              "with a great concourse of people",
              "no neuters in this war",
              "Jerusalem, concerning the liberty",
              "Both God and Christ; that he who loveth God",
              "Thou canst not bear evil men:")],
          [True] * 5)

    witness = wesley_notes.trigrams(
        "there are no neuters in this war every one must be either with "
        "christ or against him")
    check("an erratum that matches once and is in a printed edition applies",
          wesley_notes.apply_errata(
              "x For there are no him; y" + " Preaching and healing, 23-25 "
              "council at Jerusalem: liberty of Both God and his opinions "
              "3. Thou canst not 4. Thou hast tried those who say they are "
              "bear evil men: apostles and",
              [wesley_notes.trigrams(" ".join(r for *_, r in
                                              wesley_notes.ERRATA)), witness]
          ).count("neuters"), 1)
    try:
        wesley_notes.apply_errata("nothing to correct here", [witness])
        refused = False
    except SystemExit:
        refused = True
    check("an erratum that no longer matches the source is refused",
          refused, True)


# --- the Project Gutenberg library -------------------------------------------

LIBRARY_SAMPLE = """\ufeffThe Project Gutenberg eBook of A Sample

This eBook is for the use of anyone anywhere in the United States.

*** START OF THE PROJECT GUTENBERG EBOOK A SAMPLE ***

Produced by A. Volunteer and the Online Distributed Proofreading Team
at https://www.pgdp.net


A SAMPLE

LONDON
1890




CONTENTS

CHAPTER I. The First                1
CHAPTER II. The Second              9




CHAPTER I

THE FIRST

{first}

[Illustration: A plate.]

\u2666 It closes[1] with a marked word that the printer set wrongly, and which
the volunteer put right.

    \u2666 \u201cwrnogly\u201d replaced with \u201cwrongly\u201d

[1] The author's own note.




CHAPTER II

THE SECOND

{second}


*** END OF THE PROJECT GUTENBERG EBOOK A SAMPLE ***

Updated editions will replace the previous one.
"""


def test_wikisource_commentaries():
    """Clarke, and Keil and Delitzsch: what the machine-made text needs undone."""
    import ingest_clarke
    import ingest_keil_delitzsch as keil
    import wikisource_commentary as wiki

    # Letters typed again backwards after a Hebrew word, and words that only
    # look like it.
    heb = "\u05ea\u05e7\u05e8\u05d0"
    check("a mirrored copy goes", [wiki.unmirror(t) for t in (
        f"or to regard {heb} drager ot , the reading",
        f"seed yielding herb ({heb}( breh ), and",
        f"the example of {heb} for {heb}",
        f"root {heb} to hollow",
        f"The word {heb}, stock")], [
        f"or to regard {heb}, the reading",
        f"seed yielding herb ({heb}), and",
        f"the example of {heb} for {heb}",
        f"root {heb} to hollow",
        f"The word {heb}, stock"])

    verses = {"zec": {2: 13}, "gen": {4: 26}}
    check("a verse beyond the King James's count", [
        wiki.mend_references(t, verses) for t in ("Zec 2:1-13 :14", "Gen 4:1-5 :14")],
        ["Zec 2:14", "Gen 4:1-5 :14"])
    check("names the apps can link", wiki.written("1Co 2:3; Sol 1:2; Act 5; Phi 1:1"),
          "1 Cor 2:3; Song 1:2; Act 5; Phil 1:1")
    known = {a for b in json.loads((ROOT / "shared" / "golden" / "references" /
                                    "references.json").read_text())["books"] for a in b["aliases"]}
    check("every one of them", [n for n in wiki.WRITTEN.values()
                                if n.lstrip("123 ").lower() not in known], [])
    check("wiki markup", wiki.tidy(wiki.unwiki(
        "''So'' [[Bible (King James)/Genesis|Gen 1:1]]The <!-- a note\n-->{{sc|Lord}}<br>said\n"
        "{|\n|-\n! A !! B\n|-\n| style=\"x\"|1 || 2\n|}\nthen.")),
        "So Gen 1:1 The Lord\n\nsaid\n\nA | B\n\n1 | 2\n\nthen.")
    try:
        wiki.unwiki("{{brand new|x}}")
        check("a template nobody has looked at", "read", "refused")
    except SystemExit as stop:
        check("a template nobody has looked at", str(stop)[:8], "REFUSED:")

    long = "\n\n".join(["A sentence of words. " * 100] * 9)
    units = wiki.cut([("Gen 1", "One."), ("Gen 1", "Two."), ("Gen 2", long)])
    check("neighbours of one title are one unit, and long ones are cut",
          [u["title"] for u in units],
          ["Gen 1", "Gen 2 (1 of 3)", "Gen 2 (2 of 3)", "Gen 2 (3 of 3)"])
    check("no unit is over the limit", max(len(u["content"]) for u in units) <= 9000, True)

    words = "in the beginning god created the heaven and the earth " * 6
    scan = set(wiki.triples(words))
    unit = {"title": "Gen 1:1", "content": words}
    check("a section the scan has", wiki.corroborate([unit], scan, 0.3, "x")[0][0], 1.0)
    try:
        wiki.corroborate([unit], set(), 0.3, "x")
        check("a section the scan lacks", "taken", "refused")
    except SystemExit as stop:
        check("a section the scan lacks", str(stop)[:8], "REFUSED:")

    # Keil and Delitzsch: the headings give the passages.
    text = keil.corrected("Genesis", """=Chap. 4=
==Verses 1-8==
Cain. ####

==verses
9-10== Gen 4:9 The curse.

Gen 4:17 The line of Cain.

Vers. 20-22. The sons of Lamech.
=Chap. 5=
==The Generations of Adam - Genesis 5==
Text.
==Verse 1==
===From Adam to Noah===
More.""")
    found = keil.reach("Genesis", keil.sections("Genesis", text), {4: 26, 5: 32})
    check("sections and their passages", [(t, p) for t, p, _ in found], [
        ("Genesis 4:1-8", (4, 1, 8)), ("Genesis 4:9-17", (4, 9, 17)),
        ("Genesis 4:20-22", (4, 20, 22)), ("Genesis 5: The Generations of Adam", None),
        ("Genesis 5:1: From Adam to Noah", (5, 1, 1))])
    check("a lost word is shown as lost", found[0][2], "Cain. [\u2026]")
    check("a heading that names its own passage",
          [keil.without_passage(n) for n in (
              "Usury - Nehemiah 5", "Ishmael. Chap. xxv. 12-18",
              "Psalm 18 according to the Text of 2 Samuel 22")],
          [("Usury", "5"), ("Ishmael", None),
           ("Psalm 18 according to the Text of 2 Samuel 22", None)])
    try:
        keil.corrected("Genesis", "=Chap. 1=\nNothing to mend.")
        check("a correction whose words are gone", "built", "refused")
    except SystemExit as stop:
        check("a correction whose words are gone", str(stop)[:8], "REFUSED:")
    check("a reference said twice", [keil.DOUBLED.sub("", t) for t in (
        "Pro 12:20 20 Deceit is", "Psa 2:5-6 Psa 2:5 is", "Gen 10:7 Descendants", "Psa 3:1\n\nThe")],
        ["20 Deceit is", "Psa 2:5 is", "Gen 10:7 Descendants", "The"])
    check("halves of tags", wiki.tidy(keil.clean("on 2 Sam 6, <, non tam; lies. nowiki/>Job", {})),
          "on 2 Sam 6, non tam; lies. Job")
    notes = []
    body = keil.numbered_notes("A book.[1] More.[2] [1] See Herzog. [2] See Gesenius.", notes)
    check("notes typed at the end", keil.with_notes(body, notes),
          "A book. More.\n\nNotes\n\nA book \u2014 See Herzog.\n\nA book. More \u2014 See Gesenius.")

    # Clarke: a verse to a comment, and the comments in order.
    page = """=Preface to the Book of Haggai=
<br> Of the prophet.
=Chapter 1=
==Introduction==
<br> Short.
==Verse 2==
<br> Two - <ref>[[Bible (King James)/Haggai|Hag 1:1]]</ref>, and See Clarke's note on <ref>[[x|Gen 1:3]]</ref>.
==Verse 1==
<br> One.
<br> Still one.
=Chapter 2=
==Verses 3-4==
<br> Last."""
    plain = ingest_clarke.plain(page, verses)
    check("Clarke's units", ingest_clarke.sections("Haggai", plain, {1: 15, 2: 23}), [
        ("Haggai: Introduction", "Of the prophet."),
        ("Haggai 1:1-2", "Short.\n\nVerse 1. One.\n\nStill one.\n\n"
                         "Verse 2. Two - Hag 1:1, and See the note on Gen 1:3."),
        ("Haggai 2:3-4", "Verses 3-4. Last.")])
    check("the e-text's own words go", ingest_clarke.plain(
        "See <ref>[[x|Gen 1:3]]</ref> (note); see Clarke on [[x|Gen 1:4]] (note). More in "
        "Clarke's note on [[x|Lev 6:23]] (note). See Dr. S. Clarke's Sermons.", verses),
        "See Gen 1:3; see on Gen 1:4. More in the note on Lev 6:23. See Dr. S. Clarke's Sermons.")
    # Wikisource's page for Joshua is Judges over again.
    judges = "[[x|Jdg 1:1]] [[x|Jdg 2:3]] [[x|Jos 1:1]]"
    check("the book a page is on", [ingest_clarke.own_book(judges, b) for b in ("Jos", "Jdg")],
          [False, True])
    for wrong, name in ((page.replace("=Chapter 2=", "=Chapter 3="), "a chapter missing"),
                        (page.replace("Verses 3-4", "Verse 24"), "a verse beyond the chapter")):
        try:
            ingest_clarke.sections("Haggai", ingest_clarke.plain(wrong, verses), {1: 15, 2: 23})
            check(name, "taken", "refused")
        except SystemExit as stop:
            check(name, str(stop)[:8], "REFUSED:")

    # Both name works the packs and the verse index file by title.
    titles = [f"{keil.SERIES}: {w[0]}" for w in keil.WORKS] + \
             [f"{ingest_clarke.SERIES}: {v[0]}" for v in ingest_clarke.VOLUMES]
    counts = json.loads(wiki.COUNTS.read_text(encoding="utf-8"))
    check("the counts are of these works", sorted(t for c in counts.values() for t in c),
          sorted(titles))
    check("no book left out but Joshua",
          [b for b, _ in wiki.BOOKS if b not in
           {b for _, first, last, _ in ingest_clarke.VOLUMES
            for b in ingest_clarke.books_of(first, last)}], ["Joshua"])
    check("the whole Old Testament",
          sorted(b for *_, books in keil.WORKS for b, _ in books if b),
          sorted(b for b, _ in wiki.BOOKS[:39]))


def test_gutenberg_library_parser():
    """A volunteer's mark at the start of a line once took the paragraph with
    it, and a note belongs at the end of the unit that calls it."""
    print("Project Gutenberg library: one book")
    words = "The first chapter says a plain thing at some length. " * 40
    sample = LIBRARY_SAMPLE.replace("{first}", words).replace("{second}", words.replace("first", "second"))
    work = {"group": "sample", "id": 1, "title": "A Sample", "author": "A. Writer", "date": "1890",
            "tradition": "Anglican", "kind": "Treatise", "published": 1890}
    kept = library.source_text
    library.source_text = lambda number: sample
    try:
        record = library.parse_work(work)
    finally:
        library.source_text = kept
    text = "\n".join(u["content"] for u in record["units"])
    check("a unit to a chapter", len(record["units"]), 2)
    check("chapters keep their names", ["First" in record["units"][0]["title"],
                                        "Second" in record["units"][1]["title"]], [True, True])
    check("the text after a volunteer's mark is kept", "It closes" in text and "\u2666" not in text, True)
    check("the volunteer's correction is not", "replaced with" in text, False)
    check("a note ends the unit that calls it",
          record["units"][0]["content"].rstrip().endswith("The author's own note."), True)
    check("plates, contents and credits are gone",
          [w for w in ("Illustration", "CONTENTS", "Produced by", "pgdp", "LONDON") if w in text], [])
    check("Gutenberg's header and footer are gone", library.BOILERPLATE.search(text), None)


LEFTOVER = re.compile(r"\[blank page\]|\[tr\. ?note|^stereotyped by|^transcriber.s changes|"
                      r"^footnote \d+ amended|crown 8vo\. price", re.I | re.M)


def test_gutenberg_library_leftovers():
    """What a book's printer or transcriber set round it is not the work.

    Found in the first load (2026-12-21), before it was published: a title-page
    line that became the start of 195 headings, a bookseller's proposal and an
    index of first lines that had become units, and transcribers' asides. Each
    sample is the shape of the book's own page, read with that work's settings.
    """
    print("Project Gutenberg library: leftovers")
    words = "A sentence of the author's own stands here at some length. " * 40

    def parsed(number, body):
        work = next(w for w in library.WORKS if number in library.ids_of(w))
        kept = library.source_text
        library.source_text = lambda _: (
            "*** START OF THE PROJECT GUTENBERG EBOOK A SAMPLE ***\n\n\n" + body +
            "\n\n\n\n*** END OF THE PROJECT GUTENBERG EBOOK A SAMPLE ***\n")
        try:
            return library.parse_work(work)["units"]
        finally:
            library.source_text = kept

    # The series and publisher's pages come first, so the title page's last lines
    # are past the few divisions that are taken for one without being told.
    units = parsed(30410, f"""CLARK'S FOREIGN THEOLOGICAL LIBRARY




SECOND SERIES.
VOL. I.




Hengstenberg's Christology of the Old Testament.
VOL. I.




EDINBURGH:
T. & T. CLARK, 38, GEORGE STREET.




MURRAY AND GIBB, EDINBURGH,
PRINTERS TO HER MAJESTY'S STATIONERY OFFICE.




CHRISTOLOGY



BY
E. W. HENGSTENBERG,
DR. AND PROF. OF THEOL. IN BERLIN.



SECOND EDITION, GREATLY IMPROVED.



Translated from the German,
BY THE
REV. THEODORE MEYER.

MDCCCLXVIII.

[Pg 4]
[Blank page]



LIST OF CONTENTS.

Translator's Preface,                    7



TRANSLATOR'S PREFACE.


{words}

[Pg 8]
[Blank page]



THE PROPHET HOSEA.


{words}
""")
    check("Hengstenberg I: no title-page line in a heading",
          [u["title"] for u in units if re.search("edition|hengstenberg", u["title"], re.I)], [])
    check("Hengstenberg I: the headings themselves are kept",
          [any(name in u["title"] for u in units) for name in ("Preface", "Hosea")], [True, True])
    check("Hengstenberg I: no mark for a blank page",
          [u["title"] for u in units if "Blank page" in u["content"]], [])

    units = parsed(64185, f"""1815




Quest. CXXXIV. What is the sixth Commandment?


{words}

END OF THE THIRD VOLUME.




DR. SCOTT\u2019S

ANSWER TO THE BISHOP OF LINCOLN.


PROPOSALS

BY W. W. WOODWARD, PHILADELPHIA,

_FOR PUBLISHING BY SUBSCRIPTION_,

{words.replace("author", "bookseller")}
""")
    text = "\n".join(u["title"] + u["content"] for u in units)
    check("Ridgley III: the last question is kept, the proposal after it is not",
          ["author's own" in text, bool(re.search("Woodward|bookseller", text, re.I))], [True, False])

    units = parsed(31157, f"""MCMIV




PREFACE


{words}




Stichera


All hail, life-bearing Cross,
The trophy of the good,
{words}




INDEX OF FIRST LINES




All hail, Life-bearing Cross,                                        29
All human things decay,                                              17
At early dawn with pious thought,                                    45
Before Thy Cross we take our place,                                  26
Blessed art Thou, O Christ our God,                                  36
Come let us sing with joyful mirth,                                  69




BY THE SAME AUTHOR

_Recently Published. Crown 8vo. Price 1s. 6d. net._




Hymns of the Holy Eastern Church.

{words.replace("author", "bookseller")}
""")
    text = "\n".join(u["title"] + u["content"] for u in units)
    check("Brownlie: the hymn is kept, the index and the advertisement are not",
          ["trophy of the good" in text, bool(re.search("All human things|bookseller|Recently", text))],
          [True, False])


def test_gutenberg_library_units():
    """Every work's size against tools/data/gutenberg_library_counts.json. Two
    units files are too large for git; they are checked where they have been
    built, and the declarations are checked everywhere."""
    print("Project Gutenberg library: units")
    counts = json.loads((library.DATA / "gutenberg_library_counts.json").read_text(encoding="utf-8"))
    check("every declared work has a count, and no other",
          sorted((w["group"], w["title"]) for w in library.WORKS),
          sorted((g, t) for g, titles in counts.items() for t in titles))
    taken = {n for w in library.WORKS for n in library.ids_of(w)}
    check("every tradition is one the loader knows",
          sorted({w["tradition"] for w in library.WORKS} - {f["name"] for f in json.loads(
              (library.DATA / "traditions.json").read_text(encoding="utf-8"))["families"]}), [])
    check("nothing is both taken and left out", sorted(taken & set(library.LEFT_OUT)), [])
    printed = re.compile(r"START OF TH(?:E|IS) PROJECT|Project Gutenberg|Produced by [A-Z]\w+ .*(?:Team|Proofread)|"
                         r"Transcriber.s Note|\[Illustration", re.I)
    for group, titles in counts.items():
        path = library.DATA / f"{group}_units.json"
        if not path.exists():
            print(f"  --    {path.name} is not built here: `parse --group {group}`")
            continue
        works = json.loads(path.read_text(encoding="utf-8"))
        units = [(w["title"], u) for w in works for u in w["units"]]
        check(f"{group}: the works", [w["title"] for w in works], list(titles))
        check(f"{group}: units and characters within 5%",
              [w["title"] for w in works for got, want in
               [((len(w["units"]), sum(len(u["content"]) for u in w["units"])), titles[w["title"]])]
               if any(abs(a - b) > max(b * 0.05, 2) for a, b in zip(got, want))], [])
        check(f"{group}: no unit too long", [t for t, u in units if len(u["content"]) > library.MAX], [])
        check(f"{group}: no unit empty or untitled",
              [t for t, u in units if not re.search(r"\w", u["content"]) or not u["title"].strip()], [])
        check(f"{group}: nothing of Gutenberg's",
              [(t, u["title"]) for t, u in units if printed.search(u["content"]) or printed.search(u["title"])], [])
        check(f"{group}: no transcriber's aside, printer's line or edition line",
              [(t, u["title"]) for t, u in units if LEFTOVER.search(u["content"])
               or re.search(r"^Second Edition|for publishing by subscription", u["title"], re.I)], [])
        check(f"{group}: numbered in order",
              [w["title"] for w in works if [u["number"] for u in w["units"]] != list(range(1, len(w["units"]) + 1))], [])
        check(f"{group}: every work says why it is free",
              [w["title"] for w in works if not w["rights"].startswith("Public domain in the US: ")], [])


def test_daily_quotes():
    """The quote widget's lines are whole sentences of the corpus's own text:
    the sentence holding the words looked for, found whatever the case, the
    quotation marks or the line breaks; a sentence too long for the widget
    is cut to its last clause, if that ends it; and words the text doesn't
    hold find nothing rather than something near."""
    print("daily quotes")
    around = build_daily_quotes.sentence_around
    confessions = ("Great art Thou, O Lord. Thou awakest us to delight in Thy praise;\n"
                   "for Thou madest us for Thyself, and our heart is restless, until it\n"
                   "repose in Thee. Grant me, Lord, to know.")
    check("sentence around the words", around(confessions, "Restless, until it repose in thee"),
          "Thou awakest us to delight in Thy praise; for Thou madest us for Thyself, "
          "and our heart is restless, until it repose in Thee.")
    check("curly and straight quotes match", around("Man\u2019s chief end is to glorify God, and to "
                                                     "enjoy him for ever.", "man's chief end"),
          "Man\u2019s chief end is to glorify God, and to enjoy him for ever.")
    long = ("Of the sufficiency of the holy Scriptures for salvation, and of much else besides that "
            "the reader must weigh with care and at length; Holy Scripture containeth all things "
            "necessary to salvation: so that whatsoever is not read therein, nor may be proved "
            "thereby, is not to be required of any man, that it should be believed as an article "
            "of the Faith, or be thought requisite or necessary to salvation.")
    check("a clause ending in a colon is passed over, not given a full stop",
          around(long, "containeth all things necessary"), None)
    ending = ("Of the sufficiency of the holy Scriptures for salvation, and of much else besides that "
              "the reader must weigh with care and at length, as the fathers did before us in their "
              "day; Holy Scripture containeth all things necessary to salvation.")
    check("a long sentence is cut to a clause that ends it", around(ending, "containeth all things"),
          "Holy Scripture containeth all things necessary to salvation.")
    check("words not there find nothing", around(confessions, "late have I loved thee"), None)
    check("too short to stand alone", around("Amen. So be it. Amen.", "So be it"), None)
    check("a heading's fragment is no sentence",
          around("the knowledge of God and of ourselves. Our wisdom has two parts.",
                 "the knowledge of God and of ourselves"), None)


def test_catechism_explanations():
    """Stump goes in by chapter and Sverdrup by question. Title page, contents
    and transcriber's notes stay out, a missing question or an unproved date
    stops the run, and a question is filed under what it is about."""
    import ingest_catechism_explanations as explanations
    sverdrup = (
        "  LUTHER'S\n  SMALL CATECHISM\n\n\nPREFACE.\n\n\nIn 1897.\n\n\n"
        "LUTHER'S SMALL CATECHISM.\n\n\nPART ONE.\n\nTHE TEN COMMANDMENTS.\n\n\n"
        "THE FIRST COMMANDMENT.\n\n=Thou shalt have no other gods before me.=\n\n"
        "     _That is_,\n\nWe should fear God.\n\n\n"
        "INTRODUCTION.\n\n\n     _1. What is God's will\n     concerning man?_\n\n"
        "God willeth that\nall men should be saved.\n\n"
        "     =John 1:1. In the\n     beginning.=\n\n\n"
        "PART ONE.\n\nTHE TEN COMMANDMENTS, OR THE LAW.\n\n\n"
        "THE FIRST COMMANDMENT.\n\n=Thou shalt have no other gods before me.=\n\n"
        "     _2. Can any man be saved_?\n\nNo.\n\n"
        "       *       *       *       *       *\n\n"
        "     _3. What does the Law require?_\n\nPerfect purity.\n\n\n"
        "Transcriber's Note\n\n    * Errors repaired.\n")
    units = explanations.sverdrup_units(sverdrup, questions=3)
    check("Sverdrup: preface, catechism, commandment and questions",
          [(u["number"], u["title"]) for u in units],
          [(None, "Preface"),
           (None, "The Small Catechism \u2014 The First Commandment"),
           (1, "Introduction \u2014 Question 1"),
           (None, "The First Commandment"),
           (2, "The First Commandment \u2014 Question 2"),
           (3, "The Ten Commandments, or the Law \u2014 Question 3")])
    check("question, answer and proof text, without the bold and italic marks",
          units[2]["content"],
          "What is God's will concerning man?\n\nGod willeth that all men "
          "should be saved.\n\nJohn 1:1. In the beginning.")
    check("the transcriber's note is left out",
          units[-1]["content"],
          "What does the Law require?\n\nPerfect purity.")
    try:
        explanations.sverdrup_units(sverdrup.replace("_2. ", "_4. "), questions=3)
        refused = False
    except SystemExit:
        refused = True
    check("a question out of order stops the run", refused, True)

    stump = (
        "AN EXPLANATION OF LUTHER'S SMALL CATECHISM\n\n1910\n\n\n"
        "PREFACE\n\n\nThis book.\n\n\nTHE SMALL CATECHISM\n\n\n"
        "PART II.\n\nTHE CREED.\n\n\n_In the plain form._\n\n"
        "FIRST ARTICLE.--OF CREATION.\n\nI believe in God.\n\n\n"
        "MORNING AND EVENING PRAYER.\n\nPP _In the Morning:_\n\nAmen.\n\n\n"
        "AN EXPLANATION\n\nOF\n\nLUTHER'S SMALL CATECHISM\n\n\nINTRODUCTION.\n\n\n"
        "CHAPTER I.\n\nTHE BIBLE.\n\nTHE BIBLE is the record. [Gal. 1:8]\n\n\n"
        "PART IV.\n\n\n\nCHAPTER II.\n\nTHE HOLY GHOST.\n\nIII. HIS WORKMANSHIP.\n\n\n"
        "The Church.\n\n\nCHAPTER III.\n\n\nII. _What gifts?_\n\nMany.\n")
    units = explanations.stump_units(stump, chapters=3)
    check("Stump: catechism parts, then chapters",
          [(u["number"], u["title"]) for u in units],
          [(None, "Preface"),
           (None, "The Small Catechism \u2014 First Article: Of Creation"),
           (None, "The Small Catechism \u2014 Morning and Evening Prayer"),
           (1, "Chapter I \u2014 The Bible"),
           (2, "Chapter II \u2014 The Holy Ghost: His Workmanship"),
           (3, "Chapter III \u2014 The Holy Ghost: His Workmanship, continued")])
    check("a part's lead-in goes with its first section",
          units[1]["content"], "In the plain form.\n\nI believe in God.")
    check("the pilcrow the transcription types as PP is restored",
          units[2]["content"], "\u00b6 In the Morning:\n\nAmen.")

    work = {"id": 1, "years": [1907], "printed": ["1907"]}
    for label, changed, text in (
            ("a year inside the US term is refused", {"years": [1990]}, "1907"),
            ("a date the book does not print is refused", {}, "no date")):
        try:
            explanations.assert_dates({**work, **changed}, text)
            refused = False
        except SystemExit:
            refused = True
        check(label, refused, True)


# --- The verse sheet's index --------------------------------------------------

def numbered_verses(content):
    """A chapter's verse numbers in order. A line that isn't a number and words
    is named instead, so that an empty verse can't pass for one."""
    found = []
    for line in content.split("\n"):
        verse = re.fullmatch(r"(\d+)\. (?=.*\w).+", line)
        found.append(int(verse[1]) if verse else f"not a verse: {line[:40]!r}")
    return found


def bible_gaps(name):
    """A units file's text, the King James verses that it has no number for, and
    what it has besides them: other verses, and any line that isn't one."""
    document = json.loads((usfm.DATA / name).read_text())[0]
    titles = [u["title"] for u in document["units"]]
    books = json.loads(scripture_index.REFERENCES.read_text())["books"]
    check(f"{name}: every chapter, in order", titles,
          [f"{b['name']} {c}" for b in books for c in range(1, b["chapters"] + 1)])
    with tempfile.TemporaryDirectory() as folder:
        core = Path(folder) / "core.db"
        core.write_bytes(gzip.decompress(scripture_index.CORE_GZ.read_bytes()))
        conn = sqlite3.connect(core)
        counts = scripture_index.verse_counts(conn)
        conn.close()
    order = {b["name"]: i for i, b in enumerate(books, 1)}
    gaps, others = [], []
    for unit in document["units"]:
        book, chapter = unit["title"].rsplit(" ", 1)
        expected = range(1, counts[(order[book], int(chapter))] + 1)
        numbers = numbered_verses(unit["content"])
        gaps += [f"{unit['title']}:{n}" for n in expected if n not in numbers]
        others += [f"{unit['title']}:{n}" for n in numbers if n not in expected]
        counted = [n for n in numbers if isinstance(n, int)]
        if counted != sorted(set(counted)):
            others.append(f"{unit['title']}: out of order")
    return "\n".join(u["content"] for u in document["units"]), gaps, others


def verse_of(name, place):
    """One verse, by its place ("Luke 5:4"), as a units file has it."""
    chapter, verse = place.split(":")
    units = json.loads((usfm.DATA / name).read_text())[0]["units"]
    content = next(u["content"] for u in units if u["title"] == chapter)
    return re.search(rf"(?m)^{verse}\. .*$", content)[0]


def test_berean_bible():
    print("\ningest_usfm, the Berean Standard Bible")
    book = "\n".join((
        r"\c 41", r"\q1 \v 13 Blessed be the LORD.",
        r"\c 42", r"\ms BOOK II", r"\d Psalms 42\u201372".replace(r"\u2013", "\u2013"),
        r"\s1 As the Deer Pants", r"\r (\ref Psalm 43|PSA 43\ref*)",
        r"\d \v 1 A Maskil.\f + \fr 42:1 \ft Or \fqa a song\f*", r"\q1 As the deer pants,",
        r"\s2 The Friends", r"\qa ALEPH", r"\qr declares the LORD.",
        r"\q1 \v 2 one \add in purpose \add*, “ \add and\add*.\f + \ft x\f*Then",
    ))
    chapters = dict(usfm.parse_book(usfm.without_headings(book)))
    check("a heading after a verse isn't its words", chapters[41], "13. Blessed be the LORD.")
    check("the psalm's title and poetry stay",
          chapters[42].split("\n")[0], "1. A Maskil. As the deer pants, declares the LORD.")
    check("spacing", usfm.LOOSE_SPACE_RE.sub("", chapters[42].split("\n")[1]),
          "2. one in purpose, \u201cand. Then")
    check("a space the publisher left out",
          usfm.MISSING_SPACE_RE.sub(" ", "his sons:This, 3:16 the LORD,which"),
          "his sons: This, 3:16 the LORD, which")
    check("both kinds of file name", [usfm.book_code("02-GENeng-web.usfm"), usfm.book_code("1CO.usfm")],
          ["GEN", "1CO"])

    text, gaps, others = bible_gaps("bsb_units.json")
    check("no verse the King James hasn't", others, [])
    # Left out by the translation itself, which has them in its footnotes.
    check("only the verses it leaves out are missing", gaps, [
        "Matthew 17:21", "Matthew 18:11", "Matthew 23:14", "Mark 7:16", "Mark 9:44",
        "Mark 9:46", "Mark 11:26", "Mark 15:28", "Luke 17:36", "Luke 23:17", "John 5:4",
        "Acts 8:37", "Acts 15:34", "Acts 24:7", "Acts 28:29", "Romans 16:24"])
    check("no markup left", re.findall(r"[\\|*]|\bBOOK I|\bALEPH\b", text), [])


# The Geneva's verse numbers against the King James's.
GENEVA_WITHOUT = re.split(r",\s+", """
    Numbers 12:16, Numbers 29:40, 1 Samuel 23:29, 2 Samuel 1:27, Esther 2:23,
    Job 6:30, Job 38:39, Job 38:40, Job 38:41, Job 41:26, Job 41:27, Job 41:28,
    Job 41:29, Job 41:30, Job 41:31, Job 41:32, Job 41:33, Job 41:34,
    Psalms 13:6, Psalms 72:20, Proverbs 8:36, Ecclesiastes 5:20,
    Ecclesiastes 6:11, Ecclesiastes 6:12, Song of Solomon 1:17,
    Song of Solomon 6:13, Isaiah 52:15, Jeremiah 49:39, Ezekiel 20:49,
    Daniel 4:35, Daniel 4:36, Daniel 4:37, Hosea 13:16, Haggai 1:15, Luke 15:32,
    Romans 1:32, 2 Corinthians 13:14, Galatians 1:24, 2 John 1:13
""".strip())
GENEVA_BESIDES = re.split(r",\s+", """
    Numbers 13:34, Numbers 30:17, 1 Samuel 20:43, 1 Samuel 24:23, Job 39:31,
    Job 39:32, Job 39:33, Job 39:34, Job 39:35, Job 39:36, Job 39:37, Job 39:38,
    Job 40:25, Job 40:26, Job 40:27, Job 40:28, Ecclesiastes 4:17,
    Ecclesiastes 7:30, Ecclesiastes 7:31, Song of Solomon 5:17, Ezekiel 1:29,
    Daniel 3:31, Daniel 3:32, Daniel 3:33, Hosea 14:10, Haggai 2:24,
    Revelation 12:18
""".strip())


def test_plain_bibles():
    print("\ningest_usfm, Young, Darby, Webster and Geneva")
    young = lambda text, title="Luke 13": usfm.plain("engylt", title, text)
    check("Young's italics", young("2. darkness [is] on the face, saying [,"),
          "2. darkness is on the face, saying [,")
    check("half a word supplied", young("5. god[dess] of the Zidonians"),
          "5. goddess of the Zidonians")
    check("a verse he doubted keeps its brackets",
          young("23. [he who is confessing the Son hath the Father also.]"),
          "23. [he who is confessing the Son hath the Father also.]")
    check("a stop after a dash", young("9. bear fruit \u2014 ;and if. My rest \u2014 ;' and"),
          "9. bear fruit \u2014; and if. My rest \u2014;' and")
    check("Psalm 119's letters", young("1. [Aleph.] O the happiness\n2. O the", "Psalms 119"),
          "1. O the happiness\n2. O the")
    check("only there", usfm.plain("enggnv", "Psalms 118", "1. Amen. Prayse"), "1. Amen. Prayse")
    check("Darby's asterisk and brackets",
          usfm.plain("engDBY", "Psalms 119", "38. Establish thy *word, who is [devoted] , (thou )"),
          "38. Establish thy word, who is [devoted], (thou)")
    check("a slip the print corrects", young("7. at his pillow, and abner and", "1 Samuel 26"),
          "7. at his pillow, and Abner and")
    try:
        young("7. at his pillow, and Abner and", "1 Samuel 26")
        refused = False
    except SystemExit:
        refused = True
    check("refuses when the file no longer has the slip", refused, True)
    psalm = "\\c 3  \n\\d A Psalm of David. \n\\q1\n\\v 1  Jehovah, how many\n\\q1\n\\v 2 Many"
    check("Darby's psalm title goes into verse 1",
          dict(usfm.parse_book(usfm.PSALM_TITLE_RE.sub(r"\2\3\1 ", psalm)))[3],
          "1. A Psalm of David. Jehovah, how many\n2. Many")

    for name, missing in (("engylt", []), ("engwebster", []),
                          ("engDBY", ["Matthew 23:14", "Acts 8:37", "Acts 15:34"])):
        text, gaps, others = bible_gaps(f"{name}_units.json")
        check(f"{name}: numbered as the King James", (gaps, others), (missing, []))
        check(f"{name}: slips corrected",
              [place for place, wrong, right in usfm.MISPRINTS[name]
               if not re.search(rf"\b{re.escape(right)}\b", verse_of(f"{name}_units.json", place))
               or re.search(rf"\b{re.escape(wrong)}\b", verse_of(f"{name}_units.json", place))], [])
        check(f"{name}: no markup left", re.findall(r"[\\|*]|(?<!\u2014) [,;:?!]|(?i:\baleph\b)", text), [])
    check("an empty verse and a line without a number are seen",
          numbered_verses("1. In the beginning\n2. \n3.\nWritten from Rome"),
          [1, "not a verse: '2. '", "not a verse: '3.'", "not a verse: 'Written from Rome'"])

    text, gaps, others = bible_gaps("enggnv_units.json")
    # It divides some chapters elsewhere: see test_verse_numbers.
    check("the verse numbers the Geneva hasn't", gaps, GENEVA_WITHOUT)
    check("the verse numbers only the Geneva has", others, GENEVA_BESIDES)
    check("the Geneva's space in Psalm 75",
          "committed to Asaph" in verse_of("enggnv_units.json", "Psalms 75:1"), True)
    corrected = usfm.misprints("enggnv")
    # The right words may stand elsewhere in the verse too (Genesis 19:33 has
    # "when she" twice), so finding them isn't enough: the wrong ones, which the
    # file has once, may be left only as part of the right ("whe" in "when").
    def uncorrected(verse, wrong, right):
        return right not in verse or verse.count(wrong) != right.count(wrong)
    check("enggnv: slips corrected",
          [place for place, wrong, right in corrected
           if uncorrected(verse_of("enggnv_units.json", place), wrong, right)], [])
    check("a slip put back is seen, whichever words it hides behind",
          [place for place, wrong, right in corrected
           for verse in [verse_of("enggnv_units.json", place)]
           for at in re.finditer(re.escape(right), verse)
           if not uncorrected(verse[:at.start()] + wrong + verse[at.end():], wrong, right)], [])
    # A few as the prints have them, so that a wrong entry in the list of
    # corrections doesn't vouch for itself.
    for place, phrase in (
            ("Genesis 9:18", "Shem and Ham and Iapheth"),
            ("1 Kings 21:25", "did sell him selfe"),
            ("1 Chronicles 15:19", "were singers"),
            ("Ezra 2:63", "till there rose vp"),
            ("Jeremiah 49:1", "their king possessed Gad"),
            ("Lamentations 2:11", "eyes doe faile with teares"),
            ("Daniel 1:14", "and proued them"),
            ("Hosea 10:1", "an emptie vine"),
            ("Luke 1:13", "thy wife Elisabet"),
            ("Romans 16:23", "Gaius mine hoste"),
            ("Hebrews 11:12", "as the sand of the sea")):
        verse = verse_of("enggnv_units.json", place)
        check(f"the Geneva's {place}", phrase if phrase in verse else verse, phrase)
    kept = [line.split("\t") for line in
            (usfm.DATA / "enggnv_kept.tsv").read_text().splitlines()[1:]]
    check("the Geneva's words read in print and kept are still there",
          [f"{place}: {word}" for place, word, _ in kept
           if not re.search(rf"\b{re.escape(word)}\b", verse_of("enggnv_units.json", place))], [])
    check("and are 319", len(kept), 319)
    check("Romans ends with its last verse",
          verse_of("enggnv_units.json", "Romans 16:27"),
          "27. To God, I say, only wise, be praise through Iesus Christ for euer. Amen.")
    check("and so does Hebrews", verse_of("enggnv_units.json", "Hebrews 13:25"),
          "25. Grace be with you all, Amen.")
    check("no letter keeps the note on where it was written",
          re.findall("[^\n]*[\u2018\u2019][^\n]*", text), [])
    end = "25. Grace be with you all, Amen."
    note = " \u2018Written to the Hebrewes from Italie, and sent by Timotheus.\u2019"
    check("the note goes", usfm.plain("enggnv", "Hebrews 13", end + note), end)
    for what, title, verse in (("one on another chapter", "Hebrews 12", end + note),
                               ("a letter without its note", "Hebrews 13", end)):
        try:
            usfm.plain("enggnv", title, verse)
            refused = False
        except SystemExit:
            refused = True
        check(f"refuses {what}", refused, True)
    check("enggnv: no markup left", re.findall(r"[\\|*]|(?<!\u2014) [,;:?!]|(?i:\baleph\b)", text), [])


def test_bible_layout():
    print("\nbuild_bible_layout")
    import build_bible_layout as layout

    # A paragraph, a verse that carries on, poetry inside a verse, a stanza
    # break, and a footnote and Strong's numbers that aren't words.
    usfm_text = (
        "\\id RUT\n\\c 1\n\\p\n\\v 1 Now it came to \\f + \\ft Heb. was\\f*pass,\n"
        "\\v 2 and he said,\n\\q1 \\w Glory|strong=\"H1\"\\w* to God,\n\\q2 and peace.\n"
        "\\b\n\\q1\n\\v 3 Sing.\n\\p\n\\v 4 So they went.\n")
    verses = layout.source_verses(usfm_text)[1]
    content = "1. Now it came to pass,\n2. And he said, Glory to God, and peace.\n3. Sing.\n4. So they went."
    check("breaks are found and placed", layout.chapter_breaks(verses, content),
          ("1p 2.13q 2.27r 3+q 4p", 0))
    check("and stand in the text", layout.faults(
        {"chapters": {"Ruth 1": [layout.checksum(content), "1p 2.13q 2.27r 3+q 4p"]}}, {"Ruth 1": content}), [])

    check("another spelling of the line's first word is found by the word before",
          layout.place([("q", False, ["thou", "shewest"]), ("q", False, ["Hallelujah", "unto", "him"])],
                       "thou shewest Alleluia unto him")[0], [(0, "q", False), (13, "q", False)])
    check("a break whose words aren't ours is dropped and counted",
          layout.place([("q", False, ["one", "two"]), ("q", False, ["nine", "ten"])], "one three four"),
          ([(0, "q", False)], 1))
    check("a break with a word of ours in the middle of it is dropped and counted",
          layout.chapter_breaks(layout.source_verses(
              "\\c 1\n\\q1\n\\v 1 First line.\n\\q2 That was the second line.\n")[1],
              "1. First line. Indeed that was the second line."), ("1q", 1))
    check("one with more words of ours than theirs where the line opens is dropped and counted",
          layout.place([("q", False, ["one", "two"]), ("q", False, ["nine", "ten"])], "one two and more yet ten"),
          ([(0, "q", False)], 1))
    check("one where a word of ours stands for the line's last is kept",
          layout.place([("q", False, ["he", "goeth"]), ("r", False, ["to", "rest"])], "he went to rest"),
          ([(0, "q", False), (8, "r", False)], 0))
    check("a psalm's title our text hasn't got gives way to its first line",
          layout.place([("m", False, ["A", "Psalm", "of", "David."]), ("q", False, ["The", "LORD", "is"])],
                       "The LORD is"), ([(0, "q", False)], 0))
    # An acrostic psalm: the 1873 file sets the Hebrew letter in the verse and
    # its name between the sections. Neither is in our King James.
    acrostic = layout.source_verses(
        "\\c 119\n\\qc ALEPH.\n\\q1\n\\v 8 (\u05d0) I will keep:\n\\q1 O forsake me not.\n"
        "\\qc BETH.\n\\q1\n\\v 9 (\u05d1) Wherewithal shall\n\\q1 A young man\n")[119]
    check("a section of Psalm 119 stands apart, and its missing heading isn't counted",
          layout.chapter_breaks(acrostic, "8. I will keep: O forsake me not.\n9. Wherewithal shall a young man"),
          ("8q 8.13q 9+q 9.18q", 0))
    check("a section's heading that our text has takes the space",
          layout.chapter_breaks(acrostic, "8. I will keep: O forsake me not. BETH.\n9. Wherewithal shall a young man"),
          ("8q 8.13q 8.31+q 9q 9.18q", 0))
    lettered = layout.source_verses("\\c 119\n\\q1 \\v 8 I will keep.\n\\qa \u05d1\n\\qa BETH\n\\q1 \\v 9 How can\n")[119]
    check("so does a section the Berean's publisher heads with a letter",
          layout.chapter_breaks(lettered, "8. I will keep.\n9. How can"), ("8q 9+q", 0))
    titled = layout.source_verses(
        "\\c 34\n\\d A Psalm of David.\n\\q1\n\\v 1 (\u05d0) I will bless\n\\q1 His praise\n")[34]
    check("an acrostic psalm's first line is poetry when our text lacks its title",
          layout.chapter_breaks(titled, "1. I will bless his praise"), ("1q 1.13q", 0))
    check("offsets count UTF-16 units",
          layout.place([("q", False, ["\U0001D11E", "a"]), ("q", False, ["b"])], "\U0001D11E a b")[0][1][0], 5)

    every_verse = {"Ruth": {1: {n: [("p", False, ["x"])] for n in range(1, 9)}}}
    check("an edition with every verse on a line of its own has no paragraphs",
          layout.paragraphed(every_verse), False)
    check("one that marks some has", layout.paragraphed(
        {"Ruth": {1: {n: [("p" if n == 6 else None, False, ["x"])] for n in range(1, 9)}}}), True)

    check("one that only opens its chapters has none", layout.paragraphed(
        {"Ruth": {c: {n: [("p" if n == 1 else None, False, ["x"])] for n in range(1, 9)} for c in (1, 2)}}), False)
    counted = layout.source_verses("\\c 2\n\\li1\n\\v 1 Of Gad.\n\\lf\n\\v 2 The total.\n")[2]
    check("the line that closes a list starts afresh",
          layout.chapter_breaks(counted, "1. Of Gad.\n2. The total."), ("1q 2m", 0))

    wrong = layout.faults({"chapters": {
        "Ruth 1": [layout.checksum(content), "2.5q 1p 9p x"], "Ruth 2": ["0", "1p"], "Ruth 3": ["0", "1p"]}},
        {"Ruth 1": content, "Ruth 2": "1. Changed."})
    check("the check finds what is wrong", len(wrong), 6)

    check("the files in the app fit the text in it", layout.check(), 0)


def test_scripture_index():
    print("\nbuild_scripture_index")
    books = json.loads(scripture_index.REFERENCES.read_text())["books"]
    # Every chapter 40 verses long, except the few the cases below turn on.
    counts = {(n, c): 40 for n, b in enumerate(books, 1)
              for c in range(1, b["chapters"] + 1)}
    counts.update({(45, 3): 31, (19, 118): 29, (65, 1): 25, (57, 1): 25,
                   (19, 119): 176})
    bible = scripture_index.Bible(counts)

    def cited(text, commas=False):
        return [f"{bible.names[key // 1000 - 1]} {key % 1000}:{first}"
                + (f"-{last}" if last != first else "")
                for _, key, first, last in bible.citations(text, commas)]

    for text, want in (
            ("Rom. iii. 28", ["Romans 3:28"]),
            ("Romans 3:28; 5:1, and 8:33, 34",
             ["Romans 3:28", "Romans 5:1", "Romans 8:33", "Romans 8:34"]),
            ("1 Cor. xi. 24, 25; xv. 3",
             ["1 Corinthians 11:24", "1 Corinthians 11:25", "1 Corinthians 15:3"]),
            ("Romans 3:21-4:2", ["Romans 3:21-31", "Romans 4:1-2"]),
            # Barnes's two letters, which mean nothing without the colon.
            ("Lu 23:14; Ac 4:9; Re 18:4", ["Luke 23:14", "Acts 4:9", "Revelation 18:4"]),
            ("Is. xl. 8 is plain", ["Isaiah 40:8"]),
            ("Is 3 a number", []),
            # A colon after the verse was read as the start of another chapter.
            ('as in John 1:13: "who were born"', ["John 1:13"]),
            # The number of the next book is not another verse.
            ("Gen. 1:1, 2 Cor. 3:2", ["Genesis 1:1", "2 Corinthians 3:2"]),
            ("1. Romans 3:4", ["Romans 3:4"]),
            ("Jude 5 and Philem. 10", ["Jude 1:5", "Philemon 1:10"]),
            ("Jude 5-7", ["Jude 1:5-7"]),
            ("i Cor. iii. 17; ii Thess. 2:3", ["1 Corinthians 3:17", "2 Thessalonians 2:3"]),
            ("see chap. i. John 3:16", ["John 3:16"]),
            # No such verse in the King James: a Latin or Greek psalm number.
            ("Psalm 118:120", []),
            ("Acts 2 and 3", []),
            ("he came at 3:30", [])):
        check(f"citations in {text!r}", cited(text), want)

    # Lutheran books write "John 14, 23"; elsewhere that is two chapters.
    check("a comma is left alone", cited("John 14, 23"), [])
    check("a comma where the work uses them", cited("John 14, 23", True), ["John 14:23"])
    check("the habit is seen", bible.uses_commas(["John 14, 23. " * 20]), True)
    check("and not assumed", bible.uses_commas(["John 14, 23. " * 20 + "John 3:16 " * 9]), False)

    rules_file = json.loads(scripture_index.COMMENTARIES.read_text())["works"]

    def treats(slug, title, content):
        work = scripture_index.Commentary(bible, scripture_index.rule_for(slug, rules_file))
        return [(at, key, first, last) for at, key, first, last in work.rows(title, content)]

    # "St. John the Divine" put Revelation's notes under John's Gospel.
    check("Barnes on Revelation",
          treats("barnes-new-testament-notes-2",
                 "REVELATION OF ST. JOHN THE DIVINE - Chapter 3 - Verse 16",
                 "Verse 16. So then because thou art lukewarm."),
          [(0, 66003, 16, 16), (0, 66003, 16, 16)])
    check("Henry's running titles",
          treats("commentary-on-the-whole-bible-volume-ii-joshua-to-esther-2",
                 "Firstsamuel \u2014 CHAP. XX (3 of 5)", "He went. Over his head (v. 21); but"),
          [(9, 9020, 21, 21)])
    # A stop inside a reference began the excerpt at "17, and which he lays".
    check("Henry's sentence, not the stop in a reference",
          treats("commentary-on-the-whole-bible-volume-vi-acts-to-revelation-2",
                 "Romans \u2014 CHAP. III (4 of 7)",
                 "So St. Paul. The truth he spoke of, ch. i. 17, and lays down (v. 28), stands."),
          [(13, 45003, 28, 28)])
    check("Calvin's spaced reference",
          treats("commentary-on-acts-volume-1-2", "Acts 4: 5-12 (2 of 3)",
                 "And so on.\n\n10. Be it known unto you."),
          [(12, 44004, 10, 10)])
    check("a preface treats nothing",
          treats("commentary-on-romans-2", "TRANSLATOR'S PREFACE (2 of 5)", "1. On Rom. 3:4"),
          [])
    check("a homily opens with its text",
          treats("homilies-on-the-gospel-of-st-matthew-john-chrysostom",
                 "Homily 7 \u2014 1", "Matthew 2:4-5.\n\nAnd when he had gathered"),
          [(0, 40002, 4, 5)])

    # The Expositor's Bible numbers its own chapters, so only a named book counts.
    expositor = "the-expositor-s-bible-"
    check("a passage named in a chapter's title",
          treats(expositor + "the-book-of-genesis",
                 "IV \u2014 Cain's Line, and Enoch. Genesis iv. 12-24 (1 of 3)", "Text"),
          [(0, 1004, 12, 24)])
    check("a chapter of its own isn't the Bible's",
          treats(expositor + "the-book-of-exodus", "Chapter IX \u2014 The Fifth Plague", "Text"), [])
    check("a run over chapters",
          treats(expositor + "the-epistle-to-the-hebrews",
                 "Chapter II \u2014 The Son and the Angels. Hebrews I. 4-Ii. 18", "Text"),
          [(0, 58001, 4, counts[(58, 1)]), (0, 58002, 1, 18)])
    check("several whole chapters",
          treats(expositor + "the-book-of-job", "VIII \u2014 Job Speaks. Chaps. vi., vii (1 of 5)", "Text"),
          [(0, 18006, 0, 0), (0, 18007, 0, 0)])
    check("the part a section is about",
          treats(expositor + "the-book-of-isaiah-vol-1",
                 "Chapter II \u2014 Isaiah Ii.-Iv. (740 B.C.): I. The Idealist (ii. 1-5)", "Text"),
          [(0, 23002, 1, 5)])
    check("the words a chapter opens with",
          treats(expositor + "the-epistle-to-the-galatians", "Chapter XXV \u2014 The Fruit of the Spirit",
                 '"But the fruit of the Spirit is love."--GAL. v. 22, 23.\n\nThe tree'),
          [(0, 48005, 22, 22), (0, 48005, 23, 23)])
    check("but not another book's",
          treats(expositor + "the-epistle-to-the-ephesians", "Chapter XXV \u2014 Christian Marriage",
                 '"The head of every man is Christ."--1 COR. xi. 3.\n\nText'), [])
    galatians = scripture_index.Commentary(bible, scripture_index.rule_for(
        "commentary-on-the-epistle-to-the-galatians", rules_file))
    check("verse titles that never say the chapter",
          [galatians.rows(title, "") for title in (
              "VERSE 23. But they had heard", "VERSE 1. Then fourteen years after",
              "VERSE 1 \u2014 VERSES 2, 3. And I went up", "PREFACE")],
          [[(0, 48001, 23, 23)], [(0, 48002, 1, 1)], [(0, 48002, 2, 3)], []])

    # Offsets are UTF-16, as both apps count.
    rows = scripture_index.index_source(
        bible, None, [(7, "", "\U0001d538 Rom. iii. 28")])
    check("offsets count UTF-16 units", rows,
          [(45003, 28, 28, scripture_index.CITATION, 7, 3)])

    # Related verses: strongest first, none voted away, none the King James
    # hasn't got, and not the verse itself inside a longer run.
    check("related verses",
          scripture_index.verse_links(
              ["From Verse\tTo Verse\tVotes\t#www.openbible.info",
               "Rom.3.28\tGal.2.16\t10", "Rom.3.28\tJas.2.24-Jas.2.26\t12",
               "Rom.3.28\tEph.2.9\t0", "Rom.3.28\tRom.3.27-Rom.3.30\t50",
               "Rom.3.28\tRom.3.99\t50",
               "Rom.3.28\tActs.28.1-Rom.1.2\t50"], counts),
          [(45003028, 0, 59002024, 59002026), (45003028, 1, 48002016, 48002016)])

    # The file in the app and both readers agree on its version.
    dart = (scripture_index.ROOT / "lib/src/services/scripture_index.dart").read_text()
    check("the Flutter app's version",
          int(re.search(r"int version = (\d+);", dart)[1]), scripture_index.INDEX_VERSION)


def test_trent():
    """Issue 331: Trent as its printed pages have it, in the passages as published."""
    trent, session_22 = (json.loads(path.read_text(encoding="utf-8"))
                         for path in (ingest_trent.UNITS, ingest_trent.SESSION_22_UNITS))
    trent, session_22 = trent[0]["units"], session_22[0]["units"]

    # Readers' notes hang on these: a passage more, less or moved gives those after it new ids.
    titles = [u["title"] for u in trent + session_22]
    check("Trent's passages, and Session 22's", (len(trent), len(session_22)), (76, 6))
    check("Trent's titles, in the published order",
          hashlib.sha256("\n".join(titles).encode()).hexdigest()[:16], "f927d2b4e114e7a7")

    corrections = json.loads(ingest_trent.CORRECTIONS.read_text(encoding="utf-8"))["corrections"]
    bodies, notes = {}, {}
    for unit in trent + session_22:
        body, _, listed = unit["content"].partition("\n\nNotes\n\n")
        bodies[unit["title"]], notes[unit["title"]] = body, listed.split("\n\n") if listed else []
    missing = []
    for title, page, wrong, right in corrections:
        found = ingest_trent.NOTE_RE.findall(right)
        if (ingest_trent.NOTE_RE.sub("", right) not in bodies[title]
                or not all(any(line.endswith(f" — {note}") for line in notes[title])
                           for note in found)):
            missing.append((title, page, right))
    check("Trent's corrections are all in it", missing, [])
    check("Trent's footnotes", sum(map(len, notes.values())), 402)
    # Each says what it belongs to, in words found once in its passage.
    check("Trent's notes find their words",
          [line for title in titles for line in notes[title]
           if bodies[title].count(line.split(" — ")[0]) != 1], [])

    text = "\n\n".join(bodies.values())
    check("Trent has no footnote mark", re.findall(r"[*†‡§¶|\\^~_{}<>\[\]%$#@=+/]", text), [])
    check("Trent has no page heading or number",
          re.findall(r"(?mi)^(?:.*\bSESSION [IVXL]+\.|\W*\d[\d\s]*\W*)$", text), [])
    check("Trent's only figures are Session 5's numbers and two verses",
          re.findall(r"\d+", text), ["1", "2", "3", "4", "5", "17", "19"])
    check("Trent has no split word",
          [(title, wrong) for title, _, wrong, right in corrections
           if " " in wrong and "[[" not in right
           and wrong.replace(" ", "") == right.replace(" ", "") and wrong in bodies[title]], [])
    check("Trent has no space inside a hyphen", re.findall(r"\w- \w|\w -\w", text), [])

    check("Session 6: He died for all",
          "But, though He died for all, yet do not all receive the benefit of His death"
          in bodies["Session 6 — On Justification (1 of 9)"], True)
    chapter = next(body for body in bodies.values()
                   if "What duty devolves on the Chapter during the vacancy of a See." in body)
    chapter = chapter[chapter.index("What duty devolves"):]
    chapter = " ".join(chapter.split("CHAPTER XVII.")[0].split())
    check("Session 24, chapter XVI: the lost lines",
          (len(chapter.split()), chapter.endswith("have come into the possession thereof.")),
          (335, True))

    # Sessions 8 to 12 and 15 to 21 are left out, so none may run on into the next.
    ends = [bodies[a][-24:] for a, b in zip(titles, titles[1:] + [""])
            if a.split(" — ")[0] != b.split(" — ")[0]]
    check("where Trent's sessions end", ends,
          ["d festival of Pentecost.",
           "nth of January, MDXLVII.",
           "swered : It pleaseth us.",
           "BISH. OF SPOL. B. MOTTA.",
           "should savour of heresy.",
           "tion will be prosecuted.",
           "ay of November, MDLXIII.",
           "he Session was abridged.",
           "year of our pontificate.",
           "th day of July, MDLXIII."])

    # A correction that no longer fits stops the build.
    rows = [["A", 1, "wrod", "word"], ["A", 1, "all,* yet", "all,[[2 Cor. v. 15.]] yet"]]
    fixed = ingest_trent.correct("A", "The wrod for all,* yet.", rows)
    check("a correction", fixed, "The word for all,[[2 Cor. v. 15.]] yet.")
    check("a note after its passage", ingest_trent.notes_at_end(fixed),
          "The word for all, yet.\n\nNotes\n\nThe word for all — 2 Cor. v. 15.")
    for name, text in (("gone", "The word for all,* yet."),
                       ("found twice", "The wrod wrod for all,* yet.")):
        try:
            ingest_trent.correct("A", text, rows)
            check(f"a correction whose words are {name}", "built", "refused")
        except SystemExit as stop:
            check(f"a correction whose words are {name}", str(stop)[:8], "REFUSED:")


def test_verse_numbers():
    print("\nverse_numbers, which King James verse a Bible's verse is")
    bibles = {b["slug"].removeprefix("the-holy-bible-"): b for b in verse_numbers.load()}
    kjv = verse_numbers.verses(verse_numbers.KJV_UNITS)
    texts = {slug: verse_numbers.own_verses(b) for slug, b in bibles.items()}
    SEPTUAGINT = "the-septuagint-brenton-s-english-translation"
    for slug, bible in bibles.items():
        check(f"{slug}: every verse is one the King James has, and none is lost",
              verse_numbers.problems(bible, texts[slug], kjv), [])

    # Read off the page rather than from the table: words, where they are, and
    # the King James verse that has them.
    for slug, here, words, there, theirs in (
            ("american-standard-version", "Philippians 1:16", "the one do it of love",
             "Philippians 1:17", "But the other of love"),
            ("berean-standard-bible", "Philippians 1:17", "out of selfish ambition",
             "Philippians 1:16", "preach Christ of contention"),
            ("world-english-bible", "Romans 14:24", "who is able to establish you",
             "Romans 16:25", "of power to stablish you"),
            ("world-english-bible", "Matthew 23:13", "devour widows\u2019 houses",
             "Matthew 23:14", "devour widows\u2019 houses"),
            ("young-s-literal-translation", "Genesis 18:13", "Sarah laugheth in her heart",
             "Genesis 18:12", "Sarah laughed within herself"),
            ("darby-translation", "Philippians 1:16", "These indeed out of love",
             "Philippians 1:17", "But the other of love"),
            ("geneva-bible-1599", "Job 40:10", "Behemoth", "Job 40:15", "behemoth"),
            ("geneva-bible-1599", "Daniel 4:30", "driuen from men", "Daniel 4:33", "driven from men"),
            ("geneva-bible-1599", "Haggai 2:8", "desire of all nations", "Haggai 2:7",
             "desire of all nations"),
            ("douay-rheims-challoner-revision", "Psalms 22:1", "The Lord ruleth me", "Psalms 23:1",
             "The LORD is my shepherd"),
            ("douay-rheims-challoner-revision", "Psalms 50:3", "Have mercy on me, O God", "Psalms 51:1",
             "Have mercy upon me, O God"),
            ("douay-rheims-challoner-revision", "Psalms 9:22", "hast thou retired afar off",
             "Psalms 10:1", "Why standest thou afar off"),
            ("douay-rheims-challoner-revision", "Psalms 113:9", "Not to us, O Lord", "Psalms 115:1",
             "Not unto us, O LORD"),
            ("douay-rheims-challoner-revision", "Psalms 115:1", "I have believed", "Psalms 116:10",
             "I believed"),
            ("douay-rheims-challoner-revision", "Psalms 147:1", "Praise the Lord, O Jerusalem",
             "Psalms 147:12", "Praise the LORD, O Jerusalem"),
            ("douay-rheims-challoner-revision", "Daniel 3:91", "Nabuchodonosor", "Daniel 3:24",
             "Nebuchadnezzar"),
            ("douay-rheims-challoner-revision", "Genesis 8:16", "Go out of the ark", "Genesis 8:16",
             "Go forth of the ark"),
            (SEPTUAGINT, "Psalms 22:1", "tends me as a shepherd", "Psalms 23:1",
             "The LORD is my shepherd"),
            (SEPTUAGINT, "Psalms 113:9", "Not to us, O Lord", "Psalms 115:1", "Not unto us, O LORD"),
            (SEPTUAGINT, "Joel 3:1", "pour out of my Spirit", "Joel 2:28", "pour out my spirit"),
            (SEPTUAGINT, "Jeremiah 38:31", "new covenant", "Jeremiah 31:31", "new covenant")):
        table = verse_numbers.rows(bibles[slug])
        key, other = verse_numbers.span(here)[0], verse_numbers.span(there)[0]
        check(f"{slug}: {here}", (words in texts[slug][key], theirs in kjv[other],
                                  verse_numbers.king_james(table, key)), (True, True, [other]))

    small = {"slug": "x", "rows": ["Job 39:1-3 = Job 38:39-41", "Job 39:4 = Job 39:1, Job 39:2"],
             "absent": []}
    check("a run, and a verse that is two", verse_numbers.rows(small),
          [(18039001, 18039003, 18038039), (18039004, 18039004, 18039001),
           (18039004, 18039004, 18039002)])
    check("a verse lost by a row is seen",
          verse_numbers.problems(small, {k: "" for k in range(18039001, 18039005)},
                                 {k: "" for k in (18038039, 18038040, 18038041, 18039001, 18039002,
                                                  18039003)}),
          ["absent should have ['Job 39:3'], and not []"])
    for bad in ("Job 39:1-3 = Job 38:39-40", "Jobe 1:1 = Job 1:2", "Job 1:3-2 = Job 1:2-1"):
        try:
            verse_numbers.rows({"slug": "x", "rows": [bad]})
            refused = False
        except verse_numbers.TableError:
            refused = True
        check(f"refuses {bad}", refused, True)

    # The comparison finds a difference by itself, and a wrong row.
    genesis = {k: v for k, v in kjv.items() if k // 1000 == 1018}
    weight = {s: 3.0 for v in genesis.values() for s in verse_numbers.stems(v)}
    young = {k: v for k, v in texts["young-s-literal-translation"].items() if k // 1000 == 1018}
    shared = verse_numbers.align(list(young.items()), list(genesis.items()), weight)
    most = lambda verse: max((s, t) for (k, t), s in shared.items() if k == verse)[1]
    check("Young's Genesis 18 is a verse behind, then level",
          [most(v) % 1000 for v in (1018009, 1018012, 1018013, 1018015)], [9, 11, 12, 15])

    # What the Greek Bibles need of the table: verses that the King James
    # hasn't got, a psalm's title, and lines that are lettered.
    table = verse_numbers.rows({"slug": "x", "rows": ["Psalms 50:1 = Psalms 51:0", "Psalms 50:2 = Psalms 51:0",
                                                    "Daniel 3:24-90 = none"],
                                "absent": []})
    check("a title is verse 0, and a verse may be nowhere",
          [verse_numbers.king_james(table, verse_numbers.span(v)[0])
           for v in ("Psalms 50:1", "Psalms 50:2", "Daniel 3:24")], [[19051000], [19051000], []])
    # A verse too many in a row is seen by itself: the comparison by runs can't.
    seen = Counter(s for text in kjv.values() for s in set(verse_numbers.stems(text)))
    size = lambda words: sum(math.log(len(kjv) / seen[s]) if s in seen else 9.0 for s in words)
    extra = {"slug": "x", "rows": ["Psalms 22:1 = Psalms 23:1, Psalms 23:6"]}
    check("a row with a verse too many is seen",
          verse_numbers.thin(extra, {19022001: verse_numbers.stems("The Lord ruleth me: and I shall want nothing.")},
                             {k: verse_numbers.stems(kjv[k]) for k in (19023001, 19023006)}, size),
          ["Psalms 22:1 = Psalms 23:6"])
    check("a lettered line is part of the verse before it",
          "Then Joshua built an altar" in texts[SEPTUAGINT][verse_numbers.span("Joshua 9:2")[0]], True)


def proof_paragraph(content):
    """The proofs that end a unit's text, read back, or None."""
    text = scripture_refs.without_proofs(content)
    return None if text == content else scripture_refs.parse(content[len(text) + 2:])


def test_proof_lists():
    """Lists of Scripture proofs are read strictly and written one way."""
    def read(text):
        return scripture_refs.proofs(scripture_refs.parse(text))
    check("a book is named with every citation, and roman chapters are not",
          read("Rom. ii. 14, 15; i. 19, 20 with 1 Cor. x. 1\u20134"),
          "Rom. 2:14, 15; Rom. 1:19, 20; 1 Cor. 10:1-4.")
    check("a verse before a numbered book is not run into its number",
          read("John v. 23 and 2 Cor. xiii. 14"), "John 5:23; 2 Cor. 13:14.")
    check("a citation given twice is written once",
          read("Isa. lv. 3; Acts ii. 39; Isa. 55:3."), "Isa. 55:3; Acts 2:39.")
    check("whole chapters, books of one chapter and short ranges",
          read("Psa. cx.; Jude 6, 7; Neh. xiii. 105-7"),
          "Ps. 110; Jude 6, 7; Neh. 13:105-107.")
    refused = []
    for text in ("Rom. ii. 14, compared", "xiii. 14", "1 James i. 13", "l Pet. i. 3"):
        try:
            scripture_refs.parse(text)
        except scripture_refs.Unread:
            refused.append(text)
    check("what can't be read for certain is refused", refused,
          ["Rom. ii. 14, compared", "xiii. 14", "1 James i. 13", "l Pet. i. 3"])
    # Each of these once read as a verse that is there and isn't meant.
    unsure = ("1 Cor. 13:4, 5 Romans 8:1", "John 3 16", "Rom. iiv. 1",
              "Psa. v. l.", "Rom. viii 28", "Rom. 5:12 1 Cor. 5:1", "Heb. viii. ix. x.")
    refused = []
    for text in unsure:
        try:
            scripture_refs.parse(text)
        except scripture_refs.Unread:
            refused.append(text)
    check("nor is a list run together, or a numeral that isn't one", refused,
          list(unsure))
    check("a chapter of a book whose name is also a word is given its verses",
          read("Job xxxviii.; xxxix.; Mark xiv.; Gen. i."),
          "Job 38:1-41; Job 39:1-30; Mark 14:1-72; Gen. 1.")
    check("a verse that isn't there is found",
          scripture_refs.missing(("Mark", 4, ((41, 42),))), [("Mark", 4, 42)])
    check("only a paragraph that is all proofs is taken off",
          [scripture_refs.without_proofs(t) for t in
           ("Q?\n\nA.\n\nJohn 1:1; Gen. 1.", "Q?\n\nSee John 1:1.", "John 1:1.")],
          ["Q?\n\nA.", "Q?\n\nSee John 1:1.", "John 1:1."])


def test_proof_texts():
    """The Heidelberg and Westminster proofs end the text that was there. Every
    verse exists, and Home's question of the day leaves them out."""
    import build_daily_catechism as daily
    import ingest_westminster_proofs
    works = {r["title"]: r["units"] for name in ("ccel", "standards")
             for r in json.loads((ROOT / "tools" / "data" / f"{name}_units.json")
                                 .read_text(encoding="utf-8"))}
    lists = ingest_westminster_proofs.load()
    without = {"The Heidelberg Catechism": [23, 24, 68, 83, 92],
               "The Westminster Shorter Catechism": [8],
               "The Westminster Larger Catechism": [100, 188]}
    found = {title: {u["number"]: proof_paragraph(u["content"])
                     for u in works[title]} for title in without}
    check("the questions with no proofs are the ones that have none in print",
          {t: [n for n, proofs in f.items() if not proofs] for t, f in found.items()},
          without)
    check("citations", {t: sum(len(p) for p in f.values() if p)
                        for t, f in found.items()},
          {"The Heidelberg Catechism": 1107,
           "The Westminster Shorter Catechism": 398,
           "The Westminster Larger Catechism": 2340})
    check("every verse is in the King James Version",
          [(t, n, c) for t, f in found.items() for n, p in f.items()
           for c in p or [] if scripture_refs.missing(c)], [])
    check("the Westminster units carry the lists as they were settled",
          [n for t, name in (("The Westminster Shorter Catechism", "shorter"),
                             ("The Westminster Larger Catechism", "larger"))
           for n, p in found[t].items() if (p or []) != lists[name].get(n, [])], [])
    heidelberg = {n: scripture_refs.proofs(p or [])
                  for n, p in found["The Heidelberg Catechism"].items()}
    check("a second citation that lost its chapter has it again",
          "John 14:16; John 16:7" in heidelberg[49], True)
    check("the verses numbered as on the Continent are the King James's",
          [(n, v) for n, v in ((25, "2 Cor. 13:14"), (26, "Ps. 55:22"), (31, "Ps. 45:7"),
                               (103, "Ps. 40:9, 10; Ps. 68:26"), (117, "Ps. 34:18"),
                               (125, "Ps. 55:22; Ps. 62:10"))
           if v not in heidelberg[n]], [])
    check("no whole chapter is left that the apps would show as plain words",
          [(t, n) for t, f in found.items() for n, p in f.items()
           for book, _, verses in p or [] if book in scripture_refs.SPELT_OUT and not verses],
          [])
    check("the first of each", [f[1][0] for f in found.values()],
          [("Romans", 14, ((7, 7), (8, 8))), ("1 Corinthians", 10, ((31, 31),)),
           ("Romans", 11, ((36, 36),))])

    # What readers' marks and Home rest on: the words before the proofs.
    home = {c["id"]: c["questions"] for c in
            json.loads(daily.OUT.read_text(encoding="utf-8"))["catechisms"]}
    db = sqlite3.connect(":memory:")
    db.executescript("""
        CREATE TABLE sources (id INTEGER PRIMARY KEY, slug TEXT);
        CREATE TABLE content_units (id INTEGER PRIMARY KEY, source_id INTEGER,
            unit_number INTEGER, title TEXT, content TEXT, sequence INTEGER);
        INSERT INTO sources VALUES (1, 'shorter'), (2, 'heidelberg');""")
    for source, title, cid in (
            (1, "The Westminster Shorter Catechism", "westminster-shorter"),
            (2, "The Heidelberg Catechism", "heidelberg")):
        db.executemany("INSERT INTO content_units VALUES (?,?,?,?,?,?)", [
            (h["unitId"], source, u["number"], u["title"], u["content"], u["number"])
            for h, u in zip(home[cid], works[title], strict=True)])
    check("Home's Shorter Catechism is as it was, without the proofs",
          daily.numbered_blank_line(db, "shorter")[1] == home["westminster-shorter"],
          True)
    check("and its Heidelberg",
          daily.numbered_question_mark(db, "heidelberg")[1] == home["heidelberg"],
          True)


def test_proof_checker():
    """A proof is held to the question it is printed under: moved to the next
    one, or left out, it is found."""
    import ingest_westminster_proofs as proofs
    bible = proofs.Verses()

    def printed(place):
        return " ".join(bible.words[place]).capitalize()

    def page(rows, lost=()):
        """What a scan gives of a page, with the numbers it lost left out."""
        return " ".join(
            ("" if number in lost else f"{number}. a ") + " ".join(
                f"{head} {verse}. {printed((book, chapter, verse))}."
                for head, book, chapter, verse in cited)
            for number, cited in rows)
    rows = [
        (17, [("Rom. v.", "Romans", 5, 12)]),
        (18, [("Rom. v.", "Romans", 5, 19), ("Eph. ii.", "Ephesians", 2, 1),
              ("James i.", "James", 1, 14), ("Matt. xv.", "Matthew", 15, 19)]),
        (19, [("Gen. iii.", "Genesis", 3, 8), ("Eph. ii.", "Ephesians", 2, 2)]),
        (20, [("Eph. i.", "Ephesians", 1, 4)]),
    ]
    scans = {
        "1827": page(rows, lost=(19,)),
        "1855": page(rows, lost=(18,)),
        "1860": page(rows).replace("Matt. xv. 19", "Matt. xv. 10"),
    }
    read = {scan: proofs.headings(text, bible) for scan, text in scans.items()}
    lists = [[scripture_refs.parse(f"{head} {verse}")[0]
              for head, _, _, verse in cited] for _, cited in rows]

    def found(lists):
        numbers = [number for number, _ in rows]
        _, left, sure = proofs.placed(list(zip(numbers, lists)), read)
        return ([(numbers[i], scripture_refs.written(c)) for i, cited in enumerate(lists)
                 for c in cited if (i, c) not in sure],
                [(numbers[i], place) for i, place in left])
    check("a list as it is printed passes", found(lists), ([], []))
    matthew = ("Matthew", 15, 19)
    moved = [list(cited) for cited in lists]
    moved[2].insert(0, moved[1].pop())
    check("the last proof of 18 set first under 19 is found",
          found(moved)[0], [(19, "Matt. 15:19")])
    moved = [list(cited) for cited in lists]
    moved[1].append(moved[2].pop(0))
    check("and the first of 19 set last under 18", found(moved)[0], [(18, "Gen. 3:8")])
    dropped = [list(cited) for cited in lists]
    dropped[1].pop()
    check("a proof left out is found", found(dropped), ([], [(18, matthew)]))
    added = [list(cited) for cited in lists]
    added[2].append(("Genesis", 3, ((17, 17),)))
    check("and one that is printed nowhere", found(added)[0], [(19, "Gen. 3:17")])
    check("each verse of a passage is looked for by itself",
          proofs.apart(("Genesis", 3, ((6, 6), (12, 13)))),
          [("Genesis", 3, ((v, v),)) for v in (6, 12, 13)])
    check("a passage is read to where the page says it ends",
          [[h[1][2] for h in proofs.headings(text, bible)] for text in
           ("Matt. vi. 9-13.", "Ps. lxxvii. 10 to the end.", "Lev. xviii. from Verse 1 to 3.")],
          [[9, 9, 10, 11, 12, 13], [10, *range(10, 21)], [None, 1, 2, 3]])


def test_westminster_1647():
    """The Confession of 1647 is a work of its own: whole, with its proofs, and
    nothing of the American revision or the Latin beside it."""
    import ingest_westminster_1647 as confession
    records = json.loads(confession.UNITS.read_text(encoding="utf-8"))
    units = records[0]["units"]
    check("one work, added and not put in another's place",
          ([r["title"] for r in records], not_appended(records)),
          (["The Westminster Confession with Proofs"], []))
    check("sections by chapter",
          {c: sum(u["title"].startswith(f"{c}.") for u in units)
           for c in range(1, confession.CHAPTERS + 1)}, confession.EXPECTED)
    proofs = {u["title"].split(" ")[0]: proof_paragraph(u["content"]) for u in units}
    check("every section has proofs, and every verse exists",
          [k for k, p in proofs.items()
           if not p or any(scripture_refs.missing(c) for c in p)], [])
    check("citations", sum(map(len, proofs.values())), 1582)
    check("a misprint is put right",
          [proof in proofs[where] for where, proof in (
              ("4.2.", ("Genesis", 2, ((17, 17),))), ("2.2.", ("Job", 22, ((2, 2), (3, 3)))),
              ("19.6.", ("Leviticus", 26, ((1, 14),))))], [True] * 3)
    check("two whole psalms aren't read out of a stray Galatians 5:1",
          [c for c in proofs["20.2."] if c[0] == "Psalms"], [])
    check("proofs that hang on the Latin alone come over",
          [("Ecclesiastes", 7, ((29, 29),)) in proofs["9.2."],
           ("Genesis", 1, ((26, 26),)) in proofs["9.2."]], [True, True])
    text = {u["title"].split(" ")[0]: scripture_refs.without_proofs(u["content"])
            for u in units}
    check("no footnote marks, brackets or Latin",
          [k for k, t in text.items()
           if re.search(r"[\[\]\u27e6\u27e7*&\d]|\b(?:quae|atque|Dei|Am\. ed)\b", t)], [])
    check("the magistrate's section is the Assembly's, not the American one",
          "he hath authority, and it is his duty to take order" in text["23.3."], True)
    check("a section carried over a page is joined",
          text["28.1."][:52], "Baptism is a sacrament of the New Testament, ordaine")

    # A table small enough to read: a page break, an American proof, a
    # misprint of its own kind, and a section with two numbers.
    def row(english, latin="Latine."):
        return (f'<tr><td>{english}</td><td lang="LA">{latin}</td></tr>')
    cells, notes = confession.english(
        f'<x><h3 {confession.SECTION}>T</h3><table>'
        + row("Chapter I.") + row("<i>Of the Church</i>.")
        + row("I. The Church of")
        + row('God,<note n="1">Rom. i. 1; [Am. ed. Gal. ii. 2].</note> is one.')
        + row("II. [III.] It stands.") + "</table></div3></x>")
    check("cells joined into sections", confession.sections(cells),
          [[1, "Of the Church", 1, "The Church of God,\u27e61\u27e7 is one."],
           [1, "Of the Church", 2, "It stands."]])
    check("the American proofs are left out",
          confession.citations(notes["1"][0], "1.1", set()),
          [("Romans", 1, ((1, 1),))])


def main():
    for test in (test_creators, test_public_domain, test_display_matter,
                 test_titles, test_containment, test_reference_apparatus,
                 test_front_matter, test_psalm_pages,
                 test_ledger_keys, test_ledger_shape, test_pack_assignment, test_unit_id_migration_build, test_inline_tags,
                 test_ccel_footnote_lines, test_web_edition_leftovers,
                 test_king_james,
                 test_anglican_catechism, test_baltimore_three, test_schaff_confessions,
                 test_proof_lists, test_proof_texts, test_proof_checker,
                 test_westminster_1647,
                 test_eebo_formularies, test_loading_keeps_readers_ids,
                 test_wesley_notes, test_catechism_explanations, test_bible_layout,
                 test_daily_quotes, test_scripture_index, test_berean_bible,
                 test_plain_bibles, test_verse_numbers, test_trent,
                 test_gutenberg_library_parser,
                 test_gutenberg_library_leftovers, test_gutenberg_library_units,
                 test_wikisource_commentaries):
        test()

    print()
    if FAILURES:
        print(f"{len(FAILURES)} failed:\n")
        for failure in FAILURES:
            print(f"  - {failure}")
        sys.exit(1)
    print("all passed")


if __name__ == "__main__":
    main()
