#!/usr/bin/env python3
"""Ingest the Westminster Confession of 1647 with its Scripture proofs.

The Confession already here is the text the Parliament of Scotland ratified in
1690 (`ingest_westminster.py`): old spelling, hardly any stops, and no proofs,
because the Act left them out. The Assembly itself did not. Parliament asked
for the proofs and the Assembly supplied them, and the second edition of 1647
was printed "with the Quotations and Texts of Scripture annexed".

That edition is what Philip Schaff reprints in *The Creeds of Christendom*,
volume III, spelling and stops modernised, beside a Latin translation. This
adds it as a work of its own rather than putting it in the place of the 1690
text, so that nothing a reader has marked there moves.

**What is taken.** The English column, and the proofs from its footnotes, set
as the last paragraph of the section they belong to, in the order they are
printed. **What is left:** the Latin; the American revision of 1788 and its
proofs, which Schaff gives in brackets marked "Am. ed."; and his notes on
American wording.

CCEL's plain-text export runs the two columns together (see
`ingest_schaff.py`), so this reads the XML, where they are cells of a table.

    python3 tools/ingest_westminster_1647.py fetch
    python3 tools/ingest_westminster_1647.py parse

Then `tools/load_ccel.py --units tools/data/westminster_1647_units.json`.
"""

import argparse
import re
import sys
import xml.etree.ElementTree as ET
from pathlib import Path

import scripture_refs
import units_file
from ingest_westminster import CHAPTERS, EXPECTED

ROOT = Path(__file__).resolve().parent.parent
CACHE = ROOT / ".cache" / "ccel"
UNITS = ROOT / "tools" / "data" / "westminster_1647_units.json"
XML_URL = "https://www.ccel.org/ccel/s/schaff/creeds3.xml"
SECTION = 'id="iv.xvii.ii-p0.1"'

# (section, as Schaff's volume has it, as it should be, why). Each citation was
# looked up: the verse printed says nothing to the purpose or doesn't exist,
# and the one put in its place is what the Church of Scotland's edition of 1855
# (Edinburgh, archive.org confessionoffait00chur_0) prints and quotes there.
# "1 James" is put right on its face.
CORRECTIONS = [
    ("2.2", "Job xxii. 2, 23", "Job xxii. 2, 3",
     "is it gain to him, that thou makest thy ways perfect?"),
    ("4.2", "Gen. ii. 27", "Gen. ii. 17", "Genesis 2 has 25 verses; it is the "
     "command not to eat of the tree"),
    ("7.6", "Gal. ii. 17", "Col. ii. 17", "a shadow of things to come"),
    ("8.1", "2 Tim. ii. 5", "1 Tim. ii. 5", "one mediator"),
    ("17.3", "Isa. xxxvi. 17", "Isa. lxiii. 17", "hardened our heart"),
    ("18.4", "Jer. lii. 40", "Jer. xxxii. 40", "Jeremiah 52 has 34 verses"),
    ("19.6", "Lev. xxvi. 1, 10, 14", "Lev. xxvi. 1-14",
     "\"to the 14th verse\" there: the blessings, and then the curses"),
    ("20.2", "; Psa. v. l.", ".",
     "no Psalm is cited there; it is Galatians 5:1, given already, again"),
    ("22.2", "Ezra x. 25", "Ezra x. 5", "made ... all Israel to swear"),
    ("5.4", "1 James i. 13", "James i. 13", "there is one Epistle of James"),
    ("23.4", "Tit. i. 3", "Tit. iii. 1", "be subject to principalities"),
    ("25.3", "1 Cor. xii. 23", "1 Cor. xii. 28", "God hath set some in the church"),
    ("29.4", "Mark iv. 23", "Mark xiv. 23", "he gave it to them"),
]

# The same, where the transcription or a turn of phrase has to be put another way
# for the citation to be read. Whole chapters stay whole chapters, and "to the
# end" gives the chapter's last verse.
READINGS = [
    ("2.2", "Ezeck. xi. 5", "Ezek. xi. 5"),
    ("3.5", "Eph. i, 4, 9", "Eph. i. 4, 9"),
    ("3.6", "Rom. viii. 28 to the end", "Rom. viii. 28-39"),
    ("4.1", "Gen. ch. i.", "Gen. i."),
    ("5.1", "Job, chaps. xxxviii. xxxix. xl. xli.",
     "Job xxxviii.; xxxix.; xl.; xli."),
    ("5.5", "Mark xiv. 66 to the end", "Mark xiv. 66-72"),
    ("5.7", "Rom. viii 28", "Rom. viii. 28"),
    ("7.3", "5 Mark xvi. 15", "Mark xvi. 15"),
    ("7.5", "Heb., chaps. viii. ix. x.", "Heb. viii.; ix.; x."),
    ("8.4", "Matt., chaps. xxvi. xxvii.", "Matt. xxvi.; xxvii."),
    ("10.3", "Rom. viii. 9, compared", "Rom. viii. 9"),
    ("12.1", "l Pet. i. 3", "1 Pet. i. 3"),
    ("17.2", "Rom. viii. 33, to the end", "Rom. viii. 33-39"),
    ("17.3", "Psa. li. title and verse 14", "Psa. li. 14"),
    ("18.3", "lxxvii. to ver. 12", "lxxvii. 1-12"),
    ("19.4", "with vers. 38, 39", "with v. 38, 39"),
    ("20.4", "2 John v. 10, 11", "2 John 10, 11"),
    ("22.6", "Psa. 1. 14", "Psa. l. 14"),
    ("31.2", "chaps. xxix., xxx.", "xxix.; xxx."),
    ("30.3", "1 Cor. xi. 27 to the end", "1 Cor. xi. 27-34"),
]

# Proofs CCEL's file hangs on the Latin alone, and the footnote of the English
# they come before. The words "to do that which is good and well-pleasing to
# God" have no mark in the English column, and theirs are these.
FROM_LATIN = {"1263": "1264"}

# The books of Scripture stand in two columns in 1.2, and the XML gives them a
# line at a time, straight across. Set in the order they are to be read; the
# words are checked against the page's.
BOOKS = (
    "Of the Old Testament. Genesis. Exodus. Leviticus. Numbers. Deuteronomy. "
    "Joshua. Judges. Ruth. I. Samuel. II. Samuel. I. Kings. II. Kings. "
    "I. Chronicles. II. Chronicles. Ezra. Nehemiah. Esther. Job. Psalms. "
    "Proverbs. Ecclesiastes. The Song of Songs. Isaiah. Jeremiah. "
    "Lamentations. Ezekiel. Daniel. Hosea. Joel. Amos. Obadiah. Jonah. Micah. "
    "Nahum. Habakkuk. Zephaniah. Haggai. Zechariah. Malachi. "
    "Of the New Testament. The Gospels according to Matthew, Mark, Luke, "
    "John. The Acts of the Apostles. Paul's Epistles to the Romans. "
    "Corinthians I. Corinthians II. Galatians. Ephesians. Philippians. "
    "Colossians. Thessalonians I. Thessalonians II. To Timothy I. "
    "To Timothy II. To Titus. To Philemon. The Epistle to the Hebrews. "
    "The Epistle of James. The First and Second Epistles of Peter. "
    "The First, Second, and Third Epistles of John. The Epistle of Jude. "
    "The Revelation.")


def spaced(text):
    return re.sub(r"\s+", " ", text).strip()


def read(cell, notes):
    """The cell's words, with "⟦n⟧" where a footnote stands; its notes are
    added to `notes` by number."""
    text = cell.text or ""
    for child in cell:
        if child.tag == "note":
            notes[child.get("n")] = (
                spaced("".join(child.itertext())),
                [ref.get("osisRef") or "" for ref in child.iter("scripRef")])
            text += f"⟦{child.get('n')}⟧"
        else:
            text += read(child, notes)
        text += child.tail or ""
    return text


def english(xml):
    """The English cells in order, and their footnotes."""
    start = xml.rindex("<h3", 0, xml.index(SECTION))
    part = xml[start:xml.index("</div3>", start)]
    part = re.sub(r"&(?!amp;|lt;|gt;|quot;|apos;|#)", "&amp;", part)
    cells, notes = [], {}
    for row in ET.fromstring(f"<r>{part}</r>").iter("tr"):
        columns = [c for c in row if c.tag in ("td", "th")]
        # Half the cells are English and half Latin: two and two in the list
        # of the books of Scripture, one and one everywhere else.
        half = [c for c in columns[:max(1, len(columns) // 2)]
                if c.get("lang") != "LA"]
        text = spaced(" ".join(read(c, notes) for c in half))
        if text:
            cells.append(text)
    return cells, notes


def latin_note(xml, number):
    """A footnote's words, wherever in the table it stands."""
    note = re.search(rf'<note n="{number}".*?</note>', xml, re.S)
    if not note:
        sys.exit(f"REFUSED: footnote {number} isn't there")
    return spaced(re.sub(r"<[^>]*>", "", note[0]))


def sections(cells):
    """[(chapter, title, section, text)], from the English cells.

    A cell opens a section with its numeral. Anything else carries on the one
    before, over a page or a table: 28.1 stops at "a sacrament of the" at the
    foot of page 661. Chapters 5 and 12 open without a numeral.
    """
    found, chapter, title = [], 0, None
    for cell in cells:
        heading = re.fullmatch(r"Chapter ([IVXL]+)\.", cell)
        if heading:
            chapter += 1
            if scripture_refs.number(heading[1]) != chapter:
                sys.exit(f"REFUSED: chapter {chapter} is headed {cell!r}")
            title = None
            continue
        if not chapter:
            continue
        if title is None:
            title = re.sub(r"⟦\d+⟧", "", cell).rstrip(".")
            if not re.fullmatch(r"Of [\w ,'-]{4,80}", title):
                sys.exit(f"REFUSED: chapter {chapter} has no title: {cell!r}")
            continue
        # "II. [II.] ...": the American number beside the original one.
        opened = re.match(r"([IVX]+)\.\s+(?:\[[IVX]+\.\]\s+)?(?=[A-Z])", cell)
        here = [s for s in found if s[0] == chapter]
        if opened and scripture_refs.number(opened[1]) == len(here) + 1:
            found.append([chapter, title, len(here) + 1, cell[opened.end():]])
        elif not here:
            found.append([chapter, title, 1, cell])
        else:
            found[-1][3] += " " + cell
    return found


def citations(note, section, used):
    """The Assembly's citations in a footnote."""
    # What the American church added or changed is his to mark, not theirs.
    note = re.sub(r";?\s*\[Am(?:er)?\..*?\]|Am\. ed\..*$", "", note)
    for index, (where, wrong, right, _why) in enumerate(CORRECTIONS):
        if where == section and wrong in note:
            note = note.replace(wrong, right)
            used.add(index)
    for where, printed, reading in READINGS:
        if where == section:
            note = note.replace(printed, reading)
    note = note.replace(" throughout", "").strip(" .;")
    return scripture_refs.parse(note) if note else []


def parse_xml(xml):
    cells, notes = english(xml)
    units, used, count = [], set(), 0
    for chapter, title, section, text in sections(cells):
        name = f"{chapter}.{section}"
        if name == "1.2":
            old = text[text.index("Of the Old Testament."):text.index(" All which")]
            if sorted(re.findall(r"\w+", old)) != sorted(re.findall(r"\w+", BOOKS)):
                sys.exit("REFUSED: the books of Scripture in 1.2 have changed")
            text = text.replace(old, BOOKS)
        text = re.sub(r"\s*Amen\. Charles Herle.*", " Amen.", text)
        found = []
        for number in re.findall(r"⟦(\d+)⟧", text):
            try:
                if number in FROM_LATIN:
                    found += citations(
                        latin_note(xml, FROM_LATIN[number]), name, used)
                found += citations(notes[number][0], name, used)
            except scripture_refs.Unread as problem:
                sys.exit(f"REFUSED: {name}, note {number}: {problem}")
        # An "&" set between two notes, "guilty. ." and "mortified,and".
        text = re.sub(r"⟦\d+⟧(?:&(?=⟦))?", "", text).replace(". .", ".")
        text = re.sub(r"(?<=[a-z][,;:])(?=[a-z])", " ", text)
        if re.search(r"[\[\]{}<>&⟦⟧*]|\s[,.;:]|\d", text):
            sys.exit(f"REFUSED: stray markup in {name}: {text!r}")
        gone = [c for c in found if scripture_refs.missing(c)]
        if gone:
            sys.exit(f"REFUSED: {name} cites verses that aren't there: {gone}")
        if found:
            count += len(scripture_refs.merged(found))
            text += "\n\n" + scripture_refs.proofs(found)
        units.append({"number": len(units) + 1,
                      "title": f"{name}. {title}", "content": text})
    counted = {c: sum(u["title"].startswith(f"{c}.") for u in units)
               for c in range(1, CHAPTERS + 1)}
    if counted != EXPECTED:
        sys.exit(f"REFUSED: sections by chapter: {counted}")
    unused = [CORRECTIONS[i][:2] for i in range(len(CORRECTIONS)) if i not in used]
    if unused:
        sys.exit(f"REFUSED: corrections that matched nothing: {unused}")
    return units, count


def fetch():
    CACHE.mkdir(parents=True, exist_ok=True)
    path = CACHE / "creeds3.xml"
    if units_file.is_whole(path):
        print(f"already here: {path}")
        return
    result = units_file.download(
        ["curl", "-sSfL", "-A", units_file.USER_AGENT, XML_URL], path)
    if result.returncode:
        sys.exit(f"REFUSED: {result.stderr.decode().strip()}")
    print(f"fetched {path}")


def parse():
    path = CACHE / "creeds3.xml"
    if not path.exists():
        sys.exit(f"REFUSED: {path} not cached. Run `fetch` first.")
    xml = path.read_text(encoding="utf-8")
    if "<DC.Rights>Public Domain</DC.Rights>" not in xml:
        sys.exit("REFUSED: the volume no longer says it is in the public domain")
    units, count = parse_xml(xml)
    units_file.write(UNITS, [{
        "title": "The Westminster Confession with Proofs",
        "date": "1647",
        "tradition": "Reformed",
        "kind": "Confession",
        "url": XML_URL,
        "rights": "Public domain (CCEL DC.Rights: Public Domain)",
        "collection": "The Creeds of Christendom, Vol. III (Schaff), CCEL",
        "author": "",
        "editor": "Philip Schaff",
        "notes": "The Westminster Assembly's text of 1647 with the Scripture "
                 "proofs it annexed, spelling and punctuation modernised by "
                 "Schaff. The American revision of 1788, which he prints "
                 "beside it, is left out.",
        "units": units,
    }])
    print(f"{len(units)} sections, {count} citations. Wrote {UNITS}")


def main():
    parser = argparse.ArgumentParser(description=__doc__.split("\n", 1)[0])
    parser.add_argument("command", choices=["fetch", "parse"])
    {"fetch": fetch, "parse": parse}[parser.parse_args().command]()


if __name__ == "__main__":
    main()
