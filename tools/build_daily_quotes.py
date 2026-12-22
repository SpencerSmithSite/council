#!/usr/bin/env python3
"""Build assets/daily_quotes.json, the quote-of-the-day widget's lines.

tools/data/daily_quotes.json names places to look, not text: a work (by a
piece of its author's name and of its title) and a few words the line holds.
This finds those words in the work's units in the corpus and takes the whole
sentence around them, exactly as the corpus has it, so every line the widget
shows is the library's own text (Captain's rule 5: primary text only). A line
the corpus doesn't hold, or holds only as an over-long sentence, is reported
and left out; nothing is ever typed in by hand.

Each entry records the work and the content unit it came from, to open it in
the reader, and the work's tradition as the library names it. Both apps pick
the line for a date as entry (days since 2000-01-01, in the reader's
calendar) mod count, the catechism's rule.

Usage:
  python3 tools/build_daily_quotes.py                 # rewrite the file
  python3 tools/build_daily_quotes.py --db other.db   # read another corpus
  python3 tools/build_daily_quotes.py --check         # exit 1 if stale

Needs the full corpus (assets/theology.db on Captain's Mac): the bundled
core holds only the King James Version. Standard library only.
"""

from __future__ import annotations

import argparse
import json
import re
import sqlite3
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
DB = ROOT / "assets" / "theology.db"
SEEDS = ROOT / "tools" / "data" / "daily_quotes.json"
OUT = ROOT / "assets" / "daily_quotes.json"

# A line long enough to stand alone, short enough for the medium widget's
# three lines of display serif.
MIN_LENGTH = 24
MAX_LENGTH = 200

_FOLD = str.maketrans({"\u2019": "'", "\u2018": "'", "\u201c": '"', "\u201d": '"', "\u2014": "-"})


def _fold(text: str) -> str:
    """For matching only: straight quotes, one space, lower case."""
    return re.sub(r"\s+", " ", text.translate(_FOLD)).lower()


def _curl(text: str) -> str:
    """Typewriter quotes made typographic, as Home sets the catechism
    (tools/build_daily_catechism.py)."""
    text = re.sub(r"(?<=\w)'(?=\w)", "\u2019", text)
    text = re.sub(r"(^|[\s(\[\u2014-])'", "\\1\u2018", text)
    text = text.replace("'", "\u2019")
    text = re.sub(r'(^|[\s(\[\u2014-])"', "\\1\u201c", text)
    return text.replace('"', "\u201d")


_END = re.compile(r"[.!?](?:[\"'\u201d\u2019)\]]*)(?=\s|$)")


def sentence_around(text: str, find: str) -> str | None:
    """The sentence of `text` holding `find` (matched loosely: case, quotes
    and spacing aside), whitespace collapsed; or, where that sentence is too
    long, its clause between semicolons or colons. None when `find` isn't in
    `text` or no piece of it fits."""
    flat = re.sub(r"\s+", " ", text).strip()
    at = _fold(flat).find(_fold(find))
    if at < 0:
        return None
    # Folding keeps every character's place (one for one, spaces already
    # single), so `at` is a place in `flat` too.
    start = 0
    for m in _END.finditer(flat, 0, at):
        start = m.end()
    end_match = _END.search(flat, at + len(find))
    end = end_match.end() if end_match else len(flat)
    sentence = flat[start:end].strip()
    # A heading or a line broken off by the page ("the knowledge of God and
    # of ourselves.") is no sentence: it must begin as one.
    if not re.match(r"[\"'\u201c\u2018(\[]*[A-Z]", sentence):
        return None
    if len(sentence) <= MAX_LENGTH:
        if not re.search(r"[.!?][\"'\u201d\u2019)\]]*$", sentence):
            return None
        return sentence if len(sentence) >= MIN_LENGTH else None
    # Too long: the clause holding the words, where it ends a sentence of
    # its own. One that ends in a semicolon or a colon is passed over: a
    # full stop put in its place would be a word of ours in the text.
    offset = at - start
    pieces = re.split(r"(?<=[;:])\s+", sentence)
    position = 0
    for piece in pieces:
        if position <= offset < position + len(piece) + 1:
            clause = piece.rstrip(";: ")
            if not clause[:1].isupper():
                return None
            if not re.search(r"[.!?][\"'\u201d\u2019)\]]*$", clause):
                return None
            return clause if MIN_LENGTH <= len(clause) <= MAX_LENGTH else None
        position += len(piece) + 1
    return None


def find(db: sqlite3.Connection, seed: dict) -> dict | None:
    sources = db.execute(
        """SELECT s.id, s.title, s.author, t.name FROM sources s
           LEFT JOIN traditions t ON t.id = s.tradition_id
           WHERE s.title LIKE ? AND COALESCE(s.author, '') LIKE ?
           ORDER BY s.id""",
        (f"%{seed['title']}%", f"%{seed['author']}%")).fetchall()
    for source_id, title, author, tradition in sources:
        units = db.execute(
            "SELECT id, content FROM content_units WHERE source_id = ? ORDER BY sequence, id",
            (source_id,))
        for unit_id, content in units:
            line = sentence_around(content or "", seed["find"])
            if line:
                who = seed["author"] or None
                return {"text": _curl(line), "author": _display_author(who, author),
                        "citation": _curl(seed["work"] or title), "tradition": tradition,
                        "sourceId": source_id, "sourceTitle": title, "unitId": unit_id}
    return None


def _display_author(seed_author: str | None, corpus_author: str | None) -> str:
    """The name the attribution shows: the short name the seed looked for
    ("Augustine"), not the corpus's long form ("Aurelius Augustine, Bishop
    of Hippo"). Empty for a work of the church rather than of one writer (a
    confession, a catechism), which the widget names by the work alone."""
    return seed_author or ""


def build(db_path: Path) -> tuple[str, list[str]]:
    seeds = json.loads(SEEDS.read_text(encoding="utf-8"))["quotes"]
    db = sqlite3.connect(f"file:{db_path}?mode=ro", uri=True)
    quotes, missing, seen = [], [], set()
    for seed in seeds:
        entry = find(db, seed)
        if entry is None:
            missing.append(f"{seed['author'] or seed['title']}: {seed['find']!r}")
            continue
        if entry["text"] in seen:
            continue
        seen.add(entry["text"])
        quotes.append(entry)
    doc = {
        "comment": "Generated by tools/build_daily_quotes.py from the corpus and "
                   "tools/data/daily_quotes.json. Each text is the corpus's own sentence. "
                   "The quote for a date is entry (days since 2000-01-01, in the reader's "
                   "calendar) mod count. unitId is the content unit holding it.",
        "epoch": "2000-01-01",
        "quotes": quotes,
    }
    return json.dumps(doc, indent=1, ensure_ascii=False) + "\n", missing


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--db", type=Path, default=DB)
    parser.add_argument("--check", action="store_true")
    args = parser.parse_args()
    text, missing = build(args.db)
    for line in missing:
        print(f"not in the corpus, left out: {line}", file=sys.stderr)
    if args.check:
        if not OUT.exists() or OUT.read_text(encoding="utf-8") != text:
            print("daily_quotes.json is stale: run tools/build_daily_quotes.py", file=sys.stderr)
            return 1
        return 0
    OUT.write_text(text, encoding="utf-8")
    print(f"wrote {OUT.relative_to(ROOT)}: {len(json.loads(text)['quotes'])} quotes")
    return 0


if __name__ == "__main__":
    sys.exit(main())
