#!/usr/bin/env python3
"""More English-only documents from Schaff's *Creeds of Christendom*, Vol. III.

`ingest_schaff.py` showed that Schaff sets some documents in English alone, and
gates every candidate on a measured foreign-word ratio. This takes the same
volume, the same gate and the same CCEL export, and adds five official texts
the library does not hold:

  * The Irish Articles of Religion (1615), the Church of Ireland's, and the
    chief source of the Westminster Confession.
  * The Methodist Articles of Religion (1784), Wesley's twenty-five.
  * The New Hampshire Baptist Confession (1833).
  * The Declaration of the Congregational Union of England and Wales (1833).
  * The Oberlin Declaration of the National Congregational Council (1871).

It writes its own units file, `schaff_more_units.json`, so that loading it
never touches the three documents `schaff_units.json` already put in the
corpus (loading that file again would replace them under new ids and orphan
readers' notes on them; `load_ccel.py` now refuses that).

Scored with `ingest_schaff.foreign_ratios` and refused, so not here: the
Lambeth Articles (Latin beside the English), the Second Scotch Confession
(Latin), the Five Arminian Articles (Dutch and Latin), the Waldensian and
Free Church of Geneva confessions (French). Left out on the library's bar: the
Auburn Declaration, which Schaff notes "never aspired to the dignity of an
authoritative Confession of Faith", and the Quaker confession of 1675.

    python3 tools/ingest_schaff.py fetch      # the same cached export
    python3 tools/ingest_schaff_more.py survey
    python3 tools/ingest_schaff_more.py parse
    python3 tools/load_ccel.py --units tools/data/schaff_more_units.json --write
"""

import argparse
import json
import re
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import ingest_schaff as schaff  # noqa: E402

ROOT = Path(__file__).resolve().parent.parent
UNITS = ROOT / "tools" / "data" / "schaff_more_units.json"
RULE = "     " + "_" * 20

# Scanning errors in CCEL's text of Schaff. Each must match exactly once.
CORRECTIONS = {
    "irish": [
        ("The doctrine o£ the Church of Home", "The doctrine of the Church of Rome",
         "two scanning errors in Article 102"),
    ],
    "new-hampshire": [
        ("Philadelphia.}", "Philadelphia.]",
         "the editor's note closes with a brace in the scan"),
        ("PERSEl'ERANCE", "PERSEVERANCE", "the scan reads V as l' (XI)"),
        ("GOl'ERNMENT", "GOVERNMENT", "the scan reads V as l' (XVI)"),
    ],
    "congregational-1833": [
        ("the l'irgin Mary", "the Virgin Mary", "the scan reads V as l' (IX)"),
    ],
}

DOCUMENTS = [
    {
        "id": "irish",
        "start": "  THE IRISH ARTICLES OF RELIGION. A.D. 1615.",
        "mode": "numbered",
        "articles": 104,
        "record": {
            "title": "The Irish Articles of Religion",
            "date": "1615",
            "tradition": "Anglican",
            "kind": "Confession",
            "author": "Church of Ireland",
            "notes": "Adopted by the Convocation of the Church of Ireland in "
                     "1615, probably drawn up by James Ussher; the chief "
                     "source of the Westminster Confession. Schaff's text "
                     "(spelling modernised by him), with his editorial "
                     "introduction and footnotes left out. The two-column "
                     "list of canonical books in Article 2 reads row by row.",
        },
    },
    {
        "id": "methodist",
        "start": "  METHODIST ARTICLES OF RELIGION. A.D. 1784.",
        "mode": "headed",
        "articles": 25,
        "record": {
            "title": "The Methodist Articles of Religion",
            "date": "1784",
            "tradition": "Methodist",
            "kind": "Confession",
            "author": "John Wesley",
            "notes": "The twenty-five Articles Wesley abridged from the "
                     "Thirty-nine for the American Methodists, adopted at "
                     "the Christmas Conference of 1784. Schaff's text, from "
                     "the Methodist Episcopal Church's Doctrines and "
                     "Discipline (1872), including Article XXIII as adopted "
                     "in 1804; his introduction is left out.",
        },
    },
    {
        "id": "new-hampshire",
        "start": "  THE NEW HAMPSHIRE BAPTIST CONFESSION. A.D. 1833.",
        "mode": "headed",
        "articles": 18,
        "drop": ["Declaration of Faith."],
        "record": {
            "title": "The New Hampshire Baptist Confession",
            "date": "1833",
            "tradition": "Baptist",
            "kind": "Confession",
            "author": "John Newton Brown",
            "notes": "Drawn up by John Newton Brown and adopted by the New "
                     "Hampshire Baptist Convention. Schaff's text, from the "
                     "American Baptist Publication Society's Baptist Church "
                     "Manual; his introduction and the proof-text footnotes "
                     "are left out.",
        },
    },
    {
        "id": "congregational-1833",
        "start": "  THE DECLARATION OF THE CONGREGATIONAL UNION OF ENGLAND AND WALES. A.D. 1833.",
        "mode": "numbered",
        "articles": 40,
        "record": {
            "title": "The Declaration of the Congregational Union of England and Wales",
            "date": "1833",
            "tradition": "Reformed",
            "kind": "Confession",
            "author": "Congregational Union of England and Wales",
            "notes": "Declaration of the Faith, Church Order, and Discipline "
                     "of the Congregational or Independent Dissenters, "
                     "adopted at the Union's annual meeting in May 1833. "
                     "Schaff's text; his introduction is left out.",
        },
    },
    {
        "id": "oberlin",
        "start": "  THE OBERLIN DECLARATION OF THE NATIONAL CONGREGATIONAL COUNCIL. A.D. 1871.",
        "mode": "whole",
        "articles": 1,
        "record": {
            "title": "The Oberlin Declaration of the National Congregational Council",
            "date": "1871",
            "tradition": "Reformed",
            "kind": "Confession",
            "author": "National Council of the Congregational Churches",
            "notes": "The declaration of principles in the constitution the "
                     "National Council adopted at Oberlin, Ohio, in November "
                     "1871. Schaff's text; his introduction is left out.",
        },
    },
]


def correct(doc_id, text):
    for wrong, right, _why in CORRECTIONS.get(doc_id, []):
        if text.count(wrong) != 1:
            raise SystemExit(f"{doc_id}: correction {wrong!r} matched "
                             f"{text.count(wrong)} times, not once")
        text = text.replace(wrong, right)
    return text


def segment(text, doc):
    """From the document's heading to the rule before its footnotes."""
    start = text.find(doc["start"])
    if start < 0:
        raise SystemExit(f"{doc['id']}: heading not found")
    end = text.find(RULE, start)
    return text[start + len(doc["start"]):end]


def paragraphs(seg):
    """Blank-line paragraphs, the editor's bracketed introduction dropped,
    footnote markers taken out, whitespace collapsed."""
    paras = [re.sub(r"\s+", " ", p).strip() for p in re.split(r"\n\s*\n", seg)]
    paras = [re.sub(r"\s*\[\d+\]", "", p).strip() for p in paras]
    paras = [p for p in paras if p]
    if paras and paras[0].startswith("(") and paras[0].endswith(")"):
        paras.pop(0)                    # "(The New Hampshire Confession.)"
    if paras and paras[0].startswith("["):
        while paras and not paras[0].endswith("]"):
            paras.pop(0)
        paras.pop(0)
    return paras


def is_heading(para):
    letters = re.sub(r"[^A-Za-z]", "", para)
    return bool(letters) and letters.isupper() and len(para) < 160


def title_case(caps):
    small = {"of", "and", "the", "to", "in", "on", "or", "for", "by", "a",
             "an", "with", "as", "at", "out", "be", "this"}
    words = caps.rstrip(".").lower().split()
    return " ".join(w if i and w in small else w[:1].upper() + w[1:]
                    for i, w in enumerate(words))


def carve(paras, doc):
    """Units in reading order. Returns (units, articles): `articles` counts
    the numbered articles alone, which `parse` checks against the document."""
    mode = doc["mode"]
    paras = [p for p in paras if p not in doc.get("drop", [])]
    if mode == "whole":
        return [{"number": 1, "title": doc["record"]["title"],
                 "content": "\n\n".join(paras)}], 1
    units, front, section, articles = [], [], "", 0
    heading_open = False                # a heading with nothing under it yet
    numbered = re.compile(r"^(\d+|[IVXL]+)\. (.*)$")
    for para in paras:
        m = numbered.match(para)
        if mode == "headed" and m and is_heading(m[2]):
            articles += 1
            units.append({"title": f"Article {m[1]} \u2014 {title_case(m[2])}",
                          "content": ""})
            continue
        if mode == "numbered" and is_heading(para):
            section, heading_open = title_case(para), True
            continue
        if mode == "numbered" and m:
            articles += 1
            heading_open = False
            units.append({"title": f"{section} \u2014 {m[1]}" if section
                          else f"Article {m[1]}",
                          "content": para})
            continue
        if heading_open and units:
            # A heading over plain text, such as the Irish synod's decree
            # after the last article: a unit of its own, not an article.
            heading_open = False
            units.append({"title": section, "content": para})
            continue
        if not units:
            front.append(para)
            continue
        units[-1]["content"] = (units[-1]["content"] + "\n\n" + para).strip()
    if front:
        units.insert(0, {"title": "Preface", "content": "\n\n".join(front)})
    first = 0 if front else 1
    for offset, unit in enumerate(units):
        units[offset] = {"number": first + offset, **unit}
    return units, articles


def survey(text):
    for doc in DOCUMENTS:
        seg = segment(text, doc)
        lat, fra, ger = schaff.foreign_ratios(seg)
        print(f"  {doc['id']:22} lat {lat:.3f} fra {fra:.3f} ger {ger:.3f}  "
              f"{len(seg):,} chars")


def parse(text):
    rights = schaff.assert_public_domain(text)
    records = []
    for doc in DOCUMENTS:
        seg = correct(doc["id"], segment(text, doc))
        ratios = schaff.foreign_ratios(seg)
        if max(ratios) > schaff.MAX_FOREIGN_RATIO:
            raise SystemExit(f"{doc['id']}: not English alone {ratios}")
        units, counted = carve(paragraphs(seg), doc)
        if counted != doc["articles"]:
            raise SystemExit(f"{doc['id']}: {counted} articles, expected "
                             f"{doc['articles']}")
        for unit in units:
            if not unit["content"]:
                raise SystemExit(f"{doc['id']} {unit['title']}: empty")
            if re.search(r"[\[\]{}£]|l'[A-Z]", unit["content"] + unit["title"]):
                raise SystemExit(f"{doc['id']} {unit['title']}: stray markup")
        records.append({
            **doc["record"],
            "url": schaff.WORK_URL,
            "rights": rights,
            "collection": "Schaff, Creeds of Christendom, Vol. III (CCEL)",
            "editor": "Schaff, Philip",
            "units": units,
        })
        print(f"  {doc['id']:22} {len(units):>3} units "
              f"{sum(len(u['content']) for u in units):>8,} chars")
    UNITS.write_text(json.dumps(records, indent=2, ensure_ascii=False) + "\n",
                     encoding="utf-8")
    print(f"\n-> {UNITS.relative_to(ROOT)}")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("command", choices=["survey", "parse"])
    args = parser.parse_args()
    path = schaff.CACHE / f"{schaff.WORK_ID}.txt"
    if not path.exists():
        sys.exit(f"missing {path}: run tools/ingest_schaff.py fetch first")
    text = path.read_text(encoding="utf-8", errors="replace")
    (survey if args.command == "survey" else parse)(text)


if __name__ == "__main__":
    main()
