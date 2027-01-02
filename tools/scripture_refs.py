#!/usr/bin/env python3
"""Reading and writing lists of Scripture proofs.

The editions print them every way there is: "Rom. ii. 14, 15; i. 19, 20",
"Rev. iv. 8 to the end", "Psa. li. title and verse 14", "Rom. 3 :24.25.". The
library sets them one way, a book named with every citation, so that each can
be read on its own and opened in the reader:

    Rom. 2:14, 15; Rom. 1:19, 20; Ps. 51; Phil. 2:5-11.

`parse` is strict. Anything in the list it can't account for stops it, because
a citation read wrongly sends a reader to the wrong verse. `check` asks the King
James Version whether each verse exists.

A citation is a (book, chapter, verses) tuple: `verses` holds (first, last)
runs, and is empty for a whole chapter. A whole chapter is written "Ps. 51", but
"Job 38:1-41" (see SPELT_OUT).
"""

import json
import re
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
KJV = ROOT / "tools" / "data" / "kjv_units.json"

# Full name -> the form printed here, and what the editions call it.
_BOOKS = [
    ("Genesis", "Gen.", "gen"), ("Exodus", "Exod.", "exod ex"),
    ("Leviticus", "Lev.", "lev levit"), ("Numbers", "Num.", "num numb"),
    ("Deuteronomy", "Deut.", "deut deu"), ("Joshua", "Josh.", "josh jos"),
    ("Judges", "Judg.", "judg"), ("Ruth", "Ruth", ""),
    ("1 Samuel", "1 Sam.", "sam"), ("2 Samuel", "2 Sam.", "sam"),
    ("1 Kings", "1 Kings", "king kin"), ("2 Kings", "2 Kings", "king kin"),
    ("1 Chronicles", "1 Chron.", "chron chr"),
    ("2 Chronicles", "2 Chron.", "chron chr"),
    ("Ezra", "Ezra", ""), ("Nehemiah", "Neh.", "neh nehem"),
    ("Esther", "Esther", "esth"), ("Job", "Job", ""),
    ("Psalms", "Ps.", "ps psa psal psalm"), ("Proverbs", "Prov.", "prov"),
    ("Ecclesiastes", "Eccles.", "eccles eccl"),
    ("Song of Solomon", "Song of Solomon", "cant canticles song"),
    ("Isaiah", "Isa.", "isa"), ("Jeremiah", "Jer.", "jer jerem"),
    ("Lamentations", "Lam.", "lam lament"), ("Ezekiel", "Ezek.", "ezek"),
    ("Daniel", "Dan.", "dan"), ("Hosea", "Hos.", "hos"), ("Joel", "Joel", ""),
    ("Amos", "Amos", ""), ("Obadiah", "Obad.", "obad"),
    ("Jonah", "Jonah", "jon"), ("Micah", "Mic.", "mic"),
    ("Nahum", "Nah.", "nah"), ("Habakkuk", "Hab.", "hab"),
    ("Zephaniah", "Zeph.", "zeph"), ("Haggai", "Hag.", "hag"),
    ("Zechariah", "Zech.", "zech"), ("Malachi", "Mal.", "mal"),
    ("Matthew", "Matt.", "matt mat"), ("Mark", "Mark", ""),
    ("Luke", "Luke", ""), ("John", "John", ""), ("Acts", "Acts", "act"),
    ("Romans", "Rom.", "rom"), ("1 Corinthians", "1 Cor.", "cor"),
    ("2 Corinthians", "2 Cor.", "cor"), ("Galatians", "Gal.", "gal"),
    ("Ephesians", "Eph.", "eph ephes"),
    ("Philippians", "Phil.", "phil philip"), ("Colossians", "Col.", "col"),
    ("1 Thessalonians", "1 Thess.", "thess"),
    ("2 Thessalonians", "2 Thess.", "thess"),
    ("1 Timothy", "1 Tim.", "tim"), ("2 Timothy", "2 Tim.", "tim"),
    ("Titus", "Titus", "tit"), ("Philemon", "Philem.", "philem"),
    ("Hebrews", "Heb.", "heb"), ("James", "James", "jam"),
    ("1 Peter", "1 Pet.", "pet"), ("2 Peter", "2 Pet.", "pet"),
    ("1 John", "1 John", ""), ("2 John", "2 John", ""),
    ("3 John", "3 John", ""), ("Jude", "Jude", ""),
    ("Revelation", "Rev.", "rev revel"),
]
SHORT = {name: short for name, short, _ in _BOOKS}
# Names that are words or people as well. The readers take "Job 38" for a book
# and chapter only where a verse follows, so a whole chapter is given its verses.
SPELT_OUT = {"Job", "Mark"}
ONE_CHAPTER = {"Obadiah", "Philemon", "2 John", "3 John", "Jude"}


def _aliases():
    found = {}
    for name, _, others in _BOOKS:
        number, _, bare = name.rpartition(" ") if name[0].isdigit() else ("", "", name)
        for alias in [bare.lower(), *others.split()]:
            found[(number, alias)] = name
    return found


BY_ALIAS = _aliases()
_WORDS = sorted({alias for _, alias in BY_ALIAS}, key=len, reverse=True)
_BOOK = re.compile(r"(?:([123]|I{1,3})\.?\s+)?(" + "|".join(map(re.escape, _WORDS))
                   + r")\b\.?\s*", re.I)
_CHAPTER = re.compile(r"(?:chap(?:ter|s)?\.?\s*)?([ivxlc]+|\d{1,3})\b", re.I)
_RUN = r"\d{1,3}(?:\s*[-\u2013\u2014]\s*\d{1,3})?"
_VERSES = re.compile(r"\s*[:.]\s*(%s(?:\s*(?:,|\band\b|&|\.(?=\d))+\s*%s(?!\s*:|\d|\s+[A-Z]))*)"
                     % (_RUN, _RUN))
_GLUE = re.compile(r"(?:\s|[;,.]|\b(?:and|with|compared with|comp\.?|&)(?=\s))*", re.I)
_ROMAN = {"i": 1, "v": 5, "x": 10, "l": 50, "c": 100}


class Unread(ValueError):
    """A list holds something that can't be read for certain."""


def number(text):
    """"xiv" or "14" as 14."""
    if text.isdigit():
        return int(text)
    total = previous = 0
    for char in reversed(text.lower()):
        value = _ROMAN[char]
        total += value if value >= previous else -value
        previous = max(previous, value)
    return total


def _chapter(text):
    """A chapter's number, refusing a numeral nobody writes: "iiv" is a scan's
    or a typist's slip, and there is no telling of what."""
    if text.isdigit():
        return int(text)
    left, proper = number(text), ""
    for value, letters in ((100, "c"), (90, "xc"), (50, "l"), (40, "xl"),
                           (10, "x"), (9, "ix"), (5, "v"), (4, "iv"), (1, "i")):
        while left >= value:
            proper, left = proper + letters, left - value
    if proper != text.lower():
        raise Unread(f"{text!r} is no numeral")
    return number(text)


def _runs(text):
    runs = []
    for part in re.findall(_RUN, text):
        ends = [int(n) for n in re.findall(r"\d+", part)]
        first, last = ends[0], ends[-1]
        # "ver. 105-7" is 105 to 107.
        if last < first:
            keep = 10 ** len(str(last))
            last += first // keep * keep
        if last < first:
            raise Unread(f"verses run backwards in {text!r}")
        runs.append((first, last))
    return tuple(runs)


def parse(text):
    """The citations in `text`, in order. Raises Unread on anything else."""
    text = re.sub(r"\s+", " ", text).strip()
    found, book, at = [], None, _GLUE.match(text).end()
    while at < len(text):
        named = _BOOK.match(text, at)
        if named:
            ordinal = (named[1] or "").upper()
            ordinal = str(len(ordinal)) if ordinal.startswith("I") else ordinal
            book = BY_ALIAS.get((ordinal, named[2].lower()))
            at = named.end()
        if book is None:
            raise Unread(f"no book at {text[at:at + 30]!r} in {text!r}")
        chapter = _CHAPTER.match(text, at)
        if not chapter:
            raise Unread(f"no chapter at {text[at:at + 30]!r} in {text!r}")
        verses = _VERSES.match(text, chapter.end())
        if verses:
            found.append((book, _chapter(chapter[1]), _runs(verses[1])))
            at = verses.end()
        elif book in ONE_CHAPTER:       # "Jude 6, 7": verses of its one chapter
            verses = re.compile(r"%s(?:\s*,\s*%s)*" % (_RUN, _RUN)).match(text, at)
            if not verses:
                raise Unread(f"no verse at {text[at:at + 30]!r} in {text!r}")
            found.append((book, 1, _runs(verses[0])))
            at = verses.end()
        else:
            found.append((book, _chapter(chapter[1]), ()))
            at = chapter.end()
        glue = _GLUE.match(text, at)
        between = glue[0]
        # A comma or a space won't do after a whole chapter: "John 3 16" and
        # "Eph. i, 4" have lost the stop that made a verse of the next number.
        parted = (re.search(r"[;a-z&]", between, re.I) if not found[-1][2]
                  else between.strip())
        if at < len(text) and glue.end() < len(text) and not parted:
            raise Unread(f"unread {text[at:at + 30]!r} in {text!r}")
        at = glue.end()
    return found


def merged(citations):
    """`citations` without the ones already given word for word."""
    return list(dict.fromkeys(citations))


def written(citation):
    book, chapter, verses = citation
    if not verses and book in SPELT_OUT:
        last = max(v for b, c, v in king_james() if (b, c) == (book, chapter))
        verses = ((1, last),)
    listed = ", ".join(str(a) if a == b else f"{a}-{b}" for a, b in verses)
    if book in ONE_CHAPTER and verses:
        return f"{SHORT[book]} {listed}"
    return f"{SHORT[book]} {chapter}" + (f":{listed}" if verses else "")


def proofs(citations):
    """The paragraph of proofs set under an answer: one sentence, so that the
    readers' sentence and paragraph breaks fall nowhere inside it."""
    return "; ".join(written(c) for c in merged(citations)) + "."


def without_proofs(text):
    """`text` less the paragraph of proofs that ends it, if one does."""
    before, blank, last = text.rpartition("\n\n")
    try:
        return before if blank and proofs(parse(last)) == last else text
    except Unread:
        return text


_verses = None


def king_james():
    """{(book, chapter, verse): text} of the King James Version here."""
    global _verses
    if _verses is None:
        record = json.loads(KJV.read_text(encoding="utf-8"))
        record = record[0] if isinstance(record, list) else record
        _verses = {}
        for unit in record["units"]:
            book, chapter = unit["title"].rsplit(" ", 1)
            book = {"Psalm": "Psalms"}.get(book, book)
            for line in unit["content"].split("\n"):
                verse = re.match(r"(\d+)\.\s+(.*)", line)
                if verse:
                    _verses[(book, int(chapter), int(verse[1]))] = verse[2]
        unknown = {b for b, _, _ in _verses} ^ set(SHORT)
        if unknown:
            raise SystemExit(f"book names that don't agree: {sorted(unknown)}")
    return _verses


def missing(citation):
    """The verses `citation` names that the King James Version hasn't got."""
    book, chapter, verses = citation
    bible = king_james()
    if not verses:
        return [] if (book, chapter, 1) in bible else [(book, chapter)]
    return [(book, chapter, v) for a, b in verses for v in range(a, b + 1)
            if (book, chapter, v) not in bible]
