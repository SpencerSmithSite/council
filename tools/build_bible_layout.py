#!/usr/bin/env python3
"""Where each Bible's paragraphs and lines of poetry begin, for the reader.

A chapter is stored as one numbered line per verse, so nothing in the library
says where a paragraph ends or how a psalm is lined (issue 307). The editions'
own USFM files do say, and `ingest_usfm.py` drops it with the rest of the
markup. This reads it back out of those files, once, into a small file per
Bible that the apps bundle.

**Beside the text, never in it.** Highlights, notes and bookmarks are stored
against unit ids and offsets into a unit's text, so no unit is touched and no
offset moves. A break inside a verse always stands where the text has a space,
and a reader draws it by starting a line there.

**A file of its own, not a table in the packs**, for the reason
`build_scripture_index.py` gives: a pack already published would have to be
built and downloaded again to say nothing new about its text.

**Nothing is made up.** Every break comes from the edition's own markup. The
bundled King James comes from Project Gutenberg, whose file has none, so its
breaks come from another King James: F. H. A. Scrivener's Cambridge Paragraph
Bible of 1873 (public domain), whose whole purpose was to set that text in
paragraphs and its poetry in lines. Its spelling and a few of its words differ
from ours, so the two are matched word by word. A break whose words can't be
matched, or that could stand in two places, is left out and counted, never
guessed. An edition that starts every verse on a line of its own, or marks
nothing inside a chapter, has no paragraphs to give, and gets no file.

Section headings are not taken: neither King James has any, and those the
Berean Bible's publisher adds are left out of its text too (`ingest_usfm.py`).

    python3 tools/build_bible_layout.py fetch                # the 1873 files
    python3 tools/build_bible_layout.py build --write        # every Bible it can
    python3 tools/build_bible_layout.py check                # files against the text

`build` reads the text from `assets/theology.db`, or from the bundled core when
that isn't there, which holds the King James alone. `check` reads the same, and
the other Bibles' text from `tools/data/*_units.json` where that hasn't got it.

The format, one file per Bible at `assets/layout/<source slug>.json`:

    {"format": 1, "slug": …, "from": …, "chapters": {"Psalms 23": [check, breaks]}}

`check` is `checksum` of the chapter's text. The apps use offsets inside a verse
only while it matches, so a chapter corrected later keeps its paragraphs and
loses only the lines inside its verses until this is run again. `breaks` is
space-separated, in order: `<verse>[.<offset>][+]<kind>`, where the offset is in
UTF-16 units into the verse's words and left out at their start, `+` leaves a
space above, and the kind says what begins there:

    p  a paragraph, its first line indented
    m  a paragraph that carries on, or a psalm's title: no indent
    q  a line of poetry; r and s are lines set further in
"""

import argparse
import gzip
import json
import re
import sqlite3
import subprocess
import sys
import tempfile
import zipfile
from collections import Counter
from difflib import SequenceMatcher
from pathlib import Path

import ingest_usfm as usfm
from load_ccel import slugify

ROOT = Path(__file__).resolve().parent.parent
DB = ROOT / "assets" / "theology.db"
CORE_GZ = ROOT / "assets" / "theology.db.gz"
OUT = ROOT / "assets" / "layout"

FORMAT = 1
KJV_SLUG = "the-holy-bible-king-james-version"
# The King James in paragraphs. Only its breaks are used: no word of it is.
PARAGRAPH_KJV = {
    "id": "engkjvcpb",
    "from": "The Cambridge Paragraph Bible, ed. F. H. A. Scrivener (Cambridge, 1873), "
            "from ebible.org (engkjvcpb)",
}

# USFM's block markers and what the reader makes of them. `\d` is a psalm's
# title, which the text carries at the head of verse 1.
KINDS = {
    **dict.fromkeys(("p", "pm", "pmr", "pc", "pr", "ph", "ph1", "ph2", "pi", "pi1", "pi2"), "p"),
    **dict.fromkeys(("m", "mi", "nb", "pmo", "pmc", "cls", "d", "tr", "lh", "lf"), "m"),
    **dict.fromkeys(("q", "q1", "qm", "qm1", "qc", "qr", "li", "li1"), "q"),
    **dict.fromkeys(("q2", "qm2", "li2"), "r"),
    **dict.fromkeys(("q3", "q4", "qm3", "li3", "li4"), "s"),
}
STANZA = ("b", "sd")
BLOCK_RE = re.compile(r"\\(" + "|".join(sorted((*KINDS, *STANZA), key=len, reverse=True))
                      + r")(?![a-z0-9*])")
VERSE_RE = re.compile(r"\\v\s+(\d+)[a-z]?(?:-\d+[a-z]?)?\s*")
CHAPTER_RE = re.compile(r"\\c\s+(\d+)\b")
# Lines that are apparatus rather than text: headings, parallel references,
# chapter labels, introductions and running heads.
APPARATUS_RE = re.compile(
    r"(?m)^\\(?:s\d?|ms\d?|mr|r|sp|sr|cl|cp|cd|mt\d?|mte\d?|h\d?|toc\w*|toca\w*|rem|id|ide|"
    r"i[a-z]+\d?|sts|usfm)(?![a-z0-9*])[^\n]*$")
# An acrostic psalm's letter at the head of a verse, "(\u05d0) Blessed", which no
# text of ours carries, and a letter's name standing over a section of Psalm 119:
# marked as a heading, which leaves a space, or as a line, which `sections` reads.
LETTER_HEADING_RE = re.compile(r"(?m)^\\qa(?![a-z0-9*])[^\n]*$")
ACROSTIC_RE = re.compile(r"\([\u05d0-\u05ea]+\)\s*")
SECTION_RE = re.compile(
    r"(?:[\u05d0-\u05ea] )?(?:ALEPH|BETH|GIMEL|DALETH|HE|VAU|VAV|WAW|ZAIN|ZAYIN|CHETH|HETH|HHETH|TETH|JOD|YOD|YODH|"
    r"CAPH|KAPH|KAPF|LAMED|LAMEDH|MEM|NUN|SAMECH|SAMEKH|AIN|AYIN|PE|TZADDI|TZADHE|TSADHE|KOPH|QOPH|"
    r"RESH|SCHIN|SHIN|SIN|SIN AND SHIN|TAU|TAV)\.?")
BREAK_RE = re.compile(r"(\d+)(?:\.(\d+))?(\+?)([pmqrs])")


def checksum(text):
    """FNV-1a, 32 bits, over UTF-16 code units, as both apps compute it."""
    value = 0x811C9DC5
    data = text.encode("utf-16-le")
    for i in range(0, len(data), 2):
        value = ((value ^ int.from_bytes(data[i:i + 2], "little")) * 0x01000193) & 0xFFFFFFFF
    return f"{value:08x}"


def utf16(text):
    return len(text.encode("utf-16-le")) // 2


def key(word):
    """A word as the matching sees it: no case, marks or hyphens."""
    return re.sub(r"[\W_]", "", word.lower().replace("æ", "ae").replace("œ", "oe"))


def source_verses(text):
    """{chapter: {verse: [(kind, gap, words)]}} for one book's USFM.

    A verse's first piece has kind None when it begins in the middle of a
    block, which is what most verses of prose do.
    """
    text = LETTER_HEADING_RE.sub(lambda _: "\\b", text)
    text = ACROSTIC_RE.sub("", usfm.FOOTNOTE_RE.sub("", APPARATUS_RE.sub("", text)))
    parts = CHAPTER_RE.split(text)
    chapters = {}
    for number, body in zip(parts[1::2], parts[2::2]):
        verses = chapters.setdefault(int(number), {})
        verse, kind, gap, held = None, "m", False, []
        # What stands before verse 1's marker (a psalm's title) goes to verse 1.
        cursor = 0
        marks = sorted([*BLOCK_RE.finditer(body), *VERSE_RE.finditer(body)], key=lambda m: m.start())
        fresh = True  # a block began and has no words yet

        def words(until):
            nonlocal fresh
            found = usfm.clean(body[cursor:until]).split()
            if not found:
                return
            piece = (kind if fresh else None, gap if fresh else False, found)
            (held if verse is None else verses[verse]).append(piece)
            fresh = False

        for mark in marks:
            words(mark.start())
            cursor = mark.end()
            if mark.re is VERSE_RE:
                verse = int(mark[1])
                verses.setdefault(verse, [])
                if held:
                    verses[verse][:0] = held
                    held = []
            elif mark[1] in STANZA:
                gap = True
                fresh = True
            else:
                gap = gap and fresh
                kind, fresh = KINDS[mark[1]], True
        words(len(body))
    return chapters


def ours(content):
    """{verse: words} of a stored chapter."""
    return {int(m[1]): m[2].strip()
            for m in re.finditer(r"(?m)^[ \t]*(\d{1,3})\.[ \t]+(.*)$", content)}


def place(pieces, text):
    """Where each piece of a verse begins in our words for it: [(offset, kind, gap)]
    and how many breaks could not be placed."""
    theirs, starts = [], []
    for kind, gap, words in pieces:
        if kind is not None:
            starts.append((len(theirs), kind, gap))
        theirs += [key(w) for w in words]
    offsets, own, at = [], [], 0
    for word in text.split(" "):
        offsets.append(at)
        own.append(key(word))
        at += utf16(word) + 1
    out, lost = [], 0
    if theirs == own:
        matched = {i: i for i in range(len(own))}
    else:
        matched = {}
        for block in SequenceMatcher(None, theirs, own, autojunk=False).get_matching_blocks():
            matched.update((block.a + i, block.b + i) for i in range(block.size))
    for index, kind, gap in starts:
        # A psalm's title that our text hasn't got gives way to the line after it.
        if index == 0 or (matched.get(index) == 0 and len(out) == 1):
            out = [(0, kind, gap)]
            continue
        # The word that opens the line, or failing that the one that closed the
        # line before, has to be the same word in both. Where both are and our
        # text has more words between them, nothing says which line those are
        # in, so the break is left out. The same goes for a line whose own first
        # word isn't ours, where our text has more words than theirs before the
        # two agree again: some of them may belong to the line before.
        at = matched.get(index)
        after = matched[index - 1] + 1 if index - 1 in matched else None
        if at is None:
            at = after
            again = next((i for i in range(index, len(theirs)) if i in matched), len(theirs))
            if at is not None and matched.get(again, len(own)) - at > again - index:
                at = None
        elif after is not None and after != at:
            at = None
        if at is None or not 0 < at < len(own) or (out and offsets[at] <= out[-1][0]):
            lost += 1
        else:
            out.append((offsets[at], kind, gap))
    return out, lost


def sections(pieces, text, due):
    """A verse's pieces with a space above each section of Psalm 119.

    The space goes above the section's heading, or above the line after it when
    our text hasn't got the heading. That line is usually in the next verse, so
    whether a space is still `due` is taken and given back.
    """
    out = []
    for kind, gap, words in pieces:
        heading = " ".join(words)
        if kind is not None and SECTION_RE.fullmatch(heading):
            due = True
            if f" {heading} " not in f" {text} ":
                continue
        if kind is not None:
            gap, due = gap or due, False
        out.append((kind, gap, words))
    return out, due


def chapter_breaks(verses, content):
    """The breaks string for a stored chapter, and how many breaks were lost."""
    out, lost, due = [], 0, False
    for number, text in ours(content).items():
        pieces, due = sections(verses.get(number, []), text, due)
        if not out and pieces and pieces[0][1] and SECTION_RE.fullmatch(" ".join(verses[number][0][2])):
            pieces[0] = (pieces[0][0], False, pieces[0][2])  # the chapter's opening has its own space
        placed, missed = place(pieces, text)
        lost += missed
        out += [f"{number}{f'.{at}' if at else ''}{'+' if gap else ''}{kind}"
                for at, kind, gap in placed]
    return " ".join(out), lost


def paragraphed(chapters):
    """Whether an edition marks paragraphs, rather than starting every verse of
    prose on a line of its own, or only every chapter: a chapter in one
    paragraph is what the reader draws without a file."""
    inside = any(kind is not None for book in chapters.values() for chapter in book.values()
                 for number, verse in chapter.items()
                 for kind, _, _ in (verse[1:] if number == 1 else verse))
    prose = [verse[0][0] for book in chapters.values() for chapter in book.values()
             for number, verse in chapter.items() if verse and number > 1
             and all(kind in (None, "p", "m") for kind, _, _ in verse)]
    return inside and bool(prose) and sum(kind is not None for kind in prose) < 0.9 * len(prose)


def read_zip(path):
    """{book name: {chapter: verses}} of an edition's zip."""
    books = {}
    with zipfile.ZipFile(path) as zf:
        for name in sorted(zf.namelist()):
            code = usfm.book_code(Path(name).name) if name.endswith(".usfm") else None
            if code in usfm.BOOKS:
                books[usfm.BOOKS[code]] = source_verses(zf.read(name).decode("utf-8", "replace"))
    return books


def editions():
    """[(slug, zip, provenance)]"""
    out = [(KJV_SLUG, usfm.CACHE / f"{PARAGRAPH_KJV['id']}_usfm.zip", PARAGRAPH_KJV["from"])]
    for ebible_id, meta in usfm.EDITIONS.items():
        origin = meta.get("collection", f"ebible.org ({ebible_id})")
        out.append((slugify(meta["title"], set()), usfm.CACHE / f"{ebible_id}_usfm.zip",
                    f"The edition's own USFM, from {origin}"))
    return out


def open_text(temporary):
    if DB.exists():
        return sqlite3.connect(f"file:{DB}?mode=ro", uri=True)
    copy = Path(temporary) / "core.db"
    copy.write_bytes(gzip.decompress(CORE_GZ.read_bytes()))
    return sqlite3.connect(copy)


def stored_chapters(db, slug):
    return dict(db.execute(
        "SELECT cu.title, cu.content FROM content_units cu JOIN sources s ON s.id = cu.source_id "
        "WHERE s.slug = ? ORDER BY cu.sequence", (slug,)))


def units_chapters(slug):
    """{title: content} of an edition's units file, which the repository carries
    for the Bibles that the bundled core doesn't."""
    for ebible_id, meta in usfm.EDITIONS.items():
        path = ROOT / "tools" / "data" / f"{ebible_id.replace('-', '_')}_units.json"
        if slugify(meta["title"], set()) == slug and path.exists():
            return {unit["title"]: unit["content"]
                    for source in json.loads(path.read_text(encoding="utf-8")) for unit in source["units"]}
    return {}


def encode(document):
    """JSON with a chapter to a line, so a change reads as one."""
    head = {k: v for k, v in document.items() if k != "chapters"}
    lines = ",\n".join(f"  {json.dumps(title, ensure_ascii=False)}: {json.dumps(value)}"
                       for title, value in document["chapters"].items())
    return json.dumps(head, ensure_ascii=False)[:-1] + ', "chapters": {\n' + lines + "\n}}\n"


def fetch():
    path = usfm.CACHE / f"{PARAGRAPH_KJV['id']}_usfm.zip"
    path.parent.mkdir(parents=True, exist_ok=True)
    url = f"https://ebible.org/Scriptures/{PARAGRAPH_KJV['id']}_usfm.zip"
    done = subprocess.run(["curl", "-fsSL", "--max-time", "120", "-A", usfm.USER_AGENT, url, "-o", str(path)])
    if done.returncode or not zipfile.is_zipfile(path):
        path.unlink(missing_ok=True)
        sys.exit(f"FAILED to fetch {url}")
    print(f"fetched {path.name} ({path.stat().st_size} bytes). Its licence page:")
    with zipfile.ZipFile(path) as zf:
        for name in zf.namelist():
            if name.lower().endswith(("copr.htm", "copyright.htm")):
                page = re.sub(r"<[^>]+>", " ", zf.read(name).decode("utf-8", "replace"))
                print(re.sub(r"\s+", " ", page).strip()[:1500])


def build(write, only=None):
    with tempfile.TemporaryDirectory() as temporary:
        db = open_text(temporary)
        for slug, path, origin in editions():
            if only and slug != only:
                continue
            chapters = stored_chapters(db, slug)
            if not chapters or not path.exists():
                print(f"  skip  {slug}: " + ("not in this library" if not chapters else f"no {path.name}"))
                continue
            books = read_zip(path)
            if not paragraphed(books):
                print(f"  none  {slug}: the edition marks no paragraphs of its own")
                continue
            out, lost, missing, kinds = {}, 0, [], Counter()
            for title, content in chapters.items():
                book, _, number = title.rpartition(" ")
                verses = books.get(book, {}).get(int(number) if number.isdigit() else 0)
                if not verses:
                    missing.append(title)
                    continue
                breaks, missed = chapter_breaks(verses, content)
                lost += missed
                if breaks:
                    out[title] = [checksum(content), breaks]
                    kinds.update(m[4] for m in BREAK_RE.finditer(breaks))
            print(f"  ok    {slug}: {len(out)} of {len(chapters)} chapters, {dict(kinds)}, "
                  f"{lost} breaks not placed" + (f"; no source for {missing[:8]}" if missing else ""))
            if write:
                OUT.mkdir(exist_ok=True)
                (OUT / f"{slug}.json").write_text(encode(
                    {"format": FORMAT, "slug": slug, "from": origin, "chapters": out}), encoding="utf-8")


def faults(document, chapters):
    """What is wrong with a layout file, given the text it is for."""
    found = []
    for title, (check, breaks) in document["chapters"].items():
        content = chapters.get(title)
        if content is None:
            found.append(f"{title}: no such chapter")
            continue
        if check != checksum(content):
            found.append(f"{title}: its text has changed since")
            continue
        verses, last = ours(content), (0, -1)
        for token in breaks.split(" "):
            m = BREAK_RE.fullmatch(token)
            if not m:
                found.append(f"{title}: {token!r} is not a break")
                continue
            here = (int(m[1]), int(m[2] or 0))
            words = verses.get(here[0], "").encode("utf-16-le")
            if here <= last or here[0] not in verses:
                found.append(f"{title}: {token} is out of order or has no verse")
            elif here[1] and words[2 * here[1] - 2:2 * here[1]] != b" \0":
                found.append(f"{title}: {token} doesn't follow a space")
            last = here
    return found


def check():
    bad = 0
    with tempfile.TemporaryDirectory() as temporary:
        db = open_text(temporary)
        for path in sorted(OUT.glob("*.json")):
            document = json.loads(path.read_text(encoding="utf-8"))
            # Every file is held to a text: one that can't be is a fault.
            chapters = stored_chapters(db, document["slug"]) or units_chapters(document["slug"])
            if not chapters:
                print(f"  FAIL  {path.name}: no text here to check it against")
                bad += 1
                continue
            found = faults(document, chapters)
            bad += len(found)
            print(f"  {'FAIL' if found else 'ok  '}  {path.name}: {len(document['chapters'])} "
                  f"of {len(chapters)} chapters")
            for fault in found[:20]:
                print(f"        {fault}")
    return bad


def main():
    parser = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    parser.add_argument("command", choices=("fetch", "build", "check"))
    parser.add_argument("--write", action="store_true", help="write assets/layout/")
    parser.add_argument("--only", help="one Bible, by its slug")
    args = parser.parse_args()
    if args.command == "fetch":
        fetch()
    elif args.command == "build":
        build(args.write, args.only)
    else:
        sys.exit(1 if check() else 0)


if __name__ == "__main__":
    main()
