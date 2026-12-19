#!/usr/bin/env python3
"""Ingest official formularies keyed by the Text Creation Partnership (EEBO-TCP).

`SOURCES.md` (*Found by comparison*, group 1) records that the TCP's
transcriptions of early English printed books are keyed by hand, not OCR, and
so meet this corpus's text standard, and that the 403 once recorded against
EEBO was the Michigan reading interface, not the texts. The andcross open
library (github.com/andcross-studio/open-library) carries about 2,450 of them
and is how these were found. **Nothing is taken from that project's files.**
Each text is fetched from the TCP's own public repository,
`github.com/textcreationpartnership/<ID>`, the archive that holds it, as
`SOURCES.md` requires.

**What goes in, and why these.** Captain's rule for the library is councils,
writings and teachings of the whole church or of one denomination, official
or by a pivotal figure of it. So the TCP's thousands of Puritan treatises are
not the queue. These are the official documents that `SOURCES.md` and
`TODO.md` list as wanted and that had no clean text until now:

* **Anglican:** the Book of Common Prayer of 1662 (`TODO.md` records it as
  transcription-blocked, not rights-blocked), the Books of Homilies that
  Article 35 of the Thirty-Nine Articles names, the Canons of 1604 (`SOURCES.md`:
  "No modern public-domain text found"), and Jewel's *Apology*, the Church of
  England's own defence of itself, in Lady Bacon's translation that Archbishop
  Parker approved.
* **Reformed and Congregational:** the Savoy Declaration's confession and
  preface (only its Platform of Discipline is in), the Westminster Assembly's
  Directory for the Public Worship of God, the Cambridge Platform, and
  Calvin's Genevan Catechism in the English of the Geneva exiles.
* **Baptist:** the Standard Confession of the General Baptists (1660).

**Rights, checked per file.** Every TCP file states its own terms in
`<availability>`, and each is read here rather than assumed: the text is
refused unless it carries the TCP's CC0 1.0 waiver. The works themselves are
public domain by date (all printed 1556-1693).

**What is changed, and what is not.** The spelling is the printing's own and
is never modernised: *vertue*, *heauen* and *vs* stay as printed. That is why
`SOURCES.md` makes search that understands old spelling a prerequisite
(`TODO.md`, *Search that understands old spelling*); this file is ready for
when that lands. Only glyphs are normalised, as any keyed edition does: the
long s becomes s, the hooked capital V the keyers use for a U becomes U, a
line-end hyphen is joined, and the keyers' mark for an unidentified point is
dropped. The macron of an abbreviation (*cā* for *can*) is kept as printed.
A known number of missing letters is shown with one `·` per letter. Other
gaps keep `[…]`, and passages keyed as foreign say `〈in non-Latin alphabet〉`.
Each work's gap count is asserted so a later re-keying fails here. Pages the
printer set twice (`<gap reason="duplicate">`) and marginal notes are left
out. The notes are scripture references and running summaries. In the
Genevan Catechism they mark the Sundays, which become the unit titles.

**What is left out of each book.** Title pages, tables of contents,
errata and colophons. From the Prayer Book, the tables of lessons, the
calendar and the tables of feasts: they are apparatus that reads as text,
which `TODO.md` records as the reason a prayer book needs its liturgy
separated from its timetable. From the Savoy Declaration, its Platform of
Discipline, which the corpus already has from Schaff (and whose last pages
this printing lacks).

**How the units are cut.** By the book's own divisions: a division that fits
under 9,000 characters is one unit, titled by its own heading. A larger one
gives its opening matter as a unit and its subdivisions in turn; where the
subdivisions are small and untitled (the prayers of Morning Prayer), they are
packed in order into parts under the parent's heading. A division with no
subdivisions is split at paragraphs, as `ingest_gutenberg.py` does.

    python3 tools/ingest_eebo.py fetch      # download the TCP files
    python3 tools/ingest_eebo.py parse      # write tools/data/eebo_units.json
"""

import argparse
import hashlib
import json
import re
import subprocess
import sys
import unicodedata
import xml.etree.ElementTree as ET
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
CACHE = ROOT / ".cache" / "eebo"
UNITS = ROOT / "tools" / "data" / "eebo_units.json"

USER_AGENT = (
    "council-research/0.1 (offline theology corpus; "
    "contact via github SpencerSmithSite/council)"
)

RAW = "https://raw.githubusercontent.com/textcreationpartnership/{id}/master/{id}.xml"
PAGE = "https://github.com/textcreationpartnership/{id}"

TEI = "{http://www.tei-c.org/ns/1.0}"
CC0 = "creativecommons.org/publicdomain/zero/1.0"

LIMIT = 9000
# A titled subdivision shorter than this (a one-line grace) joins its
# neighbours rather than standing as a unit of its own.
SMALL = 600
GAP = "[…]"
FOREIGN_GAP = "〈in non-Latin alphabet〉"
GAP_MARKERS = re.compile(rf"{re.escape(GAP)}|·+|{re.escape(FOREIGN_GAP)}")
LETTER_EXTENT = re.compile(r"([1-9][0-9]*) letters?")

# Divisions that are never text, in any of these books.
APPARATUS = {
    "title_page", "table_of_contents", "errata", "colophon",
    "publishers_advertisement",
}

# Elements whose text is a block (a paragraph) of its own.
BLOCKS = {
    "p", "head", "l", "item", "opener", "closer", "salute", "signed",
    "dateline", "trailer", "argument", "epigraph", "byline", "docTitle",
    "label", "bibl",
}
# Elements that hold blocks.
CONTAINERS = {"lg", "list", "q", "floatingText", "body", "front", "back",
              "group", "text", "sp", "cit"}
# The printer's last word, which is not the text's.
ENDS = re.compile(r"(?:FINIS|THE END)\.?", re.I)
SILENT = {"note", "pb", "milestone", "fw", "figure", "table", "desc"}

ERA = "Public domain by date"
RIGHTS = ("{era} (printed {printed}). Keyed by the Text Creation Partnership, "
          "which waives its rights under CC0 1.0 in the file's availability "
          "statement (TCP {tcp}).")
COLLECTION = ("Early English Books Online, Text Creation Partnership "
              "(EEBO-TCP {tcp}), keyed from {source}")


def hooker_case(title):
    """Heads are set in mixed capitals ("A SERMON OF THE Misery of
    Mankind"). Words set wholly in capitals are given an initial capital,
    roman numerals excepted; the printing's other capitals are left."""
    def word(match):
        w = match.group(0)
        if len(w) > 1 and w.isupper() and not re.fullmatch(r"[IVXLCDM]+", w):
            return w[0] + w[1:].lower()
        return w
    return re.sub(r"[^\W\d_]+", word, title)


WORKS = [
    {
        "tcp": "A28758",
        "title": "The Book of Common Prayer (1662)",
        "date": "1662",
        "printed": "1693",
        "source": "the London printing of 1693, by the King's printers (Wing B3687)",
        "tradition": "Anglican",
        "kind": "Liturgy",
        "author": "Church of England",
        "drop": {"order_of_lessons", "calendar", "tables_of_holy_days",
                 "proclamation"},
        "atoms": {"morning_prayer", "evening_prayer"},
        "gaps": 14,
        "notes": (
            "The 1662 book as authorised by the Act of Uniformity (1662), "
            "which it prints first, in a 1693 printing: the 1662 text with the "
            "spelling of its day, and the state services as they stood in "
            "1693 (the accession service is for William and Mary). The tables "
            "of lessons, the calendar and the tables of feasts are left out as "
            "apparatus. The Church Catechism it contains is also in the "
            "library on its own, from Schaff."
        ),
    },
    {
        "tcp": "A32977",
        "title": "The Books of Homilies",
        "date": "1547-1571",
        "printed": "1687",
        "source": "the London printing of 1687 (Wing C4091I)",
        "tradition": "Anglican",
        "kind": "Sermon",
        "author": "Church of England",
        "editor": "Thomas Cranmer; John Jewel",
        "drop": set(),
        # The Admonition is printed before each book; the second copy says
        # which.
        "names": {"front:admonition_to_ministers":
                  "An Admonition to All Ministers Ecclesiastical (Second Book)"},
        "gaps": 148,
        "notes": (
            "Certain Sermons or Homilies Appointed to be Read in Churches: the "
            "first book (1547, chiefly Cranmer's) and the second (1563-1571, "
            "chiefly Jewel's), which Article 35 of the Thirty-Nine Articles "
            "commends as containing \"a godly and wholesome doctrine\". "
            "Printed in 1687, in that year's spelling."
        ),
    },
    {
        "tcp": "A32989",
        "title": "The Canons of 1604",
        "date": "1604",
        "printed": "1678",
        "source": "the London printing of 1678 (Wing C4101)",
        "tradition": "Anglican",
        "kind": "Church Order",
        "author": "Church of England",
        "drop": set(),
        "atoms": {"canon"},
        "names": {"front:letter": "The King's Letters Patent",
                  "back:letter": "The King's Ratification"},
        "gaps": 14,
        "notes": (
            "Constitutions and Canons Ecclesiastical, agreed by the Convocation "
            "of Canterbury in 1604 and ratified by James I: the Church of "
            "England's canon law until 1969. All 141 canons, with the royal "
            "ratification."
        ),
    },
    {
        "tcp": "A04459",
        "title": "An Apology of the Church of England",
        "date": "1562",
        "printed": "1564",
        "source": "the London printing of 1564 (STC 14591)",
        "tradition": "Anglican",
        "kind": "Treatise",
        "author": "John Jewel",
        "editor": "Anne Bacon (translator)",
        "drop": {"catalogue"},
        "names": {"body:text": "An Apology of the Church of England",
                  "front:dedication": "Archbishop Parker's Letter to the Translator"},
        "gaps": 277,
        "notes": (
            "Jewel's Apologia Ecclesiae Anglicanae (1562), the Church of "
            "England's defence of its reformation, in Lady Anne Bacon's "
            "translation (1564), printed with Archbishop Parker's letter of "
            "approval. The list of sees and colleges printed after it is left "
            "out. The keyers could not read some letters and words of this "
            "printing; each is shown as […]."
        ),
    },
    {
        "tcp": "A52591",
        "title": "The Savoy Declaration of Faith",
        "date": "1658",
        "printed": "1659",
        "source": "the London printing of 1659 (Wing N1487)",
        "tradition": "Reformed",
        "kind": "Confession",
        "author": "Congregational Churches in England",
        "editor": "John Owen; Thomas Goodwin; Philip Nye",
        "drop": {"part"},
        "gaps": 8,
        "notes": (
            "A Declaration of the Faith and Order Owned and Practised in the "
            "Congregational Churches in England, agreed at the Savoy in 1658: "
            "the preface and the 32 chapters of the confession. Its Platform "
            "of Discipline is in the library on its own, from Schaff."
        ),
    },
    {
        "tcp": "A36061",
        "title": "The Directory for the Public Worship of God",
        "date": "1644",
        "printed": "1644",
        "source": "the London printing of 1644 (Wing D1545)",
        "tradition": "Reformed",
        "kind": "Liturgy",
        "author": "Westminster Assembly",
        "drop": set(),
        "gaps": 13,
        "notes": (
            "The Westminster Assembly's directory for worship, which replaced "
            "the Prayer Book in England by ordinance of Parliament (printed "
            "with it) and was adopted by the Church of Scotland in 1645. One of "
            "the Westminster Standards."
        ),
    },
    {
        "tcp": "N00105",
        "title": "The Cambridge Platform",
        "date": "1648",
        "printed": "1671",
        "source": "the Cambridge, Massachusetts printing of 1671 (Evans 159; Wing P2399)",
        "tradition": "Reformed",
        "kind": "Church Order",
        "author": "Cambridge Synod",
        "editor": "Richard Mather",
        "drop": set(),
        "gaps": 32,
        "notes": (
            "A Platform of Church Discipline, agreed by the synod at "
            "Cambridge, Massachusetts in 1648: the constitution of the New "
            "England Congregational churches, with its preface. Printed in "
            "1671; the first printing of 1649 is too damaged in the TCP's "
            "copy to use."
        ),
    },
    {
        "tcp": "A17610",
        "title": "The Genevan Catechism",
        "date": "1545",
        "printed": "1556",
        "source": "the Geneva printing of 1556 (STC 4380)",
        "tradition": "Reformed",
        "kind": "Catechism",
        "author": "John Calvin",
        "drop": set(),
        "sundays": True,
        "gaps": 2,
        "notes": (
            "Calvin's catechism of the church of Geneva (French 1542, Latin "
            "1545), in the English the Geneva exiles printed with their "
            "service book in 1556, divided into the 55 Sundays its margins "
            "mark, with the form for examining children before communion."
        ),
    },
    {
        "tcp": "A77414",
        "title": "The Standard Confession",
        "date": "1660",
        "printed": "1660",
        "source": "the London printing of 1660 (Wing B4559)",
        "tradition": "Baptist",
        "kind": "Confession",
        "author": "General Baptists",
        "drop": set(),
        "names": {"body:text": "A Brief Confession or Declaration of Faith"},
        "gaps": 1,
        "notes": (
            "A Brief Confession or Declaration of Faith, set out by the "
            "General Baptists in 1660 and presented to Charles II: the "
            "confession of the General (Arminian) Baptists, beside the "
            "Particular Baptists' London confessions."
        ),
    },
]


# --- glyphs ------------------------------------------------------------------

def glyphs(text):
    text = text.replace("ſ", "s").replace("Ʋ", "U").replace("ʋ", "u")
    return unicodedata.normalize("NFC", text)


def inline(e):
    """The text of an element, read the way the page reads."""
    parts = [e.text or ""] if e.tag.replace(TEI, "") not in SILENT else []
    for c in e:
        tag = c.tag.replace(TEI, "")
        if tag == "g":
            ref = c.get("ref", "")
            if ref == "char:EOLhyphen" or ref == "char:punc":
                pass
            else:
                parts.append(c.text or "")
        elif tag == "gap":
            reason = c.get("reason", "")
            if "duplicate" not in reason:
                letters = LETTER_EXTENT.fullmatch(c.get("extent", ""))
                if reason == "foreign":
                    parts.append(FOREIGN_GAP)
                elif letters:
                    parts.append("·" * int(letters[1]))
                else:
                    parts.append(GAP)
        elif tag == "lb":
            parts.append(" ")
        elif tag in SILENT:
            pass
        else:
            parts.append(inline(c))
        parts.append(c.tail or "")
    return "".join(parts)


def clean(text):
    text = glyphs(text)
    text = re.sub(r"\s+", " ", text).strip()
    text = re.sub(r"\s+([,.;:?!])", r"\1", text)
    return text


def blocks(e, out):
    """Paragraphs of an element that holds no divisions of interest."""
    for c in e:
        tag = c.tag.replace(TEI, "")
        if tag in SILENT or tag == "div":
            continue
        if tag == "sp":
            speaker = c.find(TEI + "speaker")
            who = clean(inline(speaker)).lstrip("¶ ").strip() if speaker is not None else ""
            said = []
            for p in c:
                ptag = p.tag.replace(TEI, "")
                if ptag in ("speaker",) or ptag in SILENT:
                    continue
                said.append(clean(inline(p)))
            line = " ".join(s for s in said if s)
            if who and line:
                out.append(f"{who} {line}")
            elif line or who:
                out.append(line or who)
        elif tag in BLOCKS:
            text = clean(inline(c))
            if text and not ENDS.fullmatch(text):
                out.append(text)
        elif tag in CONTAINERS:
            blocks(c, out)
        else:
            text = clean(inline(c))
            if text:
                out.append(text)
    return out


def head_of(div):
    head = div.find(TEI + "head")
    return clean(inline(head)).lstrip("¶ ").strip() if head is not None else ""


def division_length(text):
    """Measure gaps as the original three-character marker to keep unit boundaries."""
    return len(GAP_MARKERS.sub(GAP, text))


def length(div):
    return division_length(" ".join(blocks_all(div)))


def blocks_all(div):
    out = []
    for c in div:
        if c.tag == TEI + "div":
            out.extend(blocks_all(c))
        else:
            blocks(_wrap(c), out)
    return out


def _wrap(c):
    holder = ET.Element("x")
    holder.append(c)
    return holder


# --- units -------------------------------------------------------------------

def split(title, paras):
    """Pack paragraphs in order into units under LIMIT characters."""
    groups, cur, size = [], [], 0
    for p in sentences(paras):
        width = division_length(p)
        if cur and size + width > LIMIT:
            groups.append(cur)
            cur, size = [], 0
        cur.append(p)
        size += width + 2
    if cur:
        groups.append(cur)
    if len(groups) == 1:
        return [(title, groups[0])]
    return [(f"{title} (part {i})", g) for i, g in enumerate(groups, 1)]


def sentences(paras):
    """A paragraph longer than a unit (the longest homilies run on for
    pages) is broken at sentence ends, keeping the pieces in order."""
    for p in paras:
        if division_length(p) <= LIMIT:
            yield p
            continue
        piece = ""
        for sentence in re.split(r"(?<=[.?!:])\s+(?=[A-Z¶])", p):
            if piece and division_length(piece) + division_length(sentence) + 1 > LIMIT:
                yield piece
                piece = ""
            piece = f"{piece} {sentence}".strip()
        if piece:
            yield piece


# Headings that say nothing without the division they sit in.
GENERIC = re.compile(
    r"^(?:(?:The\s+)?(?:First|Second|Third|Fourth|Fifth|Sixth)\b.{0,20}(?:Part|Chapter)"
    r"|(?:Morning|Evening) Prayer|The Collect|The Preface|Thanksgivings"
    r"|(?:For )?The (?:Epistle|Gospel)\b.*"
    r"|The Prayer as in that time it was Published)\.?$", re.I)


def short(title, room=90):
    """A unit title from a printed heading, which can run to a paragraph:
    the first sentence, and if that is still long, up to a comma."""
    title = hooker_case(title).strip()
    first = re.split(r"(?<=[a-z\)])\.\s", title, maxsplit=1)[0]
    if len(first) >= 12:
        title = first
    if len(title) > room:
        cut = max(title.rfind(", ", 0, room), title.rfind("; ", 0, room))
        if cut > 20:
            title = title[:cut]
        else:
            title = title[:room].rsplit(" ", 1)[0]
    return title.rstrip(" ,;:")


def unit_title(div, fallback):
    psalms = []
    for k in div.findall(TEI + "div"):
        if k.get("type") != "Psalm":
            continue
        n = k.get("n") or (re.findall(r"Psal\.?\s*(\d+)", head_of(k)) or [None])[0]
        if n and (not psalms or psalms[-1] != n):
            psalms.append(n)
    if div.get("type") in ("morning_prayer", "evening_prayer") and psalms:
        # The Psalter's days are headed only "Morning Prayer." and "Evening
        # Prayer."; the psalms each holds are what a reader looks for.
        when = "Morning" if div.get("type") == "morning_prayer" else "Evening"
        span = psalms[0] if len(psalms) == 1 else f"{psalms[0]}-{psalms[-1]}"
        word = "Psalm" if len(psalms) == 1 else "Psalms"
        return f"{word} {span} ({when} Prayer)"
    sections = [head_of(k).rstrip(".") for k in div.findall(TEI + "div")
                if k.get("type") == "prayer"]
    if (div.get("type") in ("morning_prayer", "evening_prayer") and sections
            and fallback.startswith("The Psalter")):
        # Psalm 119 fills four days by itself, in sections headed only by
        # their Latin first words; name the day by its first and last.
        when = "Morning" if div.get("type") == "morning_prayer" else "Evening"
        return (f"Psalm 119: {sections[0]} to {sections[-1]} "
                f"({when} Prayer)")
    head = head_of(div)
    if not head:
        # The Ordinal's office for bishops has no heading; its first
        # paragraph names it.
        first = div.find(TEI + "p")
        text = clean(inline(first)) if first is not None else ""
        if re.match(r"The (?:Form|Order|Manner) of\b", text) and len(text) < 200:
            return hooker_case(re.split(r"[;.]", text)[0]).rstrip(", ")
        return fallback
    if GENERIC.match(head) and fallback and fallback != head:
        # "The First Part." under a homily, "Morning Prayer." under a day of
        # the Psalter: say whose.
        return f"{fallback.rstrip('.')}: {short(head).rstrip('.')}"
    return short(head)


def cut(div, fallback, drop, atoms=frozenset()):
    """Units of a division, by its own subdivisions."""
    kids = [c for c in div if c.tag == TEI + "div" and c.get("type") not in drop
            and c.get("type") not in APPARATUS]
    title = unit_title(div, fallback)
    whole = blocks_all_kept(div, drop)
    if not whole:
        return []
    if not kids or (division_length("\n\n".join(whole)) <= LIMIT
                    and not any(k.get("type") in atoms for k in kids)):
        return split(title, whole)

    units = []
    lead = []
    for c in div:
        if c.tag == TEI + "div":
            break
        blocks(_wrap(c), lead)
    carry = []
    if lead and division_length(" ".join(lead)) - division_length(head_of(div)) >= SMALL:
        units.extend(split(title, lead))
    else:
        # A heading and a line of rubric open the first subdivision
        # rather than standing alone.
        carry = lead

    # Untitled small subdivisions are packed under the parent's title; a
    # titled one, or a large one, is cut on its own.
    pack = []

    def flush():
        if pack:
            paras = [p for k in pack for p in blocks_all_kept(k, drop)]
            units.extend(split(title, paras))
            pack.clear()

    for k in kids:
        if ((head_of(k) and length(k) >= SMALL) or length(k) > LIMIT
                or k.get("type") in atoms):
            flush()
            units.extend(cut(k, title, drop, atoms))
        else:
            pack.append(k)
    flush()
    if carry and units:
        units[0] = (units[0][0], carry + units[0][1])
    elif carry:
        units.extend(split(title, carry))
    # Text after the subdivisions (a closing rubric) joins the last unit.
    tail, seen = [], False
    for c in div:
        if c.tag == TEI + "div":
            seen = True
            continue
        if seen:
            blocks(_wrap(c), tail)
    if tail and units:
        t, paras = units[-1]
        units[-1] = (t, paras + tail)
    # Text of this division that falls between titled subdivisions (a
    # rubric, a second canticle) is carried under the division's own title;
    # where that happens more than once the pieces are its parts, in order.
    mine = [n for n, (t, _) in enumerate(units)
            if re.sub(r" \(part \d+\)$", "", t) == title]
    if len(mine) > 1:
        for k, n in enumerate(mine, 1):
            units[n] = (f"{title} (part {k})", units[n][1])
    return units


def blocks_all_kept(div, drop):
    out = []
    for c in div:
        if c.tag == TEI + "div":
            if c.get("type") in drop or c.get("type") in APPARATUS:
                continue
            out.extend(blocks_all_kept(c, drop))
        else:
            blocks(_wrap(c), out)
    return out


SUNDAY = re.compile(r"^\s*(?:The\s+)?(fyrst|first|\d+)\.?\s*Sond", re.I)


def sundays(text_el):
    """The Genevan Catechism runs on without divisions; its margins mark
    the Sundays. Each marked Sunday starts a unit. The printer left eight
    marks out (4, 6, 17, 32, 42, 47 and 51 have none) and set 36 as "26.
    Sondvy", so a unit is titled by the run of Sundays it covers, the
    numbers being read in order."""
    marks, runs, cur, opening = [], [], [], []
    body = text_el.find(TEI + "body")
    tail_units = []
    for div in body.findall(TEI + "div"):
        if div.get("type") == "examination":
            # Printed "THE MANER TO EXAmine chyldren ..."; only the case
            # of the heading is settled here.
            tail_units.append((
                "The Maner to Examine Chyldren before they be Admitted to the "
                "Supper of the Lord", blocks_all(div)))
            continue
        for c in div:
            if c.tag == TEI + "head":
                # "Of the Articles of faithe." heads the catechism and opens
                # its first Sunday.
                blocks(_wrap(c), opening if not marks else cur)
                continue
            notes = [c] if c.tag == TEI + "note" else list(c.iter(TEI + "note"))
            for note in notes:
                m = SUNDAY.match(clean(inline_with_notes(note)))
                if m:
                    if cur:
                        runs.append(cur)
                    cur = []
                    word = m.group(1).lower()
                    num = 1 if word in ("fyrst", "first") else int(word)
                    if marks and num <= marks[-1]:
                        num = marks[-1] + 1  # "26. Sondvy" for 36
                    marks.append(num)
            blocks(_wrap(c), cur)
    if cur:
        runs.append(cur)
    assert len(runs) == len(marks) and marks[0] == 1, (len(runs), marks[:3])
    runs[0] = opening + runs[0]
    units = []
    ends = marks[1:] + [56]
    for first, nxt, paras in zip(marks, ends, runs):
        last = nxt - 1
        title = f"Sunday {first}" if last == first else f"Sundays {first}-{last}"
        units.append((title, paras))
    assert ends[-2] == 55, marks
    return units + tail_units


def inline_with_notes(e):
    parts = [e.text or ""]
    for c in e:
        if c.tag == TEI + "g" and c.get("ref") == "char:EOLhyphen":
            pass
        else:
            parts.append(inline_with_notes(c))
        parts.append(c.tail or "")
    return "".join(parts)


def number_runs(units):
    """Consecutive units under one title, not yet told apart, are numbered
    as parts of it."""
    base = [re.sub(r" \(part \d+\)$", "", t) for t, _ in units]
    out, i = [], 0
    while i < len(units):
        j = i
        while j + 1 < len(units) and base[j + 1] == base[i]:
            j += 1
        titles = [units[n][0] for n in range(i, j + 1)]
        if j == i or len(set(titles)) == len(titles):
            # Alone, or already numbered as parts of its division.
            out.extend(units[i:j + 1])
        else:
            out.extend((f"{base[i]} (part {k})", units[n][1])
                       for k, n in enumerate(range(i, j + 1), 1))
        i = j + 1
    return out


def parse_work(work, xml):
    root = ET.fromstring(xml)
    avail = root.find(f".//{TEI}availability")
    statement = "".join(avail.itertext()) if avail is not None else ""
    ref = ""
    if avail is not None:
        for r in avail.iter(TEI + "ref"):
            ref += r.get("target", "")
    if CC0 not in statement and CC0 not in ref and "Creative Commons 0" not in statement:
        raise SystemExit(f"{work['tcp']}: no CC0 statement in <availability>; refused")

    texts = [t for t in root.iter(TEI + "text") if t.find(TEI + "body") is not None]
    drop = work["drop"]
    names = work.get("names", {})
    units = []
    if work.get("sundays"):
        units = sundays(texts[0])
    else:
        for text_el in texts:
            for part in ("front", "body", "back"):
                holder = text_el.find(TEI + part)
                if holder is None:
                    continue
                has_divs = holder.find(TEI + "div") is not None
                loose, over = [], []
                for c in holder:
                    if c.tag != TEI + "div":
                        if has_divs and c.tag == TEI + "head":
                            # The book's title, set over its first division
                            # ("Constitutions and Canons Ecclesiastical,
                            # Treated upon ..."), opens that division.
                            blocks(_wrap(c), over)
                        else:
                            blocks(_wrap(c), loose)
                        continue
                    if loose:
                        units.extend(split(work["title"], loose))
                        loose = []
                    if c.get("type") in APPARATUS or c.get("type") in drop:
                        continue
                    name = names.get(f"{part}:{c.get('type')}", work["title"])
                    got = cut(c, name, drop, work.get("atoms", frozenset()))
                    if f"{part}:{c.get('type')}" in names:
                        got = [(name if t == short(head_of(c) or name) else t, p)
                               for t, p in got]
                        got = [(re.sub(r"^.*?( \(part \d+\))$", name + r"\1", t)
                                if t.startswith(short(head_of(c))) and head_of(c) else t, p)
                               for t, p in got]
                    if over and got:
                        got[0] = (got[0][0], over + got[0][1])
                        over = []
                    units.extend(got)
                if loose and units:
                    # A closing line after the last division joins it.
                    units[-1] = (units[-1][0], units[-1][1] + loose)
                elif loose:
                    units.extend(split(work["title"], loose))

    units = number_runs(units)
    content = [(t, "\n\n".join(p for p in paras if p)) for t, paras in units]
    content = [(t, c) for t, c in content if c.strip()]
    gaps = sum(len(GAP_MARKERS.findall(c)) for _, c in content)
    if gaps != work["gaps"]:
        raise SystemExit(f"{work['tcp']}: {gaps} unreadable places, expected "
                         f"{work['gaps']}; the text has changed, look before "
                         "updating the count")
    for t, c in content:
        assert len(c) <= LIMIT + 2000, (work["tcp"], t, len(c))
        assert "ſ" not in c and "<" not in c, (work["tcp"], t)

    record = {
        "title": work["title"],
        "date": work["date"],
        "tradition": work["tradition"],
        "kind": work["kind"],
        "url": PAGE.format(id=work["tcp"]),
        "rights": RIGHTS.format(era=ERA, printed=work["printed"], tcp=work["tcp"]),
        "collection": COLLECTION.format(tcp=work["tcp"], source=work["source"]),
        "author": work["author"],
        "editor": work.get("editor", ""),
        "notes": work["notes"],
        "units": [{"number": i, "title": t, "content": c}
                  for i, (t, c) in enumerate(content, 1)],
    }
    return record


# --- commands ----------------------------------------------------------------

def fetch(args):
    CACHE.mkdir(parents=True, exist_ok=True)
    for work in WORKS:
        dest = CACHE / f"{work['tcp']}.xml"
        if dest.exists() and not args.force:
            continue
        url = RAW.format(id=work["tcp"])
        subprocess.run(["curl", "-sSfL", "-A", USER_AGENT, "-o", str(dest), url],
                       check=True)
        print(f"  {work['tcp']}  {hashlib.sha256(dest.read_bytes()).hexdigest()[:16]}")


def parse(args):
    records = []
    for work in WORKS:
        xml = (CACHE / f"{work['tcp']}.xml").read_bytes()
        record = parse_work(work, xml)
        chars = sum(len(u["content"]) for u in record["units"])
        print(f"  {work['tcp']}  {record['title']}: {len(record['units'])} units, "
              f"{chars:,} chars")
        records.append(record)
    UNITS.write_text(json.dumps(records, ensure_ascii=False, indent=1) + "\n",
                     encoding="utf-8")
    print(f"wrote {UNITS.relative_to(ROOT)}")


def main():
    parser = argparse.ArgumentParser(description=__doc__,
                                     formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = parser.add_subparsers(dest="cmd", required=True)
    f = sub.add_parser("fetch")
    f.add_argument("--force", action="store_true")
    sub.add_parser("parse")
    args = parser.parse_args()
    {"fetch": fetch, "parse": parse}[args.cmd](args)


if __name__ == "__main__":
    main()
