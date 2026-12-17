#!/usr/bin/env python3
"""Ingest John Wesley's *Explanatory Notes upon the New Testament* (1755).

The other half of Methodism's doctrinal standard. The 1771 Sermons say so on
their own title page (see `ingest_wesley.py`): the sermons "constitute, with
Mr. Wesley's notes on the New Testament, the standard doctrines of the
Methodist connexion." The Methodist pack's description once claimed this work
while the corpus did not hold it; TODO item 6a.

**Source: CCEL, `wesley/notes`.** CCEL titles it *Wesley's Notes on the Bible*
and it carries both testaments: the New Testament notes (the 1755 work, with
Wesley's preface dated Bristol Hot-Wells, 4 January 1754) come first, then his
1765 preface and the Old Testament notes. Only the New Testament is taken. The
Old Testament notes are a different book, written ten years later and drawn
largely from Matthew Henry and Poole, and they are not part of the standard
the trust-deeds name. The cut is made at that second preface, and asserted:
the slice must hold exactly the 27 books and 260 chapters of the New Testament.

The export declares `Rights: Public Domain` in its own header, which is
checked rather than assumed, as in `ingest_wesley.py`.

**What the source is not.** Every printing set the notes under Wesley's own
revised translation of the text. CCEL's transcription gives the notes only,
each under its verse number and the words it explains ("1. The book of the
generation of Jesus Christ - that is, ..."). That is how the work is read
beside a Bible, and how the reader here will read it beside the KJV, but the
translation itself is not in this corpus.

**Corroboration.** Same standard as `ingest_orthodox.py` and
`ingest_treasury.py`: every chapter, introduction and the preface is scored
by containment against archive.org's OCR of three printed editions, and a
section no edition matches is refused. The editions are Eaton & Mains (New
York, the Methodist Episcopal Church's printing), Cordeux (London, 1813) and
Lane & Tippett (New York, 1846). The scans hold the scripture text as well as
the notes, so the negative control has to be one that quoting scripture cannot
pass, and it is the hardest available: Wesley's own Old Testament notes, the same genre in the same hand, and his *Sermons*,
the same doctrines in the same vocabulary. A measure that tells those apart
is measuring this text and not its subject.

The CCEL transcription has the scattered slips of any old e-text ("Gnornon"
for Bengel's *Gnomon*). Containment tolerates a slip in a chapter; it does not
correct one. Five places where words were lost are restored (see ERRATA),
each found by setting the text beside the Wesley Center's copy and each
confirmed against the printed editions before it is applied.

**The Wesley Center's copy** (wesley.nnu.edu) was compared in full and not
taken. It is the same e-text, Sulu Kelley and Bill Brown's, but its editors
have cut the chapter numbers out of Wesley's cross-references ("Isaiah xxxix"
reads "Isaiah"), and over three books the printed editions sided with CCEL in
811 places to 224 for the Wesley Center. Its pages are also marked "All Rights
Reserved". It served only to find where CCEL had dropped words, and every
restoration rests on the printed editions, not on it.

**How the units are cut.** One unit per chapter, titled by book and chapter
("Matthew 5") because that is how a commentary is looked up and cited. Each
book's introduction and outline is its own unit ("Matthew: introduction"), and
Wesley's preface is the first unit. A chapter over 9,000 characters is split at
paragraph boundaries into numbered parts, exactly as `ingest_gutenberg.py`
does, so a citation lands on something readable.

The notes are not linked verse by verse to the Bible text: the app has no
place to attach commentary to a verse. That is a feature for later, and this
file keeps each note's verse number at the head of its paragraph so the link
can be made from the text when it exists.

    python3 tools/ingest_wesley_notes.py fetch
    python3 tools/ingest_wesley_notes.py parse
"""

import argparse
import json
import random
import re
import subprocess
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import ingest_orthodox as orthodox  # noqa: E402

ROOT = Path(__file__).resolve().parent.parent
CACHE = ROOT / ".cache" / "wesley_notes"
UNITS = ROOT / "tools" / "data" / "wesley_notes_units.json"
SERMONS = ROOT / "tools" / "data" / "wesley_units.json"

USER_AGENT = (
    "council-research/0.1 (offline theology corpus; "
    "contact via github SpencerSmithSite/council)"
)

# `www.ccel.org` and `ccel.org` serve the same files.
URL = "https://ccel.org/ccel/w/wesley/notes/cache/notes.txt"
PAGE = "https://ccel.org/ccel/wesley/notes"

# archive.org's text layer, read through /stream/ because the download servers
# are not always reachable. Each is a complete printing of the notes with the
# text.
WITNESSES = [
    ("explanatorynotes00wesl", "Eaton & Mains, New York"),
    ("explanatorynote00weslgoog", "Thomas Cordeux, London, 1813"),
    ("explanatorynote00unkngoog", "G. Lane & C. B. Tippett, New York, 1846"),
]

# The 27 books in the order CCEL gives them, each with the chapter count of the
# Authorised Version. The headings are matched loosely ("ST PAUL'S" appears
# once without its full stop), so each book is identified by a pattern and the
# order is asserted.
BOOKS = [
    ("Matthew", r"GOSPEL ACCORDING TO ST\.? MATTHEW", 28),
    ("Mark", r"GOSPEL ACCORDING TO ST\.? MARK", 16),
    ("Luke", r"GOSPEL ACCORDING TO ST\.? LUKE", 24),
    ("John", r"GOSPEL ACCORDING TO ST\.? JOHN", 21),
    ("Acts", r"ACTS OF THE APOSTLES", 28),
    ("Romans", r"EPISTLE TO THE ROMANS", 16),
    ("1 Corinthians", r"FIRST EPISTLE TO THE CORINTHIANS", 16),
    ("2 Corinthians", r"SECOND EPISTLE TO THE CORINTHIANS", 13),
    ("Galatians", r"EPISTLE TO THE GALATIANS", 6),
    ("Ephesians", r"EPISTLE TO THE EPHESIANS", 6),
    ("Philippians", r"EPISTLE TO THE PHILIPPIANS", 4),
    ("Colossians", r"EPISTLE TO THE COLOSSIANS", 4),
    ("1 Thessalonians", r"FIRST EPISTLE TO THE THESSALONIANS", 5),
    ("2 Thessalonians", r"SECOND EPISTLE TO THE THESSALONIANS", 3),
    ("1 Timothy", r"FIRST EPISTLE TO TIMOTHY", 6),
    ("2 Timothy", r"SECOND EPISTLE TO TIMOTHY", 4),
    ("Titus", r"EPISTLE TO TITUS", 3),
    ("Philemon", r"EPISTLE TO PHILEMON", 1),
    ("Hebrews", r"EPISTLE TO THE HEBREWS", 13),
    ("James", r"EPISTLE OF ST\.? JAMES", 5),
    ("1 Peter", r"FIRST EPISTLE GENERAL OF ST\.? PETER", 5),
    ("2 Peter", r"SECOND EPISTLE GENERAL OF ST\.? PETER", 3),
    ("1 John", r"FIRST EPISTLE OF ST\.? JOHN", 5),
    ("2 John", r"SECOND EPISTLE OF ST\.? JOHN", 1),
    ("3 John", r"THIRD EPISTLE OF ST\.? JOHN", 1),
    ("Jude", r"EPISTLE OF ST\.? JUDE", 1),
    ("Revelation", r"REVELATION OF JOHN", 22),
]
CHAPTERS = sum(count for _, _, count in BOOKS)  # 260

BOOK_RE = re.compile(r"^NOTES ON (?:THE |ST\.? )?.+$", re.M)

# The Old Testament half opens with its own title page and Wesley's 1765
# preface. The first "PREFACE" heading is the New Testament's; the second is
# the Old Testament's, and the title page just before it is where this work
# stops. Left in, the whole Old Testament becomes the tail of Revelation 22;
# cut at the preface alone, Revelation 22 ends on "THE OLD TESTAMENT / by John
# Wesley".
PREFACE_RE = re.compile(r"^PREFACE\s*$", re.M)
OT_TITLE_RE = re.compile(
    r"^\s*JOHN WESLEY'?S NOTES\s*\n\s*\n\s*ON THE WHOLE BIBLE\s*\n\s*\n"
    r"\s*THE OLD TESTAMENT\s*$", re.M)

# Wesley closes Revelation with a chronological table. CCEL flattened it into
# running text and kept the table's braces as ASCII art, runs of dots led by a
# slash or backslash ("The first woe, \\..............."). The dots say nothing
# and are removed; the words of the table are kept as CCEL has them.
LEADER_RE = re.compile(r"\s*[\\/]?\.{4,}")

# A chapter is a bare Roman numeral on a line of its own, indented two spaces.
# Verse notes are indented three and begin with an Arabic number, so the two
# cannot be confused; the outlines' "I." and "II." carry a full stop and are
# indented three.
CHAPTER_RE = re.compile(r"^ {0,2}([IVXLC]+)\s*$", re.M)

# CCEL rules off sections with a line of underscores.
RULE_RE = re.compile(r"^\s*_+\s*$")

# Between each book's outline and its first chapter CCEL repeats the book's
# name as a running head ("ST. MATTHEW", "THE GOSPEL OF LUKE", "ROMANS").
# It is a page ornament, and left in it becomes the last paragraph of the
# outline.
RUNNING_HEAD_RE = re.compile(r"^\s{0,3}[A-Z][A-Z .'’]+\s*$")

FOOTNOTE_RE = re.compile(r"\[\d+\]")

# A display unit larger than this is not a citable passage. Same figure as
# `ingest_gutenberg.py`.
MAX_UNIT_CHARS = 9000

# A section that matches no printed edition at least this well is refused.
# Set from the run on 2026-12-17, on word-triples: every section's best
# witness scored 0.72 or more (the lowest a 300-character introduction, the
# lowest chapter 0.78, the median 0.89), and no control passage passed 0.41.
FLOOR = 0.6


def roman(numeral):
    values = {"I": 1, "V": 5, "X": 10, "L": 50, "C": 100}
    total = 0
    for here, after in zip(numeral, numeral[1:] + " "):
        value = values[here]
        total += -value if values.get(after, 0) > value else value
    return total


# --- fetching -----------------------------------------------------------------

def curl(url, path):
    print(f"  fetching {path.name}")
    result = subprocess.run(
        ["curl", "-fsSL", "--max-time", "300", "-A", USER_AGENT, url,
         "-o", str(path)],
        capture_output=True)
    if result.returncode != 0:
        sys.exit(f"FAILED: curl exit {result.returncode} for {url}")


def fetch():
    CACHE.mkdir(parents=True, exist_ok=True)
    path = CACHE / "notes.txt"
    if path.exists():
        print(f"  cached   {path.name}")
    else:
        curl(URL, path)
    for identifier, _ in WITNESSES:
        path = CACHE / f"{identifier}.html"
        if path.exists():
            print(f"  cached   {path.name}")
            continue
        curl(f"https://archive.org/stream/{identifier}/{identifier}_djvu.txt",
             path)


def witness_text(identifier):
    """The OCR inside archive.org's /stream/ page."""
    import html
    page = (CACHE / f"{identifier}.html").read_text(
        encoding="utf-8", errors="replace")
    match = re.search(r"<pre[^>]*>(.*?)</pre>", page, re.S)
    if not match:
        sys.exit(f"REFUSED: no text layer in the archive.org page for "
                 f"{identifier}")
    return html.unescape(match.group(1))


# --- parsing ------------------------------------------------------------------

def assert_rights(text):
    if "Rights: Public Domain" not in text[:2000]:
        sys.exit(
            "REFUSED: no public-domain declaration in the CCEL header. "
            "Do not ingest what has not stated its terms.")


def clean(text):
    """Join CCEL's wrapped lines into paragraphs, dropping its rules."""
    text = LEADER_RE.sub("", FOOTNOTE_RE.sub("", text))
    kept = [line for line in text.split("\n") if not RULE_RE.match(line)]
    paragraphs = [" ".join(block.split())
                  for block in re.split(r"\n\s*\n", "\n".join(kept))]
    return "\n\n".join(p for p in paragraphs if p)


def new_testament(text):
    """The New Testament half: from the first PREFACE to the Old Testament's
    title page."""
    prefaces = list(PREFACE_RE.finditer(text))
    stop = OT_TITLE_RE.search(text, prefaces[0].end()) if prefaces else None
    if stop is None or len(prefaces) < 2 or stop.start() > prefaces[1].start():
        sys.exit("REFUSED: cannot find the Old Testament's title page, so "
                 "cannot tell where the New Testament notes stop.")
    return text[prefaces[0].start():stop.start()]


def drop_running_head(intro):
    """Remove the book-name running head that ends each introduction."""
    lines = intro.rstrip().split("\n")
    while lines and (not lines[-1].strip() or RULE_RE.match(lines[-1])):
        lines.pop()
    if lines and RUNNING_HEAD_RE.match(lines[-1]):
        lines.pop()
    return "\n".join(lines)


def split_oversized(title, content):
    """[(title, content)], split at paragraphs into parts of even size.

    `ingest_gutenberg.py` cuts at a fixed 0.6 of the maximum, which here left
    tails of a single paragraph: "Luke 1 (3 of 3)" was 56 characters. Aiming at
    an even share of the chapter keeps every part a readable length.
    """
    if len(content) <= MAX_UNIT_CHARS:
        return [(title, content)]
    count = -(-len(content) // int(MAX_UNIT_CHARS * 0.75))
    target = len(content) / count
    parts, chunk, size = [], [], 0
    for para in content.split("\n\n"):
        # Close the part early rather than let one long paragraph (Revelation
        # 13 has one of 6,500 characters) carry it past the maximum.
        if chunk and size + len(para) > MAX_UNIT_CHARS:
            parts.append("\n\n".join(chunk))
            chunk, size = [], 0
        chunk.append(para)
        size += len(para) + 2
        if size >= target:
            parts.append("\n\n".join(chunk))
            chunk, size = [], 0
    if chunk:
        parts.append("\n\n".join(chunk))
    if any(len(part) > MAX_UNIT_CHARS for part in parts):
        sys.exit(f"REFUSED: {title} has a paragraph too long to split.")
    return [(f"{title} ({i} of {len(parts)})", part)
            for i, part in enumerate(parts, 1)]


def parse(text):
    """[(book, chapter or None, title, content)] before any splitting.

    chapter is None for a book's introduction and for the preface, whose book
    is None.
    """
    assert_rights(text)
    nt = new_testament(text)

    heads = list(BOOK_RE.finditer(nt))
    if len(heads) != len(BOOKS):
        sys.exit(f"REFUSED: expected {len(BOOKS)} books, found {len(heads)}.")
    for head, (name, pattern, _) in zip(heads, BOOKS):
        if not re.search(pattern, head.group(0)):
            sys.exit(f"REFUSED: expected {name}, found {head.group(0)!r}.")

    sections = []
    preface = clean(nt[PREFACE_RE.match(nt).end():heads[0].start()])
    if not preface.startswith("1. For many years"):
        sys.exit("REFUSED: the preface does not open where Wesley's does.")
    sections.append((None, None, "Preface", preface))

    for index, (head, (name, _, count)) in enumerate(zip(heads, BOOKS)):
        stop = heads[index + 1].start() if index + 1 < len(heads) else len(nt)
        body = nt[head.end():stop]
        marks = list(CHAPTER_RE.finditer(body))
        numbers = [roman(m.group(1)) for m in marks]
        if numbers != list(range(1, count + 1)):
            sys.exit(f"REFUSED: {name} should have chapters 1-{count}, "
                     f"found {numbers}.")

        intro = clean(drop_running_head(body[:marks[0].start()]))
        if len(intro) < 200:
            sys.exit(f"REFUSED: {name} has almost no introduction.")
        sections.append((name, None, f"{name}: introduction", intro))

        for at, mark in enumerate(marks):
            end = marks[at + 1].start() if at + 1 < len(marks) else len(body)
            content = clean(body[mark.end():end])
            # A chapter of notes is notes on verses. Sixteen open with a
            # paragraph of Wesley's on the chapter as a whole ("In this chapter
            # St. Paul ...", Romans 9), and three with a verse-one note CCEL
            # printed without its number (Mark 3, Luke 16, Acts 26), so the
            # test is that verse notes are present, not that one comes first.
            if not re.search(r"^\d", content, re.M):
                sys.exit(f"REFUSED: {name} {numbers[at]} holds no verse "
                         f"notes: {content[:60]!r}")
            sections.append((name, numbers[at], f"{name} {numbers[at]}",
                             content))

    chapters = sum(1 for _, chapter, _, _ in sections if chapter)
    if chapters != CHAPTERS:
        sys.exit(f"REFUSED: expected {CHAPTERS} chapters, found {chapters}.")
    return sections


def to_units(sections):
    units = []
    for _, _, title, content in sections:
        for part_title, part in split_oversized(title, content):
            units.append({"number": len(units) + 1, "title": part_title,
                          "content": part})
    return units


# --- errata -------------------------------------------------------------------

# Words the CCEL transcription lost, restored from the printed editions. Each
# entry: where, a pattern that must match exactly once in CCEL's text, its
# replacement, and the restored words, which must be found in a printed
# edition before the entry is applied. Found 2026-12-17 by comparing the whole
# New Testament against the Wesley Center's copy of the same e-text; every
# difference where the printed editions side with the Wesley Center and CCEL
# has fewer words is here. Revelation 15:3's flattened table is not: both
# copies scramble it, differently, and so do the scans.
ERRATA = [
    ("Matthew: introduction",
     r"Preaching and healing,(\s+)23-25",
     r"Preaching and healing, with a great concourse of people\g<1>23-25",
     "Preaching and healing, with a great concourse of people"),
    ("Matthew 12:30",
     r"For there are no him;",
     "For there are no neuters in this war. Every one must be either with "
     "Christ or against him;",
     "there are no neuters in this war. Every one must be either with Christ "
     "or against him"),
    ("Acts: introduction",
     r"council at Jerusalem: liberty of",
     "council at Jerusalem, concerning the liberty of",
     "council at Jerusalem, concerning the liberty of the Gentiles"),
    ("1 John 4:21",
     r"Both God and his opinions",
     "Both God and Christ; that he who loveth God, love his brother - Every "
     "one, whatever his opinions",
     "Both God and Christ; that he who loveth God, love his brother. Every "
     "one, whatever his opinions or mode of worship be"),
    # Two columns read across: item 3's "bear evil men" sat inside item 4.
    ("Revelation 2:2",
     r"3\. Thou canst not(\s+)4\. Thou hast tried those who say they are "
     r"bear evil men: apostles and",
     r"3. Thou canst not bear evil men:\g<1>4. Thou hast tried those who say "
     r"they are apostles, and",
     "Thou hast tried those who say they are apostles, and are not, and hast "
     "found them liars"),
]


def apply_errata(text, witness_sets):
    """CCEL's text with ERRATA applied, each one checked first."""
    for where, pattern, replacement, restored in ERRATA:
        hits = len(re.findall(pattern, text))
        if hits != 1:
            sys.exit(f"REFUSED: erratum at {where} matched {hits} times; the "
                     f"source has changed.")
        if max(containment(restored, s) for s in witness_sets) < 0.75:
            sys.exit(f"REFUSED: erratum at {where} is not in any printed "
                     f"edition.")
        text = re.sub(pattern, replacement, text)
    return text


# --- corroboration ------------------------------------------------------------

def trigrams(text):
    tokens = orthodox.words(text)
    return {tuple(tokens[i:i + 3]) for i in range(len(tokens) - 2)}


def containment(text, witness):
    """Fraction of the text's word-triples that also occur in the witness.

    Triples, where `ingest_orthodox.py` uses pairs. A witness here is a whole
    printed New Testament with its notes, some 700,000 words of OCR, and at
    that size the commonest pairs of English ("of the", "that he") are all in
    it: Wesley's Old Testament notes scored a median 0.61 on pairs against
    these scans, too close to the New Testament notes' 0.96 to gate on.
    On triples the same control falls to 0.22.
    """
    triples = trigrams(text)
    if not triples:
        return 0.0
    return len(triples & witness) / len(triples)


def controls(text, sermons):
    """Chapter-sized passages of Wesley that are not these notes.

    Two, both by the same man: his Old Testament notes, the same genre and the
    same form (verse number, the words explained, a dash, the gloss), from the
    second half of the very file this work is cut from; and his Sermons, the
    same doctrines in the same diction. The scans hold the New Testament text
    as well as the notes, and the sermons quote the New Testament constantly,
    so the sermon control is the harder of the two.
    """
    rng = random.Random(1755)
    prefaces = list(PREFACE_RE.finditer(text))
    paragraphs = clean(text[prefaces[1].start():]).split("\n\n")
    passages = []
    for _ in range(40):
        at = rng.randrange(len(paragraphs) - 40)
        passages.append("\n\n".join(paragraphs[at:at + 40])[:6000])
    for unit in rng.sample(sermons, 40):
        body = unit["content"]
        start = rng.randrange(max(1, len(body) - 6000))
        passages.append(body[start:start + 6000])
    return passages


def corroborate(sections, witnesses, control_passages):
    """Score every section against the printed editions; refuse a stray.

    Returns (lowest best score, control's highest score).
    """
    print("  corroborating against "
          + "; ".join(label for _, label in WITNESSES))
    sets = [trigrams(text) for text in witnesses]

    def best(text):
        return max(containment(text, s) for s in sets)

    scores, refused = [], []
    for _, _, title, content in sections:
        score = best(content)
        scores.append(score)
        if score < FLOOR:
            refused.append(f"{title} ({score:.2f})")
    if refused:
        sys.exit(f"REFUSED: {len(refused)} sections match no printed edition: "
                 f"{', '.join(refused[:10])}")

    control = sorted(best(passage) for passage in control_passages)
    if control[-1] >= FLOOR:
        sys.exit(f"REFUSED: the control scored {control[-1]:.2f}; the floor "
                 f"no longer separates this text from its subject.")

    scores.sort()
    print(f"  notes:   lowest {scores[0]:.2f}, median "
          f"{scores[len(scores) // 2]:.2f} over {len(scores)} sections")
    print(f"  control: highest {control[-1]:.2f}, median "
          f"{control[len(control) // 2]:.2f} over {len(control)} passages")
    return scores[0], control[-1]


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("command", choices=["fetch", "parse"])
    args = parser.parse_args()

    if args.command == "fetch":
        fetch()
        return

    text = (CACHE / "notes.txt").read_text(encoding="utf-8", errors="replace")
    witnesses = [witness_text(i) for i, _ in WITNESSES]
    text = apply_errata(text, [trigrams(w) for w in witnesses])
    print(f"  {len(ERRATA)} errata applied")
    sections = parse(text)
    sermons = json.loads(SERMONS.read_text(encoding="utf-8"))[0]["units"]
    corroborate(sections, witnesses, controls(text, sermons))
    units = to_units(sections)

    chars = sum(len(u["content"]) for u in units)
    print(f"  {len(units)} units from {len(sections)} sections, "
          f"{chars / 1e6:.2f} M chars")

    document = {
        "title": "Explanatory Notes upon the New Testament",
        "date": "1755",
        "tradition": "Methodist",
        "kind": "Commentary",
        "url": PAGE,
        "rights": "Public Domain",
        "collection": "Christian Classics Ethereal Library",
        "author": "John Wesley",
        "editor": "",
        # Shown to the reader on the source. The one thing about this
        # transcription a reader would otherwise not know.
        "notes": ("The notes only: Wesley's own revised translation of the "
                  "text, printed above the notes in every edition, is not in "
                  "this transcription. Each note opens with its verse number "
                  "and the words it explains."),
        "units": units,
    }

    UNITS.parent.mkdir(parents=True, exist_ok=True)
    with open(UNITS, "w") as handle:
        json.dump([document], handle, indent=2)
        handle.write("\n")
    print(f"\nWrote {UNITS}")


if __name__ == "__main__":
    main()
