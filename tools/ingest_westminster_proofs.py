#!/usr/bin/env python3
"""The Scripture proofs of the Westminster Shorter and Larger Catechisms.

The Assembly added proofs to its catechisms in 1648, at Parliament's order.
CCEL's texts, which the library's two catechisms come from, leave them out. The
Church of Scotland's editions print them in full at the foot of each page, every
verse with its words, and four scans of those can be read as text:

    1827  confessionoffait1827chur      Edinburgh
    1855  confessionoffait00chur_0      Edinburgh: Johnstone and Hunter
    1855  confessionoffait0000scot      the same edition, another copy
    1860  confessionoffait00westuoft    London: T. Nelson

The scans misread numbers all the time ("Ps. Ixxiii. 25", "Ver. 18" for 13), so
no reference is taken on its number alone. The words printed after it say which
verse it is, and the King James Version settles them. `tools/data/
westminster_proofs.json` holds the result, read from the four together and gone
through by hand; `ingest_standards.py` sets each list under its answer.

`check` reads the scans again and lines them up with that file, question by
question and in order. It fails if a citation in the file is in none of them.

    python3 tools/ingest_westminster_proofs.py fetch
    python3 tools/ingest_westminster_proofs.py check

The file follows the 1855 edition, whose proofs differ from the others' in a
handful of places. What it does with them:

* a book is named with every citation and the numbers are arabic;
* "throughout" and "Chapter" are the whole chapter, "to the end" runs to the
  chapter's last verse, and "from Verse 1 to 12" takes in both;
* a passage cited twice under one question is given once, where it first came;
* the letters that tie a proof to a phrase of the answer are left out, as in
  the Heidelberg Catechism, so the answers read as they did.
"""

import argparse
import collections
import html
import json
import re
import sys
import time
from pathlib import Path

import scripture_refs
import units_file

ROOT = Path(__file__).resolve().parent.parent
CACHE = ROOT / ".cache" / "westminster_proofs"
PROOFS = ROOT / "tools" / "data" / "westminster_proofs.json"

SCANS = {
    "confessionoffait1827chur": "1827",
    "confessionoffait00chur_0": "1855",
    "confessionoffait0000scot": "1855",
    "confessionoffait00westuoft": "1860",
}
STREAM = "https://archive.org/stream/{0}/{0}_djvu.txt"
DELAY_SECONDS = 5.0

# Where each catechism runs in the book, by words of its first answer and what
# follows its last.
LARGER = "chief and highest end"
SHORTER = "is the chief end of m"
AFTER = re.compile(r"THE TEN COMMANDMENTS[.,] Exod")

# Names the scans misread.
MISREAD = {
    "eom": "rom", "bom": "rom", "kom": "rom", "rey": "rev", "kev": "rev",
    "sain": "sam", "isai": "isa", "lsa": "isa", "tsa": "isa", "mai": "mal",
    "ezck": "ezek", "gten": "gen", "gbn": "gen", "johx": "john",
    "joux": "john", "cob": "cor", "tun": "tim", "tini": "tim", "ilos": "hos",
    "fs": "ps", "pror": "prov", "prow": "prov",
}
_NAMES = "|".join(sorted({a for _, a in scripture_refs.BY_ALIAS} | set(MISREAD),
                         key=len, reverse=True))
_ROMAN = r"[ivxlcIVXLCJj1yY]+"
# "Rom. xi. 36", "Ver. 36", "chap. xi. 36", and "Psal. xxxix. throughout".
HEAD = re.compile(
    r"(?:\b([123]|I{1,3}|[lL])\.?\s+)?(?<![A-Za-z])(" + _NAMES + r")\b[.,]?\s*"
    r"(?:chap(?:ters?)?[.,]?\s*)?(" + _ROMAN + r")\s*(?:[.,]\s*(\d{1,3}|[lI](?=[.,]))\b"
    r"|[.,]?\s*(?=throughout|from Ver|\S?\s?\w?title|containing|[./]?\]|to Ver))"
    r"|(?<![a-z])(?:[VYT]\s?[eo][rv]?|er)[.,;]\s*(\d{1,3})\b", re.I)
SEE = re.compile(r".{0,40}?\bSee (?:in |under )?(?:the )?(?:letter|above|before|in|on)")

# Citations no scan's text yields by itself: chapters and long passages
# named without quoting a verse. Each was read in the 1827 and 1855 texts.
BY_EYE = {
    ("larger", 34, "Heb. 8"), ("larger", 34, "Heb. 9"), ("larger", 34, "Heb. 10"),
    ("larger", 108, "1 Cor. 5"), ("larger", 173, "1 Cor. 5"),
    ("larger", 15, "Gen. 1"), ("larger", 109, "Deut. 13:6-12"),
    ("larger", 121, "Neh. 13:15-23"), ("larger", 139, "Lev. 18:1-21"),
    ("shorter", 26, "Ps. 110"),
}


def plain(text):
    return re.findall(r"[a-z]+", re.sub("['\u2019]", "", text.lower()))


def fetch():
    CACHE.mkdir(parents=True, exist_ok=True)
    for scan in SCANS:
        path = CACHE / f"{scan}.html"
        if path.exists():
            print(f"  cached  {scan}")
            continue
        result = units_file.download(
            ["curl", "-fsSL", "--max-time", "180", "-A", units_file.USER_AGENT,
             STREAM.format(scan)], path)
        if result.returncode != 0:
            sys.exit(f"FAILED {scan}: curl exit {result.returncode}")
        print(f"  fetched {scan} ({path.stat().st_size:,} bytes)")
        time.sleep(DELAY_SECONDS)


def catechisms(scan):
    """{"larger": text, "shorter": text} of one scan, its line ends undone."""
    page = (CACHE / f"{scan}.html").read_text(encoding="utf-8", errors="replace")
    body = re.search(r"<pre>(.*?)</pre>", page, re.S)
    text = re.sub(r"\s+", " ", html.unescape(body[1] if body else page))
    larger = text.index(LARGER)
    shorter = text.index(SHORTER, larger)
    end = AFTER.search(text, shorter)
    if not end:
        sys.exit(f"{scan}: the end of the Shorter Catechism wasn't found")

    def joined(part):
        return re.sub(r"([a-z])- ([a-z])", r"\1\2", part)
    return {"larger": joined(text[larger:shorter]),
            "shorter": joined(text[shorter:end.start()])}


class Verses:
    """The King James Version, to tell a verse by its words."""

    def __init__(self):
        self.words = {k: plain(v) for k, v in scripture_refs.king_james().items()}
        self.by_three = collections.defaultdict(set)
        for key, words in self.words.items():
            for i in range(len(words) - 2):
                self.by_three[tuple(words[i:i + 3])].add(key)

    def is_quoted(self, key, after):
        """Whether `after` opens with the verse's words, a few lost or not."""
        if key not in self.words:
            return False
        said = [w for w in after if len(w) > 1][:12]
        said = said[:max(4, len([w for w in self.words[key] if len(w) > 1]))]
        known = set(self.words[key])
        return bool(said) and sum(w in known for w in said) >= .6 * len(said)

    def of(self, after, near):
        """The verse `after` opens with, the likeliest where several share it."""
        said = [w for w in after if len(w) > 1][:14]
        hits = collections.Counter(
            key for i in range(len(said) - 2)
            for key in self.by_three.get(tuple(said[i:i + 3]), ()))
        if not hits:
            return None
        best = min(hits, key=lambda k: (-hits[k], k[0] != near[0],
                                        k[1] != near[1], k[2] != near[2]))
        return best if hits[best] >= 3 else None


def headings(text, bible):
    """The places cited in `text`, in order: (book, chapter, verse), verse None
    for a whole chapter, taken from the words quoted wherever there are any."""
    found, book, chapter = [], None, None
    for head in HEAD.finditer(text):
        ordinal, name, roman, verse, again = head.groups()
        if name:
            name = MISREAD.get(name.lower(), name.lower())
            ordinal = {"I": "1", "II": "2", "III": "3", "L": "1"}.get(
                (ordinal or "").upper(), ordinal or "")
            aliases = scripture_refs.BY_ALIAS
            book = (aliases.get((ordinal, name)) or aliases.get(("", name))
                    or aliases.get(("1", name)))
            chapter = scripture_refs.number(
                re.sub("[jJ1]", "i", roman).lower().replace("y", "v"))
            if not verse:
                found.append((book, chapter, None))
                continue
            verse = 1 if verse in "lI" else int(verse)
        elif book:
            verse = int(again)
        else:
            continue
        after = text[head.end():head.end() + 140]
        near = (book, chapter, verse)
        said = plain(after)
        if SEE.match(after) or bible.is_quoted(near, said):
            found.append(near)
        else:
            # Its number was misread, or it is cited without its words. Both
            # are kept: only the one in the list will line up.
            found.append(near)
            real = bible.of(said, near)
            if real and real != near:
                found.append(real)
                book, chapter = real[:2]
        more = re.match(r"((?:\s*,\s*(?:and )?\d{1,3}(?!\d))+)", after)
        if name and more:
            found += [(book, chapter, int(n)) for n in re.findall(r"\d+", more[1])]
    return found


def lined_up(wanted, found, band=400):
    """Which of `wanted` are met in `found` in the same order: the longest run
    common to both. `wanted` holds sets of places, any of which will do."""
    rows, last = [], [0] * (len(found) + 1)
    for i, places in enumerate(wanted, 1):
        middle = i * len(found) // len(wanted)
        low, high = max(1, middle - band), min(len(found), middle + band)
        row = last[:]
        for j in range(low, high + 1):
            row[j] = max(last[j], row[j - 1],
                         last[j - 1] + 1 if found[j - 1] in places else 0)
        for j in range(high + 1, len(found) + 1):
            row[j] = max(last[j], row[high])
        rows.append(last)
        last = row
    met, j = set(), len(found)
    current = last
    for i in range(len(wanted), 0, -1):
        before = rows[i - 1]
        while j and current[j] == current[j - 1]:
            j -= 1
        if j and current[j] > before[j]:
            met.add(i - 1)
            j -= 1
        current = before
    return met


def load():
    """{"larger": {question: [citations]}, "shorter": ...}, checked as it is
    read: every list in the library's own form and every verse there."""
    data = json.loads(PROOFS.read_text(encoding="utf-8"))
    lists = {}
    for name in ("shorter", "larger"):
        lists[name] = {}
        for question, text in data[name].items():
            citations = scripture_refs.parse(text)
            if scripture_refs.proofs(citations) != text:
                sys.exit(f"{name} {question}: not in the form this file uses")
            absent = [v for c in citations for v in scripture_refs.missing(c)]
            if absent:
                sys.exit(f"{name} {question}: no such verse {absent[:3]}")
            lists[name][int(question)] = citations
    return lists


def places(citation):
    """The places a scan may have for a citation: the chapter itself, or, of a
    long passage, whichever of its verses the page quotes."""
    book, chapter, verses = citation
    if not verses:
        return {(book, chapter, None)} | {(book, chapter, v) for v in range(1, 177)}
    return {(book, chapter, v) for a, b in verses for v in range(a, b + 1)}


def check(verbose=False):
    bible = Verses()
    texts = {scan: catechisms(scan) for scan in SCANS}
    failed = False
    for name, lists in load().items():
        rows = [(q, c) for q, citations in lists.items() for c in citations]
        wanted = [places(c) for _, c in rows]
        editions = [set() for _ in rows]
        for scan, edition in SCANS.items():
            for i in lined_up(wanted, headings(texts[scan][name], bible)):
                editions[i].add(edition)
        counts = collections.Counter(len(e) for e in editions)
        print(f"{name}: {len(rows)} citations under {len(lists)} questions; "
              f"in all three editions {counts[3]}, in two {counts[2]}, "
              f"in one {counts[1]}")
        for (question, citation), seen in zip(rows, editions):
            key = (name, question, scripture_refs.written(citation))
            if verbose and len(seen) == 1:
                print(f"  {name} {question}: {key[2]} in {min(seen)} alone")
            if not seen and key not in BY_EYE:
                print(f"  {name} {question}: {key[2]} is in none of the scans",
                      file=sys.stderr)
                failed = True
    if failed:
        sys.exit(1)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("command", choices=["fetch", "check"])
    parser.add_argument("--verbose", action="store_true",
                        help="name the citations met in one edition alone")
    args = parser.parse_args()
    if args.command == "fetch":
        fetch()
    else:
        check(args.verbose)


if __name__ == "__main__":
    main()
