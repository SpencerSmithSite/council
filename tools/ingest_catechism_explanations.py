#!/usr/bin/env python3
"""Ingest two explanations of Luther's Small Catechism from Project Gutenberg.

Joseph Stump's (a chaptered handbook for the catechetical class) and H. U.
Sverdrup's (388 numbered questions, in H. A. Urseth's English). Both were left
out on 2026-12-14 as textbooks by figures not pivotal to Lutheranism, and are
in since 2026-12-20, when Captain made study aids part of the scope rule.

Units follow each book's own divisions: Stump by chapter, Sverdrup by
question. Both books print the Small Catechism itself before explaining it;
that text is kept, one unit per commandment, article or petition, under "The
Small Catechism", because it is the wording the explanation quotes.

    python3 tools/ingest_catechism_explanations.py fetch
    python3 tools/ingest_catechism_explanations.py parse
"""

import argparse
import json
import re
import sys
from datetime import date
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))

import ingest_gutenberg as gutenberg  # noqa: E402
from ingest_catechisms import title_case  # noqa: E402

UNITS = gutenberg.ROOT / "tools" / "data" / "catechism_explanations_units.json"

SMALL = "The Small Catechism"

WORKS = [
    {
        "id": 9912,
        "title": "An Explanation of Luther's Small Catechism",
        "author": "Joseph Stump",
        "translator": None,
        "date": "1910",
        "years": [1907, 1910],
        # What the book itself prints, which the dates above rest on.
        "printed": ["BY JOSEPH STUMP, D.D.", "1910", "REFORMATION DAY, 1907"],
        "rights": "Public domain in the US: written in English, preface dated "
                  "Reformation Day 1907, title page 1910, both before the US "
                  "cutoff of publication plus 95 years; Project Gutenberg "
                  "collection statement",
        "notes": "A handbook for the catechetical class. The Small Catechism "
                 "and Luther's preface are printed before the explanation and "
                 "kept here. A plus sign after a reference marks a passage "
                 "printed in full at the end of its chapter.",
    },
    {
        "id": 36081,
        "title": "Luther's Small Catechism Explained in Questions and Answers",
        "author": "H. U. Sverdrup",
        "translator": "H. A. Urseth",
        "date": "1897",
        "years": [1897, 1900, 1906],
        "printed": ["H. U. Sverdrup,", "By H. A. URSETH", "In 1897 the present",
                    "1900.", "1906."],
        "rights": "Public domain in the US: Norwegian abridged edition 1897, "
                  "H. A. Urseth's English translation copyright 1900, this "
                  "third edition 1906, all before the US cutoff of publication "
                  "plus 95 years; Project Gutenberg collection statement",
        "notes": "Translated from the Norwegian edition of 1897, which its "
                 "publishers abridged from a larger work by Sverdrup based on "
                 "Pontoppidan's Explanation; they altered some answers to "
                 "questions 244 to 252, as the translator's preface says. The "
                 "book prints the author as H. U. Sverdrup; Project "
                 "Gutenberg's catalogue gives Harald Ulrik Sverdrup.",
    },
]

# Where the printed headings stop describing the questions under them: the
# question a new subject begins at, and its name.
SVERDRUP_SUBJECTS = {98: "The Ninth and Tenth Commandments",
                     324: "The Lord's Prayer"}

STUMP_CATECHISM = re.compile(
    r"^(?:PREFACE|LUTHER'S PREFACE|THE SMALL CATECHISM"
    r"|PART [IVX]+\.\n\n[A-Z][^a-z\n]+(?:\n\nOR, [^a-z\n]+)?"
    r"|THE [A-Z]+ COMMANDMENT\.|[A-Z]+ ARTICLE\.--[^a-z\n]+"
    r"|INTRODUCTION\.|[A-Z]+ PETITION\.|CONCLUSION\.|OF CONFESSION\."
    r"|MORNING AND EVENING PRAYER\.|BLESSING AND THANKSGIVING AT TABLE\."
    r"|TABLE OF DUTIES\.)$", re.M)
STUMP_TITLE = re.compile(
    r"^AN EXPLANATION\n\nOF\n\nLUTHER'S SMALL CATECHISM\n+INTRODUCTION\.$", re.M)
# A chapter's title lines follow one blank line apart; two blanks end them.
STUMP_EXPLANATION = re.compile(
    r"^(?:CHAPTER (?P<chapter>[IVXL]+)\.(?P<lines>(?:\n\n[A-Z][^a-z\n]+(?=\n\n))*)"
    r"|THE [A-Z]+ TABLE OF THE LAW\.\n\nOUR DUTY[^a-z\n]+"
    r"|PART [IVX]+\.(?:\n\n[A-Z][^a-z\n]+)?)$", re.M)

SVERDRUP_HEADS = re.compile(
    r"^(?:PREFACE\.|LUTHER'S SMALL CATECHISM\.|INTRODUCTION\."
    r"|PART [A-Z]+\.\n\n[A-Z][^a-z\n]+|THE [A-Z]+ TABLE OF THE LAW\."
    r"|THE [A-Z]+ (?:COMMANDMENT|PETITION)\."
    r"|THE [A-Z]+ ARTICLE\.\n\nCONCERNING [A-Z]+\.|THE SACRAMENTS\."
    r"|(?P<rule> +(?:\* +){4}\*)"
    r"| {5}_(?P<number>\d+)\. (?P<question>[^\n]+(?:\n[^\n]+)*))$", re.M)


def tidy(block):
    """Gutenberg's italic and bold marks and asterisk rules go; the pilcrow it
    types as PP comes back."""
    block = re.sub(r"^ +(?:\* +){4}\*$", "", block, flags=re.M)
    text = gutenberg.clean(block).replace("_", "").replace("=", "")
    return re.sub(r"^PP ", "\u00b6 ", text, flags=re.M)


def heading(*lines):
    """Printed capitals as a title: 'FIRST ARTICLE.--OF CREATION.' becomes
    'First Article: Of Creation'."""
    parts = []
    for line in lines:
        for part in line.split(".--"):
            part = re.sub(r"^[IVX]+\. ", "", part.strip()).rstrip(".,")
            if part:
                parts.append(title_case(part))
    return ": ".join(parts)


def part_title(printed):
    return heading(*[line for line in printed.split("\n\n")[1:]])


def sections(pattern, text):
    marks = list(pattern.finditer(text))
    for mark, after in zip(marks, marks[1:] + [None]):
        yield mark, tidy(text[mark.end():after.start() if after else len(text)])


def require_run(label, numbers, count):
    if numbers != list(range(1, count + 1)):
        raise SystemExit(f"{label} are not 1 to {count} in order: refusing")


def unit(number, title, content):
    return {"number": number, "title": title, "content": content}


def stump_units(body, chapters=37):
    split = STUMP_TITLE.search(body)
    if not split:
        raise SystemExit("Stump: the explanation's own title is missing")
    units, lead = [], ""
    for mark, content in sections(STUMP_CATECHISM, body[:split.start()]):
        printed = mark.group(0)
        is_part = printed.startswith("PART ")
        # "In the plain form in which..." stands over the whole part.
        if is_part and len(content) < 200:
            lead = content
            continue
        if not content:
            continue
        title = part_title(printed) if is_part else heading(printed)
        if title in ("Introduction", "Conclusion"):
            title = f"The Lord's Prayer: {title}"
        if "PREFACE" not in printed:
            title = f"{SMALL} \u2014 {title}"
        units.append(unit(None, title, "\n\n".join(filter(None, (lead, content)))))
        lead = ""

    numbers, name = [], ""
    for mark, content in sections(STUMP_EXPLANATION, body[split.end():]):
        roman = mark.group("chapter")
        if roman:
            numbers.append(gutenberg.to_int(roman))
            named = heading(*mark.group("lines").split("\n\n"))
            # XXXV and XXXVI carry on the chapter before with no title.
            title = named or f"{name}, continued"
            name = named or name
            units.append(unit(numbers[-1], f"Chapter {roman} \u2014 {title}", content))
        elif content:
            units.append(unit(None, heading(*mark.group(0).split("\n\n")), content))
    require_run("Stump's chapters", numbers, chapters)
    return units


def sverdrup_units(body, questions=388):
    body = re.split(r"^Transcriber's Note", body, flags=re.M)[0]
    units, numbers = [], []
    part = section = ""
    in_catechism = False
    for mark, content in sections(SVERDRUP_HEADS, body):
        printed = mark.group(0)
        if mark.group("number"):
            number = int(mark.group("number"))
            numbers.append(number)
            section = SVERDRUP_SUBJECTS.get(number, section)
            units.append(unit(number, f"{section} \u2014 Question {number}",
                              f"{tidy(mark.group('question'))}\n\n{content}"))
            continue
        if mark.group("rule"):
            section = part
        elif printed.startswith("LUTHER'S"):
            in_catechism = True
        elif printed.startswith("PART "):
            part = section = part_title(printed)
        else:
            if printed == "INTRODUCTION.":
                in_catechism = False
            section = heading(*printed.split("\n\n"))
        if content:
            units.append(unit(None, f"{SMALL} \u2014 {section}" if in_catechism
                              else section, content))
    require_run("Sverdrup's questions", numbers, questions)
    return units


def assert_dates(work, text):
    """Publication plus 95 years, on dates the book itself prints."""
    cutoff = date.today().year - 95
    if max(work["years"]) >= cutoff:
        raise SystemExit(f"{work['id']}: {max(work['years'])} is not before "
                         f"{cutoff}: refusing to ingest")
    missing = [line for line in work["printed"] if line not in text]
    if missing:
        raise SystemExit(f"{work['id']}: front matter lacks {missing}: refusing")


def parse_work(work, text):
    text = text.replace("\r\n", "\n")
    gutenberg.assert_public_domain(text, work["id"])
    body = gutenberg.body_of(text, work["id"])
    assert_dates(work, body[:12000])
    read = {9912: stump_units, 36081: sverdrup_units}[work["id"]]
    return {
        "title": work["title"],
        "date": work["date"],
        "tradition": "Lutheran",
        "kind": "Catechism",
        "url": f"https://www.gutenberg.org/ebooks/{work['id']}",
        "rights": work["rights"],
        "translator": work["translator"],
        "author": work["author"],
        "collection": f"Project Gutenberg eBook {work['id']}",
        "notes": work["notes"],
        "units": gutenberg.split_oversized(read(body)),
    }


def parse():
    records = []
    for work in WORKS:
        path = gutenberg.CACHE / f"{work['id']}.txt"
        if not path.exists():
            raise SystemExit(f"missing {path}: run fetch first")
        record = parse_work(work, path.read_text(encoding="utf-8"))
        records.append(record)
        chars = sum(len(u["content"]) for u in record["units"])
        print(f"  {record['title']:<60} {len(record['units']):>4} units  "
              f"{chars:>8,} chars")
    UNITS.write_text(json.dumps(records, indent=2) + "\n", encoding="utf-8")
    print(f"\n-> {UNITS}")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("command", choices=["fetch", "parse"])
    args = parser.parse_args()
    if args.command == "fetch":
        gutenberg.fetch(WORKS)
    else:
        parse()


if __name__ == "__main__":
    main()
