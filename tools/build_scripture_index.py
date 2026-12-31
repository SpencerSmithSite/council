#!/usr/bin/env python3
"""Index which passages of Scripture the library treats and cites.

The verse sheet (issue 243) answers "what does the library say about this
verse?". Nothing in the corpus records that: a commentary's passage is only in
its section titles, and a citation is only words in a paragraph ("Rom. iii.
28", "Matthew 5:3-12", "1 Pe 4:13-16"). This reads both out of the finished
corpus once, at build time, into a small file the apps bundle.

**A file of its own, not a table in the packs.** Every published pack would
otherwise have to be rebuilt and downloaded again by every reader, for a table
that says nothing new about its text. The index refers to units by id, and ids
never change meaning within an id space (see build_packs), so a row for a work
the reader hasn't installed simply finds nothing. A pack published after the
app was built has no rows until the next app release; it is never wrong, only
missing. The file touches no unit and no user data.

**Two kinds of row.** A *commentary* row says a section treats a passage, and
comes from the works listed in tools/data/commentaries.json. A *citation* row
says a section quotes or refers to a passage, and comes from the text of every
work that isn't itself a Bible. Each carries the UTF-16 offset in the unit's
content where the comment or the reference begins, so the app can show the
sentence around it and open the reader there.

**Precision over recall.** A wrong row puts an unrelated passage under a verse,
so a reference counts only with a capitalised book name, a chapter and a verse
that exist in the King James Version; whole-chapter references and bare "ver.
5" are not indexed as citations. Psalms cited by the Greek and Latin numbering
are not converted, since nothing in the text says which numbering is meant.

**Related verses.** The file also carries Bible-to-Bible links (issue 264):
OpenBible.info's cross references, CC BY, kept as downloaded in
tools/data/cross-references.zip. Readers there vote on each pair; a verse keeps
its LINKS_KEPT strongest, and a pair voted to zero or below is left out.

    python3 tools/build_scripture_index.py --db assets/theology.db
    python3 tools/build_scripture_index.py --packs DIR --write

`--packs` reads the published release instead of the full corpus: the bundled
core plus every fragment in DIR's manifest.json, checked against its sha256.
"""

import argparse
import bisect
import gzip
import hashlib
import json
import multiprocessing
import re
import sqlite3
import sys
import tempfile
import zipfile
from collections import Counter, defaultdict
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
CORE_GZ = ROOT / "assets" / "theology.db.gz"
OUT_GZ = ROOT / "assets" / "scripture_index.db.gz"
REFERENCES = ROOT / "shared" / "golden" / "references" / "references.json"
COMMENTARIES = ROOT / "tools" / "data" / "commentaries.json"
LINKS = ROOT / "tools" / "data" / "cross-references.zip"   # a.openbible.info/data/
LINKS_KEPT = 20

# OpenBible.info's book names, in the King James order.
LINK_BOOKS = """Gen Exod Lev Num Deut Josh Judg Ruth 1Sam 2Sam 1Kgs 2Kgs 1Chr
2Chr Ezra Neh Esth Job Ps Prov Eccl Song Isa Jer Lam Ezek Dan Hos Joel Amos
Obad Jonah Mic Nah Hab Zeph Hag Zech Mal Matt Mark Luke John Acts Rom 1Cor 2Cor
Gal Eph Phil Col 1Thess 2Thess 1Tim 2Tim Titus Phlm Heb Jas 1Pet 2Pet 1John
2John 3John Jude Rev""".split()

KJV_SLUG = "the-holy-bible-king-james-version"
SCRIPTURE_TYPE = "scripture"

COMMENTARY, CITATION = 0, 1

# Must match ScriptureIndex.version in both apps, which replace their unpacked
# copy when it changes. Bump it whenever the bundled file is rebuilt.
INDEX_VERSION = 1

# Abbreviations the old books use that a reader wouldn't type, so they are not
# in the apps' shared table.
EXTRA_ALIASES = {
    "Matthew": ["mat", "math"], "Mark": ["mar"], "Luke": ["luk"],
    "John": ["joh", "jo"], "Acts": ["act"], "Romans": ["ro", "rom"],
    "Corinthians": ["co", "cor", "corinth"], "Galatians": ["ga"],
    "Ephesians": ["ephes"], "Philippians": ["philip", "php"],
    "Colossians": ["coloss"], "Thessalonians": ["th", "thes", "thess"],
    "Timothy": ["ti", "tim"], "Hebrews": ["hebr"], "James": ["jam"],
    "Peter": ["pe", "pet"], "Revelation": ["apoc"], "Psalms": ["psal"],
    "Isaiah": ["esa", "esay", "isai"], "Ecclesiastes": ["eccles"],
    "Song of Solomon": ["cant", "canticles"], "Proverbs": ["prov"],
    "Exodus": ["exod"], "Samuel": ["sa"], "Kings": ["ki"],
    "Chronicles": ["ch", "chr", "chron"],
}
# Too close to ordinary words or to other abbreviations to trust in prose.
DROP_ALIASES = {"is", "am", "so", "rv", "re", "ho", "pr", "la", "ec", "ac",
                "song", "ma", "da", "ex", "jos", "mar", "ge", "nu", "le",
                "de", "lu", "mr", "jo"}
# The two-letter forms Barnes and Spurgeon use. Trusted only where nothing but
# a reference fits: before "18:4", or with a full stop before "xviii. 4".
SHORT_ALIASES = {
    "Ge": "Genesis", "Ex": "Exodus", "Le": "Leviticus", "Nu": "Numbers",
    "De": "Deuteronomy", "Jos": "Joshua", "Jud": "Judges", "Pr": "Proverbs",
    "Ec": "Ecclesiastes", "So": "Song of Solomon", "Is": "Isaiah",
    "La": "Lamentations", "Da": "Daniel", "Ho": "Hosea", "Am": "Amos",
    "Mr": "Mark", "Lu": "Luke", "Ac": "Acts", "Re": "Revelation",
}

ORDINALS = {"1": 1, "2": 2, "3": 3, "i": 1, "ii": 2, "iii": 3, "1st": 1,
            "2nd": 2, "3rd": 3, "first": 1, "second": 2, "third": 3}

ROMAN = {"i": 1, "v": 5, "x": 10, "l": 50, "c": 100}


def roman(text):
    """A roman numeral's value, or None if it isn't written properly."""
    text = text.lower()
    total = 0
    for i, letter in enumerate(text):
        value = ROMAN.get(letter)
        if value is None:
            return None
        following = ROMAN.get(text[i + 1], 0) if i + 1 < len(text) else 0
        total += -value if value < following else value
    return total if total and to_roman(total) == text else None


def to_roman(number):
    out = ""
    for value, letters in ((100, "c"), (90, "xc"), (50, "l"), (40, "xl"),
                           (10, "x"), (9, "ix"), (5, "v"), (4, "iv"), (1, "i")):
        while number >= value:
            out += letters
            number -= value
    return out


def chapter_number(text):
    return int(text) if text.isdigit() else roman(text)


class Bible:
    """The books, their aliases, and how many verses each chapter has."""

    def __init__(self, verse_counts):
        books = json.loads(REFERENCES.read_text())["books"]
        self.names = [b["name"] for b in books]
        self.verses = verse_counts            # {(book number, chapter): count}
        self.by_alias = {}                    # (alias, ordinal or None) -> number
        stems = set()
        self.short = {a: self.names.index(n) + 1 for a, n in SHORT_ALIASES.items()}
        for number, book in enumerate(books, 1):
            stem = re.sub(r"^\d ", "", book["name"])
            aliases = set(book["aliases"]) | set(EXTRA_ALIASES.get(stem, []))
            for alias in aliases - DROP_ALIASES:
                self.by_alias[(alias, book["ordinal"])] = number
                stems.add(alias)
        self.single = {n for n, b in enumerate(books, 1) if b["chapters"] == 1}
        # "Jo" is Job as often as John unless a number stands before it.
        for ordinal in (1, 2, 3):
            self.by_alias[("jo", ordinal)] = self.names.index(f"{ordinal} John") + 1
        stems.add("jo")
        alternation = "|".join(
            re.escape(a[0].upper()) + "(?i:" + re.escape(a[1:]).replace(r"\ ", r"\s+") + ")"
            for a in sorted(stems, key=lambda a: (-len(a), a)))
        # A small "i Cor." is a scan's 1; "chap. i. John" is a chapter's end.
        self.book = (r"(?:(?P<ord>[123]|III|II|I|i{1,3}(?=\s)|1st|2nd|3rd|(?i:first|second|third))"
                     r"\.?\s*)?(?P<book>" + alternation + r")\b")
        # A chapter then a verse. "3. 28" and "3, 28" are a list as often as a
        # reference, so arabic numerals need ":" or a tight "." (and see
        # `commas`); roman ones take "iii. 28", "iii, 28", "iii 28", "iii:28".
        after = r"(?P<v1>\d{1,3})(?!\d|:\d)"
        roman_place = (r"(?P<rch>[ivxlcIVXLC]{1,8})(?:\s*[.,:]\s*|\s+)"
                       r"(?:(?i:vers?|v)\.\s*)?")
        self.place = r"(?:(?P<ach>\d{1,3})(?:\s?:\s?|\.(?=\d))|" + roman_place + ")" + after
        comma_place = r"(?:(?P<ach>\d{1,3})(?:\s?:\s?|\.(?=\d)|,\s?)|" + roman_place + ")" + after
        dash = r"\s?[-\u2010\u2011\u2013\u2014]\s?"
        self.end = re.compile(dash + r"(?:(?P<ech>\d{1,3}):)?(?P<v2>\d{1,3})(?!\d|:\d)")
        lead = r"(?<!\w)(?:" + self.book + r"[.,]?\s*(?:(?i:chap|ch)\.\s*)?"
        short = (r"|(?P<short>" + "|".join(SHORT_ALIASES) + r")"
                 r"(?=\.?\s?\d{1,3}:\d|\.\s?[ivxlc]{1,8}\.\s?\d)\.?\s?)")
        self.first = re.compile(lead + short + self.place)
        self.first_comma = re.compile(lead + short + comma_place)
        # Books of one chapter are cited by verse alone: "Jude 5".
        self.verse_only = re.compile(
            r"(?<!\w)(?:(?P<ord>[23]|III|II|iii?(?=\s))\s?(?P<book>John|Jn)|(?P<one>Jude|Philemon|Philem|Obadiah|Obad))"
            r"[.,]?\s(?:(?i:vers?|v)\.\s*)?(?P<v1>\d{1,2})(?![\d:.]*\d)(?!\s?:)")
        # After a reference: more verses of the chapter (", 21"), then more
        # places in the book ("; 5:1", "; and v. 1").
        self.more_verses = re.compile(r"\s*(?:,|,?\s?(?:and|&))\s*(?P<v1>\d{1,3})(?![\d:.]*\d*[:]\d)(?!\d)"
                                      r"(?!st|nd|rd|th)(?!\s*(?:" + alternation + r")\b)")
        self.more_places = re.compile(r"\s*[;,]\s*(?:and\s+)?" + self.place)

    def number(self, alias, ordinal):
        alias = re.sub(r"\s+", " ", alias.lower())
        if ordinal is not None:
            ordinal = ORDINALS.get(ordinal.lower())
        found = self.by_alias.get((alias, ordinal))
        # "I John" is a book; "1. Romans 3:4" is a list item and Romans.
        return found or self.by_alias.get((alias, None))

    def spans(self, book, chapter, first, end_chapter=None, last=None):
        """Rows for a run of verses: (book*1000+chapter, first, last)."""
        count = self.verses.get((book, chapter))
        if not count or not first or first > count:
            return []
        if end_chapter and end_chapter != chapter:
            if end_chapter < chapter or not self.verses.get((book, end_chapter)):
                return [(book * 1000 + chapter, first, first)]
            rows = [(book * 1000 + chapter, first, count)]
            for middle in range(chapter + 1, end_chapter):
                rows.append((book * 1000 + middle, 1, self.verses[(book, middle)]))
            rows.append((book * 1000 + end_chapter, 1,
                         min(last, self.verses[(book, end_chapter)])))
            return rows
        if last is None or last < first or last > count:
            last = first
        return [(book * 1000 + chapter, first, last)]

    def uses_commas(self, texts):
        """Whether a work writes "John 14, 23" for John 14:23, as Lutheran
        books do. Only when that is how it writes nearly all of them, because
        elsewhere "Romans 1, 2" is two chapters."""
        commas = colons = 0
        for text in texts:
            for match in self.first_comma.finditer(text):
                if match["ach"]:
                    gap = text[match.end("ach"):match.start("v1")]
                    commas += "," in gap
                    colons += "," not in gap
        return commas >= 20 and commas > 5 * colons

    def citations(self, text, commas=False):
        """Yield (offset, chapter key, first, last) for each reference."""
        for match in self.verse_only.finditer(text):
            book = self.number(match["book"] or match["one"], match["ord"])
            end = self.end.match(text, match.end())
            last = int(end["v2"]) if end and not end["ech"] else None
            for row in self.spans(book, 1, int(match["v1"]), None, last) if book else ():
                yield (match.start(), *row)
        position = 0
        first = self.first_comma if commas else self.first
        while match := first.search(text, position):
            position = match.end()
            book = self.short[match["short"]] if match["short"] else \
                self.number(match["book"], match["ord"])
            if not book:
                continue
            start = match.start()
            while match:
                chapter = chapter_number(match["ach"] or match["rch"])
                end = self.end.match(text, match.end())
                rows = []
                if chapter:
                    rows = self.spans(book, chapter, int(match["v1"]),
                                      int(end["ech"]) if end and end["ech"] else None,
                                      int(end["v2"]) if end else None)
                if not rows:
                    break
                for row in rows:
                    yield (start, *row)
                position = end.end() if end else match.end()
                previous = rows[-1][2]
                key = rows[-1][0]
                while more := self.more_verses.match(text, position):
                    verse = int(more["v1"])
                    # Verses in a list go up; "Rom. 3:28, 4 men" does not.
                    if verse <= previous or verse > self.verses[(book, key % 1000)]:
                        break
                    end = self.end.match(text, more.end())
                    last = int(end["v2"]) if end and not end["ech"] else None
                    row = self.spans(book, key % 1000, verse, None, last)[0]
                    yield (more.start("v1"), *row)
                    previous = row[2]
                    position = end.end() if end else more.end()
                match = self.more_places.match(text, position)
                if match:
                    start = match.start("ach") if match["ach"] else match.start("rch")


# ---------------------------------------------------------------- commentaries

TITLE_CHAPTER = re.compile(r"\bCHAP(?:TER|\.)?\s*([IVXLC]+|\d{1,3})\b(?:[\s\-]*Verse\s+(\d{1,3}))?", re.I)
PART = re.compile(r"\((\d+) of \d+\)")
PARAGRAPH_VERSE = re.compile(r"(?:^|\n)(?:Verses?|Vers?\.)\s+(\d{1,3})(?:\s?[-\u2013,]\s?(\d{1,3}))?\b")
PARAGRAPH_NUMBER = re.compile(r"(?:^|\n)(\d{1,3})\.?(?:\s?[-\u2013]\s?(\d{1,3})\.)?\s+(?=[\"'\u201c\u2018A-Z])")
PARAGRAPH_V = re.compile(r"(?:^|\n)V\.\s(\d{1,3})(?:\s?[-\u2013]\s?(\d{1,3}))?\b")
TITLE_VERSE = re.compile(r"\bVERSES?\s+(\d{1,3})(?:(?:,| and)\s+(\d{1,3}))?", re.I)
# How the works of `passages: reference` point at their text. A chapter number
# alone may be the book's own ("Chapter IX. The Fifth Plague"), so each rule's
# `chapters` says which of these spellings means the Bible's.
OWN_CHAPTERS = {
    "any": r"\b(?:Chapters?|Chaps?\.?|Chs?\.)\s+",
    "abbreviated": r"\bCh(?:ap)?s?\.\s+",
    "lowercase": r"\bChapters?\s+(?=[ivxlc]+\b)",
}
HYPHENS = "[-\u2010\u2011\u2013]"
OVER_CHAPTERS = re.compile(r"(?<=\d)\s?" + HYPHENS + r"\s?([IVXLCivxlc]+)\.\s?(?=\d)")
EPIGRAPH = re.compile(r"[\"\u201d]\s*(?:--|\u2014)\s*(?:ST\.\s)?(?=[1-3A-Z])")
INLINE_VERSE = re.compile(r"\b(?:ver|v)\.\s(\d{1,3})(?:\s?[-\u2013]\s?(\d{1,3})|,\s(\d{1,3}))?\b")
# Where a sentence can start: a paragraph, or a capital after a full stop. The
# capital matters: "ch. i. 17" and "(v. 28)" are full of stops that end nothing.
SENTENCE = re.compile(r"(?:^|\n)\s*|(?<!\bSt)(?<!\bDr)(?<!\bMr)[.?!][\"'\u201d\u2019)\]]*\s+"
                      r"(?=[\"'\u201c\u2018(\[]*[A-Z])")
SPELLED = {"first": "1 ", "second": "2 ", "third": "3 "}


class Commentary:
    """Finds the passage each section of one listed work treats."""

    def __init__(self, bible, rule):
        self.bible = bible
        self.rule = rule
        self.book = bible.names.index(rule["book"]) + 1 if rule.get("book") else None
        self.seen_chapters = set()
        self.verse = self.chapter = None
        roman_numeral = r"[IVXLCivxlc]+"
        self.whole = re.compile(
            r"(?<!\w)" + bible.book + r"[.,]?\s+(?P<c1>" + roman_numeral + r")\b"
            r"(?:\.?\s?" + HYPHENS + r"\s?(?P<c2>" + roman_numeral + r")\b)?(?P<more>(?:\.?, (?!vv?\. ?\d)" + roman_numeral + r"\b)*)(?!\.?\s?\d)(?!')")

    def title_book(self, title):
        """The book a title names: "Firstsamuel", "THE FIRST EPISTLE OF PAUL
        THE APOSTLE TO THE CORINTHIANS", "Songofsolomon", "Job"."""
        words = re.sub(r"[^a-z0-9]", "", title.lower())
        ordinal = re.search(r"\b(first|second|third)|^\s*([123])\b", title.lower())
        prefix = ""
        if ordinal:
            prefix = SPELLED.get(ordinal[1]) or ordinal[2] + " "
        if "revelation" in words:             # "of St. John the Divine"
            return 66
        best = None
        for number, name in enumerate(self.bible.names, 1):
            stem = re.sub(r"^\d ", "", name)
            if name != stem and name != prefix + stem:
                continue
            if name == stem and prefix and stem in ("John",):
                continue
            at = words.rfind(re.sub(r"[^a-z]", "", stem.lower()))
            if at >= 0 and (best is None or at > best[0]):
                best = (at, number)
        return best[1] if best else None

    def references(self, text):
        """Passages the text names outright, whole chapters included:
        "Genesis iv. 12-24", "Exodus i. 8-ii. 10", "Ezra ix"."""
        within = re.search(r"\((?:Chap\.\s+)?(?=[ivxlcIVXLC]+\.(?:\)| \d))", text)
        outer = within and (self.bible.first.search(text) or self.whole.search(text))
        if outer and outer.start() < within.start() and outer["book"]:
            # "Isaiah ii.-iv.: The Idealist (ii. 1-5)" is about the latter.
            text = f"{outer['ord'] or ''} {outer['book']} {text[within.end():]}".strip()
        text = OVER_CHAPTERS.sub(lambda m: f"-{roman(m[1])}:" if roman(m[1]) else m[0], text)
        found = list(dict.fromkeys(row[1:] for row in self.bible.citations(text)))
        if found:
            return found
        match = self.whole.search(text)
        book = match and self.bible.number(match["book"], match["ord"])
        if not book:
            return []
        first = roman(match["c1"])
        last = roman(match["c2"]) if match["c2"] else first
        if not first or not last or last - first > 10:
            return []
        chapters = [*range(first, last + 1), *map(roman, re.findall(r"[IVXLCivxlc]+", match["more"]))]
        return [(book * 1000 + chapter, 0, 0) for chapter in chapters
                if (book, chapter) in self.bible.verses]

    def reference_passages(self, title, content):
        """For works whose sections have titles of their own: the passage is
        named in the title, or under the words of it that open the section."""
        own = OWN_CHAPTERS.get(self.rule.get("chapters"))
        # Titles run from the part of the book down to the section, so the last
        # to name a passage is the closest.
        for segment in reversed(title.split(" \u2014 ")):
            if own:
                name = self.bible.names[self.book - 1]
                bare = re.search(r"\((?=[IVX]+\. \d)", segment)
                segment = f"{name} {segment[bare.end():]}" if bare else \
                    re.sub(own, name + " ", segment)
                segment = re.sub(r"(\d) to (?=\d+:\d)", r"\1-", segment)
                segment = re.sub(r"\.,? (?:[Vv]v?|Ver)\. (?=\d)", ". ", segment)
                segment = re.sub(rf"(\d),? to (?:{name} )?(?=[IVXLC]+\. \d)", r"\1-", segment)
            passages = self.references(segment)
            if passages:
                return passages
        books = [self.bible.names.index(name) + 1 for name in self.rule.get("opening", ())]
        part = PART.search(title)
        if not books or part and part[1] != "1":
            return []
        lead = re.sub(r"^(?:[^\n]{1,80}\n\n)?ST\. ", "", content[:2500])
        heads = [lead.split("\n")[0]] if len(lead.split("\n")[0]) < 60 else []
        epigraph = EPIGRAPH.search(lead)
        if epigraph:
            heads.append(lead[epigraph.end():].split("\n")[0][:40])
        for head in heads:
            passages = self.references(head)
            if passages and all(p[0] // 1000 in books for p in passages):
                return passages
        return []

    def verse_title(self, title):
        """For a work whose sections are titled "VERSE 9. ..." and never say
        the chapter: a verse lower than the last begins the next one."""
        # "VERSE 1 \u2014 VERSE 3. ..." is verse 3, filed under the verse before.
        match = TITLE_VERSE.match(title.split(" \u2014 ")[-1])
        if not match:
            return []
        first, last = int(match[1]), int(match[2] or match[1])
        if self.verse is None or first < self.verse:
            self.chapter = (self.chapter or 0) + 1
        self.verse = first
        return self.bible.spans(self.book, self.chapter, first, None, last)

    def title_passages(self, title):
        """[(chapter key, first, last)], first 0 for a whole chapter."""
        # Calvin's titles repeat themselves: "LUKE 4:16-22 — Luke 4:16-22".
        text = re.sub(r"(?<=\d): (?=\d)", ":", title)
        text = re.sub(r"\bChapter (?=\d+:)", "", text, flags=re.I)
        text = re.sub(r"\b([A-Z])([A-Z]+)\b", lambda m: m[1] + m[2].lower(), text)
        text = re.sub(r"\b([a-z])(?=[a-z]+ \d+:\d)", lambda m: m[1].upper(), text)
        found = list(dict.fromkeys(row[1:] for row in self.bible.citations(text)))
        if found:
            if self.rule.get("titleVerseIsWholeChapter"):
                return [(found[0][0], 0, 0)]
            return found
        match = TITLE_CHAPTER.search(title)
        if match:
            book = self.book or self.title_book(title[:match.start()])
            chapter = chapter_number(match[1])
            if book and chapter and (book, chapter) in self.bible.verses:
                key = book * 1000 + chapter
                rows = []
                for m in TITLE_CHAPTER.finditer(title):
                    if m[2] and int(m[2]) <= self.bible.verses[(book, chapter)]:
                        rows.append((key, int(m[2]), int(m[2])))
                return list(dict.fromkeys(rows)) or [(key, 0, 0)]
            return []
        match = re.match(r"\s*((?:[123] )?[A-Z][A-Za-z ]+?)\s+(\d{1,3})\b(?!\s*[:.]?\d)", title)
        if match:
            book = self.title_book(match[1])
            chapter = int(match[2])
            named = book and self.bible.names[book - 1].lower().rstrip("s")
            if named and match[1].lower().rstrip("s") == named and (book, chapter) in self.bible.verses:
                return [(book * 1000 + chapter, 0, 0)]
        return []

    def rows(self, title, content):
        """[(offset, chapter key, first, last)] for one section."""
        if self.rule["passages"] == "opening":
            passages = self.title_passages(title)
            if passages:
                return [(0, *p) for p in passages if p[0] // 1000 == self.book]
            # The passage preached on stands at the head of the homily, its
            # reference before or just after the words.
            head = content[:400]
            for offset, key, first, last in self.bible.citations(head):
                if key // 1000 == self.book and (offset == 0 or
                                                 re.fullmatch(r"[^\n]*", head[:offset]) and
                                                 re.match(r"[^\n]{0,30}\n", head[offset:])):
                    return [(0, key, first, last)]
                break
            return []

        if self.rule["passages"] == "verses":
            return [(0, *p) for p in self.verse_title(title)]
        if self.rule["passages"] == "reference":
            passages = self.reference_passages(title, content)
        else:
            passages = self.title_passages(title)
        if not passages:
            return []
        rows = []
        key, first, last = passages[0]
        one_chapter = all(p[0] == key for p in passages)
        count = self.bible.verses[divmod(key, 1000)]
        low = min(p[1] for p in passages) or 1
        high = max(p[2] for p in passages) or count
        if one_chapter:
            for offset, a, b in self.headings(content):
                if low <= a <= high:
                    rows.append((offset, key, a, b if b and a < b <= high else a))
        part = PART.search(title)
        opening = not part or part[1] == "1"
        if opening or not rows:
            for passage in passages:
                if passage[1] == 0:
                    # One row says "this work treats the chapter"; ten parts of
                    # it saying so would bury everything else.
                    if passage[0] in self.seen_chapters:
                        continue
                    self.seen_chapters.add(passage[0])
                elif not opening:
                    continue
                rows.append((0, *passage))
        return rows

    def headings(self, content):
        kind = self.rule.get("headings", "none")
        pattern = {"verse": PARAGRAPH_VERSE, "number": PARAGRAPH_NUMBER,
                   "inline": INLINE_VERSE, "v": PARAGRAPH_V}.get(kind)
        if not pattern:
            return
        starts = [m.end() for m in SENTENCE.finditer(content)] if kind == "inline" else []
        for match in pattern.finditer(content):
            last = match[2] or (match[3] if kind == "inline" else None)
            start = match.start() + (content[match.start()] == "\n")
            if kind == "inline":
                # "(v. 28)" comes in or after the sentence on the verse.
                start = starts[bisect.bisect_right(starts, start) - 1]
            yield start, int(match[1]), int(last) if last else None


# ----------------------------------------------------------------------- build

def verse_counts(conn):
    books = {b["name"]: i for i, b in
             enumerate(json.loads(REFERENCES.read_text())["books"], 1)}
    counts = {}
    for title, content in conn.execute(
            "SELECT u.title, u.content FROM content_units u JOIN sources s "
            "ON s.id = u.source_id WHERE s.slug = ?", (KJV_SLUG,)):
        name, chapter = title.rsplit(" ", 1)
        numbers = [int(n) for n in re.findall(r"(?m)^\s*(\d{1,3})\.", content)]
        counts[(books[name], int(chapter))] = max(numbers)
    if len(counts) != 1189:
        sys.exit(f"REFUSED: the King James has {len(counts)} chapters, not 1189.")
    return counts


def link_verse(text, counts):
    """"1Cor.13.4" as book * 1000000 + chapter * 1000 + verse, or None for one
    the King James doesn't have."""
    book, chapter, verse = text.split(".")
    book, chapter, verse = LINK_BOOKS.index(book) + 1, int(chapter), int(verse)
    if not 1 <= verse <= counts.get((book, chapter), 0):
        return None
    return book * 1000000 + chapter * 1000 + verse


def verse_links(lines, counts):
    """Rows (verse, rank, first, last), the most voted for first."""
    links = defaultdict(list)
    for line in lines:
        if line.startswith("From Verse") or not line.strip():
            continue
        source, target, votes = line.split("\t")[:3]
        if int(votes) <= 0:
            continue
        first, _, last = target.partition("-")
        source, first = link_verse(source, counts), link_verse(first, counts)
        last = link_verse(last, counts) if last else first
        # A verse's own place in a longer run says nothing new about it, and a
        # run from one book into the next can't be named as one reference.
        if not (source and first and last) or first > last or first <= source <= last \
                or first // 1000000 != last // 1000000:
            continue
        links[source].append((-int(votes), first, last))
    return [(source, rank, first, last)
            for source, found in links.items()
            for rank, (_, first, last) in enumerate(sorted(found)[:LINKS_KEPT])]


def read_links(counts):
    with zipfile.ZipFile(LINKS) as archive:
        return verse_links(archive.read("cross_references.txt").decode().splitlines(), counts)


def utf16(text, offset):
    head = text[:offset]
    return offset if head.isascii() else len(head.encode("utf-16-le", "surrogatepass")) // 2


def index_source(bible, rule, units):
    """Rows (chapter, first, last, kind, unit, at) for one work's units."""
    rows = {}
    commentary = Commentary(bible, rule) if rule else None
    units = list(units)
    # A few hundred sections spread through a work are enough to see its habit.
    commas = bible.uses_commas(content for _, _, content in units[::len(units) // 300 + 1])
    for unit, title, content in units:
        found, places = [], {}
        if commentary:
            found += [(COMMENTARY, *r) for r in commentary.rows(title or "", content)]
        found += [(CITATION, *r) for r in bible.citations(content, commas)]
        for kind, offset, key, first, last in found:
            # One row a passage a section: where it first comes up.
            row = (key, first, last, kind, unit)
            if row not in places or offset < places[row]:
                places[row] = offset
        for row, offset in places.items():
            rows[row] = utf16(content, offset)
    return [(*row, at) for row, at in rows.items()]


_state = {}


def _start(counts):
    _state["bible"] = Bible(counts)


def _work(job):
    path, source, rule = job
    conn = sqlite3.connect(f"file:{path}?mode=ro", uri=True)
    units = conn.execute("SELECT id, title, content FROM content_units "
                         "WHERE source_id = ? ORDER BY sequence, id", (source,))
    rows = index_source(_state["bible"], rule, units)
    conn.close()
    return source, rows


def rule_for(slug, rules):
    matching = [r for r in rules if slug.startswith(r["slug"])]
    return max(matching, key=lambda r: len(r["slug"])) if matching else None


def databases(args, scratch):
    """The database files to read: the full corpus, or the core and packs."""
    if args.db:
        return [Path(args.db)]
    folder = Path(args.packs)
    manifest = json.loads((folder / "manifest.json").read_text())
    core = scratch / "core.db"
    core.write_bytes(gzip.decompress(CORE_GZ.read_bytes()))
    paths = [core]
    for fragment in manifest["fragments"]:
        data = (folder / fragment["file"]).read_bytes()
        if hashlib.sha256(data).hexdigest() != fragment["sha256"]:
            sys.exit(f"REFUSED: {fragment['file']} does not match the manifest.")
        # Named here, not by the manifest: a downloaded id is not a path.
        path = scratch / f"fragment-{len(paths)}.db"
        path.write_bytes(gzip.decompress(data))
        paths.append(path)
    return paths


def write_index(rows, links, path):
    path.unlink(missing_ok=True)
    conn = sqlite3.connect(path)
    # Chapter first: a verse is looked up by its chapter, then its span. Every
    # column is in the key, so the table is its own index.
    conn.executescript(f"""
        PRAGMA page_size = 4096;
        CREATE TABLE passage_refs (
          chapter INTEGER NOT NULL,
          first INTEGER NOT NULL,
          last INTEGER NOT NULL,
          kind INTEGER NOT NULL,
          unit_id INTEGER NOT NULL,
          at INTEGER NOT NULL,
          PRIMARY KEY (chapter, kind, unit_id, first, last)
        ) WITHOUT ROWID;
        CREATE TABLE verse_links (
          verse INTEGER NOT NULL,
          rank INTEGER NOT NULL,
          first INTEGER NOT NULL,
          last INTEGER NOT NULL,
          PRIMARY KEY (verse, rank)
        ) WITHOUT ROWID;
        PRAGMA user_version = {INDEX_VERSION};
    """)
    conn.executemany(
        "INSERT INTO passage_refs (chapter, first, last, kind, unit_id, at) "
        "VALUES (?, ?, ?, ?, ?, ?)", sorted(rows))
    conn.executemany("INSERT INTO verse_links VALUES (?, ?, ?, ?)", sorted(links))
    conn.commit()
    conn.execute("VACUUM")
    conn.close()


def main():
    parser = argparse.ArgumentParser(description=__doc__,
                                     formatter_class=argparse.RawDescriptionHelpFormatter)
    source = parser.add_mutually_exclusive_group(required=True)
    source.add_argument("--db", help="the full corpus database")
    source.add_argument("--packs", help="a folder holding a published release")
    parser.add_argument("--write", action="store_true",
                        help=f"write {OUT_GZ.relative_to(ROOT)}")
    parser.add_argument("--out", help="write the uncompressed index here instead")
    args = parser.parse_args()

    rules = json.loads(COMMENTARIES.read_text())["works"]
    used, jobs, counts = set(), [], None
    with tempfile.TemporaryDirectory() as scratch:
        scratch = Path(scratch)
        for path in databases(args, scratch):
            conn = sqlite3.connect(f"file:{path}?mode=ro", uri=True)
            if counts is None:
                counts = verse_counts(conn)
            for source_id, slug, kind in conn.execute(
                    "SELECT s.id, s.slug, t.slug FROM sources s "
                    "JOIN source_types t ON t.id = s.source_type_id"):
                rule = rule_for(slug, rules)
                # A Bible isn't commentary on itself; other scripture books
                # and their notes that are listed still count.
                if kind == SCRIPTURE_TYPE and not rule:
                    continue
                if rule:
                    used.add(rule["slug"])
                jobs.append((str(path), source_id, rule))
            conn.close()
        rows, totals, works = [], Counter(), Counter()
        with multiprocessing.Pool(initializer=_start, initargs=(counts,)) as pool:
            for source_id, found in pool.imap_unordered(_work, jobs, chunksize=2):
                rows += found
                for row in found:
                    totals[row[3]] += 1
                works.update({kind: 1 for kind in {r[3] for r in found}})
        unused = [r["slug"] for r in rules if r["slug"] not in used]
        if unused:
            print(f"  not in this corpus: {', '.join(unused)}")

        target = Path(args.out) if args.out else scratch / "scripture_index.db"
        links = read_links(counts)
        write_index(rows, links, target)
        data = gzip.compress(target.read_bytes(), 9, mtime=0)
        print(f"  {totals[COMMENTARY]:,} commentary rows from {works[COMMENTARY]} works, "
              f"{totals[CITATION]:,} citations from {works[CITATION]} works")
        print(f"  {len(links):,} related verses for {len({r[0] for r in links}):,}")
        print(f"  {target.stat().st_size / 1e6:.1f} MB, {len(data) / 1e6:.1f} MB compressed")
        if args.write:
            OUT_GZ.write_bytes(data)
            print(f"  wrote {OUT_GZ.relative_to(ROOT)}")


if __name__ == "__main__":
    main()
