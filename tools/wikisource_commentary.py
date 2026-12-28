#!/usr/bin/env python3
"""What the two commentaries from Wikisource share: fetching, wiki markup, and
cutting into units.

`ingest_clarke.py` and `ingest_keil_delitzsch.py` are the ingesters.
`ingest_wikisource.py` reads other works through the API's rendered HTML,
where these two would lose their structure: both are laid out in wiki headings
("=Chapter 2=", "==Verse 4=="), which say exactly which passage each part
treats. So these read the wikitext.

**Where the texts were typed.** Neither page names the e-text it was copied
from (`{{no source}}`). The words are checked against scans of the printed
volumes instead (`corroborate`), section by section, and a section the scans
don't bear out is refused.

**The references were rewritten by a machine** before the text reached
Wikisource: "Gen. iii. 15" became "Gen 3:15", linked to the King James. Where
the number was beyond the King James's last verse, usually because the book
counts as the Hebrew does, the machine took the chapter alone and left the
verse stranded: "Zech. ii. 14" became "Zec 2:1-13 :14". `mend_references` puts
those back, and `written` gives the books names that the apps can link, for
"Phi", "Sol" and "1Co" are the machine's and not the book's. Nothing else in the
references is altered.
"""

import html
import json
import re
import sys
import time
import urllib.error
import urllib.parse
import urllib.request
from collections import Counter
from pathlib import Path

import units_file

ROOT = Path(__file__).resolve().parent.parent
REFERENCES = ROOT / "shared" / "golden" / "references" / "references.json"
COUNTS = ROOT / "tools" / "data" / "wikisource_commentary_counts.json"

API = "https://en.wikisource.org/w/api.php"
TRIES = 12

# A display unit larger than this is not a citable passage. Same figure as
# `ingest_gutenberg.py`.
MAX_UNIT_CHARS = 9000

BOOKS = [(b["name"], b["chapters"]) for b in
         json.loads(REFERENCES.read_text(encoding="utf-8"))["books"]]
CHAPTERS = dict(BOOKS)


# --- fetching -----------------------------------------------------------------

def api(**params):
    """One API answer. Wikimedia answers a busy address with 429 and a page of
    HTML, so a refusal is waited out, and is never read as an empty page."""
    params |= {"format": "json", "formatversion": "2"}
    data = urllib.parse.urlencode(params).encode()
    for attempt in range(TRIES):
        request = urllib.request.Request(
            API, data=data, headers={"User-Agent": units_file.USER_AGENT})
        try:
            with urllib.request.urlopen(request, timeout=90) as response:
                answer = json.load(response)
            if "error" not in answer:
                return answer
            problem = answer["error"]
        except urllib.error.HTTPError as error:
            problem = error
            time.sleep(int(error.headers.get("Retry-After") or 1))
        except (urllib.error.URLError, TimeoutError, ValueError) as error:
            problem = error
        time.sleep(1 + attempt)
    sys.exit(f"FAILED: Wikisource would not answer: {problem}")


def wikitext(titles):
    """{title: text} for the pages that exist, fifty to a request."""
    found = {}
    for start in range(0, len(titles), 50):
        answer = api(action="query", prop="revisions", rvprop="content",
                     rvslots="main", titles="|".join(titles[start:start + 50]))
        for page in answer["query"]["pages"]:
            if "revisions" in page:
                found[page["title"]] = page["revisions"][0]["slots"]["main"]["content"]
    return found


def cached(path, build):
    """The JSON at `path`, made by `build` the first time."""
    if not units_file.is_whole(path):
        path.parent.mkdir(parents=True, exist_ok=True)
        part = path.with_name(path.name + ".part")
        part.write_text(json.dumps(build(), ensure_ascii=False), encoding="utf-8")
        part.replace(path)
    return json.loads(path.read_text(encoding="utf-8"))


def fetch_scan(cache, item, name=None):
    """archive.org's reading of a scanned volume, through /stream/, because its
    download servers can't always be reached."""
    path = scan_path(cache, item, name)
    if path.exists():
        print(f"  cached   {path.name}")
        return
    path.parent.mkdir(parents=True, exist_ok=True)
    print(f"  fetching {path.name}")
    url = f"https://archive.org/stream/{item}/{urllib.parse.quote(name or item)}_djvu.txt"
    result = units_file.download(
        ["curl", "-fsSL", "--compressed", "--max-time", "300",
         "-A", units_file.USER_AGENT, url], path)
    if result.returncode:
        sys.exit(f"FAILED: curl exit {result.returncode} for {url}")


def scan_path(cache, item, name=None):
    return cache / "scans" / f"{name or item}.html"


def scan_text(cache, item, name=None):
    page = scan_path(cache, item, name).read_text(encoding="utf-8", errors="replace")
    match = re.search(r"<pre[^>]*>(.*?)</pre>", page, re.S)
    if not match:
        sys.exit(f"REFUSED: no text in archive.org's page for {name or item}")
    return html.unescape(match[1])


# --- wiki markup --------------------------------------------------------------

LINK = re.compile(r"\[\[(?:[^\[\]|]*\|)?([^\[\]|]*)\]\]")
TEMPLATE = re.compile(r"\{\{([^{}]*)\}\}")
# Templates that set type and stand for the words in them. The words are the
# last argument, but for those that name something after them.
KEEP_LAST = {"lang", "c", "sc", "larger", "hebrew", "greek", "center", "sp", "arabic",
             "asc", "x-larger", "smaller", "xl", "l", "grc", "xxl", "lang-he", "bl",
             "x-smaller block", "blackletter", "x-smaller", "text-indent", "uc block",
             "left", "smallrefs", "sm"}
KEEP_FIRST = {"right", "sic", "dropinitial", "di", "sup"}
DROP = {"header", "dhr", "toc begin", "toc end", "toc row 1-dot-1", "rule",
        "custom rule", "nop", "c/s", "c/e", "rh", "reflist", "no source", "pd-old",
        "hebrew missing", "smallrefs"}
SPELLED = {"'": "'", "!": "|", "...": "...", "peh": "\u05e4", "(": "{", ")": "}"}


def expand_template(match):
    name, *arguments = match[1].split("|")
    key = name.strip().lower()
    plain = [a for a in arguments if not re.match(r"\s*[a-z]+\s*=", a)]
    if key in DROP:
        return ""
    if key in SPELLED:
        return SPELLED[key]
    if key in KEEP_FIRST:
        return plain[0] if plain else ""
    if key in KEEP_LAST:
        return plain[-1] if plain else ""
    if key == "hws":            # a word cut over two pages: whole on the first,
        return plain[1]
    if key == "hwe":            # and not again on the second.
        return ""
    sys.exit(f"REFUSED: what does the template {match[0][:80]!r} stand for?")


HEBREW = "\u0590-\u05ff\ufb1d-\ufb4f"
HEBREW_RUN = re.compile(
    rf"[{HEBREW}](?:[^A-Za-z0-9\u00c0-\u024f\u0370-\u03ff\u1f00-\u1fff\n]*[{HEBREW}])?")
# Words that a mirrored word can happen to spell: "root חל to hollow".
OWN_WORDS = {"to", "in", "on", "no", "not", "was", "saw", "is", "it", "as", "so", "are",
             "and", "at", "am", "or", "do", "he", "me", "we"}


def unmirror(text):
    """The text without the mirrored copies that a right-to-left slip left in it.

    In some four hundred places the letters before a Hebrew word were typed
    again after it, backwards: "or to regard \u05ea\u05e7\u05e8\u05d0\u05e0\u05d5 drager ot , the reading". What
    follows the Hebrew is dropped only where it is, letter for letter, what
    precedes it read backwards.
    """
    out, last = [], 0
    for run in HEBREW_RUN.finditer(text):
        if run.start() < last:
            continue
        count = 0
        for before, after in zip(reversed(text[max(0, run.start() - 90):run.start()]),
                                 text[run.end():run.end() + 90]):
            if before != after:
                break
            count += 1
        copy, rest = text[run.end():run.end() + count], text[run.end() + count:][:1]
        if sum(c.isalpha() for c in copy) < 2 or copy.strip(" .,;:()") in OWN_WORDS or \
                (copy[-1].isalpha() and rest.isalpha()):
            continue
        out.append(text[last:run.end()] + (" " if rest.isalnum() or rest in "(\u201c" and rest else ""))
        last = run.end() + count
    return "".join(out) + text[last:]


TABLE = re.compile(r"\{\|.*?\n\|\}", re.S)


def table_rows(match):
    """A table as lines of cells, one paragraph to a row."""
    rows = []
    for row in re.split(r"\n\|-[^\n]*", match[0][2:-2]):
        row = re.sub(r"\[\[[^\[\]|]*\|([^\[\]|]*)\]\]", r"\1", row)
        cells = re.split(r"\n[|!]|\|\||!!", "\n" + row.strip())[1:]
        cells = [" ".join(re.sub(r"^[^|]*=\s*\"[^|]*\|", "", c).split()) for c in cells]
        if any(cells):
            rows.append(" | ".join(c for c in cells if c))
    return "\n\n" + "\n\n".join(rows) + "\n\n"


def unwiki(text):
    """Wikitext as plain text. Headings keep their equals signs, and a <br>, the
    only sign of a paragraph in either work, becomes a blank line."""
    text = re.sub(r"<noinclude>.*?</noinclude>|<!--.*?-->", "", text, flags=re.S)
    text = re.sub(r"</?section[^>]*>|<now[io]ki\s*/>?|</?(?:nowiki|nowoki|poem|su[pb])>", "", text)
    text = TABLE.sub(table_rows, text)
    text = re.sub(r"\[\[(?:Category|File):[^\]]*\]\]", "", text)
    # A linked reference stands glued to the words or the link after it ("1Ch
    # 1:1-4]]The patriarchs"), and a space was put before a colon after one.
    text = re.sub(r"\]\](?=(?:'')*(?:\[\[|[A-Z\u201c]))", "]] ", text)
    text = re.sub(r"(\]\](?:</ref>)?) :(?!\d)", r"\1:", text)
    while True:
        simpler = TEMPLATE.sub(expand_template, LINK.sub(r"\1", text))
        if simpler == text:
            break
        text = simpler
    text = re.sub(r"'{2,}", "", text)
    text = re.sub(r"\b(Hebrew|English)_Bible_\s*", r"\1 Bible ", text)
    text = re.sub(r"\s*<br\s*/?>\s*", "\n\n", text)
    return html.unescape(text).replace("\u00a0", " ")


def mend_references(text, verse_counts):
    """ "Zec 2:1-13 :14" as the book has it, "Zec 2:14": see the top of this file.

    Only where the span is the whole chapter, which is what the machine wrote
    when it was given a chapter and no verse it knew."""
    def mend(match):
        book, chapter, last = match["book"], int(match["chapter"]), int(match["last"])
        number = verse_counts.get(book[:3].lower(), {}).get(chapter)
        return f"{book} {chapter}:{match['verse']}" if number == last else match[0]
    return re.sub(r"\b(?P<book>[1-3]?[A-Z][a-z]+) (?P<chapter>\d+):1-(?P<last>\d+) ?"
                  r":(?P<verse>\d+)", mend, text)


ABBREVIATIONS = dict(zip(
    """gen exo lev num deu jos jdg rut 1sa 2sa 1ki 2ki 1ch 2ch ezr neh est job psa
    pro ecc sol isa jer lam eze dan hos joe amo oba jon mic nah hab zep hag zec mal
    mat mar luk joh act rom 1co 2co gal eph phi col 1th 2th 1ti 2ti tit plm heb jam
    1pe 2pe 1jo 2jo 3jo jud rev""".split(), (name for name, _ in BOOKS)))


# The same names as a reader would write them, and as both apps know them: the
# machine's "1Co", "Sol" and "Phi" are nothing they can link.
WRITTEN = {
    "Exo": "Exod", "Deu": "Deut", "Jos": "Josh", "Jdg": "Judg", "Rut": "Ruth",
    "1Sa": "1 Sam", "2Sa": "2 Sam", "1Sam": "1 Sam", "2Sam": "2 Sam",
    "1Ki": "1 Kings", "2Ki": "2 Kings", "1Kgs": "1 Kings", "2Kgs": "2 Kings",
    "1Ch": "1 Chron", "2Ch": "2 Chron", "1Chr": "1 Chron", "2Chr": "2 Chron",
    "Ezr": "Ezra", "Est": "Esther", "Psa": "Psalm", "Pro": "Prov", "Ecc": "Eccl",
    "Sol": "Song", "Eze": "Ezek", "Joe": "Joel", "Amo": "Amos", "Oba": "Obad",
    "Jon": "Jonah", "Zep": "Zeph", "Zec": "Zech", "Zac": "Zech", "Mat": "Matt",
    "Mar": "Mark", "Luk": "Luke", "Joh": "John", "Act": "Acts",
    "1Co": "1 Cor", "2Co": "2 Cor", "1Cor": "1 Cor", "2Cor": "2 Cor", "Phi": "Phil",
    "1Th": "1 Thess", "2Th": "2 Thess", "1Thes": "1 Thess", "2Thes": "2 Thess",
    "1Ti": "1 Tim", "2Ti": "2 Tim", "1Tim": "1 Tim", "2Tim": "2 Tim", "Tit": "Titus",
    "Plm": "Philemon", "Phm": "Philemon", "Jam": "James", "1Pe": "1 Pet", "2Pe": "2 Pet",
    "1Pet": "1 Pet", "2Pet": "2 Pet", "1Jo": "1 John", "2Jo": "2 John", "3Jo": "3 John",
    "1Jn": "1 John", "2Jn": "2 John", "3Jn": "3 John", "Jud": "Jude", "Jde": "Jude",
}
MACHINE_NAME = re.compile(rf"\b({'|'.join(sorted(WRITTEN, key=len, reverse=True))}) (?=\d+:\d)")


def written(text):
    return MACHINE_NAME.sub(lambda m: WRITTEN[m[1]] + " ", text)


def king_james_verses():
    """{abbreviation: {chapter: verses}} from the bundled King James."""
    import gzip
    import sqlite3
    import tempfile
    import build_scripture_index as index
    with tempfile.TemporaryDirectory() as scratch:
        core = Path(scratch) / "core.db"
        core.write_bytes(gzip.decompress(index.CORE_GZ.read_bytes()))
        conn = sqlite3.connect(core)
        counts = index.verse_counts(conn)
        conn.close()
    numbers = {name: i for i, (name, _) in enumerate(BOOKS, 1)}
    return {short: {c: counts[(numbers[name], c)] for c in range(1, CHAPTERS[name] + 1)}
            for short, name in ABBREVIATIONS.items()}


# --- units --------------------------------------------------------------------

SENTENCE_END = re.compile(r"(?<=[.?!;:])[\"'\u201d\u2019)\]]*\s+(?=\S)")


def pieces(paragraph, most):
    """A paragraph as it is, or, where it is longer than a unit may be, cut
    where a sentence ends into pieces of even length."""
    if len(paragraph) <= most:
        return [paragraph]
    count = -(-len(paragraph) // int(most * 0.75))
    size, cuts, start = len(paragraph) / count, [], 0
    ends = [m.end() for m in SENTENCE_END.finditer(paragraph)]
    full_stops = [e for e in ends if re.search(r"[a-z\u0370-\u05ff)\u201d][.?!][\"'\u201d\u2019)\]]*\s+$",
                                               paragraph[max(0, e - 12):e])
                  and paragraph[e:e + 1].isupper()]
    for part in range(1, count):
        near = [e for e in full_stops if abs(e - part * size) < size / 4] or ends
        cut = min((e for e in near if e > start), key=lambda e: abs(e - part * size))
        cuts.append(paragraph[start:cut].strip())
        start = cut
    cuts.append(paragraph[start:].strip())
    if any(len(c) > most for c in cuts):
        sys.exit(f"REFUSED: cannot cut a paragraph of {len(paragraph)} characters: "
                 f"{paragraph[:60]!r}")
    return cuts


def parts(content, most=MAX_UNIT_CHARS):
    """`content` in parts of even size, each no longer than `most`."""
    if len(content) <= most:
        return [content]
    count = -(-len(content) // int(most * 0.75))
    target, out, chunk, size = len(content) / count, [], [], 0
    for paragraph in content.split("\n\n"):
        for piece in pieces(paragraph, most):
            if chunk and size + len(piece) > most:
                out.append("\n\n".join(chunk))
                chunk, size = [], 0
            chunk.append(piece)
            size += len(piece) + 2
            if size >= target:
                out.append("\n\n".join(chunk))
                chunk, size = [], 0
    if chunk:
        # A last line or two reads better with what it ends than alone.
        if out and size < 400 and len(out[-1]) + size <= most:
            out[-1] += "\n\n" + "\n\n".join(chunk)
        else:
            out.append("\n\n".join(chunk))
    return out


def cut(sections):
    """Units from [(title, content)]. Neighbours of one title are one section
    that a stray heading divided, and long ones are cut into numbered parts."""
    whole = []
    for title, content in sections:
        if whole and whole[-1][0] == title:
            whole[-1][1] += "\n\n" + content
        else:
            whole.append([title, content])
    units = []
    for title, content in whole:
        pieces_of = parts(written(content))
        for number, part in enumerate(pieces_of, 1):
            units.append({"number": len(units) + 1,
                          "title": f"{title} ({number} of {len(pieces_of)})"
                          if len(pieces_of) > 1 else title,
                          "content": part})
    return units


def report(records):
    for record in records:
        units = record["units"]
        print(f"  {record['title'][:70]:<72} {len(units):>5} units "
              f"{sum(len(u['content']) for u in units):>11,} characters")


def tidy(text):
    """Paragraphs with their inner line breaks gone and single spaces."""
    return "\n\n".join(p for p in (" ".join(block.split())
                                   for block in re.split(r"\n\s*\n", text)) if p)


# --- checking against the scans -------------------------------------------------

WORD = re.compile(r"[a-z]{3,}")


def triples(text):
    """Every three words running, of three letters or more. Numbers, Hebrew and
    Greek are left out: the scans' readers garble them, and references are set
    in roman numerals in print and in figures here."""
    words = WORD.findall(text.lower().replace("-\n", ""))
    return Counter(zip(words, words[1:], words[2:]))


def containment(text, scan):
    """The share of the text's triples that the scan has."""
    found = triples(text)
    total = sum(found.values())
    return sum(n for triple, n in found.items() if triple in scan) / total if total else 1.0


def corroborate(units, scan, floor, label):
    """Refuses text that the printed volume doesn't bear out: a unit of forty
    words or more with less than `floor` of its triples in the scan. Returns
    every score, the lowest first."""
    scores = sorted((containment(u["content"], scan), u["title"]) for u in units
                    if len(WORD.findall(u["content"].lower())) >= 40)
    low = [(round(score, 2), title) for score, title in scores
           if score < floor]
    if low:
        sys.exit(f"REFUSED: {label}: {len(low)} sections are not in the scans: {low[:40]}")
    return scores


def compare_counts(key, records):
    """What this parse made, against what it made when it was written.

    Wikisource can change under us. A difference isn't wrong in itself, but
    whoever loads the text should know that it isn't the one that was checked.
    """
    kept = json.loads(COUNTS.read_text(encoding="utf-8")) if COUNTS.exists() else {}
    made = {r["title"]: [len(r["units"]), sum(len(u["content"]) for u in r["units"])]
            for r in records}
    if key in kept and kept[key] != made:
        print("\n  NOT the text that was checked. Units and characters, then and now:")
        for title in {**kept[key], **made}:
            if kept[key].get(title) != made.get(title):
                print(f"    {title}: {kept[key].get(title)} -> {made.get(title)}")
        print("  Look at what changed on Wikisource before loading it.")
        return False
    if key not in kept:
        kept[key] = made
        COUNTS.write_text(json.dumps(kept, ensure_ascii=False, indent=1) + "\n",
                          encoding="utf-8")
    return True
