#!/usr/bin/env python3
"""Ingest Adam Clarke's *Commentary and Critical Notes on the Bible*.

Issue #309. The first great Methodist commentary on the whole Bible, by one of
Wesley's own preachers, three times President of the Conference. It came out
in parts from 1810 to 1826 and was the standard one in Methodist homes and
colleges through the nineteenth century.

**Source: English Wikisource,** "Commentary and critical notes on the Bible": a
typed text, one page to a book, put up in 2021, with its Hebrew and Greek in
place. Wikisource doesn't say who typed it, so every section is checked
against archive.org's scans of the edition New York printed in 1843 and 1846:
see `wikisource_commentary.py`, and FLOOR below.

**Joshua is not here.** Wikisource's page for Joshua holds the commentary on
Judges, a second time, and always has. No other typed text of it was found that
says it may be used, so the second volume runs from Judges, and `parse`
refuses a page whose own references are to another book.

**Rights.** Printed from 1810 to 1826; Clarke died in 1832. Public domain
everywhere, and Wikisource tags it PD-old.

**What he teaches,** where it differs from the creeds the library is drawn
from: on Luke 1:35 Clarke denied that Christ's *Sonship* is eternal, while
holding that Christ is eternally God. Other Methodists wrote against it, Richard
Watson among them. It is his text and stays; the work's own note says so.

**How the units are cut.** The commentary is on verses, so a unit is a run of
them ("Genesis 1:3-6"), of up to about 6,750 characters, each verse's comment
opening "Verse 3.", as Barnes's Notes do: `build_scripture_index.py` reads
those. A verse with more than a unit's worth is cut at paragraphs into
numbered parts. A chapter's summary and a book's preface are units of their
own.

    python3 tools/ingest_clarke.py fetch
    python3 tools/ingest_clarke.py parse
"""

import argparse
import re
import sys
from collections import Counter
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import units_file  # noqa: E402
import wikisource_commentary as wiki  # noqa: E402

ROOT = Path(__file__).resolve().parent.parent
CACHE = ROOT / ".cache" / "clarke"
UNITS = ROOT / "tools" / "data" / "clarke_units.json"

HOME = "Commentary and critical notes on the Bible"
SERIES = "Commentary and Critical Notes on the Bible"
# Books that Wikisource names as Clarke's own headings do.
NAMED = {
    "1 Samuel": "1 Kings (1 Samuel)", "2 Samuel": "2 Kings (2 Samuel)",
    "1 Kings": "3 Kings (1 Kings)", "2 Kings": "4 Kings (2 Kings)",
    "Song of Solomon": "Song of Solomon (Canticles)",
}
# As the six volumes were bound, less Joshua. The scans are of the four volumes
# on the Old Testament (1843) and the two on the New (1846).
VOLUMES = [
    ("Genesis to Deuteronomy", "Genesis", "Deuteronomy",
     ("holybiblecontai01clar", "holybiblecontain184601clar")),
    ("Judges to Esther", "Judges", "Esther", ("holybiblecontai02clar",)),
    ("Job to the Song of Solomon", "Job", "Song of Solomon", ("holybiblecontai03clar",)),
    ("Isaiah to Malachi", "Isaiah", "Malachi", ("holybiblecontai04clar",)),
    ("Matthew to Acts", "Matthew", "Acts", ("newtestamentofou01clar",)),
    ("Romans to Revelation", "Romans", "Revelation", ("newtestamentofo02clar",)),
]
FLOOR = 0.25
GROUP = 6750                     # characters: three quarters of a unit's most
OWN_UNIT = 200                   # a chapter's summary shorter than this joins verse 1


def books_of(first, last):
    names = [name for name, _ in wiki.BOOKS]
    return names[names.index(first):names.index(last) + 1]


def page_of(book):
    return f"{HOME}/{NAMED.get(book, book)}"


def fetch():
    for _, first, last, scans in VOLUMES:
        for book in books_of(first, last):
            wiki.cached(CACHE / "books" / f"{book}.json", lambda: wiki.wikitext([page_of(book)]))
        print(f"  {first} to {last}")
        for scan in scans:
            wiki.fetch_scan(CACHE, scan)


# --- parsing ------------------------------------------------------------------

HEADING = re.compile(r"(?m)^=+[ \t]*(.*?)[ \t]*=+[ \t]*$")
VERSES = re.compile(r"(?i)verses? (\d+)(?:-(\d+))?$")


def own_book(text, abbreviation):
    """Whether the page is on the book it is filed under, by its references:
    a commentary refers to its own book more than to any other."""
    named = Counter(re.findall(r"\|([1-3]?[A-Z][a-z]+) \d+:\d", text))
    most = next(iter(named.most_common(1)), ("", 0))[0]
    return wiki.WRITTEN.get(most, most) == wiki.WRITTEN.get(abbreviation, abbreviation)


def plain(text, verses):
    """The page as text. Its <ref> marks hold no footnotes: each is round a
    Bible reference that stands in the sentence."""
    text = re.sub(r"</?ref>", "", text)
    # "added Deuteronomy<ref>Deu 1:1</ref>": the name once typed, and once linked.
    text = re.sub(r"\b([1-3] )?([A-Z][a-z]{2})[a-z]+(?=\[\[[^|\]]*\|(\d)?\2 )", "", text)
    text = re.sub(r"(?<=[a-z0-9,;:.)])(?=\[\[)", " ", text)
    text = wiki.mend_references(wiki.unwiki(text), verses)
    # Print has "See the note on Gen. vii. 11", "See on ver. 3" or only "See".
    # Whoever made the e-text wrote "See Clarke's note on" or "See Clarke on"
    # for them, and set "(note)" after 2,574 references, as the label of a link.
    # The scans have none of the three.
    text = re.sub(r"\bClarke's (?=notes?\b)", "the ", text)
    text = re.sub(r"\b([Ss]ee) Clarke (?=on |at |below |farther |[1-3]?[A-Z][a-z]+ \d)", r"\1 ", text)
    text = re.sub(r" *\(note\)", "", text)
    text = re.sub(r"\b([Ss]ee)\. (?=[1-3]?[A-Z][a-z]+ \d+:\d)", r"\1 ", text)
    for left_over, meant in LEFT_OVER:
        text = text.replace(left_over, meant)
    text = re.sub(r"\s*_{5,}", "", text)                  # the rule under a sum
    return re.sub(r"(?<=\d) (?=[,;]\s)", "", text)


# Codes that the software before Wikisource left in place of a letter, a line's
# end, a brace, and some words of Psalm 81:13, which it wrote backwards.
LEFT_OVER = [("\\uu903?", "\u00b7"), ("\\", ""), ("}}", " "),
             ("yl (m# ym( wl", "לו עמי שמע לי")]


def chapters(book, text):
    """(preface, {chapter: (summary, [(first, last, comment)])}). The verses are
    put in order: a dozen stand after the verse they should come before."""
    heads = list(HEADING.finditer(text))
    preface, found, chapter = [], {}, None
    lone = not any(re.match(r"(?i)chapter 1$", h[1]) for h in heads)
    for head, after in zip(heads, [*heads[1:], None]):
        name = head[1]
        body = wiki.unmirror(wiki.tidy(text[head.end():after.start() if after else len(text)]))
        number = re.match(r"(?i)chapter (\d+)$", name)
        verse = VERSES.match(name)
        if number:
            chapter = int(number[1])
            if chapter in found or chapter != len(found) + 1:
                sys.exit(f"REFUSED: {book}: chapter {chapter} comes after {list(found)[-1:]}")
            found[chapter] = [body, []]     # 2 Kings 1 has its summary straight after
        elif verse:
            if chapter is None:             # Habakkuk and three more: no "Chapter 1"
                chapter = 1
                found[1] = ["", []]
            if body:
                first, last = int(verse[1]), int(verse[2] or verse[1])
                found[chapter][1].append((min(first, last), max(first, last), body))
        elif chapter is None and not (lone and name == "Introduction"):
            preface.append(body)
        elif name == "Introduction":
            if chapter is None:
                chapter = 1
                found[1] = ["", []]
            found[chapter][0] += body
        elif body:
            sys.exit(f"REFUSED: {book}: what is the heading {name!r}?")
    for number, (_, comments) in found.items():
        comments.sort(key=lambda c: c[0])
    return "\n\n".join(p for p in preface if p), found


def span(first, last):
    return str(first) if first == last else f"{first}-{last}"


def sections(book, text, verses):
    """[(title, content)] for one book."""
    preface, found = chapters(book, text)
    if missing := set(verses) - set(found):
        sys.exit(f"REFUSED: {book} has no chapters {sorted(missing)}")
    out = [(f"{book}: Introduction", preface)] if preface else []
    for chapter, (summary, comments) in found.items():
        beyond = [last for _, last, _ in comments if last > verses[chapter]]
        if beyond:
            sys.exit(f"REFUSED: {book} {chapter} has {verses[chapter]} verses, not {beyond}")
        opening = ""
        if len(summary) >= OWN_UNIT or not comments:
            if summary:
                out.append((f"{book} {chapter}: Introduction", summary))
        elif summary:
            opening = summary + "\n\n"
        group, size = [], 0

        def close():
            if group:
                title = f"{book} {chapter}:{span(group[0][0], max(g[1] for g in group))}"
                out.append((title, "\n\n".join(g[2] for g in group)))
                group.clear()

        for first, last, comment in comments:
            comment = f"{opening}Verse{'s' if last > first else ''} {span(first, last)}. {comment}"
            opening = ""
            if group and size + len(comment) > GROUP:
                close()
                size = 0
            group.append((first, last, comment))
            size += len(comment) + 2
        close()
    return out


NOTE = (
    "Transcribed on English Wikisource, whose source is not named, and checked "
    "here against archive.org's scans of the 1843 and 1846 printings. Bible references "
    "were put into figures by that source, and some Hebrew and Greek may be wrong.")
SECOND = " The commentary on Joshua is wanting: no typed text of it was found."
SONSHIP = (
    " On Luke 1:35 Clarke denies that Christ's Sonship is eternal, though he holds that "
    "Christ is eternally God.")


def parse():
    verses, records = wiki.king_james_verses(), []
    short = {name: abbreviation for abbreviation, name in wiki.ABBREVIATIONS.items()}
    for title, first, last, scans in VOLUMES:
        found = []
        for book in books_of(first, last):
            path = CACHE / "books" / f"{book}.json"
            page = wiki.cached(path, lambda: sys.exit("Run fetch first."))
            text = page.get(page_of(book), "")
            if not own_book(text, short[book].title()):
                sys.exit(f"REFUSED: Wikisource's page for {book} is on another book.")
            text = re.sub(r"(?s)^\{\{header.*?\n\}\}", "", text)
            # Both pages of Chronicles open with the one preface to the two books.
            given = {content for _, content in found if len(content) > 1000}
            found += [(name, content) for name, content in
                      sections(book, plain(text, verses), verses[short[book]])
                      if content not in given]
        records.append({
            "title": f"{SERIES}: {title}",
            "date": "1810-1826",
            "tradition": "Methodist",
            "kind": "Commentary",
            "author": "Adam Clarke",
            "url": "https://en.wikisource.org/wiki/" + HOME.replace(" ", "_"),
            "rights": "Public domain: printed 1810 to 1826. English Wikisource tags it PD-old.",
            "collection": "English Wikisource",
            "notes": NOTE + (SECOND if first == "Judges" else SONSHIP if first == "Matthew" else ""),
            "units": wiki.cut(found),
        })
        pages = {t for scan in scans for t in wiki.triples(wiki.scan_text(CACHE, scan))}
        scores = wiki.corroborate(records[-1]["units"], pages, FLOOR, title)
        print(f"  {title}: {len(scores)} sections checked, middle score "
              f"{scores[len(scores) // 2][0]:.2f}, lowest {scores[0]}")
    print()
    wiki.report(records)
    wiki.compare_counts("clarke", records)
    units_file.write(UNITS, records, ensure_ascii=False)
    print(f"\n-> {UNITS}")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("command", choices=["fetch", "parse"])
    {"fetch": fetch, "parse": parse}[parser.parse_args().command]()


if __name__ == "__main__":
    main()
