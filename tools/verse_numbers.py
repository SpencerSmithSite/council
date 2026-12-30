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
  "Psalms 3:1 = Psalms 3:0"                  a psalm's title, which the King
                                             James has but doesn't number
  "Esther 10:4-13 = none"                    not in the King James
A verse in no row has the King James's own number. `absent` names the King
James verses whose words the Bible hasn't got ("Esther" for the whole book),
and `read` the places where the comparison below says one thing and reading
both verses says another. `thin` names the pairs in a row of several whose
words hardly show it, each read and with the reason.

Where the rows come from
  From the words of the Bibles themselves (the units files in tools/data), not
  from any published table. `--audit` lines up each Bible with the King James,
  chapter by chapter, by their longest common run of words, the rarer words
  weighing more. A verse has another's words when at least half of that King
  James verse is in it, or when most of what it shares with the King James is
  from there. Every row was then read against both texts. A verse divided a few
  words early or late, which leaves each half where it was, is not a row. In the
Psalms of the Douay-Rheims and Brenton's Septuagint a whole clause is enough.

The Douay-Rheims and Brenton's Septuagint
  These number most of the Psalms one lower, count a psalm's title as a verse,
  and in Brenton's put whole chapters elsewhere (Jeremiah 25 to 51, Exodus 36
  to 39, Proverbs 30). They also translate other texts, so they share fewer
  words with the King James. Their rows were found by lining each up with seven
  Bibles that count as the King James does, not with it alone, and every verse
  that left in doubt was read beside it (issue 323). `freer` marks them: where
  the words find only some of the verses in a row, --audit lets it be. A few
  things that follow:
  - Brenton's extra verses ("4a.") have no number of their own in the apps, and
    belong to the verse before. Where one of them is all it has of a King James
    verse, that verse is in the row: Joshua 9:2 has 8:30-35 too.
  - Its Daniel and Esther are named "Daniel (Greek)" and "Esther (Greek)", not
    the names of the 66 books, so the sheet isn't offered in them.
  - Joel 4 is a chapter only because a row has it.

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
import textwrap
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
CHAPTERS = [b["chapters"] for b in json.loads(REFERENCES.read_text())["books"]]
PLACE = re.compile(r"(.+) (\d+):(\d+)(?:-(\d+))?")

# What a row has for the King James verse when there is none: the Bible's own
# verses that the King James hasn't got, and the King James's numbers that the
# Bible hasn't got.
NOT_THERE, NOT_HERE = -1, 0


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
        if there == "none":
            out.append((first, first + count - 1, NOT_THERE))
            continue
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
    leaves out, and those it has under another number."""
    out, apart = [], True
    for key in sorted(set(kjv) | set(here)):
        if key in here:
            apart = True
        elif apart:
            out.append((key, key, NOT_HERE))
            apart = False
        else:
            out[-1] = (out[-1][0], key, NOT_HERE)
    return out


def king_james(table, key):
    """The King James verses that verse `key` is."""
    found = [(first, there) for first, last, there in table if first <= key <= last]
    return [there + key - first for first, there in found if there != NOT_THERE] if found else [key]


def listed(places, kjv):
    """The King James verses that `absent` names: "Mark 7:16", "Job 1:2-4" or
    a whole book."""
    out = set()
    for place in places:
        if place in BOOKS:
            out |= {k for k in kjv if k // 1000000 == BOOKS.index(place) + 1}
        else:
            first, count = span(place)
            out |= set(range(first, first + count))
    return out


def load():
    return json.loads(SOURCE.read_text(encoding="utf-8"))["bibles"]


# ------------------------------------------------------------------- the texts

def verses(units, table=()):
    """{verse key: words} of a Bible's units file, the 66 books only.

    A line without a number of its own ("4a.") belongs to the verse before it,
    as it does in the reader. A chapter past the King James's last is left out
    unless `table` has it, as VerseKey.of leaves it out in the apps."""
    found = {}
    extra = {first // 1000 for first, _, there in table if there > 0}
    for unit in json.loads((DATA / units).read_text(encoding="utf-8"))[0]["units"]:
        book, _, chapter = unit["title"].rpartition(" ")
        if book not in BOOKS:
            continue
        at = verse_key(book, int(chapter), 0)
        if int(chapter) > CHAPTERS[BOOKS.index(book)] and at // 1000 not in extra:
            continue
        key = None
        for line in unit["content"].split("\n"):
            match = re.match(r"\s*(\d{1,3})\.\s*(.*)", line)
            if match:
                key = at + int(match[1])
                found[key] = match[2]
            elif key and line.strip():
                found[key] += " " + re.sub(r"^\s*\d+[a-z]\.\s*", "", line)
    return found


def own_verses(bible):
    """verses() of a Bible in the table."""
    return verses(bible["units"], rows(bible))


def problems(bible, text, kjv):
    """What is wrong with a Bible's rows, against its text and the King
    James's: a verse either hasn't got, or one of the King James's that no
    verse here answers for and `absent` doesn't own to."""
    table = rows(bible)
    out = []
    for first, last, there in table:
        for key in range(first, last + 1):
            if key not in text:
                out.append(f"no {name(key)} here")
            theirs = there + key - first
            if there != NOT_THERE and theirs not in kjv and not is_title(theirs):
                out.append(f"no {name(theirs)} in the King James")
    homes = set()
    for key in text:
        found = king_james(table, key)
        homes.update(found)
        out += [f"{name(key)} is no King James verse" for k in found
                if k not in kjv and not is_title(k)]
    gone, said = set(kjv) - homes, listed(bible["absent"], kjv)
    if gone != said:
        out.append(f"absent should have {[name(k) for k in sorted(gone - said)]}, "
                   f"and not {[name(k) for k in sorted(said - gone)]}")
    return out


def is_title(key):
    """Whether a King James verse is a psalm's title: its verse 0."""
    return key // 1000000 == BOOKS.index("Psalms") + 1 and key % 1000 == 0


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


def align(here, there, weight, expected=lambda key: (key,)):
    """{(verse here, verse there): weight shared} along the heaviest common
    run of the two lists of (verse, words). Of equal runs, the one through the
    verses a verse is `expected` to be."""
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
        likely = expected(key)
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
                shared = value * (1.2 if owner[at] in likely else 1.0)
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


def stretches(keys, table, order):
    """`keys`, the verses of a chapter, cut where the King James's verses they
    are stop following on: [(those verses, the King James's from a few before
    them to a few after)]."""
    out, last = [], None
    for key in keys:
        theirs = [order[k] for k in king_james(table, key) if k in order]
        if theirs and last is not None and not -2 <= theirs[0] - last <= 9:
            out.append([])
        elif not out:
            out.append([])
        out[-1].append(key)
        last = theirs[-1] if theirs else last
    kjv = list(order)
    for part in out:
        book = part[0] // 1000000
        # A psalm's title is before its first verse.
        at = [order[k + (k % 1000 == 0)] for key in part for k in king_james(table, key)
              if k in order or is_title(k)]
        near = kjv[max(0, min(at) - 9):max(at) + 10] if at else []
        yield part, [k for k in near if k // 1000000 == book]


# How much of a King James verse, by weight of words, another verse has to have
# for a row to say that it holds two and mean it.
THIN = 0.2


def thin(bible, own, theirs, size):
    """The pairs a verse of several is said to be, "Genesis 8:16 = Genesis
    8:15", whose words hardly bear it out. The comparison by runs can't see a
    verse too many in a row: this looks at each by itself."""
    table, out = rows(bible), []
    for key, words in own.items():
        listed = king_james(table, key)
        for there in listed if len(listed) > 1 else ():
            if there in theirs:
                shared = Counter(words) & Counter(theirs[there])
                if size(shared.elements()) < THIN * size(theirs[there]):
                    out.append(f"{name(key)} = {name(there)}")
    return out


def compare(bible):
    """[(verse, what its words say, what the rows say)] where they differ, and
    the pairs that are thin()."""
    kjv = verses(KJV_UNITS)
    counts = Counter(s for text in kjv.values() for s in set(stems(text)))
    weight = {s: math.log(len(kjv) / n) for s, n in counts.items()}
    rare = max(weight.values())
    table = rows(bible)
    order = {k: i for i, k in enumerate(sorted(kjv))}
    theirs = {k: stems(text) for k, text in kjv.items()}
    own = {k: stems(text) for k, text in own_verses(bible).items()}
    size = lambda words: sum(weight.get(w, rare) for w in words)
    chapters = defaultdict(list)
    for key in sorted(own):
        chapters[key // 1000].append(key)
    out = []
    for keys in chapters.values():
        for part, near in stretches(keys, table, order):
            # Of two verses that changed places, one run can hold only one: it
            # is reported, and the other shares nothing and is passed over.
            shared = align([(k, own[k]) for k in part], [(k, theirs[k]) for k in near], weight,
                           lambda key: king_james(table, key))
            for key in part:
                mine = {t: s for (k, t), s in shared.items() if k == key}
                total, whole = sum(mine.values()), size(own[key])
                said = sorted(t for t, s in mine.items()
                              if s >= size(theirs[t]) / 2 or s > total / 2 and s >= 0.3 * whole)
                listed = king_james(table, key)
                # Another text's words find fewer of the verses it has.
                if bible.get("freer") and set(said) < set(listed):
                    continue
                if said and said != listed:
                    out.append((name(key), [name(k) for k in said],
                                [name(k) for k in listed]))
    return bible["slug"], out, thin(bible, own, theirs, size)


def audit():
    failed = 0
    with multiprocessing.Pool() as pool:
        for bible, (slug, found, weak) in zip(load(), pool.imap(compare, load())):
            new = [f for f in found if f[0] not in bible["read"]]
            stale = sorted(set(bible["read"]) - {f[0] for f in found})
            print(f"{slug}: {len(bible['rows'])} rows, {len(new)} to read")
            for verse, said, listed in new:
                print(f"  {verse}: the words say {', '.join(said)}; the rows {', '.join(listed)}")
            for verse in stale:
                print(f"  {verse}: under `read`, but the words agree with the rows")
            unread = [pair for pair in weak if pair not in bible.get("thin", {})]
            settled = sorted(set(bible.get("thin", {})) - set(weak))
            for pair in unread:
                print(f"  {pair}: hardly a word of it is there")
            for pair in settled:
                print(f"  {pair}: under `thin`, but its words are there")
            failed += len(new) + len(stale) + len(unread) + len(settled)
    return 1 if failed else 0


# ------------------------------------------------------------------ the output

HEADER = ("// Generated by tools/verse_numbers.py \u2014 edit shared/verse-numbers.json, not this file.\n"
          "// CI fails when this is stale: python3 tools/verse_numbers.py --check\n\n")


def outputs(bibles):
    kjv = verses(KJV_UNITS)
    dart = [HEADER, "part of 'verse_numbers.dart';\n\n",
            "/// Per Bible, by slug: runs of verses that aren't the King James's of the\n"
            "/// same number, as (first, last, the King James verse the first one is).\n"
            "/// 0 where the Bible has no verse of these numbers, and -1 where the King\n"
            "/// James hasn't got the verses. A psalm's title is the King James's verse 0.\n"
            "const Map<String, List<(int, int, int)>> _rowsByBible = {\n"]
    swift = [HEADER, "extension VerseNumbers {\n",
             "    /// For the Bible of this slug, runs of verses that aren't the King\n"
             "    /// James's of the same number, three numbers to a run: its first verse, its\n"
             "    /// last, and the King James verse the first one is. That is 0 where the\n"
             "    /// Bible has no verse of these numbers, and -1 where the King James\n"
             "    /// hasn't got the verses. A psalm's title is the King James's verse 0. Nil\n"
             "    /// for a work that isn't listed. Plain numbers, because the compiler is\n"
             "    /// slow with thousands of values in one literal.\n"
             "    static func table(of slug: String) -> [Int]? {\n"
             "        switch slug {\n"]
    for bible in bibles:
        table = sorted(rows(bible) + missing(own_verses(bible), kjv))
        if not table:
            dart.append(f"  '{bible['slug']}': [],\n")
            swift.append(f"        case \"{bible['slug']}\":\n            return []\n")
            continue
        dart.append(f"  '{bible['slug']}': [\n")
        swift.append(f"        case \"{bible['slug']}\":\n            return [\n")
        for first, last, there in table:
            dart.append(f"    ({first}, {last}, {there}),\n")
            swift.append(f"                {first}, {last}, {there},\n")
        dart.append("  ],\n")
        swift.append("            ]\n")
    dart.append("};\n\n"
                "/// How many verses each chapter of the King James has, Genesis 1 to\n"
                "/// Revelation 22.\n"
                "const List<int> _kingJamesLengths = [\n")
    swift.append("        default:\n            return nil\n        }\n    }\n\n"
                 "    /// How many verses each chapter of the King James has, Genesis 1 to\n"
                 "    /// Revelation 22.\n"
                 "    static let kingJamesLengths: [Int] = [\n")
    length = Counter(key // 1000 for key in kjv)
    for book in range(1, len(BOOKS) + 1):
        line = ", ".join(str(length[chapter]) for chapter in sorted(length) if chapter // 1000 == book)
        for text in textwrap.wrap(line, 72):
            dart.append(f"  {text}{',' * (not text.endswith(','))}\n")
            swift.append(f"        {text}{',' * (not text.endswith(','))}\n")
    dart.append("];\n")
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
