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

`check` reads the scans again and holds that file against them, by the numbers
the book prints before each question's first proof. A citation has to stand
after its own question's number and before the next one's, so a proof moved to
the question beside it fails; so does a verse quoted under a question in two
editions or more and missing from its list. What the scans' text can't settle
is in BY_EYE and NOT_CITED, with what the page says. The same books print the
Confession of Faith, so its proofs, which come from another source
(`ingest_westminster_1647.py`), are held against them too.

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
CONFESSION = "light of nature"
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
_ROMAN = r"[ivxlcIVXLCJj1yYeE]+"
# "Rom. xi. 36", "Ver. 36", "chap. xi. 36", and "Psal. xxxix. throughout".
HEAD = re.compile(
    r"(?:\b([123]|I{1,3}|[lL])\.?\s+)?(?<![A-Za-z])(" + _NAMES + r")\b[.,]?\s*"
    r"(?:chap(?:ters?)?[.,]?\s*)?(?:(" + _ROMAN + r")\s*(?:[.,]\s*(\d{1,3}|[lI](?=[.,]))\b"
    r"|[.,]?\s*(?=throughout|f?r?from |\S?\s?\w?title|containing|[./]?\]|to Ver"
    r"|to the \d))"
    r"|Ver[.,]\s*(\d{1,3})\b|(?:(?<=hapter )|(?<=hapters ))([ivxl]+)\b)"
    r"|(?<![a-z])(?:[VYT]\s?[eo][rv]?|er)[.,;]\s*(\d{1,3})\b", re.I)
# What may follow a chapter cited without a verse: "viii. ix. and x.", "from the
# 66th verse to the end", "to the 12th verse".
CHAPTERS = re.compile(r"((?:[.,\s]*(?:and\s+)?\b[ivxlXVL]{1,8}\b)+)(?=[.,]*\s*(?:throughout"
                      r"|[^\w\s]|[A-Z\d]))")
FROM = re.compile(r"\W*f?r?from\s+(?:the\s+)?(?:Ver\w*[.,]?\s*)?(\d{1,3})")
# "ver. 9-13", "9. to Verse 13", "15. to the end", "from Verse 1 to 12".
UP_TO = re.compile(r"(?:th)?[^\w\n]*(?:Verse\W*)?(?:(?:[-\u2013\u2014]\s*|to\s+(?:the\s+)?\W?"
                   r"(?:Ver\w*[.,]?\s*)?)(\d{1,3})(?:th)?|to the (end))\b", re.I)
# The same after the verse's words, "... under sin. And so on to Verse 21".
SO_ON = re.compile(r"(?:And so on|&c\.|etc\.),?\s(?=to (?:the end|Ver))|\[(?=to the end)")
SEE = re.compile(r".{0,40}?\bSee (?:in |under )?(?:the )?(?:letter|above|before|in|on)")

# The question a proof belongs to is printed before its first note: "19. g Gen.
# iii. 8", and in the Confession the section, "III. e Gal. iii. 21".
NUMBERED = re.compile(r".*(?:^|[\s.])([0-9lIO]{1,3}|[IVXLivxlHTnm]{1,5})\s?[.,]\s*"
                      r"(?:\S{0,3}\s{0,2}){0,2}$")
# How a verse is known whose number the scan misread.
BY_WORDS = "by its words"
# What a question's number weighs against one citation when a scan is lined up.
# A few citations out of place never outweigh it.
WEIGHT = 12

# Citations the scans' text doesn't place under a question, and what the pages
# say there. Each was read, in the scans named, on December 29, 2026.
BY_EYE = {
    ("shorter", "103", "Ps. 67"):
        "1827 and 1855: \"Psal. lxvii. throughout\", second under 103",
    ("larger", "117", "Matt. 12:1-13"):
        "all: \"Matt. xii. from verse 1 to 13\"; the scans split the 13",
    ("larger", "136", "Exod. 21:18-36"):
        "1855, both copies: \"Exod. xxi. from Ver. 18 to the end\", last under 136",
    ("larger", "145", "Ps. 52:1-5"):
        "all: \"Ps. lii. ... Ver. 1. Why boastest thou ... to verse 5\"",
    ("larger", "78", "Exod. 28:38"):
        "all, the last or the last but two; 1855 has it at the foot of a page",
    ("confession", "3.6", "John 8:47"): "all three, after John 10:26",
    # Schaff's volume, which the library's Confession follows, and the Church
    # of Scotland's editions differ here, and the library gives what his has.
    ("confession", "16.7", "Gen. 4:3-5"): "they print verse 5 alone",
    ("confession", "16.7", "Matt. 25:41-45"): "they leave out verse 44",
    ("confession", "20.2", "Col. 2:20-23"): "they leave out verse 21",
    ("confession", "20.4", "Ezra 7:23-28"): "they leave out verse 24",
    ("confession", "21.8", "Neh. 13:15-22"): "they leave out verse 20",
    ("confession", "23.3", "Ezra 7:23-28"): "they leave out verse 24",
    ("confession", "29.3", "1 Cor. 11:23-27"): "they stop at verse 26",
    ("confession", "6.2", "Rom. 3:10-19"): "they stop at verse 18",
    ("confession", "7.6", "Heb. 12:22-28"): "they stop at verse 27",
    ("confession", "21.1", "Deut. 4:15-20"):
        "they print \"Deut. xv. to the 20th verse\", which has nothing of worship; "
        "Deuteronomy 4:15-20 forbids images",
    ("confession", "30.1", "Acts 20:28"):
        "they print 20:17, 18; he has 17, 28, the overseers of the flock",
    ("confession", "32.3", "1 Cor. 15:42"):
        "they print verse 43 and point back to letter f, verses 42 to 44",
    # "Job, Chapters xxxviii., xxxix., xl., xli."
    ("confession", "5.1", "Job 38:1-41"): "all, by the chapter",
    ("confession", "5.1", "Job 39:1-30"): "all, by the chapter",
    ("confession", "5.1", "Job 40:1-24"): "all, by the chapter",
    ("confession", "5.1", "Job 41:1-34"): "all, by the chapter",
    ("confession", "5.5", "Ps. 77:1-10"):
        "all: verses 1, 10 and 12, and \"Read the intermediate verses\"",
}

# Verses the scans' text gives under a question that its list hasn't.
NOT_CITED = {
    ("larger", "11", "1 John 1:1"):
        "it is John 1:1, whose words follow; the 1 is the note's letter, i",
    ("shorter", "15", "Genesis 3:17"):
        "it is Genesis 2:17, under 16, whose number and first proof are lost",
    # A numeral the scans misread.
    ("shorter", "103", "Psalms 16"): "it is lxvii.",
    ("larger", "128", "1 Samuel 15"): "it is 2 Samuel 15, from verse 1 to 12",
    ("larger", "190", "Psalms 32"): "it is lxxxiii.",
    ("confession", "18.4", "Psalms 37"): "it is lxxxviii.",
    # The page's two columns, read straight across.
    ("shorter", "2", "Psalms 73:27"): "it is under 1",
    ("larger", "169", "Acts 3:21"): "it is under 170",
    # In the Church of Scotland's editions and not in Schaff's volume.
    ("confession", "1.9", "Acts 15:16"): "15:15, 16, for his 15",
    ("confession", "27.1", "Galatians 3:17"): "3:27, 17, for his 27",
    ("confession", "1.6", "1 Corinthians 2:11"): "2:9-12, for his 9, 10, 12",
    ("confession", "8.4", "1 Corinthians 15:5"): "15:3-5, for his 3, 4",
    ("confession", "21.6", "Isaiah 56:6"): "56:6, 7, for his 7",
    ("confession", "22.6", "Deuteronomy 23:22"): "23:21-23, for his 21, 23",
    ("confession", "30.1", "Acts 20:18"): "20:17, 18, for his 17, 28",
    ("confession", "32.3", "1 Corinthians 15:43"): "for his 42",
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
    """{"confession": text, "larger": text, "shorter": text} of one scan, its
    line ends undone."""
    page = (CACHE / f"{scan}.html").read_text(encoding="utf-8", errors="replace")
    body = re.search(r"<pre>(.*?)</pre>", page, re.S)
    text = re.sub(r"\s+", " ", html.unescape(body[1] if body else page))
    opens = text.index(CONFESSION)
    larger = text.index(LARGER)
    shorter = text.index(SHORTER, larger)
    end = AFTER.search(text, shorter)
    if not end:
        sys.exit(f"{scan}: the end of the Shorter Catechism wasn't found")

    def joined(part):
        return re.sub(r"([a-z])- ([a-z])", r"\1\2", part)
    return {"confession": joined(text[opens:larger]),
            "larger": joined(text[larger:shorter]),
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

    def run(self, book, chapter, first, after, begun=False):
        """The passage that opens at a verse, where `after` says how far it
        goes, each verse as a heading."""
        to = UP_TO.match(after)
        last = max((k[2] for k in self.words if k[:2] == (book, chapter)),
                   default=0) if to else first if begun else 0
        if to and to[1]:
            last = min(int(to[1]), last)
        return [("verse", (book, chapter, v), False)
                for v in range(first, last + 1)]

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


def headings(text, bible, roman=False):
    """What a scan cites, in order. ("verse", (book, chapter, verse), sure) is
    a citation, its verse None for a whole chapter. `sure` is True where the words
    printed after it are that verse's, None where none are printed, and False
    where they are another's, or the citation is a whole chapter or a range. ("number", 19) says that a question's
    proofs begin, `roman` where the book numbers sections so."""
    found, book, chapter = [], None, None
    heads = list(HEAD.finditer(text))
    stops = [h.start() for h in heads[1:]] + [len(text)]
    for head, stop in zip(heads, stops):
        ordinal, name, numeral, verse, alone, whole, again = head.groups()
        if alone and name.lower() != "jude":        # "... unto the king. Ver. 19"
            name, again = None, alone
        if name:
            before = NUMBERED.match(text[max(0, head.start() - 14):head.start()])
            number = before and question_number(before[1], roman)
            if number:
                found.append(("number", number))
            name = MISREAD.get(name.lower(), name.lower())
            ordinal = {"I": "1", "II": "2", "III": "3", "L": "1"}.get(
                (ordinal or "").upper(), ordinal or "")
            aliases = scripture_refs.BY_ALIAS
            book = (aliases.get((ordinal, name)) or aliases.get(("", name))
                    or aliases.get(("1", name)))
            if alone:                                   # "Jude, Ver. 6"
                chapter, verse = 1, alone
            else:
                # "Ps. ex." is cx.
                chapter = scripture_refs.number(
                    re.sub("[jJ1]", "i", numeral or whole).lower()
                    .replace("y", "v").replace("e", "c"))
            if not verse:
                after = text[head.end():min(head.end() + 60, stop)]
                rest = CHAPTERS.match(after)
                first, begins = 1, FROM.match(after)
                if begins:
                    first, after = int(begins[1]), after[begins.end():]
                run = bible.run(book, chapter, first, after, begins)
                chapters = [chapter] + [scripture_refs.number(each) for each in re.findall(
                    "[ivxl]+", rest[1].lower())] if rest else [chapter]
                found += [("verse", (book, each, None), False if run else None)
                          for each in chapters] + run
                continue
            verse = 1 if verse in "lIi" else int(verse)
        elif book:
            verse = int(again)
        else:
            continue
        # The words of this verse, and not of the next one cited.
        after = text[head.end():min(head.end() + 140, stop)]
        near = (book, chapter, verse)
        said = plain(after)
        sure = bible.is_quoted(near, said)
        if not sure and (SEE.match(after) or len(said) < 4):
            sure = None
        found.append(("verse", near, sure))
        if sure is False:
            # Its number was misread, or it is cited without its words. Both
            # are kept: only the one in the list will line up.
            real = bible.of(said, near)
            if real and real != near:
                found.append(("verse", real, BY_WORDS))
                book, chapter = real[:2]
        on = SO_ON.search(text, head.end(), stop)
        found += bible.run(*near,
                           text[on.end():stop] if on else after)
        more = re.match(r"((?:\s*,\s*(?:and )?\d{1,3}(?!\d))+)", after)
        if more:
            found += [("verse", (*near[:2], int(n)), False)
                      for n in re.findall(r"\d+", more[1])]
    return found


def question_number(text, roman):
    """"19", "l9" or "III" as a number, or None."""
    if not roman:
        text = re.sub("[lI]", "1", text.replace("O", "0"))
        return int(text) if text.isdigit() else None
    for wrong, right in (("H", "II"), ("n", "II"), ("m", "III"), ("T", "I"),
                         ("L", "I")):
        text = text.replace(wrong, right)
    return scripture_refs.number(text) if re.fullmatch("[ivxl]+", text.lower()) else None


def lined_up(wanted, found, band=400):
    """{index in `wanted`: index in `found`}, both in order: the heaviest run
    common to both. `wanted` holds ("number", n) and ("verse", places), any of
    which will do."""
    rows, last = [[0] * (len(found) + 1)], [0] * (len(found) + 1)
    for i, (kind, what) in enumerate(wanted, 1):
        middle = i * len(found) // len(wanted)
        low, high = max(1, middle - band), min(len(found), middle + band)
        weight = WEIGHT if kind == "number" else 1
        row = last[:]
        for j in range(low, high + 1):
            here = found[j - 1]
            best = max(last[j], row[j - 1])
            if here[0] == kind and (here[1] == what if kind == "number"
                                    else here[1] in what):
                best = max(best, last[j - 1] + weight)
            row[j] = best
        for j in range(high + 1, len(found) + 1):
            row[j] = max(last[j], row[high])
        rows.append(row)
        last = row
    met, j = {}, len(found)
    for i in range(len(wanted), 0, -1):
        here, before = rows[i], rows[i - 1]
        while j and here[j] == here[j - 1]:
            j -= 1
        if j and here[j] > before[j]:
            met[i - 1] = j - 1
            j -= 1
    return met


def placed(questions, scans):
    """How `questions`, [(number printed, [citations])], stand in `scans`,
    {scan: headings}. Two dicts keyed by (index of the question, citation or
    verse), whose values are the editions:

    met: a citation in its order, whatever question it is under;
    left: a verse cited beside the question and not in its list, in two
    editions or in two scans. The two copies of 1855 break a page in the same
    places, so where only its words tell the verse they are one witness.

    and a set, sure: the citations that stand after their question's own
    number and before the next question's. Each side may be a different scan's
    word, since every scan has lost some of the numbers. One that stands
    between two such citations of its question is as sure as they are.
    """
    wanted, owner = [], []
    for index, (number, citations) in enumerate(questions):
        wanted.append(("number", number))
        owner.append((index, None))
        for citation in citations:
            wanted.append(("verse", places(citation)))
            owner.append((index, citation))
    met, left = collections.defaultdict(set), collections.defaultdict(set)
    after, before, lines_of = set(), set(), []
    within = collections.Counter()
    listed = [set().union(*map(places, citations)) for _, citations in questions]
    for here in listed:                 # "Rom. v. from Verse 10 to the 20"
        here |= {(book, chapter, None) for book, chapter, _ in here}
    for scan, found in scans.items():
        edition = SCANS.get(scan, scan)
        lines = lined_up(wanted, found)
        lines_of.append(lines)
        starts = {owner[i][0]: j for i, j in lines.items() if not owner[i][1]}
        starts[len(questions)] = len(found)
        for i in lines:
            index, citation = owner[i]
            if citation:
                met[index, citation].add(edition)
                if index in starts:
                    after.add((index, citation))
                if index + 1 in starts:
                    before.add((index, citation))
        for index, (_, citations) in enumerate(questions):
            if index in starts and index + 1 in starts:
                block = found[starts[index]:starts[index + 1]]
                cited = {here[1] for here in block if here[0] == "verse"}
                for citation in citations:      # printed in another order
                    if cited & places(citation):
                        met[index, citation].add(edition)
                        within[index, citation] += 1
        # What is printed beside a question's proofs and is in no list there.
        # Two columns read across put a proof beside the next question's, so
        # where a scan has lost the numbers its neighbours' lists count too.
        met_at = {j: owner[i][0] for i, j in lines.items()}
        ahead, coming = [len(questions) - 1] * len(found), len(questions) - 1
        for j in reversed(range(len(found))):
            coming = met_at.get(j, coming)
            ahead[j] = coming
        index = 0
        for j, (kind, what, *told) in enumerate(found):
            index = met_at.get(j, index)
            sides = (index, index + 1)
            if not all(q in starts for q in sides):
                sides = (max(0, index - 1), min(ahead[j] + 2, len(questions)))
            if kind == "number" or told[0] is False or any(
                    what in listed[q] for q in range(*sides)):
                continue
            near = next((q for q in (index, index - 1, index + 1)
                         if (q, what) in left), index)
            left[near, what].add((edition, None if told[0] == BY_WORDS else scan))
    # Two scans have to agree on that, since one may have read across columns.
    sure = after & before | {key for key, count in within.items() if count > 1}
    # And whatever stands, in its order, between two that are sure of the same
    # question.
    between = set()
    for lines in lines_of:
        firm = collections.defaultdict(list)
        for i in lines:
            if owner[i] in sure:
                firm[owner[i][0]].append(i)
        for i in lines:
            ends = firm.get(owner[i][0])
            if owner[i][1] and ends and min(ends) < i < max(ends):
                between.add(owner[i])
    left = {key: seen for key, seen in left.items()
            if len({edition for edition, _ in seen}) > 1
            or len({scan for _, scan in seen if scan}) > 1}
    return met, left, sure | between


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


def passages(citation):
    """"Rom. 3:9, 20-23" as Rom. 3:9 and Rom. 3:20-23."""
    book, chapter, verses = citation
    return [(book, chapter, (run,)) for run in verses] or [citation]


def apart(citation):
    """The verses of a citation one by one, to be looked for each by itself."""
    book, chapter, verses = citation
    return [(book, chapter, ((v, v),)) for first, last in verses
            for v in range(first, last + 1)] or [citation]


def places(citation):
    """The places a scan may have for a citation: the chapter itself, or, of a
    passage, whichever of its verses the page quotes."""
    book, chapter, verses = citation
    if not verses:
        return {(book, chapter, None)} | {(book, chapter, v) for v in range(1, 177)}
    return {(book, chapter, v) for a, b in verses for v in range(a, b + 1)}


def confession():
    """[("1.1", 1, [citations])] of the Confession, as it is in its own units."""
    from ingest_westminster_1647 import UNITS
    record = json.loads(UNITS.read_text(encoding="utf-8"))[0]
    rows = []
    for unit in record["units"]:
        name = unit["title"].split(" ")[0].rstrip(".")
        text = unit["content"]
        proofs = text[len(scripture_refs.without_proofs(text)):].strip()
        rows.append((name, int(name.split(".")[1]), scripture_refs.parse(proofs)))
    return rows


def check(verbose=False):
    bible = Verses()
    texts = {scan: catechisms(scan) for scan in SCANS}
    parts = {name: [(q, q, c) for q, c in lists.items()]
             for name, lists in load().items()}
    parts["confession"] = confession()
    problems, used = [], set()
    for name, rows in parts.items():
        met, left, sure = placed(
            [(number, [piece for citation in citations for piece in apart(citation)])
             for _, number, citations in rows],
            {scan: headings(texts[scan][name], bible, name == "confession")
             for scan in SCANS})
        counts, sound, eye = collections.Counter(), 0, 0
        for index, (question, _, citations) in enumerate(rows):
            for whole in (part for c in citations for part in passages(c)):
                verses = [(index, piece) for piece in apart(whole)]
                counts[min(len(met[key]) for key in verses)] += 1
                label = (name, str(question), scripture_refs.written(whole))
                lost = [key[1] for key in verses if key not in sure]
                if not lost:
                    sound += 1
                elif label in BY_EYE:
                    eye += 1
                    used.add(label)
                else:
                    problems.append("{} {}: {} isn't placed under it".format(*label)
                                    + (f" ({len(lost)} of {len(verses)} verses)"
                                       if len(verses) > 1 else ""))
        for index, verse in left:
            label = (name, str(rows[index][0]), "{} {}:{}".format(*verse).removesuffix(":None"))
            if label in NOT_CITED:
                used.add(label)
            else:
                problems.append("{} {}: {} is printed there, and isn't in the "
                                "list".format(*label))
        print(f"{name}: {sum(counts.values())} passages under {len(rows)} questions; "
              f"in all three editions {counts[3]}, in two {counts[2]}, "
              f"in one {counts[1]}; placed by the numbers printed {sound}, "
              f"by eye {eye}")
    problems += [f"{' '.join(key)}: written down by eye, and not needed"
                 for key in (BY_EYE.keys() | NOT_CITED.keys()) - used]
    for problem in problems:
        print(f"  {problem}", file=sys.stderr)
    if problems:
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
