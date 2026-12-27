#!/usr/bin/env python3
"""Which King James verse a verse of another Bible is.

What the library says about a verse is looked up by the King James Version's
numbers (tools/build_scripture_index.py). Most English Bibles share them, but
in a few chapters the same number holds other words: Young's ends Genesis 8:15
with what the King James has as verse 16, and the Geneva's Job 40:10 is the
King James's 40:15. shared/verse-numbers.json lists every verse that differs in
each Bible the verse sheet is offered in (issue 323). This turns it into

  lib/src/services/verse_numbers.g.dart
  apple/CouncilCore/Sources/CouncilCore/Reading/VerseNumbers.g.swift

Reading a row
  "Numbers 13:2-34 = Numbers 13:1-33"        verse for verse
  "Genesis 8:15 = Genesis 8:15-16"           one verse with the words of two
  "John 7:53 = John 7:53, John 8:1"          the same, over a chapter's end
A verse in no row has the King James's own number. `absent` names the King
James verses whose words the Bible hasn't got, and `read` the places where the
comparison below says one thing and reading both verses says another.

Where the rows come from
  From the words of the Bibles themselves (the units files in tools/data), not
  from any published table. `--audit` lines up each Bible with the King James,
  chapter by chapter, by their longest common run of words, the rarer words
  weighing more. A verse has another's words when at least half of that King
  James verse is in it, or when most of what it shares with the King James is
  from there. Every row was then read against both texts. A verse divided a few
  words early or late, which leaves each half where it was, is not a row.

  The Douay-Rheims and Brenton's Septuagint aren't in it, so the sheet isn't
  offered there: they number most of the Psalms another way, among much else,
  and translate other texts, so their words don't settle every verse.

Usage:
  python3 tools/verse_numbers.py           # rewrite both files
  python3 tools/verse_numbers.py --check   # exit 1 if either is stale
  python3 tools/verse_numbers.py --audit   # compare every verse (a minute)

Standard library only, so CI can run it before installing any toolchain.
"""

from __future__ import annotations

import argparse
import json
import math
import multiprocessing
import re
import sys
import unicodedata
from collections import Counter, defaultdict
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
SOURCE = ROOT / "shared" / "verse-numbers.json"
REFERENCES = ROOT / "shared" / "golden" / "references" / "references.json"
DATA = ROOT / "tools" / "data"
DART_OUT = ROOT / "lib" / "src" / "services" / "verse_numbers.g.dart"
SWIFT_OUT = (ROOT / "apple" / "CouncilCore" / "Sources" / "CouncilCore"
             / "Reading" / "VerseNumbers.g.swift")
KJV_UNITS = "kjv_units.json"

BOOKS = [b["name"] for b in json.loads(REFERENCES.read_text())["books"]]
PLACE = re.compile(r"(.+) (\d+):(\d+)(?:-(\d+))?")


class TableError(Exception):
    pass


def verse_key(book, chapter, verse):
    return (BOOKS.index(book) + 1) * 1000000 + chapter * 1000 + verse


def name(key):
    return f"{BOOKS[key // 1000000 - 1]} {key // 1000 % 1000}:{key % 1000}"


def span(text):
    """"Job 39:1-3" as its first verse's key and how many verses it is."""
    match = PLACE.fullmatch(text.strip())
    if not match or match[1] not in BOOKS:
        raise TableError(f"not a verse: {text!r}")
    first, last = int(match[3]), int(match[4] or match[3])
    if last < first:
        raise TableError(f"runs backwards: {text!r}")
    return verse_key(match[1], int(match[2]), first), last - first + 1


def rows(bible):
    """The rows as (first, last, King James's first), keys as in the index
    (book * 1000000 + chapter * 1000 + verse). A verse in two is both."""
    out = []
    for text in bible["rows"]:
        here, _, there = text.partition(" = ")
        first, count = span(here)
        spans = [span(part) for part in there.split(",")]
        if len(spans) == 1 and spans[0][1] == count:
            out.append((first, first + count - 1, spans[0][0]))
        elif count == 1:
            out += [(first, first, start + i) for start, n in spans for i in range(n)]
        else:
            raise TableError(f"the two sides differ in length: {text!r}")
    if out != sorted(out):
        raise TableError(f"{bible['slug']}: rows out of order")
    return out


def missing(here, kjv):
    """Runs of the King James's numbers that a Bible hasn't got: verses it
    leaves out, and those it has under another number. (first, last, 0)."""
    out = []
    for key in sorted(set(kjv) - set(here)):
        if out and out[-1][1] == key - 1:
            out[-1] = (out[-1][0], key, 0)
        else:
            out.append((key, key, 0))
    return out


def king_james(table, key):
    """The King James verses that verse `key` is."""
    return [there + key - first for first, last, there in table
            if first <= key <= last] or [key]


def load():
    return json.loads(SOURCE.read_text(encoding="utf-8"))["bibles"]


# ------------------------------------------------------------------- the texts

def verses(units):
    """{verse key: words} of a Bible's units file, the 66 books only."""
    found = {}
    for unit in json.loads((DATA / units).read_text(encoding="utf-8"))[0]["units"]:
        book, _, chapter = unit["title"].rpartition(" ")
        if book not in BOOKS:
            continue
        for line in unit["content"].split("\n"):
            match = re.match(r"\s*(\d{1,3})\.\s*(.*)", line)
            if match:
                found[verse_key(book, int(chapter), int(match[1]))] = match[2]
    return found


def problems(bible, here, kjv):
    """What is wrong with a Bible's rows, against its text and the King
    James's: a verse either hasn't got, or one of the King James's that no
    verse here answers for and `absent` doesn't own to."""
    table = rows(bible)
    out = []
    for first, last, there in table:
        for key in range(first, last + 1):
            if key not in here:
                out.append(f"no {name(key)} here")
            if there + key - first not in kjv:
                out.append(f"no {name(there + key - first)} in the King James")
    homes = set()
    for key in here:
        found = king_james(table, key)
        homes.update(found)
        out += [f"{name(key)} is no King James verse" for k in found if k not in kjv]
    absent = [name(k) for k in sorted(set(kjv) - homes)]
    if absent != bible["absent"]:
        out.append(f"absent is {absent}, not {bible['absent']}")
    return out


# ------------------------------------------------------------------- the audit

def stem(word):
    """A word as old and new spellings share it: "Iudgeth", "judges"."""
    word = unicodedata.normalize("NFKD", word.lower())
    word = "".join(c for c in word if c.isalpha())
    word = word.replace("j", "i").replace("y", "i").replace("v", "u").replace("w", "uu")
    word = re.sub(r"(.)\1+", r"\1", word)
    if len(word) > 4:
        word = re.sub(r"(eth|est|ing|ed|es|e|s)$", "", word)
    return word.rstrip("e")[:6] or word


def stems(text):
    return [s for s in map(stem, re.findall(r"[^\W\d_]+(?:['\u2019][^\W\d_]+)*", text)) if s]


def by_chapter(found):
    chapters = defaultdict(list)
    for key in sorted(found):
        chapters[key // 1000].append((key, stems(found[key])))
    return chapters


def align(here, there, weight):
    """{(verse here, verse there): weight shared} along the heaviest common
    run of the two lists of (verse, words)."""
    places = defaultdict(list)
    column = 0
    owner = []
    for key, words in there:
        for word in words:
            places[word].append(column)
            owner.append(key)
            column += 1
    # A Fenwick tree of the heaviest run ending before each column.
    tree = [(0.0, None)] * (column + 1)
    for key, words in here:
        for word in words:
            value = weight.get(word, 0)
            if value < 0.5:             # "and", "the": everywhere, so no evidence
                continue
            for at in reversed(places.get(word, ())):
                best, i = (0.0, None), at
                while i > 0:
                    if tree[i][0] > best[0]:
                        best = tree[i]
                    i -= i & -i
                # Equal runs go to the verse of the same number.
                shared = value * (1.2 if owner[at] == key else 1.0)
                run = (best[0] + shared, (key, owner[at], value, best[1]))
                i = at + 1
                while i <= column:
                    if run[0] > tree[i][0]:
                        tree[i] = run
                    i += i & -i
    best, i = (0.0, None), column
    while i > 0:
        if tree[i][0] > best[0]:
            best = tree[i]
        i -= i & -i
    shared, step = Counter(), best[1]
    while step:
        shared[step[0], step[1]] += step[2]
        step = step[3]
    return shared


def compare(bible):
    """[(verse, what its words say, what the rows say)] where they differ."""
    kjv = verses(KJV_UNITS)
    here = verses(bible["units"])
    counts = Counter(s for text in kjv.values() for s in set(stems(text)))
    weight = {s: math.log(len(kjv) / n) for s, n in counts.items()}
    rare = weight and max(weight.values())
    table = rows(bible)
    theirs, ours = by_chapter(kjv), by_chapter(here)
    out = []
    for chapter, listed in ours.items():
        # The verses either side too, for a chapter that begins elsewhere.
        around = [v for c in (chapter - 1, chapter, chapter + 1) if c // 1000 == chapter // 1000
                  for v in (theirs.get(c, [])[-9:] if c < chapter
                            else theirs.get(c, [])[:9] if c > chapter else theirs.get(c, []))]
        near = {k: v for k, v in around}
        size = lambda words: sum(weight.get(w, rare) for w in words)
        # Of two verses that changed places, one run can hold only one: it is
        # reported, and the other shares nothing and is passed over.
        shared = align(listed, around, weight)
        for key, words in listed:
            mine = {t: s for (k, t), s in shared.items() if k == key}
            total, whole = sum(mine.values()), size(words)
            said = sorted(t for t, s in mine.items()
                          if s >= size(near[t]) / 2 or s > total / 2 and s >= 0.3 * whole)
            if said and said != king_james(table, key):
                out.append((name(key), [name(k) for k in said],
                            [name(k) for k in king_james(table, key)]))
    return bible["slug"], out


def audit():
    failed = 0
    with multiprocessing.Pool() as pool:
        for bible, (slug, found) in zip(load(), pool.imap(compare, load())):
            new = [f for f in found if f[0] not in bible["read"]]
            stale = sorted(set(bible["read"]) - {f[0] for f in found})
            print(f"{slug}: {len(bible['rows'])} rows, {len(new)} to read")
            for verse, said, listed in new:
                print(f"  {verse}: the words say {', '.join(said)}; the rows {', '.join(listed)}")
            for verse in stale:
                print(f"  {verse}: under `read`, but the words agree with the rows")
            failed += len(new) + len(stale)
    return 1 if failed else 0


# ------------------------------------------------------------------ the output

HEADER = ("// Generated by tools/verse_numbers.py \u2014 edit shared/verse-numbers.json, not this file.\n"
          "// CI fails when this is stale: python3 tools/verse_numbers.py --check\n\n")


def outputs(bibles):
    kjv = verses(KJV_UNITS)
    dart = [HEADER, "part of 'verse_numbers.dart';\n\n",
            "/// Per Bible, by slug: runs of verses that aren't the King James's of the\n"
            "/// same number, as (first, last, the King James verse the first one is).\n"
            "/// 0 where the Bible has no verse of these numbers.\n"
            "const Map<String, List<(int, int, int)>> _rowsByBible = {\n"]
    swift = [HEADER, "extension VerseNumbers {\n",
             "    /// Per Bible, by slug: runs of verses that aren't the King James's of the\n"
             "    /// same number, and the King James verse the first one is: 0 where the\n"
             "    /// Bible has no verse of these numbers.\n"
             "    static let rowsByBible: [String: [Row]] = [\n"]
    for bible in bibles:
        table = sorted(rows(bible) + missing(verses(bible["units"]), kjv))
        if not table:
            dart.append(f"  '{bible['slug']}': [],\n")
            swift.append(f"        \"{bible['slug']}\": [],\n")
            continue
        dart.append(f"  '{bible['slug']}': [\n")
        swift.append(f"        \"{bible['slug']}\": [\n")
        for first, last, there in table:
            dart.append(f"    ({first}, {last}, {there}),\n")
            swift.append(f"            Row(first: {first}, last: {last}, kingJames: {there}),\n")
        dart.append("  ],\n")
        swift.append("        ],\n")
    dart.append("};\n")
    swift.append("    ]\n}\n")
    return {DART_OUT: "".join(dart), SWIFT_OUT: "".join(swift)}


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    group = parser.add_mutually_exclusive_group()
    group.add_argument("--check", action="store_true",
                       help="exit non-zero if a generated file is stale")
    group.add_argument("--audit", action="store_true",
                       help="compare every verse's words with the King James's")
    args = parser.parse_args(argv)
    try:
        if args.audit:
            return audit()
        wanted = outputs(load())
    except (TableError, json.JSONDecodeError) as e:
        print(f"verse_numbers: {e}", file=sys.stderr)
        return 2
    stale = [p.relative_to(ROOT) for p, text in wanted.items()
             if not p.exists() or p.read_text(encoding="utf-8") != text]
    if args.check:
        if stale:
            print("verse_numbers: stale, run python3 tools/verse_numbers.py: "
                  + ", ".join(map(str, stale)), file=sys.stderr)
            return 1
        print("verse_numbers: generated files current")
        return 0
    for path, text in wanted.items():
        path.write_text(text, encoding="utf-8")
        print(f"wrote {path.relative_to(ROOT)}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
