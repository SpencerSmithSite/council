#!/usr/bin/env python3
"""Checks on the tools that load, correct and pack the corpus.

    python3 tools/test_corpus_tools.py

Like test_ingesters.py: stdlib only, no corpus and no network. What is covered
here is what goes wrong without a crash. A note that ends up on the passage next
door, a transcriber's remark kept as scripture's commentary, a work missing from
a pack because one page did not download: none of them stops a build.
"""

import io
import json
import os
import re
import shutil
import sqlite3
import subprocess
import sys
import unittest
import zipfile
from datetime import date
from pathlib import Path
from tempfile import TemporaryDirectory
from unittest import mock

sys.path.insert(0, str(Path(__file__).resolve().parent))
import build_corpus  # noqa: E402
import build_packs  # noqa: E402
import correct_credits  # noqa: E402
import correct_in_place  # noqa: E402
import ingest_newadvent  # noqa: E402
import gutenberg_structure  # noqa: E402
import ingest_adventist_holiness  # noqa: E402
import ingest_archive  # noqa: E402
import ingest_brethren  # noqa: E402
import ingest_ccel  # noqa: E402
import ingest_gutenberg  # noqa: E402
import ingest_orthodox  # noqa: E402
import ingest_reformation  # noqa: E402
import ingest_schaff  # noqa: E402
import ingest_summa  # noqa: E402
import ingest_usfm  # noqa: E402
import ingest_wikisource  # noqa: E402
import load_ccel  # noqa: E402
import units_file  # noqa: E402

FAITH = ("What is your only comfort in life and death? That I with body and soul, "
         "both in life and death, am not my own.")
SIN = ("How many things are necessary for thee to know? Three: the first, how great "
       "my sins and miseries are.")
THANKS = ("Whence knowest thou thy misery? Out of the law of God, which Christ "
          "teaches us briefly in the Gospel.")


def ccel_export(title, creator, passage):
    """A CCEL text export of a work with twelve chapters, each of `passage`."""
    rule = "     " + "_" * 66 + "\n\n"
    return (f"{rule}           Title: {title}\n      Creator(s): {creator}\n"
            "          Rights: Public Domain\n"
            + "".join(f"{rule}   CHAPTER {n}.\n\n   {passage}\n\n" for n in range(1, 13))
            + rule)


def rows(*texts):
    return [(100 + i, i + 1, f"Unit {i + 1}", text) for i, text in enumerate(texts)]


def units(*texts):
    return [{"title": f"Unit {i + 1}", "content": text} for i, text in enumerate(texts)]


class CorpusPruningTests(unittest.TestCase):
    def test_pruners_remove_all_derived_rows_for_deleted_sources(self):
        cases = [
            ("fix_legacy_metadata.py", "The City of God", "public domain"),
            ("prune_bylined_sources.py", "A modern work (Sample Author)", "copyright"),
            ("prune_unprovenanced.py", "Lumen Gentium", "copyright"),
        ]
        for script, title, license in cases:
            with self.subTest(script=script), TemporaryDirectory() as directory:
                db = Path(directory) / "corpus.db"
                with sqlite3.connect(db) as conn:
                    conn.executescript("""
                        CREATE TABLE traditions(id INTEGER, name TEXT);
                        CREATE TABLE sources(id INTEGER PRIMARY KEY, title TEXT,
                            tradition_id INTEGER, source_url TEXT, author TEXT,
                            date_composed TEXT, license TEXT);
                        CREATE TABLE content_units(id INTEGER PRIMARY KEY, source_id INTEGER, content TEXT);
                        CREATE TABLE content_tags(content_unit_id INTEGER);
                        CREATE TABLE content_chunks(id INTEGER, content_unit_id INTEGER);
                        CREATE TABLE chunk_embeddings(chunk_id INTEGER);
                        CREATE TABLE search_embedding_inputs(chunk_id INTEGER);
                        CREATE VIRTUAL TABLE content_fts USING fts5(
                            content, content='content_units', content_rowid='id');
                        INSERT INTO sources(id, title, source_url) VALUES (2, 'Kept', 'https://example.org');
                        INSERT INTO content_units VALUES (10, 1, 'removedword'), (20, 2, 'keptword');
                        INSERT INTO content_tags VALUES (10), (20);
                        INSERT INTO content_chunks VALUES (100, 10), (200, 20);
                        INSERT INTO chunk_embeddings VALUES (100), (200);
                        INSERT INTO search_embedding_inputs VALUES (100), (200);
                        INSERT INTO content_fts(content_fts) VALUES ('rebuild');
                    """)
                    conn.execute("INSERT INTO sources(id, title, license) VALUES (1, ?, ?)",
                                 (title, license))
                result = subprocess.run(
                    [sys.executable, str(Path(__file__).with_name(script)), "--db", str(db), "--write"],
                    capture_output=True, text=True,
                )
                self.assertEqual(result.returncode, 0, result.stderr)
                with sqlite3.connect(db) as conn:
                    self.assertEqual(conn.execute("SELECT id FROM sources").fetchall(), [(2,)])
                    self.assertEqual(conn.execute("SELECT id FROM content_units").fetchall(), [(20,)])
                    self.assertEqual(conn.execute("SELECT content_unit_id FROM content_tags").fetchall(), [(20,)])
                    self.assertEqual(conn.execute("SELECT id FROM content_chunks").fetchall(), [(200,)])
                    for table in ("chunk_embeddings", "search_embedding_inputs"):
                        self.assertEqual(conn.execute(f"SELECT chunk_id FROM {table}").fetchall(), [(200,)])
                    self.assertEqual(
                        conn.execute("SELECT rowid FROM content_fts WHERE content_fts MATCH 'removedword'").fetchall(),
                        [],
                    )


class CorrectingInPlace(unittest.TestCase):
    """A reader's note is on a unit id: the id must keep its passage."""

    def test_corrected_words_stay_on_their_unit(self):
        fixed = FAITH.replace("comfort", "consolation")
        pairs, removed = correct_in_place.pair_units(
            rows(FAITH, SIN), units(fixed, SIN))
        self.assertEqual([(row[0], unit["content"]) for row, unit in pairs],
                         [(100, fixed), (101, SIN)])
        self.assertEqual(removed, [])

    def test_as_many_units_but_other_passages_is_refused(self):
        # One gone from the front and one new at the end: every id would move on
        # to the passage beside it, and the notes with it.
        self.assertIsNone(correct_in_place.pair_units(
            rows(FAITH, SIN), units(SIN, THANKS)))

    def test_text_that_ran_on_is_cut_and_the_units_after_it_go(self):
        index = "INDEX. Absolution, 93. Baptism, 53. Bishops, 170."
        pairs, removed = correct_in_place.pair_units(
            rows(FAITH, SIN + " THE NAMES of the Fathers follow.", index),
            units(FAITH, SIN))
        self.assertEqual([row[0] for row, _ in pairs], [100, 101])
        self.assertEqual([row[0] for row in removed], [102])

    def test_short_answers_need_to_be_nearly_the_same(self):
        jesus = "What means the name Jesus? Saviour."
        given = "By whom was the name Jesus first given? By the Angel Gabriel."
        self.assertIsNone(correct_in_place.pair_units(rows(jesus), units(given)))
        for fixed in (jesus.replace("means", "meaneth"), jesus + " End of the book."):
            self.assertIsNotNone(correct_in_place.pair_units(rows(jesus), units(fixed)))

    def test_two_passages_that_end_alike_are_not_exchanged(self):
        # Fragments 3 and 4 of Peter of Alexandria: the second repeats the end of
        # the first, so each would pass for the other corrected.
        advent = ("And He said to Judas, Do you betray the Son of God with a kiss? These "
                  "things and the like, and all the signs which He showed, and His miracles, "
                  "prove that He is God made man. Both things therefore are demonstrated, "
                  "that He was God by nature, and that He was man by nature.")
        sojourn = ("Both therefore is proved, that he was God by nature, and was made man "
                   "by nature.")
        self.assertTrue(correct_in_place.same_passage(advent, sojourn))
        self.assertIsNone(correct_in_place.pair_units(
            rows(advent, sojourn), units(sojourn, advent)))
        # Nor where each has had a word corrected on the way.
        self.assertIsNone(correct_in_place.pair_units(
            rows(advent, sojourn),
            units(sojourn.replace("Both", "Each"), advent.replace("showed", "shewed"))))
        # Corrected where they stand, they are still themselves.
        self.assertIsNotNone(correct_in_place.pair_units(
            rows(advent, sojourn),
            units(advent.replace("showed", "shewed"), sojourn.replace("Both", "Each"))))

    def test_a_heading_that_went_to_another_unit_is_refused(self):
        alike = FAITH.replace("comfort", "solace"), FAITH.replace("comfort", "hope")
        new = units(*(text + " Amen." for text in alike))
        new[0]["title"], new[1]["title"] = "Unit 2", "Unit 3"
        self.assertIsNone(correct_in_place.pair_units(rows(*alike), new))

    def test_two_units_joined_into_one_are_refused(self):
        self.assertIsNone(correct_in_place.pair_units(
            rows(FAITH, SIN, THANKS), units(FAITH + " " + SIN, THANKS)))

    def test_a_unit_put_in_the_middle_is_refused(self):
        self.assertIsNone(correct_in_place.pair_units(
            rows(FAITH, THANKS), units(FAITH, SIN, THANKS)))


class CorrectingTheCorpus(unittest.TestCase):
    """The tool run whole, on a small corpus."""

    def setUp(self):
        folder = TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.folder = Path(folder.name)
        self.db = self.folder / "theology.db"
        conn = sqlite3.connect(self.db)
        conn.executescript("""
            CREATE TABLE sources(id INTEGER PRIMARY KEY, source_url TEXT, title TEXT,
                                 license TEXT, notes TEXT);
            CREATE TABLE content_units(id INTEGER PRIMARY KEY, source_id INTEGER,
                unit_number INTEGER, title TEXT, content TEXT, sequence INTEGER);
            CREATE VIRTUAL TABLE content_fts USING fts5(content);
            CREATE TABLE tags(id INTEGER PRIMARY KEY, slug TEXT);
            CREATE TABLE content_tags(content_unit_id INTEGER, tag_id INTEGER);
            CREATE TABLE content_chunks(id INTEGER PRIMARY KEY, content_unit_id INTEGER);
            CREATE TABLE chunk_embeddings(chunk_id INTEGER);
            INSERT INTO sources VALUES (1, 'u', 'Decrees', 'Edition of 1947',
                'From a library | Rights: Edition of 1947 | Ingested from u');
        """)
        self.texts = [FAITH, SIN, THANKS] + [f"INDEX {n}. Absolution, {n}." for n in range(5)]
        conn.executemany("INSERT INTO content_units VALUES (?, 1, ?, ?, ?, ?)",
                         [(100 + i, i + 1, f"Part {i + 1}", text, i + 1)
                          for i, text in enumerate(self.texts)])
        conn.commit()
        conn.close()

    def run_tool(self, *options, replaced=None, rights="Edition of 1920", first=1):
        fixed = [text.replace("the first", "the 1st") for text in self.texts[:3]]
        record = {"url": "u", "title": "Decrees", "rights": rights,
                  "units": [{"number": i + first, "title": f"Part {i + 1} of 3", "content": text}
                            for i, text in enumerate(replaced or fixed)]}
        parsed = self.folder / "units.json"
        parsed.write_text(json.dumps([record]), encoding="utf-8")
        out = io.StringIO()
        with mock.patch.object(sys, "argv", ["correct_in_place.py", "--db", str(self.db),
                                             "--units", str(parsed), *options]), \
                mock.patch("sys.stdout", out):
            correct_in_place.main()
        return out.getvalue()

    def rows(self, query):
        conn = sqlite3.connect(self.db)
        self.addCleanup(conn.close)
        return conn.execute(query).fetchall()

    def test_every_unit_that_would_go_is_named(self):
        changes = self.folder / "changes.json"
        report = self.run_tool("--changes", str(changes))
        for i, text in enumerate(self.texts[3:]):
            self.assertRegex(report, rf"{103 + i}  Decrees: Part {4 + i}  .INDEX {i}\.")
        listed = json.loads(changes.read_text(encoding="utf-8"))["changes"]
        self.assertEqual([c["id"] for c in listed], list(range(100, 108)))
        self.assertEqual({c["change"] for c in listed[3:]}, {"removed"})
        self.assertIn("the 1st", listed[1]["newContent"])

    def test_terms_are_corrected_only_when_asked(self):
        self.assertIn("Edition of 1920", self.run_tool("--remove", "--write"))
        self.assertEqual(self.rows("SELECT license FROM sources"), [("Edition of 1947",)])
        self.run_tool("--rights", "--write")
        self.assertEqual(self.rows("SELECT id, license, notes FROM sources"), [
            (1, "Edition of 1920",
             "From a library | Rights: Edition of 1920 | Ingested from u")])
        self.assertEqual([r[0] for r in self.rows("SELECT id FROM content_units")],
                         [100, 101, 102])

    def test_only_what_was_approved_is_written(self):
        """Whatever has changed since the report: the terms or a number alone,
        words, or the corpus itself."""
        report = str(self.folder / "changes.json")
        self.run_tool("--changes", report)
        written = json.loads(Path(report).read_text(encoding="utf-8"))
        self.assertEqual(written["terms"], [{
            "work": "Decrees", "source": 1,
            "license": "Edition of 1947",
            "notes": "From a library | Rights: Edition of 1947 | Ingested from u",
            "newLicense": "Edition of 1920",
            "newNotes": "From a library | Rights: Edition of 1920 | Ingested from u"}])
        write = ("--remove", "--rights", "--approved", report, "--write")
        before = self.rows("SELECT * FROM content_units"), self.rows("SELECT * FROM sources")
        for other, part in (({"rights": "Changed after approval"}, "terms"), ({"first": 41}, "changes"),
                            ({"replaced": self.texts[:3]}, "changes")):
            with self.assertRaises(SystemExit) as stop:
                self.run_tool(*write, **other)
            self.assertIn(part, str(stop.exception))
            self.assertEqual(before, (self.rows("SELECT * FROM content_units"),
                                      self.rows("SELECT * FROM sources")))
        conn = sqlite3.connect(self.db)
        conn.execute("UPDATE sources SET notes = notes || ' | Seen since'")
        conn.commit()
        with self.assertRaises(SystemExit):
            self.run_tool(*write)
        conn.execute("UPDATE sources SET notes = replace(notes, ' | Seen since', '')")
        conn.commit()
        conn.close()
        self.run_tool(*write)
        self.assertEqual(self.rows("SELECT license FROM sources"), [("Edition of 1920",)])
        self.assertEqual(len(self.rows("SELECT id FROM content_units")), 3)

    def test_a_report_is_never_approved_as_it_is_made(self):
        report = self.folder / "changes.json"
        self.run_tool("--changes", str(report))
        read = report.read_bytes()
        before = self.db.read_bytes()
        with self.assertRaises(SystemExit), mock.patch("sys.stderr"):
            self.run_tool("--remove", "--rights", "--changes", str(report), "--approved",
                          str(report), "--write", rights="Changed after approval")
        self.assertEqual((report.read_bytes(), self.db.read_bytes()), (read, before))

    def test_a_later_cutoff_year_is_not_a_change_of_terms(self):
        stated = "The author died in 1892, before the {} cutoff; CCEL states no rights"
        conn = sqlite3.connect(self.db)
        conn.execute("UPDATE sources SET license = ?, notes = ?",
                     (stated.format(1929), f"A | Rights: {stated.format(1929)} | B"))
        conn.commit()
        conn.close()
        report = self.folder / "changes.json"

        def terms(rights):
            self.run_tool("--changes", str(report), rights=rights)
            return len(json.loads(report.read_text(encoding="utf-8"))["terms"])
        self.assertEqual(terms(stated.format(1931)), 0)
        # Any other year, and any other word, still is one.
        self.assertEqual(terms(stated.format(1931).replace("1892", "1893")), 1)
        self.assertEqual(terms(stated.format(1931).replace("no rights", "its rights")), 1)

    def test_terms_of_any_other_work_stop_it(self):
        before = self.db.read_bytes()
        self.run_tool("--terms-of", "Decrees")
        for named, rights in ((["Canons"], "Edition of 1920"),
                              (["Decrees", "Canons"], "Edition of 1920"),
                              (["Decrees"], "Edition of 1947")):
            with self.assertRaises(SystemExit) as stop:
                self.run_tool(*(part for title in named for part in ("--terms-of", title)),
                              "--remove", "--rights", "--write", rights=rights)
            self.assertIn(named[-1], str(stop.exception))
            self.assertEqual(self.db.read_bytes(), before)

    def test_a_number_changed_by_itself_is_reported(self):
        self.run_tool("--remove", "--write")
        report = self.folder / "changes.json"
        self.assertIn("another number", self.run_tool("--changes", str(report), first=41))
        first = json.loads(report.read_text(encoding="utf-8"))["changes"][0]
        self.assertEqual((first["number"], first["newNumber"]), (1, 41))

    def test_terms_stay_with_a_text_that_is_refused(self):
        other = "Of the invocation of saints, and of sacred images and relics, a decree. " * 3
        report = self.run_tool("--rights", "--write", replaced=[other])
        self.assertIn("NOT corrected", report)
        self.assertEqual(self.rows("SELECT license, notes FROM sources"), [
            ("Edition of 1947", "From a library | Rights: Edition of 1947 | Ingested from u")])
        self.assertEqual([r[0] for r in self.rows("SELECT content FROM content_units")], self.texts)

    def test_one_right_field_does_not_hide_the_other(self):
        for wrong in ("license = 'Edition of 1947'",
                      "notes = 'From a library | Rights: Edition of 1947 | Ingested from u'"):
            conn = sqlite3.connect(self.db)
            conn.execute("UPDATE sources SET license = 'Edition of 1920', "
                         "notes = 'From a library | Rights: Edition of 1920 | Ingested from u'")
            conn.execute(f"UPDATE sources SET {wrong}")
            conn.commit()
            conn.close()
            self.run_tool("--rights", "--remove", "--write")
            self.assertEqual(self.rows("SELECT license, notes FROM sources"), [
                ("Edition of 1920", "From a library | Rights: Edition of 1920 | Ingested from u")])


class UnitsFile(unittest.TestCase):
    def setUp(self):
        folder = TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.folder = Path(folder.name)
        self.path = self.folder / "work_units.json"

    def record(self, title, count):
        return {"title": title, "url": "https://example.test", "units": [{}] * count}

    def test_a_shorter_parse_does_not_replace_a_fuller_one(self):
        both = [self.record("Creed", 3), self.record("Canons", 2)]
        units_file.write(self.path, both)
        for fewer in ([self.record("Creed", 3)],
                      [self.record("Creed", 2), self.record("Canons", 2)]):
            with mock.patch("sys.stderr"), self.assertRaises(SystemExit):
                units_file.write(self.path, fewer)
            self.assertEqual(json.loads(self.path.read_text()), both)

    def test_fewer_can_be_asked_for(self):
        units_file.write(self.path, [self.record("Creed", 3)])
        with mock.patch.dict(os.environ, {"ALLOW_FEWER": "1"}):
            units_file.write(self.path, [self.record("Creed", 1)])
        self.assertEqual(len(json.loads(self.path.read_text())[0]["units"]), 1)
        with mock.patch.dict(os.environ, {"ALLOW_FEWER": "0"}), \
                mock.patch("sys.stderr"), self.assertRaises(SystemExit):
            units_file.write(self.path, [])

    def test_a_failed_download_leaves_nothing(self):
        part_way = [sys.executable, "-c",
                    "import sys; open(sys.argv[2], 'w').write('half'); sys.exit(18)"]
        result = units_file.download(part_way, self.folder / "page.txt")
        self.assertEqual(result.returncode, 18)
        self.assertEqual(list(self.folder.iterdir()), [])

    def test_a_kept_file_that_stops_halfway_is_not_whole(self):
        gutenberg = "*** START OF THE PROJECT GUTENBERG EBOOK NEEDS ***\nText"
        for name, half, whole in (
                ("page.json", '{"parse": {"wiki', '{"parse": {}}'),
                ("scan.pdf", "%PDF-1.4 half", "%PDF-1.4 all\n%%EOF\n"),
                ("book.txt", gutenberg,
                 gutenberg + "\n*** END OF THE PROJECT GUTENBERG EBOOK NEEDS ***"),
                ("scan.txt", "", "Text of a scan.")):
            path = self.folder / name
            self.assertFalse(units_file.is_whole(path))
            path.write_text(half)
            self.assertFalse(units_file.is_whole(path), name)
            path.write_text(whole)
            self.assertTrue(units_file.is_whole(path), name)

    def test_a_whole_download_is_kept(self):
        whole = [sys.executable, "-c",
                 "import sys; open(sys.argv[2], 'w').write('all of it')"]
        units_file.download(whole, self.folder / "page.txt")
        self.assertEqual([p.name for p in self.folder.iterdir()], ["page.txt"])


class AskingForPages(unittest.TestCase):
    def test_no_request_says_whose_it_is(self):
        self.assertEqual(units_file.USER_AGENT,
                         "council-corpus-tools/1.0 (offline theology corpus)")
        tools = Path(units_file.__file__).parent
        askers = [*tools.glob("ingest_*.py"), tools / "survey_ccel.py"]
        self.assertGreater(len(askers), 25)
        for path in askers:
            text = path.read_text(encoding="utf-8")
            self.assertNotIn("SpencerSmithSite", text, path.name)
            self.assertNotIn("contact via", text, path.name)


class KeepingToTheText(unittest.TestCase):
    def test_transcribers_notes_after_a_work_are_cut(self):
        body = "The last chapter.\n" * 200
        self.assertEqual(
            ingest_gutenberg.cut_end_matter(
                body + "\n* * * * *\n\nTranscriber's Notes:\n\nTypos were corrected."),
            body)

    def test_a_transcribers_note_without_a_heading_is_cut(self):
        body = "The last chapter.\n" * 200
        # As it stands at the end of Life and Times of David.
        note = ("\n\n       *       *       *       *       *\n\n"
                "Variations in spelling, punctuation and hyphenation have been retained\n"
                "except in obvious cases of typographical error.\n\n"
                "The cover for the eBook version of this book was created by the\n"
                "transcriber and is placed in the public domain.\n\n\n")
        self.assertEqual(ingest_gutenberg.cut_end_matter(body + note), body)

    def test_only_that_sentence_and_only_at_the_end_is_a_note(self):
        body = "The last chapter.\n" * 200
        sentence = ("Variations in spelling, punctuation and hyphenation have been "
                    "retained except in obvious cases of typographical error.\n")
        for text in (
                body + "Variations in spelling have been a trial to scholars.\n",
                body + "Variations in spelling, punctuation and hyphenation have been "
                       "retained by the elders.\n",
                body + "He wrote: " + sentence,
                body[:len(body) // 2] + "\n" + sentence + "\n" + body):
            self.assertEqual(ingest_gutenberg.cut_end_matter(text), text)

    def test_a_note_in_the_middle_cuts_nothing(self):
        body = ("A chapter.\n" * 50 + "\nTranscriber's note:\nA page is torn here.\n\n"
                + "The next chapter.\n" * 200)
        self.assertEqual(ingest_gutenberg.cut_end_matter(body), body)

    def test_control_characters_become_what_they_were_in_windows_1252(self):
        repair = ingest_gutenberg.repair_control_characters
        for broken, whole in (
                ("the Lord\x92s day", "the Lord\u2019s day"),
                ("He has said, \x91I will never leave thee",
                 "He has said, \u2018I will never leave thee"),
                ("in John i. 11\x9713", "in John i. 11\u201413"),
                # The hyphen beside a dash is the file's own, and stays.
                ("the work;\x97-most", "the work;\u2014-most")):
            self.assertEqual(repair(broken, "A Work"), whole)
            self.assertEqual(len(broken), len(whole))

    def test_text_without_control_characters_is_left_alone(self):
        text = ("George M\u00fcller had \u00a35 and 2\u00bd d., \u2018no more\u2019; "
                "\"it's enough\" -- he said.\r\n\tAmen.\u00a0")
        self.assertEqual(ingest_gutenberg.repair_control_characters(text, "A Work"), text)

    def test_a_control_character_with_no_meaning_is_refused(self):
        for char in "\x81\x8d\x8f\x90\x9d":
            with self.assertRaises(SystemExit) as refused:
                ingest_gutenberg.repair_control_characters(
                    f"The first line.\nHis enemies.{char}", "99 A Work")
            for said in ("99 A Work", f"U+{ord(char):04X}", "line 2", "His enemies."):
                self.assertIn(said, str(refused.exception))

    def test_the_brethren_are_repaired_before_they_are_parsed(self):
        line = "The Lord\x92s dealings with me, and what I gave: \u00a35.\n\n"
        with TemporaryDirectory() as folder:
            cache, path = Path(folder), Path(folder) / "units.json"
            (cache / "22034.txt").write_text(
                "This text is in the public domain.\n"
                "*** START OF THE PROJECT GUTENBERG EBOOK A NARRATIVE ***\n"
                + line * 200 +
                "*** END OF THE PROJECT GUTENBERG EBOOK A NARRATIVE ***\n",
                encoding="utf-8")
            with mock.patch.multiple(ingest_brethren, CACHE=cache, UNITS=path), \
                    mock.patch("builtins.print"):
                ingest_brethren.parse()
            text = path.read_text(encoding="utf-8")
            content = json.loads(text)[0]["units"][0]["content"]
        self.assertTrue(content.startswith(
            "The Lord\u2019s dealings with me, and what I gave: \u00a35."), content[:60])

    def test_smiths_types_are_repaired_before_they_are_parsed(self):
        line = "\x93In the beginning God created,\x94 is the Lord\x92s \x91word.\x92 "
        with TemporaryDirectory() as folder:
            cache, path = Path(folder), Path(folder) / "units.json"
            (cache / "smith_hw__types.txt").write_text(
                ccel_export("Old Testament Types and Teachings",
                            "Smith, Hannah Whitall (1832-1911)", line * 40),
                encoding="utf-8")
            with mock.patch.multiple(ingest_adventist_holiness, CACHE=cache, UNITS=path), \
                    mock.patch("builtins.print"):
                ingest_adventist_holiness.parse()
            content = json.loads(path.read_text(encoding="utf-8"))[0]["units"][0]["content"]
        self.assertTrue(content.startswith(
            "\u201cIn the beginning God created,\u201d is the Lord\u2019s "
            "\u2018word.\u2019"), content[:80])

    def parsed_reformation(self, name, title, creator, line):
        """The first passage of a work kept as `name`, and what was said."""
        with TemporaryDirectory() as folder:
            cache, path = Path(folder), Path(folder) / "units.json"
            (cache / name).write_text(ccel_export(title, creator, line * 40), encoding="utf-8")
            works = [entry for entry in ingest_reformation.WORKS
                     if name == f"{entry[0]}__{entry[1]}.txt"]
            with mock.patch.multiple(ingest_reformation, CACHE=cache, UNITS=path, WORKS=works), \
                    mock.patch("builtins.print"):
                ingest_reformation.parse()
            return json.loads(path.read_text(encoding="utf-8"))[0]["units"][0]["content"]

    def test_calvins_misread_quotation_mark_is_one_character(self):
        content = self.parsed_reformation(
            "calvin__calcom08.txt", "Commentary on Psalms - Volume 1",
            "Calvin, John (1509-1564)",
            'he "rules in the midst of his enemies.\u00e2\x80\x9d The word \u00e2me stays. ')
        self.assertTrue(content.startswith(
            'he "rules in the midst of his enemies.\u201d The word \u00e2me stays.'),
            content[:80])

    def test_spurgeons_dashes_are_repaired_before_they_are_parsed(self):
        content = self.parsed_reformation(
            "spurgeon__sermons31.txt", "Spurgeon's Sermons Volume 31: 1885",
            "Spurgeon, Charles Haddon (1834-1892)",
            "It is a great change\x97a very great one--in his condition. ")
        self.assertTrue(content.startswith(
            "It is a great change\u2014a very great one--in his condition."), content[:80])

    def test_spurgeons_latin_has_its_letter_and_not_a_florin_sign(self):
        content = self.parsed_reformation(
            "spurgeon__sermons18.txt", "Spurgeon's Sermons Volume 18: 1872",
            "Spurgeon, Charles Haddon (1834-1892)",
            "It was, as the law writers say, 'In form\x83 pauperis,' after the style. ")
        self.assertIn("'In form\u00e2 pauperis,'", content)
        # As CCEL's file has it, broken over two lines, and in the other place too.
        for wrapped in ("In\n   form\x83 pauperis", "In form\x83\r\n   pauperis"):
            content = self.parsed_reformation(
                "spurgeon__sermons18.txt", "Spurgeon's Sermons Volume 18: 1872",
                "Spurgeon, Charles Haddon (1834-1892)",
                f"It was, as the law writers say, '{wrapped},' after the style. ")
            self.assertIn("'In form\u00e2 pauperis,'", " ".join(content.split()))
            self.assertNotIn("\u0192", content)

    def test_a_repair_that_finds_nothing_to_repair_stops_the_parse(self):
        with self.assertRaises(SystemExit):
            self.parsed_reformation(
                "spurgeon__sermons18.txt", "Spurgeon's Sermons Volume 18: 1872",
                "Spurgeon, Charles Haddon (1834-1892)",
                "It was, as the law writers say, 'In form\u0192 pauperis,' after the style. ")

    def test_a_work_with_no_page_stops_the_parse(self):
        with TemporaryDirectory() as folder:
            cache, path = Path(folder), Path(folder) / "units.json"
            (cache / "spurgeon__sermons31.txt").write_text(ccel_export(
                "Spurgeon's Sermons Volume 31: 1885", "Spurgeon, Charles Haddon (1834-1892)",
                "It is a great change. " * 200), encoding="utf-8")
            with mock.patch.multiple(ingest_reformation, CACHE=cache, UNITS=path), \
                    mock.patch("builtins.print"):
                with mock.patch.dict(os.environ, {"ALLOW_FEWER": "0"}), \
                        self.assertRaises(SystemExit):
                    ingest_reformation.parse()
                self.assertFalse(path.exists())
                with mock.patch.dict(os.environ, {"ALLOW_FEWER": "1"}):
                    ingest_reformation.parse()
                self.assertEqual(len(json.loads(path.read_text(encoding="utf-8"))), 1)

    def test_gutenbergs_plainer_brethren_files_are_refused(self):
        def parse(number, line):
            with TemporaryDirectory() as folder:
                cache, path = Path(folder), Path(folder) / "units.json"
                # A pound sign outside the work is no sign of the better version.
                (cache / f"{number}.txt").write_text(
                    "This text is in the public domain. £\n"
                    "*** START OF THE PROJECT GUTENBERG EBOOK A WORK ***\n"
                    + line * 200 +
                    "*** END OF THE PROJECT GUTENBERG EBOOK A WORK ***\n£\n",
                    encoding="utf-8")
                with mock.patch.multiple(ingest_brethren, CACHE=cache, UNITS=path), \
                        mock.patch("builtins.print"):
                    ingest_brethren.parse()
                return path.exists()

        good = "A brother gave me £5. for the Orphans, in answer to prayer.\n\n"
        plain = good.replace("£", "L")
        for number in (20379, 22034, 20245, 24293):
            self.assertTrue(parse(number, good), number)
            with self.assertRaises(SystemExit) as refused:
                parse(number, plain)
            self.assertIn(f"{number}.txt", str(refused.exception))
            self.assertIn("30 August 2026", str(refused.exception))
        # The others never had one to lose.
        self.assertTrue(parse(40515, plain))

    def test_an_unclosed_bracket_takes_nothing_and_is_reported(self):
        for text in ("Before.\n[Illustration: A church\nThe chapter goes on.\n",
                     "Before. [Illustration: A church and the chapter goes on."):
            log = []
            self.assertEqual(
                gutenberg_structure.drop_bracketed(text, "Illustration", log), text)
            self.assertEqual(len(log), 1)
            self.assertIn("A church", log[0][1])
        # One after it that does close still goes.
        self.assertEqual(
            gutenberg_structure.drop_bracketed(
                "a [Illustration: b [c] d] e [Illustration: f", "Illustration"),
            "a  e [Illustration: f")

    def test_an_author_is_matched_by_name_and_not_by_part_of_one(self):
        agrees = ingest_wikisource.author_agrees
        for claimed, stated in (
                ("Pope Leo XIII", "Leo XIII"), ("Jan Hus", "Jan Hus"),
                ("John Amos Comenius", "Johan Amos Comenius"),
                ("Thomas Campbell", "T. Campbell"),
                ("George Percy Badger", "George Percy Badger")):
            self.assertTrue(agrees(claimed, stated), (claimed, stated))
        for claimed, stated in (
                ("Thomas Campbell", "Alexander Campbell"),
                ("Pope Leo XIII", "John XIII"), ("Pope Leo XIII", "Leo XII"),
                ("Jan Hus", "William Huskisson"),
                ("Alexander Campbell", "Arthur Schopenhauer"),
                ("Menno Simons", None)):
            self.assertFalse(agrees(claimed, stated), (claimed, stated))
        # Nothing claimed is nothing to check.
        self.assertTrue(agrees(None, None))

    def test_a_bible_whose_licence_page_does_not_say_so_is_refused(self):
        def archive(**pages):
            made = io.BytesIO()
            with zipfile.ZipFile(made, "w") as zf:
                for name, text in pages.items():
                    zf.writestr(name.replace("_", "."), text)
            return zipfile.ZipFile(made)

        ingest_usfm.check_licence(archive(
            copr_htm="<p>This Bible is in the <b>Public\nDomain</b>. "
                     "That means that it is not copyrighted.</p>"))
        ingest_usfm.check_licence(archive(
            copr_htm="This Bible is not copyrighted and is in the public domain."))
        ingest_usfm.check_licence(archive(
            copr_htm="<title>Copyright</title><h1>American Standard Version</h1>"
                     "<p>Public Domain</p>"), ingest_usfm.names_of("eng-asv"))
        for page in ("Public Domain", "<h1>Copyright</h1><p>Public Domain</p>",
                     "<h1>Holy Bible</h1><p>Public Domain</p>",
                     "<h1>American Standard Version</h1><p>Public Domain</p>",
                     "It is in the public domain.",
                     *(f"This Bible is in the public domain. {limit}" for limit in (
                         "This does not apply to this translation.",
                         "That is not true of this edition.",
                         "This applies to the original of 1901.",
                         "It covers only the New Testament.",
                         "The notes are excluded.", "This page is outdated.",
                         "You may not copy it without asking for permission.",
                         "Do not use it outside the United States.",
                         "If you live in another country, its rights are held there.",
                         # Words no list of refusals would have thought of.
                         "Commercial use is prohibited.",
                         "Permission is required for redistribution.",
                         "This claim is disputed.",
                         "This statement is limited to the Old Testament.",
                         "Ask the publisher first.", "Personal study only.",
                         "Royalties are due on printed copies.",
                         "The New Testament belongs to another society.",
                         "See the terms of use.", "Copyright 2020 by a society.",
                         "All we ask is that you pay for each copy.",
                         "That means that it is not copyrighted in some countries.",
                         # Even what gives another thing away needs reading.
                         "The original is in the public domain.")),
                     "This Bible is in the public domain in Canada.",
                     "This Bible is in the public domain for personal use.",
                     "This Bible is in the public domain as of 1 January 2990.",
                     "This Bible is in the public domain since the New Testament is.",
                     "This Bible was in the public domain.",
                     "This Bible has been dedicated partly to the public domain.",
                     "This Bible is a public domain translation with new notes.",
                     "This Bible is a public domain text in some countries."):
            self.assertFalse(ingest_usfm.states_public_domain(
                page, ingest_usfm.names_of("eng-web")), page)
        for refused in (
                archive(GEN_usfm="x"),
                archive(copr_htm="Creative Commons Attribution-ShareAlike"),
                archive(copr_htm="This translation is not in the public domain."),
                archive(copr_htm="This isn&#8217;t in the public domain."),
                archive(copr_htm="No part of it is in the public domain."),
                archive(copr_htm="Public domain status does not apply to this translation."),
                archive(copr_htm="This translation is copyrighted. The original is in "
                                 "the public domain."),
                archive(copr_htm="The original is in the public domain."),
                archive(copr_htm="Parts of it are in the public domain."),
                archive(copr_htm="In the public domain. Copyright 2020, all rights reserved."),
                archive(copr_htm="The illustrations are in the public domain. Translation "
                                 "rights retained."),
                archive(copr_htm="The illustrations are in the public domain."),
                archive(copr_htm="<h2>Maps</h2><p>Public Domain</p>"),
                archive(copr_htm="The maps in this Bible are in the public domain."),
                archive(copr_htm="The cover is by a friend. It is in the public domain."),
                archive(copr_htm="Public domain status is disputed."),
                archive(copr_htm="This Bible is in the public domain. Its public domain "
                                 "status is disputed in the UK."),
                archive(copr_htm="This Bible is based on a public domain translation."),
                archive(copr_htm="This Bible quotes a work that is in the public domain."),
                archive(copr_htm="Another Bible is in the public domain."),
                archive(copr_htm="This Bible is in the public domain. The publisher retains "
                                 "all other rights.")):
            with self.assertRaises(SystemExit):
                ingest_usfm.check_licence(refused)
        # Every page has to say so, and whoever reads the refusal is shown why.
        with self.assertRaises(SystemExit) as stopped:
            ingest_usfm.check_licence(archive(
                copr_htm="This Bible is in the public domain.",
                license_htm="This Bible is in the public domain. Ask the publisher first."))
        self.assertIn("license.htm", str(stopped.exception))
        self.assertIn("- ask the publisher first", str(stopped.exception))
        self.assertNotIn("- this bible", str(stopped.exception))

    def test_a_dedication_counts_from_its_date(self):
        class Clock(date):
            @classmethod
            def today(cls):
                return cls(2026, 12, 23)

        with mock.patch.object(ingest_usfm, "date", Clock):
            for given in ("on December 31, 2026", "on 24 December 2026", "on January 1, 2027",
                          "as of 31 December 2026", "since December 2026", "in 2026", "in 2027",
                          "on February 30, 2023", "on 31 April 2023", "on April 0, 2023",
                          "on 29 February 2023", "on 3 April 4, 2023", "in 0000"):
                self.assertFalse(ingest_usfm.states_public_domain(
                    f"This Bible is hereby dedicated to the public domain {given}."), given)
            for given in ("on December 23, 2026", "on 23 December 2026",
                          "since November 2026", "in 2025", "on 29 February 2024",
                          "on April 30th, 2023", "as of 1st of May 2020", "in April 2023", ""):
                self.assertTrue(ingest_usfm.states_public_domain(
                    f"This Bible is hereby dedicated to the public domain {given}."), given)

    def test_a_bible_is_known_by_its_own_name(self):
        said = {
            "eng-web": "The World English Bible (WEB) is a Public Domain (no copyright) Modern "
                       "English translation of the Holy Bible.",
            "eng-asv": "<h1>The Holy Bible</h1><h2>American Standard Version</h2><p>Public Domain</p>",
            "bsb": "The Holy Bible, Berean Standard Bible, BSB is produced in cooperation with "
                   "Bible Hub, Discovery Bible, OpenBible.com, and the Berean Bible Translation "
                   "Committee. This text of God\u2019s Word has been dedicated to the public domain.",
        }
        for edition, page in said.items():
            names = ingest_usfm.names_of(edition)
            self.assertTrue(ingest_usfm.states_public_domain(page, names), edition)
        self.assertTrue(ingest_usfm.states_public_domain(
            "The World English Bible\u2122 is in the Public Domain.", ingest_usfm.names_of("eng-web")))
        for given in ("on April 30, 2023", "as of 30 April 2023", "in 2023", "worldwide"):
            self.assertTrue(ingest_usfm.states_public_domain(
                f"This text has been dedicated to the public domain {given}."), given)
        # What it asks of others is no limit to it.
        self.assertTrue(ingest_usfm.states_public_domain(
            "<title>World English Bible</title><p>Public Domain</p><p>You do not need to ask for "
            "permission to copy it. All we ask is that if you change the actual text in any way, "
            "you not call the result the World English Bible.</p>", ingest_usfm.names_of("eng-web")))
        self.assertFalse(ingest_usfm.states_public_domain(
            "The World English Bible is in the Public Domain.", ingest_usfm.names_of("eng-asv")))

    def summa_page(self, question, articles=2):
        return (f"<h1>Question {question}. A title</h1><p>Second and Revised Edition, "
                "1920</p>" + "".join(
                    f'<h2 id="article{n}">Article {n}. Whether?</h2><p>{"Objection. " * 30}</p>'
                    for n in range(1, articles + 1)))

    def test_a_question_missing_from_the_summa_stops_the_parse(self):
        with TemporaryDirectory() as folder:
            folder = Path(folder)
            for question in (1, 2, 3):
                (folder / f"1{question:03d}.htm").write_text(self.summa_page(question))
            parts = [(1, "Prima Pars", 3, "Summa Theologiae: Prima Pars")]
            out = folder / "units.json"
            with mock.patch.multiple(ingest_summa, CACHE=folder, UNITS=out, PARTS=parts), \
                    mock.patch.object(sys, "argv", ["ingest_summa.py", "parse"]), \
                    mock.patch.dict(os.environ, {"ALLOW_FEWER": "1"}), \
                    mock.patch("sys.stderr"), mock.patch("builtins.print"):
                ingest_summa.main()
                self.assertEqual(len(json.loads(out.read_text())[0]["units"]), 6)
                out.unlink()
                # One that didn't download, one that came without its articles,
                # and one whose last article is cut to nothing.
                page = folder / "1002.htm"
                for body in (None, "<h1>Question 2. A title</h1> Second and Revised "
                                   "Edition, 1920",
                             self.summa_page(2, 1) + '<h2 id="article2">Article 2. Whether?</h2><p>Obj'):
                    page.unlink(missing_ok=True)
                    if body:
                        page.write_text(body)
                    with self.assertRaises(SystemExit):
                        ingest_summa.main()
                    self.assertFalse(out.exists())
                # Every article there, but one of them twice, or out of order,
                # or one short of the list at the top of the page.
                heading = '<h2 id="article{0}">Article {0}. Whether?</h2><p>' + "Objection. " * 30 + "</p>"
                top = self.summa_page(2, 0)
                for body in (top + "".join(heading.format(n) for n in (1, 1, 2)),
                             top + "".join(heading.format(n) for n in (2, 1)),
                             top + '<li><a href="#article3">Third</a></li>'
                             + "".join(heading.format(n) for n in (1, 2))):
                    page.write_text(body)
                    with self.assertRaises(SystemExit):
                        ingest_summa.main()
                    self.assertFalse(out.exists())
                # An article that links to a later one, of its own question or
                # of another, is not a list that promises it.
                page.write_text(self.summa_page(2, 2).replace(
                    "Objection. ", 'As said in <a href="#article72">Article 72</a>. ', 1))
                ingest_summa.main()
                out.unlink()
                # And one short of what was found before.
                page.write_text(self.summa_page(2, 3))
                ingest_summa.main()
                page.write_text(self.summa_page(2, 2))
                before = out.read_text()
                with self.assertRaises(SystemExit):
                    ingest_summa.main()
                self.assertEqual(out.read_text(), before)

    def test_a_book_of_needs_that_stops_short_is_refused(self):
        whole = ("*** START OF THE PROJECT GUTENBERG EBOOK NEEDS ***\npublic domain\n\n"
                 + "".join(f"_Chapter {n}._\n\nTHE PRAYER\n\n{'We pray. ' * 20}\n\n"
                           for n in ingest_orthodox.NEEDS_CHAPTERS)
                 + "APPENDIX.\n\n[Illustration]\n\n" + "The office begins. " * 40)
        end = "\n\n*** END OF THE PROJECT GUTENBERG EBOOK NEEDS ***"
        with mock.patch("builtins.print"):
            self.assertTrue(ingest_orthodox.parse_book_of_needs(whole + end)["units"])
            with self.assertRaises(SystemExit):
                ingest_orthodox.parse_book_of_needs(whole[:-7])

    def test_a_work_whose_opening_is_not_found_has_none(self):
        self.assertIsNone(ingest_archive.opening_at(["Title page", "Text"], "Preface"))
        self.assertEqual(ingest_archive.opening_at(["Preface 5", "PREFACE"], "Preface"), 1)

    def test_two_articles_printed_together_stay_together(self):
        joined = ingest_schaff.join([
            {"number": 19, "title": "Article XIX — Of Sin", "content": "a"},
            {"number": 20, "title": "Article XX — Of Works", "content": "b"},
            {"number": 21, "title": "Article XXI — Of Grace", "content": "c"},
            {"number": 22, "title": "Article XXII — Of Hope", "content": "d"},
        ], 20, 21)
        self.assertEqual([u["number"] for u in joined], [19, 20, 22])
        self.assertEqual(joined[1]["title"],
                         "Articles XX and XXI — Of Works; Of Grace")
        self.assertIn("Article XXI — Of Grace\n\nc", joined[1]["content"])

    def test_naming_the_next_work_does_not_cut_a_document_short(self):
        text = ("Contents\nFirst Creed\nSecond Creed\n\n"
                f"First Creed\nQuestion 1\n{FAITH}\nQuestion 2\n{SIN}\n\n"
                f"Second Creed\nQuestion 1\n{THANKS}\nEND")
        document = {"start": "First Creed", "unit_re": r"^Question (\d+)$"}
        carved = ingest_ccel.carve(text, document, "Second Creed", "END")
        self.assertEqual([u["title"] for u in carved], ["Question 1", "Question 2"])
        self.assertNotIn("misery", carved[1]["content"].split("miseries")[1])


class CorrectingPublishedTexts(unittest.TestCase):
    """`correct_published_texts.sh`, with every command it runs stood in for."""

    STAGES = ["check", "report", "write", "session-22", "rest", "packs", "index"]

    def setUp(self):
        folder = TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.root = Path(folder.name)
        for name in ("tools", "assets", "bin", ".venv/bin"):
            (self.root / name).mkdir(parents=True)
        shutil.copy(Path(__file__).with_name("correct_published_texts.sh"), self.root / "tools")
        (self.root / "live.db").touch()
        (self.root / "tools/data").mkdir()
        (self.root / "tools/data/reformation_units.json").touch()
        self.log = self.root / "log"
        # What the corpus holds: as the live one, then without Trent's 28, then
        # with Session 22.
        (self.root / "count").write_text("900|500|40")
        stub = """#!/bin/sh
line="$(basename "$0") $*"
case "$line" in "python3 -c "*) line="python3 -c";; esac
echo "$line" >> "$ROOT/log"
case "$line" in $FAIL) exit 7;; esac
case "$line" in
  sqlite3*live.db*) echo "900|500|40";;
  sqlite3*) cat "$ROOT/count";;
  "python3 -c") echo "${LEDGER:-900}";;
  *correct_in_place.py*--write*) echo "900|472|40" > "$ROOT/count";;
  *load_ccel.py*) echo "906|478|41" > "$ROOT/count";;
esac
"""
        for name in ("bin/python3", "bin/sqlite3", "bin/git", ".venv/bin/python"):
            (self.root / name).write_text(stub)
            (self.root / name).chmod(0o755)

    def run_stage(self, stage, fail="nothing", **env):
        self.log.write_text("")
        done = subprocess.run(
            ["bash", str(self.root / "tools/correct_published_texts.sh"), stage],
            capture_output=True, text=True, env={
                "PATH": f"{self.root / 'bin'}:/usr/bin:/bin", "ROOT": str(self.root),
                "LIVE": str(self.root / "live.db"), "FAIL": fail, **env})
        return done.returncode, self.log.read_text().splitlines()

    def test_the_stages_run_in_order(self):
        for stage in self.STAGES:
            self.assertEqual(self.run_stage(stage)[0], 0, stage)

    def test_nothing_runs_after_a_failure_or_before_its_turn(self):
        for i, stage in enumerate(self.STAGES):
            held = (self.root / "count").read_text()
            code, ran = self.run_stage(stage)
            self.assertEqual(code, 0, stage)
            after = (self.root / "count").read_text()
            for n, command in enumerate(ran):
                if command.startswith(("sqlite3", "git", "python3 -c")) or ran.index(command) != n:
                    continue
                (self.root / "count").write_text(held)
                code, again = self.run_stage(stage, fail=command.replace("[", "?"))
                self.assertNotEqual(code, 0, command)
                rest = [line for line in again[n + 1:] if not line.startswith("git checkout")]
                self.assertEqual(rest, [], command)
                for later in self.STAGES[i + 1:]:
                    code, ran_later = self.run_stage(later)
                    self.assertNotEqual((code, later), (0, later))
                    self.assertEqual(ran_later, [])
            (self.root / "count").write_text(held)
            self.assertEqual(self.run_stage(stage)[0], 0)
            self.assertEqual((self.root / "count").read_text(), after)

    def test_a_wrong_ledger_or_another_corpus_stops_it(self):
        self.assertNotEqual(self.run_stage("check", LEDGER="800")[0], 0)
        self.assertNotEqual(self.run_stage("report")[0], 0)
        (self.root / "count").write_text("900|499|40")
        self.assertNotEqual(self.run_stage("check")[0], 0)

    def test_nothing_starts_without_the_units_file_that_is_not_in_git(self):
        kept = self.root / "tools/data/reformation_units.json"
        elsewhere = kept.rename(self.root / "repaired.json")
        code, ran = self.run_stage("check")
        self.assertNotEqual((code, ran), (0, ran))
        self.assertEqual(ran, [])
        code, ran = self.run_stage("check", REFORMATION=str(elsewhere))
        self.assertEqual(code, 0)
        self.assertTrue(any(str(elsewhere) in line for line in ran))

    def test_every_units_file_is_repaired_before_the_corpus_is_touched(self):
        """With the real Python: a control character, or an erratum left out."""
        tools = self.root / "tools"
        shutil.copy(Path(__file__).with_name("apply_errata.py"), tools)
        script = (tools / "correct_published_texts.sh").read_text()
        names = re.search(r"for name in ([^;]*)", script).group(1).replace("\\", " ").split()
        self.assertIn("adventist_holiness", names)
        for name in [*names, "reformation"]:
            (tools / "data" / f"{name}_units.json").write_text("[]")
        (tools / "data/catechism_errata.json").write_text(json.dumps({"sources": [{
            "slug": "a", "title": "A", "url": "u",
            "fixes": [{"q": "1", "old": "dump images", "new": "dumb images"}]}]}))
        (self.root / "bin/python3").write_text(f"#!/bin/sh\nexec {sys.executable} \"$@\"\n")
        (tools / "data/id_ledger.json").write_text('{"maxUnitId": 900}')
        for name in ("adventist_holiness", "reformation"):
            for text, ready in (("dumb images, the Lord\x92s day", False),
                                ("dumb images, in form\u0192", False),
                                ("dump images, the Lord\u2019s day", False),
                                ("dumb images, the Lord\u2019s day", True)):
                (tools / "data" / f"{name}_units.json").write_text(json.dumps(
                    [{"title": "A", "url": "u", "units": [{"title": "1", "content": text}]}]))
                self.assertEqual(self.run_stage("check")[0] == 0, ready, (name, text))

    def test_only_the_changes_that_were_read_are_written(self):
        for stage in ("check", "report"):
            self.assertEqual(self.run_stage(stage)[0], 0)
        code, ran = self.run_stage("write")
        self.assertEqual(code, 0)
        reported = ".cache/text-corrections/changes.json"
        written = [line for line in ran if "--write" in line]
        self.assertEqual(len(written), 1)
        self.assertIn(f"--approved {reported} ", written[0])
        # The tool refuses anything else, and the stage stops with it.
        self.assertNotEqual(self.run_stage("write", fail="*--approved*")[0], 0)
        self.assertNotEqual(self.run_stage("session-22")[0], 0)

    def test_the_bundled_library_goes_back_when_the_build_fails(self):
        for stage in self.STAGES[:5]:
            self.run_stage(stage)
        code, ran = self.run_stage("packs", fail="*build_packs.py*")
        self.assertNotEqual(code, 0)
        self.assertEqual(ran[-1], "git checkout -- assets/theology.db.gz")


class Loading(unittest.TestCase):
    def test_no_ledger_is_not_an_empty_one(self):
        with self.assertRaises(SystemExit):
            load_ccel.published_mark(Path("/nowhere/id_ledger.json"))

    def test_withdrawn_traditions_are_left_out(self):
        kept = {"title": "Dordrecht Confession", "tradition": "Anabaptist"}
        out = {"title": "An Apology", "tradition": "Quaker"}
        withdrawn = load_ccel.withdrawn_traditions()
        with mock.patch("builtins.print"):
            self.assertEqual(load_ccel.without_withdrawn([kept, out], withdrawn), [kept])

    def test_a_deleted_source_leaves_nothing_behind(self):
        conn = sqlite3.connect(":memory:")
        conn.executescript("""
            CREATE TABLE sources(id INTEGER PRIMARY KEY);
            CREATE TABLE content_units(id INTEGER PRIMARY KEY, source_id INTEGER);
            CREATE TABLE content_tags(content_unit_id INTEGER);
            CREATE TABLE content_chunks(id INTEGER PRIMARY KEY, content_unit_id INTEGER);
            CREATE TABLE chunk_embeddings(chunk_id INTEGER);
            CREATE TABLE search_embedding_inputs(chunk_id INTEGER);
            INSERT INTO sources VALUES (1), (2);
            INSERT INTO content_units VALUES (10, 1), (20, 2);
            INSERT INTO content_tags VALUES (10), (20);
            INSERT INTO content_chunks VALUES (100, 10), (200, 20);
            INSERT INTO chunk_embeddings VALUES (100), (200);
            INSERT INTO search_embedding_inputs VALUES (100), (200);
        """)
        load_ccel.delete_source(conn, 1)
        for table in ("sources", "content_units", "content_tags", "content_chunks",
                      "chunk_embeddings", "search_embedding_inputs"):
            left = conn.execute(f"SELECT * FROM {table}").fetchall()
            self.assertEqual(len(left), 1, table)
            self.assertIn(left[0][0], (2, 20, 200), table)
        conn.close()

    def test_a_second_build_adds_nothing(self):
        conn = sqlite3.connect(":memory:")
        conn.execute("CREATE TABLE sources(source_url TEXT, title TEXT)")
        conn.execute("INSERT INTO sources VALUES ('u', 'Creed')")
        works = [{"url": "u", "title": "Creed"}, {"url": "u", "title": "Canons"}]
        self.assertEqual(build_corpus.not_held(conn, works), works[1:])
        conn.close()

    def test_a_work_under_a_corrected_title_is_not_added_again(self):
        entry = ingest_newadvent.corrected_credits()["0802"]
        url = f"{ingest_newadvent.BASE}0802.htm"
        works = [{"url": url, "title": entry[key]["title"]} for key in ("was", "now")]
        for held in works:
            conn = sqlite3.connect(":memory:")
            conn.execute("CREATE TABLE sources(source_url TEXT, title TEXT)")
            self.assertEqual(build_corpus.not_held(conn, works), works)
            conn.execute("INSERT INTO sources VALUES (:url, :title)", held)
            self.assertEqual(build_corpus.not_held(conn, works), [])
            other = [{"url": url, "title": "Another work"}, {"url": "v", "title": "Excerpts"}]
            self.assertEqual(build_corpus.not_held(conn, other), other)
            conn.close()

    def test_another_work_at_a_held_address_is_added_on_its_own(self):
        """Trent's Session 22 came later, alone, and from the decrees' address."""
        conn = sqlite3.connect(":memory:")
        conn.execute("CREATE TABLE sources(source_url TEXT, title TEXT)")
        conn.execute("INSERT INTO sources VALUES ('u', 'The Canons and Decrees')")
        works = [{"url": "u", "title": "Session 22"}]
        self.assertEqual(build_corpus.not_held(conn, works), works)
        conn.close()


class Credits(unittest.TestCase):
    """A work's title and author put right, and nothing else about it."""

    URL = "https://www.newadvent.org/fathers/0802.htm"

    def setUp(self):
        self.entry = ingest_newadvent.corrected_credits()["0802"]
        self.conn = sqlite3.connect(":memory:")
        self.addCleanup(self.conn.close)
        self.conn.execute("CREATE TABLE sources(id INTEGER PRIMARY KEY, title TEXT, "
                          "slug TEXT, author TEXT, source_url TEXT)")
        self.conn.execute("INSERT INTO sources VALUES (876, 'Excerpts', "
                          "'excerpts-theodotus', 'Theodotus', ?)", (self.URL,))

    def plan(self):
        return correct_credits.plan(self.conn, {"0802": self.entry})

    def test_the_manifest_keeps_what_new_advent_prints(self):
        printed = {w["id"]: w for w in json.loads(
            ingest_newadvent.MANIFEST.read_text(encoding="utf-8"))}
        for work_id, entry in ingest_newadvent.corrected_credits().items():
            self.assertEqual({key: printed[work_id][key] for key in entry["was"]},
                             entry["was"])
            self.assertEqual(entry["was"].keys(), entry["now"].keys())

    def test_the_units_file_has_the_corrected_credit_and_the_old_unit_titles(self):
        works = {w["work_id"]: w for w in json.loads(
            ingest_newadvent.UNITS.read_text(encoding="utf-8"))}
        for work_id, entry in ingest_newadvent.corrected_credits().items():
            self.assertEqual({key: works[work_id][key] for key in entry["now"]},
                             entry["now"])
        self.assertEqual([u["title"] for u in works["0802"]["units"]],
                         [f"Excerpts \u2014 {n}" for n in range(1, 14)])

    def test_a_parse_corrects_the_credit_and_leaves_the_units(self):
        record = {"work_id": "0802", **self.entry["was"], "url": self.URL,
                  "units": [{"number": 1, "title": "Excerpts \u2014 1", "content": "I."}]}
        fixed = ingest_newadvent.with_corrected_credit(record, {"0802": self.entry})
        self.assertEqual(fixed, {**record, **self.entry["now"]})
        other = {**record, "work_id": "0803"}
        self.assertIs(ingest_newadvent.with_corrected_credit(other, {"0802": self.entry}),
                      other)

    def test_a_parse_stops_when_new_advent_says_something_else(self):
        record = {"work_id": "0802", "title": "Eclogues", "author": "Clement", "units": []}
        with self.assertRaises(SystemExit):
            ingest_newadvent.with_corrected_credit(record, {"0802": self.entry})

    def test_the_corpus_is_corrected_once_and_in_two_columns(self):
        with TemporaryDirectory() as folder:
            path = Path(folder) / "corpus.db"
            self.conn.commit()
            copy = sqlite3.connect(path)
            self.conn.backup(copy)
            copy.close()

            def run(*args):
                with mock.patch.object(sys, "argv", ["x", "--db", str(path), *args]), \
                        mock.patch("builtins.print"):
                    correct_credits.main()
                conn = sqlite3.connect(path)
                rows = conn.execute("SELECT * FROM sources").fetchall()
                conn.close()
                return rows

            before = self.conn.execute("SELECT * FROM sources").fetchall()
            now = self.entry["now"]
            after = [(876, now["title"], "excerpts-theodotus", now["author"], self.URL)]
            self.assertEqual(run(), before)
            self.assertEqual(run("--write"), after)
            self.assertEqual(run("--write"), after)

    def test_a_credit_it_does_not_expect_is_left_alone(self):
        self.conn.execute("UPDATE sources SET author = 'Someone else'")
        changes, problems = self.plan()
        self.assertEqual((changes, len(problems)), ([], 1))
        self.conn.execute("DELETE FROM sources")
        changes, problems = self.plan()
        self.assertEqual((changes, len(problems)), ([], 1))

    def test_the_work_moves_pack_and_the_ledger_knows_from_where(self):
        """The Clement pack takes it by its author. A reader who holds the other
        pack would be given the same rows twice, so the ledger has to say where
        the work was for the build to raise the id space."""
        fragments, collections, _ = build_packs.load_config()
        self.conn.execute("CREATE TABLE traditions(id INTEGER PRIMARY KEY, slug TEXT)")
        self.conn.execute("INSERT INTO traditions VALUES (10, 'early-church')")
        self.conn.execute("ALTER TABLE sources ADD COLUMN tradition_id INTEGER DEFAULT 10")
        was = build_packs.assign_sources(self.conn, fragments)[876]
        self.conn.execute("UPDATE sources SET author = ?", (self.entry["now"]["author"],))
        now = build_packs.assign_sources(self.conn, fragments)[876]
        self.assertEqual((was, now), ("f-fathers-rest", "f-clement-alexandria"))
        # The id space is raised by the build that moves the work, which records
        # the new pack in the same write. The new one without it would hide the
        # move from that build.
        ledger = json.loads(build_packs.LEDGER_PATH.read_text())
        self.assertEqual(ledger["sources"]["876"].get("fragment"),
                         was if ledger["idSpace"] < 5 else now)
        # Whoever has the old pack has the new one too, so nobody loses the work.
        for collection in collections:
            if was in collection["fragments"]:
                self.assertIn(now, collection["fragments"], collection["id"])


class AuthorDates(unittest.TestCase):
    """The dates on an author's page are the source's own, "c." and all."""

    def test_as_printed_and_only_for_authors_asked_about(self):
        dates = build_packs.author_dates(
            {"Eusebius of Caesarea", "Vincent of L\u00e9rins", "John Calvin"})
        self.assertEqual(dates, {
            "Eusebius of Caesarea": "c. 265\u2013c. 340",
            "Vincent of L\u00e9rins": "d. c. 450",
        })

    def test_the_bundled_catalogue_carries_them(self):
        catalogue = json.loads(build_packs.CATALOGUE_PATH.read_text())
        authors = {author for part in catalogue["fragments"].values()
                   for author in part["authors"]}
        self.assertEqual(catalogue["authorDates"],
                         build_packs.author_dates(authors))


class AuthorDescriptions(unittest.TestCase):
    """Council's own notes on the authors."""

    def setUp(self):
        self.catalogue = json.loads(build_packs.CATALOGUE_PATH.read_text())
        self.notes = json.loads(
            build_packs.AUTHOR_DESCRIPTIONS_PATH.read_text(encoding="utf-8")
        )["authors"]

    def test_only_for_authors_asked_about(self):
        self.assertEqual(
            list(build_packs.author_descriptions({"Mathetes", "Nobody"})),
            ["Mathetes"])

    def test_every_author_today_has_one(self):
        credited = {author for part in self.catalogue["fragments"].values()
                    for author in part["authors"]}
        self.assertEqual(
            credited - build_packs.NOT_AUTHORS - set(self.notes), set())

    def test_each_is_brief(self):
        for author, note in self.notes.items():
            self.assertLessEqual(len(note["text"]), 320, author)

    def test_the_bundled_catalogue_carries_every_one(self):
        # A name the library no longer credits would leave its note unseen.
        self.assertEqual(
            self.catalogue["authorDescriptions"],
            {author: note["text"] for author, note in self.notes.items()})

    def test_each_says_where_it_was_checked(self):
        for author, note in self.notes.items():
            self.assertTrue(note["checked"], author)


class Packs(unittest.TestCase):
    def setUp(self):
        self.conn = sqlite3.connect(":memory:")
        self.addCleanup(self.conn.close)
        self.conn.executescript("""
            CREATE TABLE sources(id INTEGER PRIMARY KEY, source_url TEXT, title TEXT);
            CREATE TABLE content_units(id INTEGER PRIMARY KEY, source_id INTEGER,
                                       content TEXT);
            INSERT INTO sources VALUES (1, 'https://example.test/a', 'Creed'),
                                       (2, 'https://example.test/b', 'Canons');
            INSERT INTO content_units VALUES (10, 1, 'one'), (20, 2, 'two');
        """)
        self.before = build_packs.current_ledger(self.conn) | {
            "idSpace": 4, "maxUnitId": 20}

    def vanished(self):
        return build_packs.vanished_sources(
            self.before, build_packs.current_ledger(self.conn))

    def test_a_work_gone_from_the_corpus_is_named(self):
        self.assertEqual(self.vanished(), [])
        self.conn.execute("DELETE FROM content_units WHERE source_id = 2")
        self.assertEqual(self.vanished(), [("2", "Canons")])
        after = build_packs.current_ledger(self.conn)
        with mock.patch("builtins.print"):
            self.assertTrue(build_packs.report_vanished(self.before, after, set()))
            self.assertFalse(build_packs.report_vanished(self.before, after, {"2"}))

    def test_a_work_whose_replacement_cannot_be_told_has_vanished(self):
        # Two volumes at one address, and only one there now, under a new title.
        self.conn.execute("UPDATE sources SET source_url = 'https://example.test/summa'")
        self.before = build_packs.current_ledger(self.conn)
        self.conn.execute("DELETE FROM content_units WHERE source_id = 2")
        self.assertEqual(self.vanished(), [("2", "Canons")])

    def test_a_work_in_another_fragment_needs_a_transition(self):
        after = build_packs.current_ledger(self.conn)
        for ledger, fragment in ((self.before, "f-old"), (after, "f-new")):
            ledger["sources"]["1"]["fragment"] = fragment
        with mock.patch.object(build_packs, "baseline", return_value={"transitions": []}):
            self.assertEqual(
                build_packs.prepare_migrations(self.conn, self.before, after, 5, None),
                {"transitions": [{"fromIdSpace": 4, "toIdSpace": 5, "units": []}]})

    def test_a_passage_under_anothers_id_stops_the_build(self):
        self.conn.execute("INSERT INTO content_units VALUES (11, 1, 'three')")
        with TemporaryDirectory() as folder:
            path = Path(folder) / "published.db"
            published = sqlite3.connect(path)
            self.conn.commit()
            self.conn.backup(published)
            published.close()
            self.before = build_packs.current_ledger(self.conn) | {"idSpace": 4}
            for ten, eleven, stops in (("one", "3", False), ("three", "one", True)):
                self.conn.execute("UPDATE content_units SET content = ? WHERE id = 10", (ten,))
                self.conn.execute("UPDATE content_units SET content = ? WHERE id = 11", (eleven,))
                after = build_packs.current_ledger(self.conn)
                if stops:
                    with self.assertRaises(SystemExit):
                        build_packs.prepare_migrations(self.conn, self.before, after, 5, path)
                else:
                    self.assertIsNone(
                        build_packs.prepare_migrations(self.conn, self.before, after, 5, path))

    def test_a_fragment_left_empty_has_to_be_withdrawn(self):
        with mock.patch.object(build_packs, "baseline",
                               return_value={"fragments": {"f-a": {}, "f-b": {}}}):
            held = {"f-a": [1], "f-b": []}
            self.assertEqual(build_packs.unwithdrawn_fragments(held, []), ["f-b"])
            self.assertEqual(build_packs.unwithdrawn_fragments(held, [{"id": "f-b"}]), [])

    def test_a_work_put_in_place_of_another_has_not_vanished(self):
        self.conn.execute("UPDATE sources SET id = 3 WHERE id = 2")
        self.conn.execute("UPDATE content_units SET id = 30, source_id = 3 WHERE id = 20")
        self.assertEqual(self.vanished(), [])

    def test_a_work_moved_to_another_fragment_changes_the_id_space(self):
        for key, fragment in (("1", "f-core"), ("2", "f-rest")):
            self.before["sources"][key]["fragment"] = fragment
        with mock.patch.object(build_packs, "read_ledger", lambda: self.before), \
                mock.patch("builtins.print"):
            same, ledger = build_packs.check_id_space(
                self.conn, {1: "f-core", 2: "f-rest"})
            moved, _ = build_packs.check_id_space(
                self.conn, {1: "f-rest", 2: "f-rest"})
        self.assertEqual((same, moved), (4, 5))
        self.assertEqual(ledger["sources"]["2"]["fragment"], "f-rest")


if __name__ == "__main__":
    unittest.main()
