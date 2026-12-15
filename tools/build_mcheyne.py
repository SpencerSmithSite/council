#!/usr/bin/env python3
"""Build assets/reading_mcheyne.json, M'Cheyne's calendar, for reading plans.

Robert Murray M'Cheyne's "Calendar for Daily Readings" (1842) is in the
public domain: four readings a day, which take the reader through the Old
Testament once and the New Testament and Psalms twice in a year. The days in
tools/data/mcheyne_days.txt were transcribed, abbreviations as printed, from
the printable "classic" calendar at edginet.org/mcheyne, one line a day:
"Jan 1|Gn 1|Mt 1|Ezra 1|Act 1".

This turns the abbreviations into the KJV's book names (the section titles in
tools/data/kjv_units.json, "Psalms 46"), splits a reading of separate
chapters ("Jer 36,45") into one reading each, and checks the whole before
writing: 365 days in calendar order, every reading in the KJV, and every
verse of the Bible read exactly as often as the calendar promises (once for
the Old Testament, twice for the New and for the Psalms). It stops on any
problem rather than writing a calendar that would send a reader astray.

Both apps read the file (ReadingSchedule in lib/src/services/reading_plans.dart
and in CouncilCore's ReadingPlans.swift).

Usage: python3 tools/build_mcheyne.py
"""

import collections
import json
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
DAYS = ROOT / "tools" / "data" / "mcheyne_days.txt"
KJV = ROOT / "tools" / "data" / "kjv_units.json"
OUT = ROOT / "assets" / "reading_mcheyne.json"

ABBREVIATIONS = {
    "Gn": "Genesis", "Ex": "Exodus", "Lv": "Leviticus", "Nu": "Numbers",
    "Dt": "Deuteronomy", "Jsh": "Joshua", "Jdg": "Judges", "Ruth": "Ruth",
    "1Sa": "1 Samuel", "2Sa": "2 Samuel", "1Ki": "1 Kings", "2Ki": "2 Kings",
    "1Ch": "1 Chronicles", "2Ch": "2 Chronicles", "Ezra": "Ezra",
    "Neh": "Nehemiah", "Esth": "Esther", "Job": "Job", "Ps": "Psalms",
    "Pr": "Proverbs", "Eccl": "Ecclesiastes", "Song": "Song of Solomon",
    "Is": "Isaiah", "Jer": "Jeremiah", "La": "Lamentations", "Eze": "Ezekiel",
    "Dn": "Daniel", "Ho": "Hosea", "Joel": "Joel", "Am": "Amos",
    "Ob": "Obadiah", "Jon": "Jonah", "Mic": "Micah", "Nah": "Nahum",
    "Hab": "Habakkuk", "Zph": "Zephaniah", "Hag": "Haggai",
    "Zech": "Zechariah", "Mal": "Malachi",
    "Mt": "Matthew", "Mk": "Mark", "Lk": "Luke", "Jn": "John", "Act": "Acts",
    "Ro": "Romans", "1Co": "1 Corinthians", "2Co": "2 Corinthians",
    "Gal": "Galatians", "Eph": "Ephesians", "Phil": "Philippians",
    "Col": "Colossians", "1Th": "1 Thessalonians", "2Th": "2 Thessalonians",
    "1Ti": "1 Timothy", "2Ti": "2 Timothy", "Tit": "Titus",
    "Philemon": "Philemon", "He": "Hebrews", "Jas": "James", "1Pe": "1 Peter",
    "2Pe": "2 Peter", "1Jn": "1 John", "2Jn": "2 John", "3Jn": "3 John",
    "Jude": "Jude", "Rev": "Revelation",
}

MONTHS = [("Jan", 31), ("Feb", 28), ("Mar", 31), ("Apr", 30), ("May", 31),
          ("Jun", 30), ("Jul", 31), ("Aug", 31), ("Sep", 30), ("Oct", 31),
          ("Nov", 30), ("Dec", 31)]

READING = re.compile(
    r"^(?P<book>\d?\s?[A-Za-z]+)"
    r"(?:\s+(?P<c1>\d+)(?::(?P<v1>\d+))?"
    r"(?:-(?:(?P<c2>\d+):)?(?P<end>\d+)|(?P<more>(?:,\d+)+))?)?$")


def kjv():
    """Book -> list of verse counts by chapter, in canonical order."""
    books = {}
    for unit in json.loads(KJV.read_text())[0]["units"]:
        book, chapter = re.fullmatch(r"(.+) (\d+)", unit["title"]).groups()
        verses = [int(n) for n in re.findall(r"(?m)^(\d+)\. ", unit["content"])]
        books.setdefault(book, []).append(max(verses))
        assert len(books[book]) == int(chapter), unit["title"]
    return books


def main():
    books = kjv()
    nt = list(books).index("Matthew")
    problems = []
    read = collections.Counter()  # (book, chapter, verse) -> times read

    def note(book, c1, v1, c2, v2):
        for c in range(c1, c2 + 1):
            first = v1 if c == c1 else 1
            last = v2 if c == c2 else books[book][c - 1]
            for v in range(first, last + 1):
                read[(book, c, v)] += 1

    lines = [line.strip() for line in DAYS.read_text().splitlines() if line.strip()]
    dates = [f"{m} {d}" for m, n in MONTHS for d in range(1, n + 1)]
    if len(lines) != len(dates):
        problems.append(f"{len(lines)} days, not {len(dates)}")
    days = []
    for line, date in zip(lines, dates):
        printed, *readings = [part.strip() for part in line.split("|")]
        if printed != date:
            problems.append(f"{printed!r} where {date!r} belongs")
        if len(readings) != 4:
            problems.append(f"{date}: {len(readings)} readings")
        day = []
        for text in readings:
            m = READING.match(text)
            book = m and ABBREVIATIONS.get(m["book"].replace(" ", ""))
            if not book:
                problems.append(f"{date}: can't read {text!r}")
                continue
            chapters = books[book]
            if m["c1"] is None:
                # A one-chapter book printed by name alone ("Jude").
                if len(chapters) != 1:
                    problems.append(f"{date}: {text!r} names no chapter")
                    continue
                day.append(f"{book} 1")
                note(book, 1, 1, 1, chapters[0])
                continue
            c1 = int(m["c1"])
            if m["more"]:
                # Separate chapters ("Jer 36,45"): a reading each.
                for c in [c1] + [int(n) for n in m["more"].strip(",").split(",")]:
                    day.append(f"{book} {c}")
                    note(book, c, 1, c, chapters[c - 1])
                continue
            if m["v1"]:
                v1 = int(m["v1"])
                c2 = int(m["c2"]) if m["c2"] else c1
                v2 = int(m["end"])
                if c2 > len(chapters) or v2 > chapters[c2 - 1] or v1 > chapters[c1 - 1]:
                    problems.append(f"{date}: {text!r} isn't in the KJV")
                    continue
                day.append(f"{book} {c1}:{v1}-{c2}:{v2}" if c2 != c1 else f"{book} {c1}:{v1}-{v2}")
                note(book, c1, v1, c2, v2)
                continue
            c2 = int(m["end"]) if m["end"] else c1
            if m["c2"] or not 1 <= c1 <= c2 <= len(chapters):
                problems.append(f"{date}: {text!r} isn't in the KJV")
                continue
            day.append(f"{book} {c1}" if c1 == c2 else f"{book} {c1}-{c2}")
            note(book, c1, 1, c2, chapters[c2 - 1])
        days.append(day)

    for i, (book, chapters) in enumerate(books.items()):
        want = 2 if i >= nt or book == "Psalms" else 1
        for c, count in enumerate(chapters, 1):
            got = {read[(book, c, v)] for v in range(1, count + 1)}
            if got != {want}:
                problems.append(f"{book} {c}: read {sorted(got)} times, not {want}")

    if problems:
        print("\n".join(problems), file=sys.stderr)
        sys.exit(1)

    OUT.write_text(json.dumps({
        "comment": "Robert Murray M'Cheyne's Calendar for Daily Readings (1842, public domain), built by tools/build_mcheyne.py from tools/data/mcheyne_days.txt. Day 1 is 1 January. Books by their KJV section titles. Every Old Testament verse once, every New Testament and Psalms verse twice.",
        "id": "mcheyne",
        "name": "M'Cheyne's calendar",
        "detail": "Four readings a day: the Old Testament once, the New Testament and Psalms twice",
        "days": days,
    }, ensure_ascii=False, indent=1) + "\n")
    print(f"Wrote {OUT.relative_to(ROOT)}: {len(days)} days, "
          f"{sum(len(d) for d in days)} readings")


if __name__ == "__main__":
    main()
