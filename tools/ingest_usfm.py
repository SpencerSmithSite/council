#!/usr/bin/env python3
"""Ingest a public-domain Bible from an ebible.org USFM release.

The app ships the KJV and nothing else; this adds the other translations a
reader of a given tradition expects — the Douay-Rheims for Catholics, Brenton's
Septuagint for the Orthodox Old Testament, the World English Bible as a modern
public-domain baseline. They are downloadable packs, not bundled, so the app
stays small for someone who only wants the KJV.

Source: ebible.org's per-book USFM zips (`https://ebible.org/Scriptures/<id>_usfm.zip`).
ebible aggregates freely-licensed texts; each of these three is public domain
(Challoner Douay-Rheims, Brenton 1851, WEB is dedicated to the public domain).
The zip's `copr.htm` records the licence and is checked.

The Berean Standard Bible comes from its own publisher instead
(bereanbible.com), whose zip has no licence file: the public-domain dedication
is on https://berean.bible/terms.htm, which `--fetch` checks and keeps. Its
USFM sets the publisher's section headings, parallel references and Hebrew
letters among the verses; those are the edition's apparatus, not Scripture, and
are dropped. A psalm's own title is Scripture and stays, in verse 1, where the
publisher puts it.

Young, Darby, Webster and the Geneva Bible (`plain` below) come from ebible.org
with small marks of the printed page left in the text, which are taken out the
same way: the Hebrew letters over the parts of Psalm 119, Darby's asterisks on
"word" there (they point to a footnote), and the brackets that stand for Young's
italics, since the words other translations supply aren't marked here either.
Young's longer brackets stay: they hold verses he thought doubtful. So do all of
Darby's, which are in his printed text. Darby's psalm titles stand before verse 1
in the file, and go into it, as they do in the others.

Units are **chapters**, matching the KJV already in the corpus: a verse is too
small to embed or cite, a chapter (~3,600 chars) sits where the rest of the
corpus sits and chunks the same way. Verse numbers are kept inline ("1. …\n2. …")
so a citation still resolves, exactly as the bundled KJV does.

USFM carries markup this strips to plain prose: Strong's-number word tags
(`\\w word|strong="H1234"\\w*`), footnotes and cross-references (`\\f … \\f*`,
`\\x … \\x*`), and the paragraph/poetry markers, while keeping the translation's
own words including italicised additions (`\\add … \\add*`) and words of Jesus.

    python3 tools/ingest_usfm.py eng-web --fetch
    python3 tools/ingest_usfm.py eng-web
"""

import argparse
import functools
import json
import re
import sys
import zipfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
CACHE = ROOT / ".cache" / "bibles"
DATA = ROOT / "tools" / "data"

USER_AGENT = (
    "council-research/0.1 (offline theology corpus; "
    "contact via github SpencerSmithSite/council)"
)

# The three translations this tool is expected to ingest, with the metadata the
# corpus needs. `author` doubles as the packaging key: build_packs assigns these
# to the downloadable f-bibles fragment by matching the author, which keeps the
# bundled KJV (author-less) in the core.
EDITIONS = {
    "eng-web": {
        "title": "The Holy Bible: World English Bible",
        "author": "World English Bible",
        "date": "2000",
        "rights": "Public domain (dedicated to the public domain by "
                  "eBible.org / Michael Paul Johnson)",
    },
    "eng-Brenton": {
        "title": "The Septuagint (Brenton's English Translation)",
        "author": "Lancelot C. L. Brenton",
        "date": "1851",
        "rights": "Public domain (Brenton, 1851; PD-old)",
    },
    "eng-asv": {
        "title": "The Holy Bible: American Standard Version",
        "author": "American Standard Version",
        "date": "1901",
        "rights": "Public domain (ASV, 1901; PD-old)",
    },
    "bsb": {
        "title": "The Holy Bible: Berean Standard Bible",
        "author": "Berean Standard Bible",
        "date": "2023",
        "rights": "Public domain (dedicated to the public domain on "
                  "30 April 2023, https://berean.bible/terms.htm)",
        "zip": "https://bereanbible.com/bsb_usfm.zip",
        "terms": "https://berean.bible/terms.htm",
        "url": "https://berean.bible/",
        "collection": "bereanbible.com (bsb)",
        "headings": True,
    },
    "engylt": {
        "title": "The Holy Bible: Young's Literal Translation",
        "author": "Robert Young",
        "date": "1898",
        "rights": "Public domain (Robert Young, 1862, revised 1887 and 1898; PD-old)",
        "plain": True,
    },
    "engDBY": {
        "title": "The Holy Bible: Darby Translation",
        "author": "John Nelson Darby",
        "date": "1890",
        "rights": "Public domain (J. N. Darby, 1890; PD-old)",
        "plain": True,
    },
    "engwebster": {
        "title": "The Holy Bible: Webster's Revision",
        "author": "Noah Webster",
        "date": "1833",
        "rights": "Public domain (Noah Webster, 1833; PD-old)",
        "plain": True,
    },
    "enggnv": {
        "title": "The Holy Bible: Geneva Bible (1599)",
        "author": "Geneva Bible",
        "date": "1599",
        "rights": "Public domain (1599; PD-old)",
        "plain": True,
    },
    # Douay-Rheims: the ebible id is resolved at fetch time from a small set of
    # known aliases, because ebible has renamed it across releases.
    "eng-dra": {
        "title": "The Holy Bible: Douay-Rheims (Challoner Revision)",
        "author": "Richard Challoner",
        "date": "1752",
        "rights": "Public domain (Challoner revision; PD-old)",
    },
}

# USFM 3-letter book codes → display names, canonical order. Deuterocanon is
# included so the Douay-Rheims and Brenton keep the books their traditions read.
BOOKS = {
    "GEN": "Genesis", "EXO": "Exodus", "LEV": "Leviticus", "NUM": "Numbers",
    "DEU": "Deuteronomy", "JOS": "Joshua", "JDG": "Judges", "RUT": "Ruth",
    "1SA": "1 Samuel", "2SA": "2 Samuel", "1KI": "1 Kings", "2KI": "2 Kings",
    "1CH": "1 Chronicles", "2CH": "2 Chronicles", "EZR": "Ezra",
    "NEH": "Nehemiah", "EST": "Esther", "JOB": "Job", "PSA": "Psalms",
    "PRO": "Proverbs", "ECC": "Ecclesiastes", "SNG": "Song of Solomon",
    "ISA": "Isaiah", "JER": "Jeremiah", "LAM": "Lamentations",
    "EZK": "Ezekiel", "DAN": "Daniel", "HOS": "Hosea", "JOL": "Joel",
    "AMO": "Amos", "OBA": "Obadiah", "JON": "Jonah", "MIC": "Micah",
    "NAM": "Nahum", "HAB": "Habakkuk", "ZEP": "Zephaniah", "HAG": "Haggai",
    "ZEC": "Zechariah", "MAL": "Malachi",
    "MAT": "Matthew", "MRK": "Mark", "LUK": "Luke", "JHN": "John",
    "ACT": "Acts", "ROM": "Romans", "1CO": "1 Corinthians",
    "2CO": "2 Corinthians", "GAL": "Galatians", "EPH": "Ephesians",
    "PHP": "Philippians", "COL": "Colossians", "1TH": "1 Thessalonians",
    "2TH": "2 Thessalonians", "1TI": "1 Timothy", "2TI": "2 Timothy",
    "TIT": "Titus", "PHM": "Philemon", "HEB": "Hebrews", "JAS": "James",
    "1PE": "1 Peter", "2PE": "2 Peter", "1JN": "1 John", "2JN": "2 John",
    "3JN": "3 John", "JUD": "Jude", "REV": "Revelation",
    # Deuterocanon / apocrypha, as the DR and LXX carry them.
    "TOB": "Tobit", "JDT": "Judith", "WIS": "Wisdom", "SIR": "Sirach",
    "BAR": "Baruch", "1MA": "1 Maccabees", "2MA": "2 Maccabees",
    "1ES": "1 Esdras", "2ES": "2 Esdras", "MAN": "Prayer of Manasseh",
    "3MA": "3 Maccabees", "4MA": "4 Maccabees", "PS2": "Psalm 151",
    "ODA": "Odes", "PSS": "Psalms of Solomon", "DAG": "Daniel (Greek)",
    "S3Y": "Song of the Three Young Men", "SUS": "Susanna", "BEL": "Bel and the Dragon",
    "LJE": "Letter of Jeremiah", "ESG": "Esther (Greek)",
}

# Footnotes, cross-references and study apparatus: dropped whole, opening marker
# to closing.
FOOTNOTE_RE = re.compile(r"\\(f|x|fe)\b.*?\\\1\*", re.S)
# A tagged word: "\w heaven|strong="H8064"\w*" -> "heaven". Keep the surface
# word, drop the attribute payload after the pipe.
WORD_RE = re.compile(r"\\\+?w\s+([^|\\]*?)(?:\|[^\\]*?)?\\\+?w\*")
# Any remaining character-style marker pair that should keep its text:
# \add \wj \nd \qs \bk \it \em \tl \+add etc. Strip the markers, keep content.
CHAR_PAIR_RE = re.compile(r"\\\+?(add|wj|nd|qs|bk|it|em|tl|sc|pn|wh|k|w)\*?")
# Anything else beginning with a backslash marker on its own (paragraph/poetry
# markers \p \q \m \b \li …, and leftover standalone markers).
MARKER_RE = re.compile(r"\\[a-z0-9]+\*?")
# A publisher's headings, one to a line: section titles, the books of the Psalms
# and the "\d Psalms 42-72" under each, parallel passages, acrostic letters.
# (Not `\qr`, a right-hand line of poetry: "declares the LORD".)
HEADING_RE = re.compile(r"(?m)^\\(?:(?:s\d?|ms\d?|mr|r|qa|sp)(?:\s[^\n]*)?|d Psalms \d+\W\d+\s*)$")
# "one \add in purpose \add*, and" sets a space before the comma, and "“ \add It
# is\add*" one after the quotation mark.
LOOSE_SPACE_RE = re.compile(r"(?<=\w) (?=[,;:?!]|\.(?! ?\.))|(?<=[,.?!]) (?=\u201d )|(?<=[\u201c\u2018(]) ")
# The publisher's own files leave the space out twice: "his sons:This is how"
# (Numbers 6:23) and "the LORD,which I sent" (Jeremiah 29:19).
MISSING_SPACE_RE = re.compile(r"(?<=[A-Za-z][,;:])(?=[A-Za-z])")
# "into the web.\f ... \f*Then" sets none after the full stop.
TIGHT_NOTE_RE = re.compile(r"(?<=[.?!])(\\f .*?\\f\*)(?=(?:\\add )?[A-Z\u201c])", re.S)

# Psalm 119's Hebrew letters: "1. [Aleph.] O the happiness", "1. ALEPH. Blessed".
LETTER_RE = re.compile(r"(?m)^(\d+\. )\[?[A-Z][A-Za-z]{1,6}\.\]? (?=\S)")
# Words Young's italics mark as supplied: "darkness [is] on the face". What he
# doubted runs longer: "[he who is confessing the Son hath the Father also.]".
SUPPLIED_RE = re.compile(r"\[((?:[^\s\].;]+ ?){1,5}|[^\s\]]+(?: [^\s\]]+)?)\]")
# "I will confess thee , O Jehovah", where bold or italic type ended.
LOOSE_STOP_RE = re.compile(r"(?<=[\w)\]]) (?=[,;:?!)]|\.(?!\.))|(?<=\() ")
# "pass from me \u2014 ;but, not my will" and "into My rest \u2014 ;' and".
LOOSE_DASH_RE = re.compile(r"\u2014 ;('?) ?(?=(\S?))")
PSALM_TITLE_RE = re.compile(r"(?m)^\\d ([^\n]*)\n((?:\\[pq]\d?\s*\n)*)(\\v 1\s)")

# Slips in ebible.org's files: chapter and verse, the file's words, the right
# ones. Each was read in a scan of the printed book (see *Scripture* in
# SOURCES.md), except the Geneva's, which is only a missing space. Odd spellings
# that the print has too are left alone (Young's "Zebab", Judges 8:12).
MISPRINTS = {
    "engylt": [
        ("1 Samuel 26:7", "and abner", "and Abner"),
        ("2 Samuel 14:1", "Zeruial", "Zeruiah"),
        ("1 Chronicles 7:8", "Eliezar", "Eliezer"),
        ("2 Chronicles 7:8", "solomon", "Solomon"),
        ("Nehemiah 10:4", "Huttush", "Hattush"),
        ("Zechariah 2:10", "Singe", "Sing"),
        ("Acts 2:14", "harken", "hearken"),
        ("Romans 3:3", "faithfulness of god", "faithfulness of God"),
        ("Romans 8:39", "love of god", "love of God"),
        ("2 Corinthians 12:6", "forebear", "forbear"),
        ("1 Peter 4:19", "will of god", "will of God"),
    ],
    "engDBY": [
        ("Genesis 14:1", "El-lasar", "Ellasar"),
        ("Numbers 16:27", "Koran", "Korah"),
        ("Matthew 2:23", "Nazaraene", "Nazaraean"),
        ("Revelation 7:8", "Zabulun", "Zabulon"),
    ],
    "engwebster": [("Luke 5:4", "Lanch out", "lanch out")],
    "enggnv": [("Psalms 75:1", "toAsaph", "to Asaph")],
}
# The Geneva's are many: its file drops an n or m wherever its copy had marked
# one with a stroke over the vowel ("whe" for "when"), so they have a file.
GENEVA_CORRECTIONS = DATA / "enggnv_corrections.json"

# Notes that the Geneva prints under fourteen letters, saying where each was
# written and who carried it. They aren't Scripture, and ebible.org's file runs
# them into the last verse: "Amen. ‘Written from Rome vnto the Ephesians’".
SUBSCRIPTION_RE = re.compile(r" ‘[^‘’]*\b[Ww]ritten\b[^‘’]*’\Z")
SUBSCRIBED = {
    "Romans 16", "1 Corinthians 16", "2 Corinthians 13", "Galatians 6",
    "Ephesians 6", "Philippians 4", "Colossians 4", "1 Thessalonians 5",
    "2 Thessalonians 3", "1 Timothy 6", "2 Timothy 4", "Titus 3",
    "Philemon 1", "Hebrews 13",
}


@functools.lru_cache(maxsize=None)
def misprints(ebible_id):
    found = list(MISPRINTS.get(ebible_id, ()))
    if ebible_id == "enggnv":
        found += json.loads(GENEVA_CORRECTIONS.read_text(encoding="utf-8"))["corrections"]
    return found


def fetch(ebible_id):
    import subprocess
    CACHE.mkdir(parents=True, exist_ok=True)
    meta = EDITIONS[ebible_id]
    if "terms" in meta:
        terms = subprocess.run(["curl", "-fsSL", "--max-time", "60", "-A", USER_AGENT,
                                meta["terms"]], capture_output=True).stdout
        if b"dedicated to the public domain" not in terms:
            sys.exit(f"REFUSED: {meta['terms']} no longer says the text is public domain.")
        (CACHE / f"{ebible_id}_terms.htm").write_bytes(terms)
    # ebible has shipped the Douay-Rheims under a few ids; try them in turn.
    aliases = {
        "eng-dra": ["eng-dra", "engDRA", "eng-drav", "eng-Douay"],
    }.get(ebible_id, [ebible_id])
    for alias in aliases:
        path = CACHE / f"{ebible_id}_usfm.zip"
        if path.exists():
            print(f"  cached {path.name}")
            return
        url = meta.get("zip") or f"https://ebible.org/Scriptures/{alias}_usfm.zip"
        print(f"  trying {url}")
        r = subprocess.run(["curl", "-fsSL", "--max-time", "120", "-A",
                            USER_AGENT, url, "-o", str(path)],
                           capture_output=True)
        if r.returncode == 0 and path.stat().st_size > 10000:
            print(f"  fetched {path.name} ({path.stat().st_size} bytes)")
            return
        path.unlink(missing_ok=True)
    sys.exit(f"FAILED to fetch {ebible_id}: none of {aliases} resolved.")


def book_code(filename):
    """The 3-letter book code embedded in an ebible USFM filename.

    Names look like "02-GENeng-web.usfm" or "40-MATeng-Brenton.usfm": a two- or
    three-digit order, a hyphen, the code, then the edition id. The Berean
    Bible's are the code alone, "GEN.usfm".
    """
    m = re.match(r"(?:\d+-)?([A-Z0-9]{3})", filename)
    return m.group(1) if m else None


def clean(text):
    """A USFM verse body -> plain prose."""
    text = FOOTNOTE_RE.sub("", text)
    # Repeat the word substitution: nested/adjacent tags can leave a residue the
    # first pass steps over.
    for _ in range(3):
        text = WORD_RE.sub(r"\1", text)
    text = CHAR_PAIR_RE.sub("", text)
    text = MARKER_RE.sub(" ", text)
    text = text.replace("|", " ")
    # USFM uses ~ for a non-breaking space and // for a discretionary line break.
    text = text.replace("~", " ").replace("//", " ")
    return re.sub(r"\s+", " ", text).strip()


def without_headings(usfm):
    return TIGHT_NOTE_RE.sub(r"\1 ", HEADING_RE.sub("", usfm))


def plain(ebible_id, title, text):
    """A chapter without the marks of the printed page described at the top."""
    if ebible_id == "engylt":
        text = SUPPLIED_RE.sub(r"\1", text)
        text = LOOSE_DASH_RE.sub(lambda m: "\u2014;" + m[1] + (" " if m[2] else ""), text)
    if title == "Psalms 119":
        text = LETTER_RE.sub(r"\1", text).replace("*", "")
    text = LOOSE_STOP_RE.sub("", text)
    if ebible_id == "enggnv":
        text, cut = SUBSCRIPTION_RE.subn("", text)
        if cut != (title in SUBSCRIBED) or "‘" in text:
            sys.exit(f"REFUSED: {title} of the Geneva has changed at its end; "
                     f"check SUBSCRIBED.")
    for place, wrong, right in misprints(ebible_id):
        chapter, verse = place.split(":")
        if chapter == title:
            line = re.search(rf"(?m)^{verse}\. .*$", text)
            if line is None or line[0].count(wrong) != 1:
                sys.exit(f"REFUSED: {ebible_id} {place} no longer reads {wrong!r}; "
                         f"check its corrections.")
            text = text[:line.start()] + line[0].replace(wrong, right) + text[line.end():]
    return text


def parse_book(usfm):
    """Yield (chapter_number, chapter_text) for one book's USFM."""
    # Split on chapter markers, keeping the number.
    parts = re.split(r"\\c\s+(\d+)\b", usfm)
    # parts[0] is the header before chapter 1; then alternating number, body.
    for i in range(1, len(parts), 2):
        number = int(parts[i])
        body = parts[i + 1] if i + 1 < len(parts) else ""
        verses = re.split(r"\\v\s+(\d+[a-z]?)\b", body)
        lines = []
        for j in range(1, len(verses), 2):
            verse_no = verses[j]
            verse_text = clean(verses[j + 1] if j + 1 < len(verses) else "")
            if verse_text:
                lines.append(f"{verse_no}. {verse_text}")
        if lines:
            yield number, "\n".join(lines)


def check_licence(zf):
    for name in zf.namelist():
        if name.lower().endswith(("copr.htm", "copyright.htm", "license.htm")):
            body = zf.read(name).decode("utf-8", "replace").lower()
            if "public domain" in body or "creative commons" in body:
                return True
            print(f"  WARNING: {name} does not state public domain / CC; "
                  f"check the licence before shipping.", file=sys.stderr)
            return False
    print("  WARNING: no copyright file found in the zip.", file=sys.stderr)
    return False


def build(ebible_id):
    meta = EDITIONS[ebible_id]
    zip_path = CACHE / f"{ebible_id}_usfm.zip"
    if not zip_path.exists():
        sys.exit(f"No zip at {zip_path}; run with --fetch first.")

    units = []
    sequence = 0
    with zipfile.ZipFile(zip_path) as zf:
        pd = (CACHE / f"{ebible_id}_terms.htm").exists() if "terms" in meta \
            else check_licence(zf)
        order = list(BOOKS)

        def place(name):
            code = book_code(Path(name).name)
            numbered = Path(name).name[:1].isdigit() and "-" in Path(name).name[:4]
            return (0, name) if numbered or code not in BOOKS else (order.index(code), name)

        for name in sorted(zf.namelist(), key=place):
            if not name.endswith(".usfm"):
                continue
            code = book_code(Path(name).name)
            if code not in BOOKS:
                continue  # front matter, glossary, unknown book code
            usfm = zf.read(name).decode("utf-8", "replace")
            if meta.get("headings"):
                usfm = without_headings(usfm)
            if meta.get("plain"):
                usfm = PSALM_TITLE_RE.sub(r"\2\3\1 ", usfm)
            for number, text in parse_book(usfm):
                if meta.get("headings"):
                    text = MISSING_SPACE_RE.sub(" ", LOOSE_SPACE_RE.sub("", text))
                if meta.get("plain"):
                    text = plain(ebible_id, f"{BOOKS[code]} {number}", text)
                if len(text) < 40:
                    continue
                sequence += 1
                units.append({
                    "number": sequence,
                    "title": f"{BOOKS[code]} {number}",
                    "content": text,
                })

    if not units:
        sys.exit("REFUSED: parsed zero chapters; the USFM shape is unexpected.")

    chars = sum(len(u["content"]) for u in units)
    print(f"  {len(units)} chapters, {chars / 1e6:.2f} M chars, "
          f"licence-ok={pd}")

    document = {
        "title": meta["title"],
        "date": meta["date"],
        "tradition": "Scripture",
        "kind": "Scripture",
        "url": meta.get("url", f"https://ebible.org/{ebible_id}/"),
        "rights": meta["rights"],
        "collection": meta.get("collection", f"ebible.org ({ebible_id})"),
        "author": meta["author"],
        "editor": "",
        "units": units,
    }

    out = DATA / f"{ebible_id.replace('-', '_')}_units.json"
    DATA.mkdir(parents=True, exist_ok=True)
    import json
    with open(out, "w") as handle:
        json.dump([document], handle, indent=2)
        handle.write("\n")
    print(f"  wrote {out}")
    return units


def main():
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("edition", choices=sorted(EDITIONS))
    ap.add_argument("--fetch", action="store_true")
    ap.add_argument("--verify", action="store_true",
                    help="print a few well-known verses to eyeball the parse")
    args = ap.parse_args()

    if args.fetch:
        fetch(args.edition)
    units = build(args.edition)

    if args.verify:
        wanted = ["Genesis 1", "John 3", "Psalms 23", "Psalm 23"]
        by_title = {u["title"]: u["content"] for u in units}
        for title in wanted:
            if title in by_title:
                first = by_title[title].split("\n")[0]
                print(f"\n  {title} v1: {first[:160]}")


if __name__ == "__main__":
    main()
