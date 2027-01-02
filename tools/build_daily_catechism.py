#!/usr/bin/env python3
"""Build assets/daily_catechism.json, the Home screen's catechism question.

Each catechism's questions and answers are taken from the corpus (the full
assets/theology.db that build_packs.py ships from, or any database holding the
catechisms' sources, such as an unpacked Creeds & Confessions fragment), so
the question on Home always matches the passage it opens. Both apps read the
output: the question for a date is entry (days since 1 January 2000) mod
count, counted in the reader's own calendar, the same everywhere.

Usage:
  python3 tools/build_daily_catechism.py                 # rewrite the file
  python3 tools/build_daily_catechism.py --db other.db   # read another corpus
  python3 tools/build_daily_catechism.py --check         # exit 1 if stale

Standard library only.
"""

from __future__ import annotations

import argparse
import json
import re
import sqlite3
import sys
from pathlib import Path

from scripture_refs import without_proofs

ROOT = Path(__file__).resolve().parent.parent
DB = ROOT / "assets" / "theology.db"
OUT = ROOT / "assets" / "daily_catechism.json"

# The CCEL edition's colophon, left on the last unit of each Westminster text.
_CCEL_FOOTER = re.compile(
    r"\s*This document is from the Christian Classics Ethereal Library.*$", re.S)


# Questions whose text the source lost: left out of the rotation rather than
# shown half there. None at present: Philaret 604, which read "what passion is
# thereby Envy.", is restored by tools/data/catechism_errata.json.
SKIP: dict[str, set[int]] = {}


def _clean(text: str) -> str:
    text = _CCEL_FOOTER.sub("", text)
    text = re.sub(r"\s+", " ", text).strip()
    # "Heb. xi. 6 ." and "( Heb. xi. 1 )" in older ingests.
    text = re.sub(r"\s+([.,;:?!)])", r"\1", text)
    text = re.sub(r"\(\s+", "(", text)
    return _curl(text)


def _curl(text: str) -> str:
    """Typewriter quotes made typographic, as Home sets them beside the
    display serif: an apostrophe inside or ending a word, and quotation marks
    opening after a space, a bracket or a dash and closing elsewhere."""
    text = re.sub(r"(?<=\w)'(?=\w)", "\u2019", text)
    text = re.sub(r"(^|[\s(\[\u2014-])'", "\\1\u2018", text)
    text = text.replace("'", "\u2019")
    text = re.sub(r'(^|[\s(\[\u2014-])"', "\\1\u201c", text)
    return text.replace('"', "\u201d")


def _units(db: sqlite3.Connection, slug: str):
    row = db.execute("SELECT id FROM sources WHERE slug = ?", (slug,)).fetchone()
    if row is None:
        raise SystemExit(f"{slug}: not in the database (pass --db)")
    source_id = row[0]
    units = db.execute(
        "SELECT id, unit_number, title, content FROM content_units "
        "WHERE source_id = ? ORDER BY sequence", (source_id,)).fetchall()
    return source_id, units


def numbered_blank_line(db, slug):
    """Westminster: "Question N" units, the question and answer a blank line
    apart, and the answer's Scripture proofs, which Home leaves out, another.
    A few questions in the Larger lack their question mark."""
    source_id, units = _units(db, slug)
    out = []
    for unit_id, number, _title, content in units:
        question, _, answer = without_proofs(content).partition("\n\n")
        if not answer:
            raise SystemExit(f"{slug} Q{number}: no blank line between Q and A")
        question = _clean(question)
        if not question.endswith("?"):
            question += "?"
        out.append({"label": f"Q. {number}", "question": question,
                    "answer": _clean(answer), "unitId": unit_id})
    return source_id, out


def numbered_question_mark(db, slug):
    """Heidelberg: "Question N" units, the answer following the first
    question mark on the same line. Home leaves out the Scripture proofs that
    follow it."""
    source_id, units = _units(db, slug)
    out = []
    for unit_id, number, _title, content in units:
        text = _clean(without_proofs(content))
        cut = text.find("? ")
        if cut < 0:
            raise SystemExit(f"{slug} Q{number}: no question mark")
        out.append({"label": f"Q. {number}", "question": text[:cut + 1],
                    "answer": text[cut + 2:].strip(), "unitId": unit_id})
    return source_id, out


def titled_questions(db, slug):
    """Philaret: each unit is titled "Part — N. Question", its text the
    question again and then the answer. Long titles are cut short, so the
    question in the text runs on to its own end."""
    source_id, units = _units(db, slug)
    out = []
    for unit_id, number, title, content in units:
        m = re.match(r"^(?:.* — )?(\d+)\.\s*(.*)$", title or "", re.S)
        if not m:
            raise SystemExit(f"{slug} unit {unit_id}: unexpected title {title!r}")
        number, stem = int(m[1]), _clean(m[2])
        text = _clean(content)
        if not text.startswith(stem[: max(1, len(stem) - 3)]):
            raise SystemExit(f"{slug} Q{number}: text does not open with its title")
        if number in SKIP.get(slug, ()):
            continue
        end = len(stem)
        question = None
        if re.search(r" [tT]$", stem):
            # The scan read a question mark as "t" or "T".
            question = stem[:-2] + "?"
        elif not stem.endswith(("?", ".")):
            # A title cut short: the question runs on to its mark. Failing
            # that the mark itself was lost ("What are Orders Orders are").
            mark = text.find("? ", end)
            if 0 <= mark < end + 250:
                end = mark + 1
            else:
                question = stem + "?"
        out.append({"label": f"Q. {number}",
                    "question": question or text[:end].strip(),
                    "answer": text[end:].strip(), "unitId": unit_id})
    return source_id, out


def spurgeon_puritan(db, slug):
    """Spurgeon's Puritan Catechism: the questions run on through four long
    units, each "Question N. ...?" then "A ..." in phrases, each phrase
    followed by its proof texts ("# 1Co 10:31"), which Home leaves out."""
    source_id, units = _units(db, slug)
    out = []
    current = None
    for unit_id, _number, title, content in units:
        if not (title or "").startswith("Topic No."):
            continue  # the preface, a note and the list of questions
        for para in content.split("\n\n"):
            para = para.strip()
            m = re.match(r"^Question (\d+)\.\s*(.*)$", para, re.S)
            if m:
                current = {"label": f"Q. {m[1]}", "question": _clean(m[2]),
                           "answer": "", "unitId": unit_id}
                out.append(current)
            elif current is None or not para or para.startswith("#"):
                continue
            else:
                if not current["answer"]:
                    para = re.sub(r"^A\s+", "", para)
                current["answer"] = _clean(f"{current['answer']} {para}")
    for i, entry in enumerate(out, 1):
        if entry["label"] != f"Q. {i}" or not entry["answer"]:
            raise SystemExit(f"{slug}: question {i} is out of order or empty")
    return source_id, out


def luther_small(db, slug):
    """Luther's Small Catechism: each part's text (a commandment, an article
    of the Creed, a petition) followed by "What does this mean?" and its
    answer, then the sacraments' and confession's questions in turn. One
    entry per question, labelled with the part it belongs to. The form of
    confession, the prayers and the table of duties are not questions and
    are left out, as is a bare "What does this mean?" with no subject.
    (The Amen ending the Lord's Prayer lost its own paragraph in the e-text;
    tools/data/catechism_errata.json gives it back, and it is asked under
    "The Conclusion".)"""
    source_id, units = _units(db, slug)
    headings = {
        "The Sacrament of Holy Baptism": "Holy Baptism",
        "How You Should Teach the Uneducated to Confess": "Confession",
        "The Sacrament of the Altar": "The Sacrament of the Altar",
        "The Our Father": "The Lord's Prayer",
        "The Creed": "The Creed",
    }
    out = []
    label = ""
    for unit_id, _number, title, content in units:
        part = re.match(r"^(.*?)(?: \((\d) of \d\))?$", title or "")
        if part[2] in (None, "1"):
            label = part[1]
        text = None  # the part's own words, that "What does this mean?" explains
        skipping = False
        paras = [p.strip() for p in content.split("\n\n") if p.strip()]
        i = 0
        while i < len(paras):
            p = paras[i]
            if p.startswith(("Appendix", "___")):
                break
            heading = re.match(r"^(?:I|II|III|IV|V|VI)\. (.*?)(?: The Simple Way.*)?$", p)
            if heading:
                label = headings.get(heading[1].strip(), heading[1].strip())
                text, skipping = None, False
                i += 1
                continue
            if skipping:
                i += 1
                continue
            if p.startswith("Please suggest"):
                skipping = True  # the form of confession, to the next part
                i += 1
                continue
            if p == "Introduction" or re.match(r"^The \w+ Request$|^The Conclusion", p):
                label = "The Lord's Prayer" if p == "Introduction" else p
                text = None
                i += 1
                continue
            if p == "Amen.":  # the Lord's Prayer's conclusion, unheaded
                label = "The Conclusion"
            if p.startswith("On ") and len(p) < 40:  # "On Creation"
                i += 1
                continue
            if p.endswith("?") and i + 1 < len(paras):
                question, answer = p, paras[i + 1]
                i += 2
                if re.match(r"^What does (this|it) mean\?$", p):
                    if text:
                        question = f"{text} What does this mean?"
                        text = None
                    elif not label.startswith("The Conclusion"):
                        continue  # the Amen after the last petition
                out.append({"label": label, "question": _clean(question),
                            "answer": _clean(answer), "unitId": unit_id})
                continue
            text = re.sub(r"\s*\(\s*[^()]*\d+:\d+[^()]*\)\s*$", "", p)
            i += 1
    return source_id, out


_SPEAKER = re.compile(r"^(?:Question|Ques|Que|Catechist|Answer|Ans|Q|A)\.\s+")

# Not questions for Home: the Anglican "What is your name?", whose answer
# "N. or M." is a blank for the child's own name.
_NOT_FOR_HOME = {"the-catechism-of-the-church-of-england": {1}}


def speaker_units(db, slug):
    """Catechisms from tools/ingest_catechisms.py: one unit per question,
    titled "Question N" (the Anglican) or "Lesson ... — Q. N" (Baltimore),
    the questioner's paragraph first ("Ques.", "Q.", or "Catechist." where
    the child is bidden to say the Creed or the Lord's Prayer), then the
    answer's paragraphs. The speakers' labels stay in the reader and are
    dropped on Home, as is an editor's bracketed note after an answer
    (Baltimore's "[This answer has been changed in the 1977 printing ...]").
    The Anglican heading and closing rubrics are not questions."""
    source_id, units = _units(db, slug)
    out = []
    for unit_id, number, title, content in units:
        title = title or ""
        m = re.search(r"(?:^Question |\u2014 Q\. )(\d+[a-z]?)$", title)
        if not m:
            continue
        if number in SKIP.get(slug, ()) or number in _NOT_FOR_HOME.get(slug, ()):
            continue
        question, _, answer = content.partition("\n\n")
        paras = [p for p in answer.split("\n\n")
                 if not re.match(r"^\[.*\]$", p.strip(), re.S)]
        if not paras:
            raise SystemExit(f"{slug} Q{m[1]}: no answer")
        out.append({"label": f"Q. {m[1]}",
                    "question": _clean(_SPEAKER.sub("", question)),
                    "answer": _clean(_SPEAKER.sub("", " ".join(paras))),
                    "unitId": unit_id})
    return source_id, out


CATECHISMS = [
    # id, title shown, short name for the menu, corpus slug, parser
    ("westminster-shorter", "The Westminster Shorter Catechism",
     "Westminster Shorter", "the-westminster-shorter-catechism", numbered_blank_line),
    ("heidelberg", "The Heidelberg Catechism", "Heidelberg",
     "the-heidelberg-catechism", numbered_question_mark),
    ("luther-small", "Luther's Small Catechism", "Luther's Small",
     "luther-s-small-catechism", luther_small),
    ("puritan", "A Puritan Catechism", "Spurgeon's Puritan",
     "a-puritan-catechism-2", spurgeon_puritan),
    ("philaret", "The Longer Catechism of the Orthodox, Catholic, Eastern Church",
     "Orthodox (Philaret)",
     "the-longer-catechism-of-the-orthodox-catholic-eastern-church", titled_questions),
    ("baltimore", "Baltimore Catechism No. 2", "Baltimore (Catholic)",
     "baltimore-catechism-no-2", speaker_units),
    ("anglican", "The Catechism of the Church of England", "Anglican (1662)",
     "the-catechism-of-the-church-of-england", speaker_units),
]


def build(db_path: Path) -> str:
    db = sqlite3.connect(f"file:{db_path}?mode=ro", uri=True)
    catechisms = []
    for cid, title, short, slug, parse in CATECHISMS:
        source_id, entries = parse(db, slug)
        for e in entries:
            if not e["question"] or not e["answer"]:
                raise SystemExit(f"{cid} {e['label']}: empty question or answer")
        catechisms.append({"id": cid, "title": title, "shortTitle": short,
                           "sourceId": source_id, "questions": entries})
    doc = {
        "comment": "Generated by tools/build_daily_catechism.py from the corpus. "
                   "The question for a date is entry (days since 2000-01-01, "
                   "in the reader's calendar) mod count. unitId is the content "
                   "unit holding the question, to open it in the reader.",
        "epoch": "2000-01-01",
        "default": CATECHISMS[0][0],
        "catechisms": catechisms,
    }
    return json.dumps(doc, indent=1, ensure_ascii=False) + "\n"


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--db", type=Path, default=DB)
    parser.add_argument("--check", action="store_true")
    args = parser.parse_args()
    text = build(args.db)
    if args.check:
        if not OUT.exists() or OUT.read_text(encoding="utf-8") != text:
            print("daily_catechism.json is stale: run tools/build_daily_catechism.py",
                  file=sys.stderr)
            return 1
        return 0
    OUT.write_text(text, encoding="utf-8")
    print(f"wrote {OUT.relative_to(ROOT)}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
