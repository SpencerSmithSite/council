#!/usr/bin/env python3
"""Build assets/daily_devotional.json, the Home screen's Spurgeon reading.

Spurgeon's *Morning and Evening* (a reading for each morning and evening of
the year) and *Faith's Checkbook* (a promise for each day) are in the Charles
Spurgeon pack, not the bundled library. Home shows the day's text, its
reference and the reading's opening lines from this file, whether or not the
pack is installed; with the pack, the reading opens in full.

Each entry is keyed by month and day ("12-13"), the same in every year: 29
February is read only in leap years, as in the books themselves.

The readings are taken from the corpus (the full assets/theology.db that
build_packs.py ships from, or any database holding the two sources), so the
opening lines always match the passage they open, and the unit ids are those
the pack installs.

Usage:
  python3 tools/build_daily_devotional.py                 # rewrite the file
  python3 tools/build_daily_devotional.py --db other.db   # read another corpus
  python3 tools/build_daily_devotional.py --check         # exit 1 if stale

Standard library only.
"""

from __future__ import annotations

import argparse
import calendar
import json
import re
import sqlite3
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
from build_daily_catechism import _curl  # noqa: E402

ROOT = Path(__file__).resolve().parent.parent
DB = ROOT / "assets" / "theology.db"
OUT = ROOT / "assets" / "daily_devotional.json"

MORNING_EVENING = "morning-and-evening-daily-readings-2"
CHECKBOOK = "faith-s-checkbook-2"

MONTHS = {name: i for i, name in enumerate(calendar.month_name) if name}
_MONTH_ABBR = {"Jan": 1, "Feb": 2, "Mar": 3, "March": 3, "Apr": 4, "April": 4,
               "May": 5, "June": 6, "Jun": 6, "July": 7, "Jul": 7, "Aug": 8,
               "Sept": 9, "Sep": 9, "Oct": 10, "Nov": 11, "Dec": 12}

# About two sentences of the reading: enough to taste it on Home.
EXCERPT_CHARS = 300
EXCERPT_MIN = 140


def _tidy(text: str) -> str:
    text = re.sub(r"\s+", " ", text).strip()
    text = re.sub(r"\s*--\s*", "—", text)
    return _curl(text)


def _excerpt(paras: list[str], text: str = "") -> str:
    """The reading's opening sentences, ending on a full stop rather than
    mid-sentence: at least [EXCERPT_MIN] characters where the sentences
    allow, and no more than about [EXCERPT_CHARS]. A reading that opens by
    repeating its text starts after it, as Home sets the text just above."""
    sentences = re.split(r"(?<=[.!?\u201d])\s+(?=[\u201c\u2018A-Z])",
                         _tidy(" ".join(paras)))
    if len(sentences) > 1 and _same(sentences[0], text):
        sentences = sentences[1:]
    out = sentences[0]
    for s in sentences[1:]:
        if len(out) >= EXCERPT_MIN and len(out) + 1 + len(s) > EXCERPT_CHARS:
            break
        out += " " + s
        if len(out) >= EXCERPT_CHARS:
            break
    return out


def _same(a: str, b: str) -> bool:
    letters = lambda s: re.sub(r"[^a-z]", "", s.lower())  # noqa: E731
    return bool(b) and letters(a) == letters(b)


def _unquote(text: str) -> str:
    """The text without the quotation marks round it: Home sets it in the
    display serif, where the marks would hang."""
    text = text.strip()
    if text[:1] in "\"“" and text[-1:] in "\"”":
        text = text[1:-1].strip()
    return text


def _source(db: sqlite3.Connection, slug: str):
    row = db.execute("SELECT id, title FROM sources WHERE slug = ?",
                     (slug,)).fetchone()
    if row is None:
        raise SystemExit(f"{slug}: not in the database (pass --db)")
    units = db.execute(
        "SELECT id, title, content FROM content_units "
        "WHERE source_id = ? ORDER BY sequence", (row[0],)).fetchall()
    return row[0], row[1], units


def morning_evening(db):
    """One unit a reading, titled "Morning, January 1": the text in quotation
    marks, its reference, then the reading."""
    source_id, title, units = _source(db, MORNING_EVENING)
    days: dict[str, dict] = {}
    for unit_id, unit_title, content in units:
        # One reading (Evening, August 30) has two texts; the ingester put
        # the first in its title: 'Evening, August 30 — "Heal me, O Lord..."'.
        m = re.match(r"^(Morning|Evening), (\w+) (\d+)(?: — (\".*))?$",
                     unit_title or "")
        if not m or m[2] not in MONTHS:
            raise SystemExit(f"Morning and Evening: unexpected title {unit_title!r}")
        paras = [p.strip() for p in content.split("\n\n") if p.strip()]
        if m[4]:
            paras.insert(0, m[4])
        if len(paras) < 3 or not paras[0].startswith('"'):
            raise SystemExit(f"{unit_title}: no text and reference at the head")
        body = paras[2:]
        # A second text and its reference, before the reading itself.
        while len(body) > 2 and body[0].startswith('"') and len(body[1]) < 40:
            body = body[2:]
        key = f"{MONTHS[m[2]]:02d}-{int(m[3]):02d}"
        text = _unquote(_tidy(paras[0]))
        days.setdefault(key, {"date": key})[m[1].lower()] = {
            "text": text,
            "reference": _tidy(paras[1]),
            "excerpt": _excerpt(body, text),
            "unitId": unit_id,
        }
    out = [days[k] for k in sorted(days)]
    if len(out) != 366 or any("morning" not in d or "evening" not in d for d in out):
        raise SystemExit("Morning and Evening: not a morning and evening for every day")
    return {"sourceId": source_id, "title": title, "days": out}


_SMALL_WORDS = {"a", "an", "and", "as", "at", "but", "by", "for", "from", "in",
                "into", "nor", "of", "on", "or", "the", "to",
                "unto", "upon", "with"}


def _title_case(text: str) -> str:
    """"THE BIBLE'S FIRST PROMISE" as "The Bible's First Promise"."""
    words = text.lower().split(" ")
    out = []
    for i, word in enumerate(words):
        if i and word in _SMALL_WORDS:
            out.append(word)
            continue
        # Capitalise the first letter, past any opening quotation mark.
        m = re.search(r"[a-z]", word)
        out.append(word if m is None else
                   word[:m.start()] + word[m.start()].upper() + word[m.start() + 1:])
    return " ".join(out)


_REFERENCE = r"((?:I{1,3} )?[A-Z][a-z]+\.? \d+: ?\d.*)"


def _promise(para: str):
    """The promise and its reference from '"Yea, I will help thee." Isa. 41:10'.
    A few lost their closing quotation mark ('...he hath known my name Ps.
    91:14'), so failing a closing mark the reference is found by its shape."""
    m = re.match(r'^"(.*)"\s*([^"]{1,30})$', para, re.S)
    if not m:
        m = re.match(r'^"(.*?)[\'"]?\s+' + _REFERENCE + r"$", para, re.S)
    return (m[1].strip(), m[2].strip()) if m else None


_DAY = re.compile(r"^(Jan|Feb|March|April|May|June|July|Aug|Sept|Oct|Nov|Dec)\.? (\d+)$")


def checkbook(db):
    """The months run on through length-cut units: each day is a "Jan. 6"
    line, the promise's title in capitals, the promise in quotation marks
    followed by its reference, then the comment. Each month's first day has
    no date line of its own; the unit's title carries it ("THE MONTH OF
    JANUARY — Jan. 1 (1 of 7)")."""
    source_id, title, units = _source(db, CHECKBOOK)
    entries: list[dict] = []
    current = None
    for unit_id, unit_title, content in units:
        first = re.search(r" — (\S+?)\.? (\d+) \(1 of \d+\)$", unit_title or "")
        if unit_title and unit_title.startswith("FAITH'S CHECKBOOK"):
            continue  # the preface
        if first:
            current = {"month": _MONTH_ABBR[first[1]], "day": int(first[2]),
                       "unitId": unit_id, "paras": []}
            entries.append(current)
        for para in content.split("\n\n"):
            para = para.strip()
            if not para:
                continue
            m = _DAY.match(para)
            if m:
                current = {"month": _MONTH_ABBR[m[1]], "day": int(m[2]),
                           "unitId": unit_id, "paras": []}
                entries.append(current)
            elif current is not None:
                current["paras"].append(para)
    days = []
    for e in entries:
        paras = e["paras"]
        key = f"{e['month']:02d}-{e['day']:02d}"
        verse = _promise(paras[1]) if len(paras) > 2 else None
        if not verse:
            raise SystemExit(f"Faith's Checkbook {key}: no title, promise or comment")
        text = _tidy(verse[0])
        days.append({
            "date": key,
            # The title as the book sets it, to find it in the reader.
            "find": paras[0],
            "title": _title_case(_tidy(paras[0])),
            "text": text,
            "reference": _tidy(verse[1]),
            "excerpt": _excerpt(paras[2:], text),
            "unitId": e["unitId"],
        })
    days.sort(key=lambda d: d["date"])
    if [d["date"] for d in days] != [
            f"{m:02d}-{d:02d}" for m in range(1, 13)
            for d in range(1, calendar.monthrange(2000, m)[1] + 1)]:
        raise SystemExit("Faith's Checkbook: not one promise for every day")
    return {"sourceId": source_id, "title": title, "days": days}


def build(db_path: Path) -> str:
    db = sqlite3.connect(f"file:{db_path}?mode=ro", uri=True)
    doc = {
        "comment": "Generated by tools/build_daily_devotional.py from the corpus. "
                   "Each day is keyed by month and day; 02-29 only in leap years. "
                   "unitId is the content unit holding the reading, in the "
                   "Charles Spurgeon pack; find is the Checkbook day's title "
                   "as the reader shows it.",
        "pack": "author-spurgeon",
        "morningEvening": morning_evening(db),
        "checkbook": checkbook(db),
    }
    return json.dumps(doc, indent=1, ensure_ascii=False) + "\n"


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--db", type=Path, default=DB)
    parser.add_argument("--check", action="store_true")
    args = parser.parse_args()
    text = build(args.db)
    if args.check:
        if not OUT.exists() or OUT.read_text(encoding="utf-8") != text:
            print(f"{OUT.relative_to(ROOT)} is stale: run {Path(__file__).name}")
            return 1
        return 0
    OUT.write_text(text, encoding="utf-8")
    print(f"wrote {OUT.relative_to(ROOT)} ({len(text) // 1024} KB)")
    return 0


if __name__ == "__main__":
    sys.exit(main())
