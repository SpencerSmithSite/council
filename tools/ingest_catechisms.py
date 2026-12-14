#!/usr/bin/env python3
"""Ingest catechisms the library lacks, one record per catechism.

Home's daily question could only offer five traditions (Westminster,
Heidelberg, Luther, Spurgeon and Philaret), and the library held no catechism
at all for several traditions it otherwise covers well. This module is where
further catechisms come in, each from the cleanest public-domain transcription
found, and each written to its own units file so loading it never moves a
settled source's rows (see `ingest_brethren.py` for why that matters).

**The Anglican Catechism.** The Church Catechism of the Book of Common Prayer,
1549 with the 1604 additions on the sacraments, in its 1662 form. The 1662
Prayer Book itself is still blocked on transcription (SOURCES.md), so the text
comes from Schaff's *Creeds of Christendom*, vol. III (1877), via CCEL. Schaff
printed it in English only, so the parallel-column problem that keeps the rest
of Schaff out of `ingest_ccel.py` does not arise here. Schaff collated it
against the 1661 Black-letter Prayer Book and the 1853 reprint of 1662; his
spelling is American ("honor", "neighbor"), and where the American Prayer Book
differs he gives its words in brackets or a footnote. The footnote markers are
removed and the footnotes not carried: they record the American variants, not
the 1662 text. One scanning error is corrected, and named in `CORRECTIONS` so
the change is visible rather than silent.

**The Baltimore Catechism, Nos. 1 and 2.** The catechism of the Third Plenary
Council of Baltimore (1885), the standard Catholic catechism in America for
eighty years: No. 2 for confirmation classes, 421 questions, and No. 1, its
shorter selection for first communion, which keeps No. 2's numbers. The text
is Project Gutenberg's proofread transcription (eBooks 14551 and 14552), read
from the copy that archive.org's Gutenberg collection keeps, which is the same
file with Gutenberg's own header and footer. Only the catechism's lessons are
taken: the prayers before them and the prayers and hymns after them are not
questions, and the library already holds the Creed and the Lord's Prayer.
The transcriber's notes in braces, which explain where the printed numbering
skips or repeats, are left out of the text and summarised in the record.
The transcription follows a 1977 printing, which updated one answer (the fast
before Communion) and marks it with a bracketed note; the note is kept with
the answer, so a reader sees that this one answer is not the 1885 wording.
No. 3 (Kinkead's 1891 edition, 1,400 questions with its own numbering and
the No. 2 numbers beside them) needs a parser of its own and is not here yet.

    python3 tools/ingest_catechisms.py fetch
    python3 tools/ingest_catechisms.py parse
    python3 tools/load_ccel.py --units tools/data/catechisms_units.json --write
"""

import argparse
import html
import json
import re
import subprocess
import sys
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
CACHE = ROOT / ".cache" / "catechisms"
UNITS = ROOT / "tools" / "data" / "catechisms_units.json"

USER_AGENT = (
    "council-research/0.1 (offline theology corpus; "
    "contact via github SpencerSmithSite/council)"
)
DELAY_SECONDS = 2.0

# Known errors in a source's transcription, fixed here and nowhere else.
# Each is (wrong, right, why). A correction that no longer matches is an
# error, because it means the source changed under us.
CORRECTIONS = {
    "anglican": [
        ("Dost them not think", "Dost thou not think",
         "CCEL's scan of Schaff; every Prayer Book reads 'thou'"),
    ],
    "baltimore-1": [
        ("LESSON NINTEENTH", "LESSON NINETEENTH",
         "the transcription's misspelling of a lesson heading"),
    ],
}

WORKS = [
    {
        "id": "anglican",
        "cache": "schaff-creeds3.txt",
        "url": "https://ccel.org/ccel/schaff/creeds3/cache/creeds3.txt",
        "parser": "anglican",
        "start": "  THE ANGLICAN CATECHISM. A.D. 1549, 1662.",
        "questions": 25,
        "record": {
            "title": "The Catechism of the Church of England",
            "date": "1662",
            "tradition": "Anglican",
            "kind": "Catechism",
            "url": "https://ccel.org/ccel/schaff/creeds3",
            "rights": "Public domain in the US (Book of Common Prayer, "
                      "1662; Schaff's edition, 1877). Crown copyright in the "
                      "UK only; see SOURCES.md",
            "collection": "Philip Schaff, The Creeds of Christendom, vol. III "
                          "(1877), via CCEL",
            "author": "Church of England",
            "editor": "Philip Schaff",
            "notes": "The Church Catechism of the Book of Common Prayer "
                     "(1549, enlarged 1604, settled 1662), in Schaff's "
                     "American spelling. His footnotes on the American "
                     "Prayer Book's variants are not included.",
        },
    },
    {
        "id": "baltimore-1",
        "cache": "gutenberg-14551.html",
        "url": "https://archive.org/stream/baltimorecatechi14551gut/14551.txt",
        "parser": "baltimore",
        "questions": 207,
        "record": {
            "title": "Baltimore Catechism No. 1",
            "date": "1885",
            "tradition": "Catholic",
            "kind": "Catechism",
            "url": "https://www.gutenberg.org/ebooks/14551",
            "rights": "Public domain (approved 1885)",
            "collection": "Project Gutenberg eBook 14551, read from the "
                          "archive.org Gutenberg collection",
            "author": "Third Plenary Council of Baltimore",
            "editor": "",
            "notes": "A Catechism of Christian Doctrine, No. 1, for first "
                     "communion classes: the lessons only, without the "
                     "prayers printed around them. The transcription follows "
                     "a 1977 printing, which brought the answer on the fast "
                     "before Communion (Q. 254) up to date and says so in a "
                     "bracketed note kept with it. Questions keep the numbers "
                     "of No. 2, so they skip; the printed source has 110 "
                     "before 107, and its 174 is given here as 173a, as the "
                     "transcriber did.",
        },
    },
    {
        "id": "baltimore-2",
        "cache": "gutenberg-14552.html",
        "url": "https://archive.org/stream/baltimorecatechi14552gut/14552.txt",
        "parser": "baltimore",
        "questions": 421,
        "record": {
            "title": "Baltimore Catechism No. 2",
            "date": "1885",
            "tradition": "Catholic",
            "kind": "Catechism",
            "url": "https://www.gutenberg.org/ebooks/14552",
            "rights": "Public domain (approved 1885)",
            "collection": "Project Gutenberg eBook 14552, read from the "
                          "archive.org Gutenberg collection",
            "author": "Third Plenary Council of Baltimore",
            "editor": "",
            "notes": "A Catechism of Christian Doctrine, No. 2, for "
                     "confirmation classes: the lessons only, without the "
                     "prayers, the Mass and the hymns printed around them. "
                     "The transcription follows a 1977 printing, which "
                     "brought the answer on the fast before Communion "
                     "(Q. 257) up to date and says so in a bracketed note "
                     "kept with it.",
        },
    },
]


def fetch():
    for work in WORKS:
        path = CACHE / work["cache"]
        if path.exists():
            print(f"  cached {work['id']}")
            continue
        result = subprocess.run(
            ["curl", "-fsSL", "--max-time", "180", "-A", USER_AGENT, work["url"]],
            capture_output=True)
        if result.returncode != 0:
            print(f"  FAILED {work['id']}: curl exit {result.returncode}",
                  file=sys.stderr)
            continue
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_bytes(result.stdout)
        print(f"  fetched {work['id']} ({path.stat().st_size:,} bytes)")
        time.sleep(DELAY_SECONDS)


def assert_public_domain(text):
    """CCEL states the rights in each export's own header; Schaff's volume
    of 1877 says nothing else, but a header claiming otherwise would mean the
    file is not the one this was written for."""
    head = text[:3000]
    if not re.search(r"^\s*Rights:\s*Public Domain\s*$", head, re.I | re.M):
        raise SystemExit("REFUSED: the CCEL header does not say Public Domain")


def correct(work_id, text):
    for wrong, right, _why in CORRECTIONS.get(work_id, []):
        if text.count(wrong) != 1:
            raise SystemExit(
                f"{work_id}: correction {wrong!r} matched {text.count(wrong)} "
                f"times, not once; the source has changed")
        text = text.replace(wrong, right)
    return text


def section(text, start):
    """The section from its heading to the next CCEL rule, as paragraphs."""
    at = text.find(start)
    if at < 0:
        raise SystemExit(f"heading not found: {start!r}")
    end = text.find("_____", at)
    body = text[at + len(start):end]
    paras = [re.sub(r"\s+", " ", p).strip() for p in re.split(r"\n\s*\n", body)]
    return [p for p in paras if p]


SPEAKER = re.compile(r"^(Question|Ques|Que|Catechist|Answer|Ans)\.\s+")
FOOTNOTE = re.compile(r"\s*\[\d+\]")


def parse_anglican(paras):
    """Schaff's paragraphs to units: the heading, then one unit per question
    with its answer, then the closing rubrics.

    A question is a paragraph spoken by the questioner ("Ques.", "Question.",
    "Que.", or "Catechist." where he bids the child rehearse the Creed or
    the Lord's Prayer); everything up to the next such paragraph is the
    answer, which for the Creed and the Commandments runs to several
    paragraphs. The editor's bracketed introduction is dropped. Speaker
    labels stay in the text, because they are part of it."""
    paras = [FOOTNOTE.sub("", p) for p in paras]
    if not paras[0].startswith("["):
        raise SystemExit("anglican: expected Schaff's bracketed introduction first")
    close = next(i for i, p in enumerate(paras) if p.endswith("]"))
    paras = paras[close + 1:]
    heading = []
    while paras and not SPEAKER.match(paras[0]):
        heading.append(paras.pop(0))
    title = " ".join(heading)
    if not title.startswith("A Catechism;"):
        raise SystemExit(f"anglican: unexpected heading {title!r}")

    units = [{"number": 0, "title": "A Catechism",
              "content": "A Catechism; that is to say, an instruction, to be "
                         "learned of every person before he be brought to be "
                         "confirmed by the Bishop."}]
    rubrics = []
    current = None
    for p in paras:
        label = SPEAKER.match(p)
        if p.startswith("¶"):
            rubrics.append(p)
            current = None
            continue
        if rubrics:
            raise SystemExit(f"anglican: text after the rubrics: {p[:60]!r}")
        if label and label[1] not in ("Answer", "Ans"):
            current = {"number": len(units), "title": f"Question {len(units)}",
                       "parts": [p]}
            units.append(current)
        elif current is None:
            raise SystemExit(f"anglican: answer with no question: {p[:60]!r}")
        else:
            current["parts"].append(p)
    for unit in units[1:]:
        parts = unit.pop("parts")
        if len(parts) < 2:
            raise SystemExit(f"anglican: {unit['title']} has no answer")
        unit["content"] = "\n\n".join(parts)
    if rubrics:
        units.append({"number": len(units), "title": "The rubrics after the Catechism",
                      "content": "\n\n".join(rubrics)})
    return units


SMALL_WORDS = {"a", "an", "and", "as", "at", "by", "for", "from", "in", "of",
               "on", "or", "the", "to", "with"}


def title_case(caps):
    words = caps.lower().split()
    return " ".join(w if i and w in SMALL_WORDS else w[:1].upper() + w[1:]
                    for i, w in enumerate(words))


def gutenberg_text(raw):
    """archive.org's text view wraps the Gutenberg file in a page; the file
    itself is the one <pre>. Only what lies between Gutenberg's START and END
    markers is the book."""
    m = re.search(r"<pre>(.*?)</pre>", raw, re.S)
    if not m:
        raise SystemExit("no <pre> in the archive.org text view")
    text = html.unescape(m.group(1)).replace("\r\n", "\n")
    start = re.search(r"\*\*\* ?START OF TH(?:E|IS) PROJECT GUTENBERG EBOOK.*?\*\*\*",
                      text)
    end = re.search(r"\*\*\* ?END OF TH(?:E|IS) PROJECT GUTENBERG EBOOK", text)
    if not start or not end:
        raise SystemExit("Gutenberg START or END marker missing")
    return text[start.end():end.start()]


LESSON = re.compile(r"^LESSON ([A-Z-]+)\n([A-Z][^\n]*)$", re.M)
QUESTION = re.compile(r"^(\d+[a-z]?)\. Q\. ", re.M)
NOTE = re.compile(r"\{T\.N\.:[^}]*\}")


def parse_baltimore(text):
    """The lessons of a Baltimore Catechism: "LESSON FIRST" over its subject
    in capitals, then "1. Q. ..." and "A. ..." paragraphs. One unit per
    question, titled with its lesson and its printed number. The lessons end
    where the first capitals heading that is not a lesson begins (the morning
    prayers)."""
    first = LESSON.search(text)
    if not first:
        raise SystemExit("baltimore: no LESSON FIRST")
    body = text[first.start():]
    last = list(LESSON.finditer(body))[-1]
    stop = re.compile(r"^[A-Z][A-Z ,.'-]{6,}$", re.M).search(body, last.end())
    if not stop:
        raise SystemExit("baltimore: nothing after the last lesson")
    body = body[:stop.start()]
    if "{" in NOTE.sub("", body):
        raise SystemExit("baltimore: a brace in the lessons that is not a "
                         "transcriber's note")
    body = NOTE.sub("", body)

    units = []
    lessons = list(LESSON.finditer(body))
    for i, lesson in enumerate(lessons):
        name = f"Lesson {title_case(lesson[1])}: {title_case(lesson[2])}"
        end = lessons[i + 1].start() if i + 1 < len(lessons) else len(body)
        chunk = body[lesson.end():end]
        starts = list(QUESTION.finditer(chunk))
        if not starts:
            raise SystemExit(f"baltimore: {name} has no questions")
        if chunk[:starts[0].start()].strip():
            raise SystemExit(f"baltimore: text before the first question in {name}")
        for j, q in enumerate(starts):
            stop_at = starts[j + 1].start() if j + 1 < len(starts) else len(chunk)
            block = chunk[q.start():stop_at].strip()
            question, sep, answer = block.partition("\nA. ")
            if not sep:
                raise SystemExit(f"baltimore: Q. {q[1]} has no answer")
            question = re.sub(r"\s+", " ", question[len(q[1]) + 2:]).strip()
            paras = [re.sub(r"\s+", " ", p).strip()
                     for p in re.split(r"\n\s*\n", answer)]
            answer = "\n\n".join(p for p in paras if p)
            units.append({
                "number": int(re.match(r"\d+", q[1])[0]),
                "title": f"{name} \u2014 Q. {q[1]}",
                "content": f"{question}\n\nA. {answer}",
            })
    return units


PARSERS = {"anglican": parse_anglican, "baltimore": parse_baltimore}


def is_question(unit):
    return unit["title"].startswith("Question ") or " \u2014 Q. " in unit["title"]


def parse():
    records = []
    for work in WORKS:
        text = (CACHE / work["cache"]).read_text(encoding="utf-8")
        if work["parser"] == "anglican":
            assert_public_domain(text)
            text = correct(work["id"], text)
            units = parse_anglican(section(text, work["start"]))
        else:
            text = correct(work["id"], gutenberg_text(text))
            units = PARSERS[work["parser"]](text)
        asked = sum(1 for u in units if is_question(u))
        if asked != work["questions"]:
            raise SystemExit(f"{work['id']}: {asked} questions, expected "
                             f"{work['questions']}")
        chars = sum(len(u["content"]) for u in units)
        print(f"  {work['id']}: {asked} questions, {len(units)} units, "
              f"{chars:,} chars")
        records.append({**work["record"], "units": units})
    UNITS.parent.mkdir(parents=True, exist_ok=True)
    with open(UNITS, "w", encoding="utf-8") as handle:
        json.dump(records, handle, indent=2, ensure_ascii=False)
        handle.write("\n")
    print(f"\nWrote {UNITS.relative_to(ROOT)}")


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("command", choices=["fetch", "parse"])
    args = parser.parse_args()
    fetch() if args.command == "fetch" else parse()


if __name__ == "__main__":
    main()
