#!/usr/bin/env python3
"""Ingest Keil and Delitzsch's *Biblical Commentary on the Old Testament*.

Issue #309. The Lutheran commentary on the Old Testament, in the English of
T. & T. Clark's Foreign Theological Library (Edinburgh, 1864 to 1877).

**Whose it is.** Carl Friedrich Keil and Franz Delitzsch, Lutheran professors at
Dorpat and Leipzig. The series has both names, but each book is by one of
them, as its own title page says, so each work here names its author: an answer
that cites Isaiah should cite Delitzsch, not Keil. Translators and dates are
from the same title pages.

**Source: English Wikisource,** "Biblical commentary the Old Testament". Most
books are transcribed page by page against a scan, in `Page:` pages that the
book's own page strings together; Isaiah, Jeremiah and Ezekiel are typed into
their own pages. The text is a typed one with its Hebrew and Greek in place,
not a scan's reading, but Wikisource marks it "not proofread", and doesn't say
who typed it. So every section is checked against archive.org's reading of the
printed volumes: see `wikisource_commentary.py`, and FLOOR below.

**Rights.** The English was printed from 1864 to 1877, so it is in the public
domain in the United States by date, and Wikisource tags the work PD-old. The
text adds nothing of its own but the form of its Bible references.

**How the units are cut.** By the commentary's own sections, which its headings
give: one unit to a passage, titled by it ("Genesis 2:4", "Isaiah 7:10-17"),
because that is how a commentary is looked up, and it is what
`build_scripture_index.py` reads to put the section under its verses. The
numbers are the King James's; where the Hebrew counts otherwise the text says
so. An introduction is titled "Genesis: Introduction", and an overview by its
own heading. A section over 9,000 characters is cut at paragraphs into
numbered parts.

**Footnotes** are the authors' own and are kept, after the section they belong
to, each with the words it hangs on, as `ingest_trent.py` does.

    python3 tools/ingest_keil_delitzsch.py fetch
    python3 tools/ingest_keil_delitzsch.py parse
"""

import argparse
import json
import re
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import units_file  # noqa: E402
import wikisource_commentary as wiki  # noqa: E402

ROOT = Path(__file__).resolve().parent.parent
CACHE = ROOT / ".cache" / "keil_delitzsch"
UNITS = ROOT / "tools" / "data" / "keil_delitzsch_units.json"

HOME = "Biblical commentary the Old Testament"      # Wikisource's own name for it
SERIES = "Biblical Commentary on the Old Testament"
KEIL, DELITZSCH = "Carl Friedrich Keil", "Franz Delitzsch"
MARTIN, BOLTON, EASTON = "James Martin", "Francis Bolton", "M. G. Easton"

# (title, author, translator, date in English, [(book, [Wikisource pages])]).
# A page name stands under HOME. A book of None is an introduction to several.
WORKS = [
    ("The Pentateuch", KEIL, MARTIN, "1864-1865", [
        (None, ["Volume I. The Pentateuch/Introduction"]),
        ("Genesis", ["Volume I. The Pentateuch/Genesis",
                     "Volume I. The Pentateuch/Genesis 25-50"]),
        ("Exodus", ["Volume I. The Pentateuch/Exodus"]),
        ("Leviticus", ["Volume I. The Pentateuch/Leviticus"]),
        ("Numbers", ["Volume I. The Pentateuch/Numbers"]),
        ("Deuteronomy", ["Volume I. The Pentateuch/Deuteronomy"])]),
    ("Joshua, Judges, Ruth", KEIL, MARTIN, "1865", [
        (None, ["Volume II. Historical Books/Introduction to the prophetical "
                "histories of the old testament"]),
        ("Joshua", ["Volume II. Historical Books/Joshua"]),
        ("Judges", ["Volume II. Historical Books/Judges"]),
        ("Ruth", ["Volume II. Historical Books/Ruth"])]),
    ("The Books of Samuel", KEIL, MARTIN, "1866", [
        ("1 Samuel", ["Volume II. Historical Books/1 Samuel"]),
        ("2 Samuel", ["Volume II. Historical Books/2 Samuel"])]),
    ("The Books of the Kings", KEIL, MARTIN, "1872", [
        ("1 Kings", ["Volume II. Historical Books/1 Kings"]),
        ("2 Kings", ["Volume II. Historical Books/2 Kings"])]),
    ("The Books of the Chronicles", KEIL, "Andrew Harper", "1872", [
        ("1 Chronicles", ["Volume III. Early Prophets/1 Chronicles"]),
        ("2 Chronicles", ["Volume III. Early Prophets/2 Chronicles"])]),
    ("Ezra, Nehemiah, and Esther", KEIL, "Sophia Taylor", "1873", [
        ("Ezra", ["Volume III. Early Prophets/Ezra"]),
        ("Nehemiah", ["Volume III. Early Prophets/Nehemiah"]),
        ("Esther", ["Volume III. Early Prophets/Esther"])]),
    ("The Book of Job", DELITZSCH, BOLTON, "1866", [
        ("Job", ["Volume III. Early Prophets/Job",
                 "Volume III. Early Prophets/Job Second Part."])]),
    ("The Psalms", DELITZSCH, BOLTON, "1871", [
        ("Psalms", ["Volume IV. Poetical Books/Psalms I to LXI",
                    "Volume IV. Poetical Books/Psalms LXII to CL"])]),
    ("The Proverbs of Solomon", DELITZSCH, EASTON, "1874-1875", [
        ("Proverbs", ["Volume IV. Poetical Books/Proverbs",
                      "Volume IV. Poetical Books/Proverbs Fourth Introductory Mashal Discourse",
                      "Volume IV. Poetical Books/Proverbs . First Collection Of "
                      "Solomonic Proverbs"])]),
    ("The Song of Songs and Ecclesiastes", DELITZSCH, EASTON, "1877", [
        ("Song of Solomon", ["Volume IV. Poetical Books/Song of Songs"]),
        ("Ecclesiastes", ["Volume IV. Poetical Books/Ecclesiastes"])]),
    ("The Prophecies of Isaiah", DELITZSCH, MARTIN, "1867", [
        (None, ["Volume V. Greater Prophets/Introduction to the Prophetical Books "
                "of the Old Testament"]),
        ("Isaiah", ["Volume V. Greater Prophets/Isaiah 1-27",
                    "Volume V. Greater Prophets/Isaiah 28-66"])]),
    ("Jeremiah and Lamentations", KEIL, "David Patrick and James Kennedy", "1873-1874", [
        ("Jeremiah", ["Volume V. Greater Prophets/Jeremiah 1-29",
                      "Volume V. Greater Prophets/Jeremiah 30-52"]),
        ("Lamentations", ["Volume V. Greater Prophets/Lamentations"])]),
    ("The Prophecies of Ezekiel", KEIL, MARTIN, "1876", [
        ("Ezekiel", ["Volume V. Greater Prophets/Ezekiel 1-28",
                     "Volume V. Greater Prophets/Ezekiel 29-48"])]),
    ("The Book of Daniel", KEIL, EASTON, "1872", [
        ("Daniel", ["Volume VI. Lesser Prophets/Daniel"])]),
    ("The Twelve Minor Prophets", KEIL, MARTIN, "1868", [
        (None, ["Volume VI. Lesser Prophets/Introduction to The Twelve Minor Prophets"]),
        *((book, [f"Volume VI. Lesser Prophets/{book}"]) for book in (
            "Hosea", "Joel", "Amos", "Obadiah", "Jonah", "Micah", "Nahum",
            "Habakkuk", "Zephaniah", "Haggai", "Zechariah", "Malachi"))]),
]

# --- fetching -----------------------------------------------------------------

PAGES = re.compile(r"<pages\s+index=\"([^\"]+)\"\s+from=(\d+)\s+to=(\d+)([^>]*?)/>")


def wanted():
    """Every page of Wikisource's this reads, the printed order kept."""
    return [f"{HOME}/{page}" for *_, books in WORKS for _, pages in books for page in pages]


def scan_pages(text):
    """[(page title, section or None)] for the scan pages a book's page strings
    together. Two of the ranges in the Psalms meet on the same page."""
    found = []
    for index, first, last, options in PAGES.findall(text):
        section = re.search(r"fromsection=(\w+)", options)
        for number in range(int(first), int(last) + 1):
            title = f"Page:{' '.join(index.split())}/{number}"
            if not found or found[-1][0] != title:
                found.append((title, section[1] if section and number == int(first) else None))
    return found


def fetch():
    main = wiki.cached(CACHE / "books.json", lambda: wiki.wikitext(wanted()))
    missing = [t for t in wanted() if t not in main]
    if missing:
        sys.exit(f"FAILED: Wikisource has no {missing}")
    for title in wanted():
        titles = [t for t, _ in scan_pages(main[title])]
        if titles:
            name = re.sub(r"[^A-Za-z0-9]+", "_", title.removeprefix(HOME)).strip("_")
            got = wiki.cached(CACHE / "pages" / f"{name}.json",
                              lambda: wiki.wikitext(titles))
            print(f"  {title.removeprefix(HOME + '/')}: {len(got)} of {len(titles)} pages")
    for name in dict.fromkeys(n for names in SCANS.values() for n in names):
        wiki.fetch_scan(CACHE, *name)


# --- parsing ------------------------------------------------------------------

NOTE = re.compile(r"<ref[^>/]*>(.*?)</ref>", re.S)
MARK = re.compile("[\ue000-\uf8ff]")
# "==[[Page:.../537]]==" and "==__MATCH__:...==" steer the bot that shared the
# typed text out over the scan's pages. They print nothing.
STEERING = re.compile(r"^=*\s*(?:__MATCH__:\s*)?\[\[(?:'')?(?:Page:)?[^\]\n]*\.djvu/\d*\]\]\s*=*\s*$", re.M)
HEADING = re.compile(r"^(=+)[ \t]*(.*?)[ \t]*=+[ \t]*$", re.M)
CHAPTER = re.compile(r"(?i)(?:chap(?:ter)?\.?|psalm)\s*(\d+)\.?$")
VERSES = re.compile(r"(?i)vers(?:es?|\.)\s*(\d+)(?:\s*[-\u2013,]\s*(\d+))?\.?$")


def book_text(main, title, pages):
    """One book page's text as a reader of Wikisource would see it."""
    text = main[title]
    if not PAGES.search(text):
        # The bot's page marks fall inside sentences: the text runs on.
        return STEERING.sub("", text)
    joined = []
    for name, section in scan_pages(text):
        if name not in pages:
            continue                       # a blank page of the scan
        body = pages[name]
        if section:
            body = body[re.search(rf"<section begin=\"?{section}\"?\s*/>", body).end():]
        joined.append(re.sub(r"<noinclude>.*?</noinclude>", "", body, flags=re.S))
    # A page's end isn't a paragraph's, unless the next page says so.
    return "\n".join(STEERING.sub("", body) for body in joined)


def numbered_notes(text, notes):
    """The introduction to the prophets has its notes typed at its end, "[1] The
    title ... [2] See ...", and only the numbers where they belong."""
    body, *rest = re.split(r" (?=\[1\] )", text)
    if len(rest) != 1:
        sys.exit("REFUSED: the notes to the introduction to the prophets have moved.")
    found = dict(re.findall(r"\[(\d)\] (.*?)(?= \[\d\] |\s*$)", rest[0], re.S))
    if set(re.findall(r"\[(\d)\]", body)) != set(found):
        sys.exit("REFUSED: the introduction to the prophets has lost a note.")
    return lift_notes(re.sub(r"\[(\d)\]", lambda m: f"<ref>{found[m[1]]}</ref>", body), notes)


def lift_notes(text, notes):
    """The text with each footnote replaced by one private character."""
    def lift(match):
        notes.append(match[1])
        return chr(0xE000 + len(notes) - 1)
    return NOTE.sub(lift, text)


def with_notes(content, notes):
    """`content` with its footnotes after it, each under the words it hangs on."""
    if not MARK.search(content):
        return content
    listed, body, last = [], "", 0
    for match in MARK.finditer(content):
        body += content[last:match.start()]
        last = match.end()
        words = " ".join(body.split("\n\n")[-1].split()[-4:]).strip(" .,;:()[]\u201c\u201d\"")
        label = f"{words} \u2014 " if words else ""
        listed.append(label + notes[ord(match[0]) - 0xE000])
    return "\n\n".join([(body + content[last:]).strip(), "Notes", *listed])


def heading_case(text):
    """A heading printed in capitals, as the others are set."""
    small = {"of", "the", "and", "to", "in", "a", "as", "upon", "on", "with", "from",
             "his", "their", "is", "than", "or", "by", "for", "at"}
    text = " ".join(text.split())
    letters = [c for c in text if c.isalpha()]
    if sum(c.isupper() for c in letters) > 0.7 * len(letters):
        words = [w.lower() if w.lower().strip(".,;") in small and i else
                 w if re.fullmatch(r"[IVXLC]+[.,]?(?:-[IVXLC]+\.?)?", w) else
                 w[0] + w[1:].lower() for i, w in enumerate(text.split())]
        text = " ".join(words)
    return text.strip(" .")


# "The Creation of the World - Genesis 1:1-2:3", "Boundaries - Num 34:1-15",
# "History of Ishmael. Chap. xxv. 12-18": a heading's own passage, at its end.
TAIL = re.compile(
    r"[ .]*(?:\((?:(?:[1-3] ?)?[A-Z][a-z]+ )?\d[\d:,\- ab]*\)|"
    r"[-\u2013\u2014] ?(?:Song of Solomon|(?:[1-3] ?)?[A-Z][a-z]+) (\d+(?::\d+[ab]?)?(?:[-\u2013]\d+(?::\d+)?[ab]?)?)|"
    r"(?:[-\u2013\u2014] ?)?\(?(?i:chap(?:ter|s)?\.?|ch\.) [ivxlcIVXLC\d]+[ivxlcIVXLC\d.,:\u2013\u2014 -]*(?i:chap\. [ivxlc\d., -]+)?\)?)$")


def without_passage(name):
    """(the heading without the passage it ends with, that passage)."""
    match = TAIL.search(name)
    if not match or match.start() < 4:
        return name, None
    return name[:match.start()].strip(" .,-\u2013\u2014("), match[1]


def sections(book, text):
    """[(title, passage or None, content)] in order, before any cutting. A
    passage is (chapter, first verse, last verse), the verses None for all."""
    heads = list(HEADING.finditer(text))
    if not heads:
        return [("Introduction", None, wiki.unmirror(wiki.tidy(text)))]
    marks = []
    for head in heads:
        name = " ".join(MARK.sub("", head[2]).split())
        chapter, verses = CHAPTER.match(name), VERSES.match(name)
        kind = "chapter" if chapter else "verses" if verses else "named"
        marks.append((kind, chapter or verses or name, head))
    out, chapter, trail, waiting = [], None, [], None

    # A footnote to a heading goes to the head of its section.
    hung = {head.end(): "".join(MARK.findall(head[2])) for head in heads}

    def add(title, passage, start, stop):
        content = hung.get(start, "") + wiki.unmirror(wiki.tidy(text[start:stop]))
        if re.search(r"\w", content):
            out.append((title, passage, content))
            return True

    add(f"{book}: Introduction" if book else "Introduction", None, 0, heads[0].start())
    for index, (kind, value, head) in enumerate(marks):
        stop = heads[index + 1].start() if index + 1 < len(heads) else len(text)
        if kind == "chapter":
            chapter, trail, waiting = int(value[1]), [], None
            add(f"{book} {chapter}", (chapter, None, None), head.end(), stop)
        elif kind == "verses":
            first, last = int(value[1]), int(value[2] or value[1])
            title, waiting = f"{book} {chapter}:{span(first, last)}", None
            if not add(title, (chapter, first, last), head.end(), stop):
                waiting = title, (chapter, first, last)
        else:
            name = heading_case(value)
            if name.lower() == "no match":        # the bot's own words
                name = trail[-1] if trail else "Introduction"
            name, passage = without_passage(name) if book else (name, None)
            trail.append(name)
            # A heading just before "Chap. 5" opens chapter 5, not ends 4.
            following = next((k for k, *_ in marks[index + 1:] if k != "named"), None)
            if waiting:
                # "Verses 1-12", then the passage's own heading, then its text.
                add(f"{waiting[0]}: {name}", waiting[1], head.end(), stop)
            elif passage and (chapter is None or following == "chapter"):
                add(f"{book} {re.sub('[ab]', '', passage)}: {name}", None, head.end(), stop)
            elif chapter is None or following == "chapter":
                opening = ["Introduction"] if "Introduction" in trail and chapter is None else []
                label = " \u2014 ".join(dict.fromkeys([*opening, name]))
                add(f"{book}: {label}" if book else label, None, head.end(), stop)
            else:
                add(f"{book} {chapter}: {name}", None, head.end(), stop)
    return out


def span(first, last):
    return str(first) if first == last else f"{first}-{last}"


def reach(book, found, verses):
    """The sections, those that run on past the verses in their heading given
    their real end.

    Under "Verses 11-14" of Genesis 4 the book goes on to verse 24, and only
    the next heading, "Verses 25-26", shows it. The verses between are taken
    in where the section itself names them, at a paragraph's start or in one
    ("Gen 4:17. ..."), so that they are found under their own numbers.
    """
    short = next(s for s, name in wiki.ABBREVIATIONS.items() if name == book)
    out = []
    for index, (title, passage, content) in enumerate(found):
        if passage and passage[1]:
            chapter, first, last = passage
            after = next((p for _, p, _ in found[index + 1:] if p), None)
            limit = after[1] - 1 if after and after[0] == chapter and after[1] else \
                verses[chapter] if not after or after[0] != chapter else last
            named = [int(n) for n in re.findall(
                rf"(?i)\b{short}[a-z]* {chapter}:(\d+)", content)]
            end = max((n for n in named if last < n <= limit), default=last)
            if end > last:
                heading = title.partition(": ")[2]
                title = f"{book} {chapter}:{span(first, end)}" + (f": {heading}" if heading else "")
                passage = chapter, first, end
        out.append((title, passage, content))
    return out


# "Vers. 16-24. The family of the Cainites" at a paragraph's start is a heading
# in all but type: the pages typed by hand on Wikisource leave it so.
RUN_IN = re.compile(r"(?m)^(?=Vers(?:es|\.) (\d+)[-\u2013\u2014](\d+)\. )")
# A heading with its section's first words on the same line.
CROWDED = re.compile(r"(?m)^(==+[^=\n]+==+)[ \t]*(?=[^\s=])")


def whole_headings(text):
    """Headings the bot cut over a page's end, put back on one line."""
    text = re.sub(r"(?m)^[ \t]+(?==)", "", text.replace("\ufeff", ""))
    text = re.sub(r"(?<=[^\s=]) (=(?:Psalm|Chap\.) \d+=)[ \t]*$", r"\n\n\1", text, flags=re.M)
    text = re.sub(r"(?m)(?<=[^\s=]) (==[^=\n]+\n[^=\n]{1,160}==)[ \t]*$", r"\n\n\1", text)
    text = re.sub(r"(?m)^(=+[^=\n]*)\n([^=\n]{1,90}?=+)(?=[ \t\n]|$)", r"\1 \2", text)
    text = re.sub(r"(?m)(?<=[^\s=]) (==[^=\n]+==)[ \t]*$", r"\n\n\1", text)
    text = re.sub(r"(?m)^(Chap\. \d+)=[ \t]*$", r"=\1=", text)
    text = re.sub(r"(?m)^=*[^=\s]*\.djvu/\d+[ \t]*=*[ \t]*$", "", text)
    return CROWDED.sub(r"\1\n\n", text)


def corrected(book, text):
    """The text with its headings mended. Without the chapter headings that are
    missing, a chapter's sections would stand under the chapter before."""
    slips = [*SLIPS.get(book, ()), *(
        (words, f"\n\n=Chap. {chapter}=\n{further}\n\n{words}")
        for chapter, further, words in MISSING_CHAPTERS.get(book, ()))]
    for wrong, _ in slips:
        if text.count(wrong) != 1:
            sys.exit(f"REFUSED: {book}: {wrong[:70]!r} is there {text.count(wrong)} times, "
                     "not once. Look at the page, and at SLIPS and MISSING_CHAPTERS.")
    for wrong, right in slips:
        text = text.replace(wrong, right)
    text = whole_headings(text)
    return RUN_IN.sub(lambda m: f"\n==Verses {m[1]}-{m[2]}==\n\n", text)


# Slips in the markup, and a broken word or two: {book: [(as it is, as it should
# be)]}. Each is there once, before anything else is done to the headings.
SLIPS = {
    "Genesis": [
        ("####", "[\u2026]")],          # the Hebrew word is missing from the text
    "Deuteronomy": [
        # The Hebrew's 28:69 is the King James's 29:1.
        ("==Verse 69==", "=Chap. 29=\n\n==Verse 1=="),],
    "1 Kings": [
        ("Deu 10:20, etc.).==", "Deu 10:20, etc.)."),
        ("##Table to fix##", "[\u2026]")],   # a table of kings and dates, never typed
    "2 Kings": [
        ("{{sc|Elisha's", "Elisha's"),
        ("==CHAP. X. 28-36. REIGN OF JEHU OF ISRAEL.\n",
         "==CHAP. X. 28-36. REIGN OF JEHU OF ISRAEL.==\n")],
    "1 Chronicles": [
        ("=Chap. 5=\n\n==Verse 1==\n==Verses 5-6==", "==Verses 5-6==")],
    "Psalms": [
        ("Taking Courage in God before a Decisive Combat==",
         "\n==Taking Courage in God before a Decisive Combat==")],
    "Jeremiah": [
        ("x#$ap'f", "פּשׁח"), ("re2fuses", "refuses")],
    "Ezekiel": [
        ("l#$x", "חשׁל"), ("#$y)i", "אישׁ")],
    "Ecclesiastes": [
        ("at Pro 11:13;\n13]]; Pro", "at Pro 11:13; Pro")],
    "Isaiah": [
        ("(execrare).\u201d{nop}}", "(execrare).\u201d")],
    "Daniel": [
        # The Hebrew's 6:29 is the King James's 6:28, as the section says.
        ("==Verse 29==\nDan 6:29", "==Verse 28==\nDan 6:29")],
}

# The general introductions came from an e-text whose Hebrew and Greek were
# set in fonts of their own, so on Wikisource they read as nonsense: "JwH" for
# הוא, letter for letter backwards, with the vowels in between. The key was
# read off words whose sense the passage gives (JYBIYN beside "prophets"), and
# the results stand where the printed page has Hebrew. The vowel points, which
# the others have, are left off here.
SLIPS["The Pentateuch"] = [
    ("HRFWtO,", "תורה,"), ("fromHRFWHO,", "from הורה,"),
    ("grafeiÚa,", "γραφεῖα,"), ("JwH", "הוא"), ("RˆANA", "נער"), ("JYHI", "היא"),
    ("HRFˆáNA", "נערה"), ("LJ˜HF,", "האל,"), ("HlEJ˜HF;", "האלה;"),
    ("H›L", "ל״ה"), ("written HO or WO without T,", "written ה or ו without ת,"),
    ("as WVOˆá", "as עשׂו"), ("wHVOˆá", "עשׂהו"), ("HJORi", "ראה"),
    ("form†w,", "form ון,"), ("into w.", "into ו."), ("BYBIJF", "אביב"),
    ("TXAtAMiJA", "אמתחת"), ("RTAbF", "בתר"), ("RTEbE", "בתר"), ("LZFWgO", "גוזל"),
    ("DBEZE", "זבד"), ("DBAZF", "זבד"), ("ŠM˜RiXE", "חרמש"), ("JNE‹E", "טנא"),
    ("„wQYiHA", "היקום"), ("HWESiMA", "מסוה"), ("RQEˆ˜a", "עקר a"), ("RJ˜Ši", "שאר"),
    ("RwKZF", "זכור"), ("RKFZF", "זכר"), ("BVEkE", "כשׂב"), ("VBEkE", "כבשׂ"),
    ("WYmFˆA‰LJE ‡SAJåNE,", "נאסף אל־עמיו,"),
    ("oÎ aÏrxiereuÃj", "ὁ ἀρχιερεὺς"),
    ("aÏnaginwskeÂtw touÃj noÂmouj paÚsi,", "ἀναγινωσκέτω τοὺς νόμους πᾶσι,"),
    ("fromMoses,", "from Moses,")]
SLIPS["The Prophecies of Isaiah"] = [
    ("common name of „YJIYBINi", "common name of נביאים"),
    ("„YNI ŠOJRIHF „YJIYBINi", "נביאים הראשנים"), ("„YNIOERXáJÁHF", "האחרנים"),
    ("JTfMiLEŠiJÁ", "אשלמתא"), ("JTFYiMFDiQA JTMLŠJ", "אשלמתא קדמיתא"),
    ("JNFYFNiTI JTMLŠJ", "אשלמתא תנינא"), ("„YN§JR „YJYBN", "נביאים ראשנים"),
    ("eÏpiÂpnoia profhtikhÃ,", "ἐπίπνοια προφητικὴ,"),
    ("(RPSMB, read RPSB,", "(במספר, read בספר,"),
    ("uÎpomnhmatoÂgrafoj", "ὑπομνηματόγραφος"),
    ("eÏpiÃ twÌn uÎpomnhmaÂtwn", "ἐπὶ τῶν ὑπομνημάτων"),
    ("JyFNARFKidF‰LJA JnFMÁMi", "ממנא על־דכרניא"), ("YRBD‰Lˆ", "על־דברי"),
    ("(HOEFHYi „JUNi )", "(נאם יהוה)"), ("RŠEJá †JAYA", "יען אשר"),
    ("SYˆKH", "הכעיס"), ("JY‹XH", "החטיא"), ("DYB †TN", "נתן ביד"),
    ("TirsaÑta", "Tirsâta"), ("AhiluÑd.The", "Ahilûd. The"),
    ("tir-saÑt,\u201c", "tir-sât, \u201c"), ("saÑtis equivalent", "sât is equivalent"),
    ("wakaÑjinuwÑs", "wakâjinuwîs")]
SLIPS["The Twelve Minor Prophets"] = [
    ("(twÌn dwÂdeka profhtwÌn,", "(τῶν δώδεκα προφητῶν,"),
    ("called RVFˆF „YN˜Ši by", "called שנים עשׂר by"),
    ("monoÂbibloj, toÃ dwdekaproÂfhton", "μονόβιβλος, τὸ δωδεκαπρόφητον"),
    ("RSAYR˜Ti = RVFˆF YR˜ti)", "תריסר = תרי עשׂר)"),
    ("(qêtanniÝm, minores)on", "(qêtannîm, minores) on")]
SLIPS["Joshua, Judges, Ruth"] = [("TWXOpA", "פחות")]

# Chapter headings that Wikisource's text lacks, put before the words that open
# the chapter. {book: [(chapter, further heading, words)]}. Each is there once.
MISSING_CHAPTERS = {
    "Leviticus": [
        (5, "==Verse 1==", "The following were the cases. The first (Lev 5:1)"),
        (7, "==Verse 1==", "The Law of the Trespass-Offering embraces first of all")],
    "2 Kings": [
        (5, "", "Chap. V. Curing of the Leprosy"),
        (6, "", "Chap. VI. 1\u201323. The Floating Iron."),
        (7, "==Verses 1-2==", "Ch. vii. 1, 2. Elisha announced to him")],
    "Nehemiah": [
        (3, "", "Verses 1-32. The enumeration of the builders")],
    "Job": [
        (30, "==Verses 1-4==", "The Second Part of the Monologue.--Chap. XXX.")],
    "Psalms": [
        (62, "", "PSALM LXII.")],
    "Proverbs": [
        (3, "", "===EXHORTATION TO LOVE AND FAITHFULNESS")],
    "Song of Solomon": [
        (1, "", "==Verse 2==\n\nFrom these words with which as a solo")],
    "Isaiah": [
        (40, "", "==Verse 1==\n\nIn this first address the prophet vindicates")],
}

# archive.org's readings of the printed volumes, for the check in `parse`:
# {work: [(item, file)]}. The set has the first volume of Isaiah in a later
# translation, by another hand, and lacks a few pages of four other volumes, so
# those five are read against a second scan too.
SET = "BiblicalCommentaryOldTestament.KeilAndDelitzsch.6"
PENTATEUCH = (SET, "01.BCOT.KD.PentateuchMoses.vol.1.Law.")
HISTORY_A = (SET, "02.BCOT.KD.HistoricalBooks.A.vol.2.EarlyProphets.")
HISTORY_B = (SET, "03.BCOT.KD.HistoricalBooks.B.vol.3.LaterProphets.")
POETRY = (SET, "04.BCOT.KD.PoeticalBooks.vol.4.Writings.")
PROPHETS_A = (SET, "05.BCOT.KD.PropheticalBooks.A.vol.5.GreaterProphets.")
PROPHETS_B = (SET, "06.CBOT.KD.PropheticalBooks.B.vol.6.LesserProphets.")
SCANS = {
    "The Pentateuch": [PENTATEUCH, ("thepentateuch01keiluoft",)],
    "Joshua, Judges, Ruth": [HISTORY_A, ("joshuajudgesruth1872keil",)],
    "The Books of Samuel": [HISTORY_A],
    "The Books of the Kings": [HISTORY_A],
    "The Books of the Chronicles": [HISTORY_B],
    "Ezra, Nehemiah, and Esther": [HISTORY_B],
    "The Book of Job": [HISTORY_B],
    "The Psalms": [POETRY],
    "The Proverbs of Solomon": [POETRY],
    "The Song of Songs and Ecclesiastes": [POETRY],
    "The Prophecies of Isaiah": [("biblicalcommenta0001fran_u2u8",), PROPHETS_A],
    "Jeremiah and Lamentations": [PROPHETS_A, ("propheciesofjere01keil",)],
    "The Prophecies of Ezekiel": [PROPHETS_A],
    "The Book of Daniel": [PROPHETS_B],
    "The Twelve Minor Prophets": [PROPHETS_B, ("thetwelveminorp01keiluoft",)],
}
FLOOR = 0.3


# "Pro 12:20 20 Deceit is in the heart": the machine put the reference before a
# verse that begins with its own number, or before the same reference in print.
DOUBLED = re.compile(r"^([1-3]?[A-Z][a-z]+ \d+):(\d+)(?:-\d+)?(?:\n\n| (?=\2 |\1:\2\b))")


def commentary(title, books, main, pages, verses):
    """One printed work's units: [(title, content)]."""
    abbreviations = {name: short for short, name in wiki.ABBREVIATIONS.items()}
    out = []
    for book, names in books:
        notes = []
        text = "\n\n".join(book_text(main, f"{HOME}/{name}", pages) for name in names)
        # One letter in a private font, in "H\u016dsban", would pass for a note's mark.
        text = lift_notes(MARK.sub("\u016d", text), notes)
        notes = [wiki.unmirror(wiki.tidy(clean(n, verses))) for n in notes]
        text = corrected(book or title, clean(text, verses))
        if title == "The Prophecies of Isaiah" and not book:
            text = numbered_notes(text, notes)
        found = sections(book, text)
        if book:
            chapters = {p[0] for _, p, _ in found if p}
            if missing := set(verses[abbreviations[book]]) - chapters:
                sys.exit(f"REFUSED: {book} has nothing on chapters {sorted(missing)}. "
                         "Look for a heading that was lost: MISSING_CHAPTERS.")
            found = reach(book, found, verses[abbreviations[book]])
        elif title == "The Twelve Minor Prophets":
            found = [(f"The Minor Prophets: {name}", *rest) for name, *rest in found]
        # The two pages of Chronicles open with the same introduction to both.
        given = {content for _, content in out}
        out += [(name, content) for name, content in
                ((name, with_notes(DOUBLED.sub("", content), notes)) for name, _, content in found)
                if len(content) < 1000 or content not in given]
    return out


def clean(text, verses):
    text = wiki.unwiki(text).replace("</ref>", "")
    # What is left of tags that somebody half took out: "on 2 Sam 6, <, non tam".
    text = re.sub(r"\s*\(<\)|[,;]\s*<(?=[,;.])", "", text)
    text = re.sub(r"(?:nowiki/|heb)>|[<>]", " ", text)
    # And of other software's: a Bible program's codes, a font's name, a scan's.
    text = re.sub(r"\\fp?(?: \+ \\ft)? ?|hsilgnE:egaugnaL[^\w\u0590-\u05ff]*|[_^](?=\s)", " ", text)
    text = re.sub(r"\bHebrew Bible (vv?)_(?=\d)", r"Hebrew Bible \1. ", text)
    return wiki.mend_references(text, verses)


NOTES = (
    "Transcribed on English Wikisource, which marks the text as not proofread. "
    "Checked here against archive.org's scans of the printed volumes. Bible "
    "references were put into figures by Wikisource's source, and some Hebrew and "
    "Greek may be wrong.")


def parse():
    main = wiki.cached(CACHE / "books.json", lambda: sys.exit("Run fetch first."))
    pages = {}
    for path in sorted((CACHE / "pages").glob("*.json")):
        pages |= json.loads(path.read_text(encoding="utf-8"))
    verses, scans, records = wiki.king_james_verses(), {}, []
    for title, author, translator, date, books in WORKS:
        records.append({
            "title": f"{SERIES}: {title}",
            "date": date,
            "tradition": "Lutheran",
            "kind": "Commentary",
            "author": author,
            "translator": translator,
            "url": "https://en.wikisource.org/wiki/" + HOME.replace(" ", "_"),
            "rights": "Public domain: printed 1864 to 1877. English Wikisource tags "
                      "it PD-old.",
            "collection": "English Wikisource",
            "notes": NOTES,
            "units": wiki.cut(commentary(title, books, main, pages, verses)),
        })
        scan = set()
        for name in SCANS[title]:
            if name not in scans:
                scans[name] = set(wiki.triples(wiki.scan_text(CACHE, *name)))
            scan |= scans[name]
        scores = wiki.corroborate(records[-1]["units"], scan, FLOOR, title)
        print(f"  {title}: {len(scores)} sections checked, middle score "
              f"{scores[len(scores) // 2][0]:.2f}, lowest {scores[0]}")
    print()
    wiki.report(records)
    wiki.compare_counts("keil_delitzsch", records)
    units_file.write(UNITS, records, ensure_ascii=False)
    print(f"\n-> {UNITS}")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("command", choices=["fetch", "parse"])
    {"fetch": fetch, "parse": parse}[parser.parse_args().command]()


if __name__ == "__main__":
    main()
