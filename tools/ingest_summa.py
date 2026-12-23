#!/usr/bin/env python3
"""Ingest the Summa Theologiae from New Advent.

The largest single gain available to this corpus. Aquinas is the central
figure of medieval theology and the corpus holds none of him: the only entry
under his name was an unsourced seven-unit abridgement, removed when the
unprovenanced legacy sources were pruned. New Advent hosts the complete English
translation at `/summa/`, a section the existing `ingest_newadvent.py` never
touched — it only ever walked `/fathers/`.

**Checked before trusting it.** `/summa/1001.htm` returns the article itself —
objections, *sed contra*, "I answer that", and the replies — not a chapter
index. That check is not ceremonial: two sources already in this corpus turned
out to hold New Advent index pages rather than text, and one of them was very
nearly kept because it was the same size as the abridgement it replaced.

Numbering is `<part><question>` with the question zero-padded to three digits,
verified at both ends of every part rather than assumed from the first:

    1001–1119  Prima Pars                 119 questions
    2001–2114  Prima Secundae Partis      114
    3001–3189  Secunda Secundae Partis    189
    4001–4090  Tertia Pars                 90
    5001–5099  Supplementum                99

611 pages. Past the end of a part the site serves its home page rather than a
404, so a run that silently walked off the end would collect the same page many
times over; the parser refuses anything without articles.

Units are **articles**, not questions. An article is the atomic argument and
the way Aquinas is actually cited — ST I, q.1, a.3 — so it is both the right
retrieval granularity and the right thing for a citation to name.

    python3 tools/ingest_summa.py fetch
    python3 tools/ingest_summa.py parse
"""

import argparse
import html
import json
import re
import sys
import time
from collections import Counter
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
from html_text import drop_inline_tags, tidy_punctuation  # noqa: E402
import units_file  # noqa: E402

ROOT = Path(__file__).resolve().parent.parent
CACHE = ROOT / ".cache" / "summa"
UNITS = ROOT / "tools" / "data" / "summa_units.json"

USER_AGENT = (
    "council-research/0.1 (offline theology corpus; "
    "contact via github SpencerSmithSite/council)"
)

# robots.txt disallows only /cgi-bin/ and /tmp/ and sets no crawl delay. One
# second anyway: 611 pages is not a load worth imposing quickly.
DELAY_SECONDS = 1.0

PARTS = [
    (1, "Prima Pars", 119, "Summa Theologiae: Prima Pars"),
    (2, "Prima Secundae", 114, "Summa Theologiae: Prima Secundae"),
    (3, "Secunda Secundae", 189, "Summa Theologiae: Secunda Secundae"),
    (4, "Tertia Pars", 90, "Summa Theologiae: Tertia Pars"),
    (5, "Supplementum", 99, "Summa Theologiae: Supplementum"),
]

# The question number and title come from the page's <h1>, not its <title>.
#
# New Advent's <title> is malformed on any page whose question title contains
# double quotes — Q120 "Epikeia" ships as `<head><name=""Epikeia" or equity
# (Secunda Secundae Partis, Q. 120)">`, with no title element at all. Three
# questions were silently dropped that way, and the run still looked like a
# success because the other 608 parsed.
#
# The <h1> is well-formed on those pages, and carries the question number,
# which is a stronger check than the part name ever was: it confirms the page
# is the question that was actually asked for.
QUESTION_RE = re.compile(
    r"<h1[^>]*>\s*Question\s+(\d+)\.\s*(.*?)\s*</h1>", re.S | re.I)
# Headings are "<h2 id="article3">Article 3. Whether ...?</h2>". Anchoring on
# the id rather than on the visible text keeps the summary list of article
# titles at the top of each page — which uses the same words inside <li><a> —
# from being mistaken for the articles themselves.
ARTICLE_RE = re.compile(
    r'<h2[^>]*id="article\d+"[^>]*>\s*(Article\s+\d+\..*?)</h2>', re.S | re.I)
TAG_RE = re.compile(r"<[^>]+>")
WS_RE = re.compile(r"[ \t\r\f\v]+")

# New Advent's page furniture, which sits inside the body and is not Aquinas.
FURNITURE = re.compile(
    r"Copyright © |Kevin Knight|Home\s+Encyclopedia|Contact us|ADVERTISEMENT")
# Words the menu shares with the text. "The Fathers of the Church" is how St.
# Thomas names them too, and looking for it anywhere in a line, in any case,
# dropped whole paragraphs of his. In the menu it is all there is.
MENU = re.compile(r"\W*(?:New Advent|Fathers of the Church|Home|Summa|Bible|"
                  r"Library|Encyclopedia)\W*(?:\s+(?:New Advent|Fathers of the "
                  r"Church|Home|Summa|Bible|Library|Encyclopedia)\W*)*", re.I)

# Every page says which edition it is. The first of the two years is the one
# that counts: the reprint of 1947 is only where the site took its copy from.
EDITION = re.compile(r"Second\s+and\s+Revised\s+Edition,\s+1920")
RIGHTS = ("Public domain in the US: translated by the Fathers of the English "
          "Dominican Province, Second and Revised Edition, 1920, as the page "
          "states")


def page_id(part, question):
    return f"{part}{question:03d}"


def url_for(part, question):
    return f"https://www.newadvent.org/summa/{page_id(part, question)}.htm"


def fetch_all():
    CACHE.mkdir(parents=True, exist_ok=True)
    fetched = cached = 0

    for part, _, count, _ in PARTS:
        for question in range(1, count + 1):
            path = CACHE / f"{page_id(part, question)}.htm"
            if path.exists():
                cached += 1
                continue
            result = units_file.download(
                ["curl", "-fsSL", "--max-time", "60", "-A", USER_AGENT,
                 url_for(part, question)], path)
            if result.returncode != 0:
                print(f"  FAILED {page_id(part, question)}: "
                      f"curl exit {result.returncode}", file=sys.stderr)
            else:
                fetched += 1
            time.sleep(DELAY_SECONDS)
        print(f"  {PARTS[part - 1][1]}: done")

    print(f"fetched {fetched}, already cached {cached}")


def clean(fragment):
    text = html.unescape(TAG_RE.sub(" ", drop_inline_tags(fragment)))
    text = tidy_punctuation(WS_RE.sub(" ", text))
    return re.sub(r"\s*\n\s*", "\n", text).strip()


def wrong_articles(body, articles, held=0):
    """What is wrong with the articles found on a page, or None if they are whole.

    Every question's articles run 1, 2, 3 to its last, in that order and each
    once. A page cut before its last heading still reads that way, so it is held
    to what else says how many there are: the list of them at its top, where it
    has one, and the count in the units file already reviewed (`held`). Only the
    list: the articles themselves link to others, by number alone, and one
    that names Article 72 doesn't promise 72 articles.
    """
    got = [a["article"] for a in articles]
    headings = list(ARTICLE_RE.finditer(body))
    headed = [int(re.match(r"Article\s+(\d+)", clean(m.group(1))).group(1))
              for m in headings]
    top = body[:headings[0].start()] if headings else body
    listed = [int(n) for n in re.findall(r'href="#article(\d+)"', top, re.I)]
    expected = list(range(1, max([held, *headed, *listed]) + 1))
    if got == headed == expected:
        return None
    absent = [n for n in expected if n not in got]
    if absent:
        return f"article {', '.join(map(str, absent))} is missing"
    return f"its articles run {', '.join(map(str, headed))}"


def held_articles(path):
    """{(part title, question): articles} in a units file already reviewed."""
    if not path.exists():
        return {}
    return Counter(
        (document["title"], int(re.match(r"Q(\d+) A\d+\.", unit["title"]).group(1)))
        for document in json.loads(path.read_text(encoding="utf-8"))
        for unit in document["units"])


def parse_page(body, part_name, question):  # noqa: ARG001
    """One question page -> its articles.

    The article text is the span between one bold `Article N.` heading and the
    next, which avoids having to model New Advent's surrounding markup at all.
    """
    heading = QUESTION_RE.search(body)
    if heading is None:
        return None, []

    # Past the end of a part the site serves its home page rather than a 404.
    # Requiring the page to announce the question that was asked for is what
    # stops a run walking off the end and recording the same page ninety times.
    if int(heading.group(1)) != question:
        return None, []

    question_title = clean(heading.group(2))

    matches = list(ARTICLE_RE.finditer(body))
    articles = []
    for index, match in enumerate(matches):
        stop = matches[index + 1].start() if index + 1 < len(matches) else len(body)
        title = clean(match.group(1))
        text = clean(body[match.end():stop])

        # Drop the trailing page furniture on the last article.
        lines = [line for line in text.split("\n")
                 if line.strip() and not FURNITURE.search(line)
                 and not MENU.fullmatch(line)]
        text = "\n".join(lines).strip()
        if len(text) < 200:
            continue

        number = re.match(r"Article\s+(\d+)", title)
        articles.append({
            "article": int(number.group(1)) if number else index + 1,
            "title": title,
            "content": text,
        })

    return question_title, articles


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("command", choices=["fetch", "parse"])
    args = parser.parse_args()

    if args.command == "fetch":
        fetch_all()
        return

    documents, incomplete = [], []
    held = held_articles(UNITS)
    for part, part_name, count, source_title in PARTS:
        units, sequence, skipped = [], 0, []

        for question in range(1, count + 1):
            path = CACHE / f"{page_id(part, question)}.htm"
            if not path.exists():
                skipped.append(question)
                continue

            body = path.read_text(encoding="utf-8", errors="replace")
            if not EDITION.search(TAG_RE.sub(" ", body)):
                sys.exit(f"REFUSED {page_id(part, question)}: the page does not "
                         f"say it is the edition of 1920, which is what puts the "
                         f"translation in the public domain")
            question_title, articles = parse_page(body, part_name, question)
            if not articles:
                skipped.append(question)
                continue
            wrong = wrong_articles(body, articles, held.get((source_title, question), 0))
            if wrong:
                incomplete.append(f"{part_name}, question {question}: {wrong}")

            for article in articles:
                sequence += 1
                units.append({
                    "number": sequence,
                    # Cited as ST I, q.1, a.3, so the citation should read that
                    # way rather than as an opaque sequence number.
                    "title": f"Q{question} A{article['article']}. "
                             f"{article['title'].split('.', 1)[-1].strip()}",
                    "content": f"{question_title}\n\n{article['content']}",
                })

        chars = sum(len(u["content"]) for u in units)
        print(f"{source_title:38} {len(units):5} articles  {chars / 1e6:6.2f} M"
              f"{'  skipped ' + str(len(skipped)) if skipped else ''}")
        incomplete += [f"{part_name}, question {question}: no articles" for question in skipped]

        documents.append({
            "title": source_title,
            "date": "1265-1274",
            "tradition": "Catholic",
            "kind": "Treatise",
            "url": "https://www.newadvent.org/summa/",
            "rights": RIGHTS,
            "collection": "New Advent",
            "author": "Thomas Aquinas",
            "editor": "",
            "units": units,
        })

    # All 611 questions have articles, and each question's are numbered without a
    # gap, so there is no exception to make. ALLOW_FEWER is about a text that was
    # trimmed on purpose; it does not let a part of the Summa go missing.
    if incomplete:
        for line in incomplete[:20]:
            print(f"    {line}", file=sys.stderr)
        sys.exit(f"REFUSED: {len(incomplete)} questions are missing, incomplete or out of order. "
                 f"Nothing was written. Run fetch again; if a page is wrong, delete "
                 f"it from {CACHE} first.")

    units_file.write(UNITS, documents)
    print(f"\nWrote {UNITS}")


if __name__ == "__main__":
    main()
