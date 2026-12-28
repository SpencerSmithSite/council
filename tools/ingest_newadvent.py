#!/usr/bin/env python3
"""Ingest the Church Fathers corpus from newadvent.org into structured records.

New Advent hosts the Schaff Ante-Nicene / Nicene and Post-Nicene Fathers
translations (1885-1900), which are public domain. Each work page carries an
"About this page" footer naming the translator and edition, so provenance is
recorded per source rather than assumed.

Three stages, each independently runnable:

    python3 tools/ingest_newadvent.py manifest        # index -> works list
    python3 tools/ingest_newadvent.py fetch --limit 5 # download to .cache/
    python3 tools/ingest_newadvent.py parse           # cached html -> units.json

Fetching is cached on disk and rate limited; re-runs cost nothing. Nothing here
touches assets/theology.db — `build_corpus.py` does that from units.json.
"""

import argparse
import html
import json
import re
import sys
import subprocess
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
from html_text import drop_inline_tags, tidy_punctuation  # noqa: E402
import units_file  # noqa: E402

ROOT = Path(__file__).resolve().parent.parent
CACHE = ROOT / ".cache" / "newadvent"
MANIFEST = ROOT / "tools" / "data" / "newadvent_manifest.json"
PARTS = ROOT / "tools" / "data" / "newadvent_parts.json"
UNITS = ROOT / "tools" / "data" / "newadvent_units.json"
WITHDRAWN = ROOT / "tools" / "data" / "withdrawn.json"
CREDITS = ROOT / "tools" / "data" / "newadvent_credits.json"

BASE = "https://www.newadvent.org/fathers/"
INDEX = BASE

# Polite: newadvent.org is a small volunteer-run site and robots.txt only
# disallows /cgi-bin/ and /tmp/. One request per second, identified.
USER_AGENT = units_file.USER_AGENT
DELAY_SECONDS = 1.0

# Ad slots interleaved with the text. Deliberately does NOT match
# <div class="pub">: that div holds the "About this page" provenance footer.
JUNK_DIV_RE = re.compile(
    r"<div[^>]*(?:CMtag|catholicadnet)[^>]*>.*?</div>",
    re.S | re.I,
)

# Works whose extracted text falls below this are stubs, not text.
#
# It was 1,200, and it was doing two jobs: rejecting stubs, and catching the
# contents pages that [is_hub] was failing to recognise. Now that the hub check
# works — it runs first, on the links alone, and no longer needs the page to be
# textless — this only has the first job, and 1,200 was too high for it. The
# surviving fragment of Quadratus, the earliest Christian apology there is, is
# 853 characters, and was dropped by it. At 500 that one work is admitted and
# nothing else in the manifest changes.
MIN_WORK_CHARS = 500

# The same floor applied to a *part* throws away real text. Basil's letter 13
# runs to 193 characters — "To Olympius. Your letter contained nothing but the
# charge that I write no letters" — and 111 of his 325 letters fell under 1,200
# and were dropped silently, so a work that looked fully expanded was missing a
# third of itself. A part is not a candidate hub (its parent already answered
# that), so the only thing this floor has to reject is a page of pure
# navigation chrome, which strips to nothing.
MIN_PART_CHARS = 80

# Paragraph-chunking target for works with no section headings.
CHUNK_TARGET_CHARS = 2500
TAG_RE = re.compile(r"<[^>]+>")
# A word written where a link was meant to open; see `clean_text`.
BOGUS_TAG_RE = re.compile(r"<(?=baptiz)", re.I)
WS_RE = re.compile(r"[ \t ]+")


def http_get(url):
    # Shelling out to curl rather than urllib: the python.org macOS build ships
    # without a CA bundle, so urllib fails cert verification out of the box.
    result = subprocess.run(
        [
            "curl", "--silent", "--show-error", "--fail",
            "--location", "--max-time", "30",
            "--user-agent", USER_AGENT,
            url,
        ],
        capture_output=True,
        text=True,
    )
    if result.returncode != 0:
        raise FetchError(f"curl exit {result.returncode}: {result.stderr.strip()}")
    return result.stdout


class FetchError(Exception):
    pass


def cached_get(url, cache_path):
    if cache_path.exists():
        return cache_path.read_text(encoding="utf-8"), True
    body = http_get(url)
    cache_path.parent.mkdir(parents=True, exist_ok=True)
    cache_path.write_text(body, encoding="utf-8")
    time.sleep(DELAY_SECONDS)
    return body, False


def clean_text(fragment, legacy=False):
    """HTML fragment -> plain text, entities resolved, whitespace normalised.

    `legacy` reproduces the text as it was extracted before inline tags were
    deleted rather than spaced. Only its *length* is used — see
    `units_from_paragraphs`.
    """
    if not legacy:
        # A handful of New Advent pages write the word itself where a link was
        # meant to open — "the apostles were <baptized, as Clement…" — and the
        # tag pattern then read everything up to the next ">" as a tag. Up to
        # a paragraph of text vanished each time (eleven passages, in Ephrem,
        # Aphrahat, Gregory Nazianzen and others). The stray bracket goes; the
        # word stays.
        fragment = BOGUS_TAG_RE.sub("", fragment)
    text = TAG_RE.sub(" ", fragment if legacy else drop_inline_tags(fragment))
    text = html.unescape(text)
    text = WS_RE.sub(" ", text)
    if not legacy:
        text = tidy_punctuation(text)
    return re.sub(r"\s*\n\s*", "\n", text).strip()


# --------------------------------------------------------------------------
# stage 1: manifest


def build_manifest():
    body, _ = cached_get(INDEX, CACHE / "index.html")

    # The index is a flat run of <p> blocks: an author in <strong>, then that
    # author's works as links to /fathers/NNNN.htm.
    works = []
    for block in re.split(r"<p[^>]*>", body):
        if "/fathers/" not in block:
            continue
        author_match = re.search(r"<strong>(.*?)</strong>", block, re.S)
        if not author_match:
            continue
        author_raw = clean_text(author_match.group(1))
        # "Athanasius" or "Aphraates (c. 280-367)"
        dates_match = re.search(r"\(([^)]*\d[^)]*)\)\s*$", author_raw)
        dates = dates_match.group(1) if dates_match else None
        author = re.sub(r"\s*\([^)]*\d[^)]*\)\s*$", "", author_raw).strip()

        for href, label in re.findall(
            r'href="(?:\.\./)?fathers/(\d+)\.htm"[^>]*>(.*?)</a>', block, re.S
        ):
            title = clean_text(label)
            if not title or title.lower() == author.lower():
                continue
            works.append(
                {
                    "id": href,
                    "url": f"{BASE}{href}.htm",
                    "title": title,
                    "author": author,
                    "author_dates": dates,
                }
            )

    # The index links some works more than once.
    seen, unique = set(), []
    for w in works:
        if w["id"] in seen:
            continue
        seen.add(w["id"])
        unique.append(w)

    MANIFEST.parent.mkdir(parents=True, exist_ok=True)
    MANIFEST.write_text(json.dumps(unique, indent=2) + "\n", encoding="utf-8")

    authors = {w["author"] for w in unique}
    print(f"{len(unique)} works by {len(authors)} authors -> {MANIFEST}")
    return unique


# --------------------------------------------------------------------------
# stage 1b: expand multi-part works
#
# The largest works — Chrysostom's homily series, Augustine's sermons, Cyprian's
# epistles — are not on one page. Their entry in the index is a hub linking to
# one page per homily/epistle/book, keyed by the parent id plus a two-digit
# part number (2001 -> 200101, 200102, …). Ingesting only the hubs would miss
# most of the corpus by volume.


def sub_links(work, body):
    """Part links on a hub page, in document order, de-duplicated.

    Restricted to ids that *extend* the work's own — 1201 owns 120101…120122 —
    because a page's body also links sideways to other works, and those are
    separate entries in the manifest already. Without the prefix test a stray
    cross-reference in a long work counts toward the hub threshold below.
    Requiring the id to be strictly longer excludes the page's link to itself.

    Part ids are not always numeric. Most works number their parts
    (`3202` → `3202001`), but some letter them: Gregory Nazianzen's letters are
    `3103a`, `3103b`, `3103c`, and Ephraim's Nisibene Hymns the same. A pattern
    matching digits only saw no parts on those pages, and since their contents
    pages are a few hundred characters they then failed the length floor too —
    so those works were **absent from the corpus entirely** rather than merely
    short.
    """
    start = body.find("</h1>")
    end = body.find("About this page")
    region = body[start if start >= 0 else 0 : end if end > 0 else len(body)]

    seen, links = set(), []
    for href, label in re.findall(
        r'href="(?:\.\./)?fathers/([0-9a-z]+)\.htm"[^>]*>(.*?)</a>', region, re.S
    ):
        if href in seen or len(href) <= len(work["id"]):
            continue
        if not href.startswith(work["id"]):
            continue
        seen.add(href)
        links.append((href, clean_text(label)))
    return links


def is_hub(work, body):
    """A hub is a page that links to two or more of its own parts.

    It used to also require the page to hold no text of its own, and that is
    what put summaries in the corpus where the works belong. New Advent gives
    a long work a contents page: for City of God, Augustine's argument for
    each of the 22 books; for Irenaeus and the Harmony of the Gospels, 28-32 KB
    of chapter titles. All of it parses as ordinary prose, so those works read
    as short-but-real and were never expanded — the app showed the summary of
    Book 1 where Book 1 should have been.

    A contents page is not evidence that a work is short. The links are, so
    they decide alone, and `parse_multipart` then takes the text from the parts
    and discards the hub body.

    The threshold was three, and a work in exactly two books therefore fell
    between the two paths — not a hub, and a contents page too short to survive
    [MIN_WORK_CHARS] as a flat work — so it was **absent from the corpus
    entirely**. Ten works went that way, including Tertullian's *Ad Nationes*,
    Augustine's *Soliloquies* and *Our Lord's Sermon on the Mount*, and Jerome
    *Against Jovinianus*. Two is safe now that [sub_links] only counts a page's
    own children: a child id cannot be a sideways reference to another work.
    """
    return len(sub_links(work, body)) >= 2


# Plural in a work's title -> what one of its parts is called. Most hub pages
# label their links usefully ("Book 3", "Letter 12"); Gregory the Great's
# Register of Letters labels all 420 of them with a bare number, which reaches
# the reader as a unit titled "1 — 1". The work's own title says what a part of
# it is, so this reads it off rather than inventing "Part 1".
PART_NOUNS = {
    "letters": "Letter", "homilies": "Homily", "sermons": "Sermon",
    "epistles": "Epistle", "orations": "Oration", "books": "Book",
    "tractates": "Tractate", "conferences": "Conference", "canons": "Canon",
    "discourses": "Discourse", "lectures": "Lecture", "treatises": "Treatise",
}


def part_noun(work_title):
    for word in reversed(re.findall(r"[A-Za-z]+", work_title)):
        noun = PART_NOUNS.get(word.lower())
        if noun:
            return noun
    return "Part"


def build_parts():
    works = json.loads(MANIFEST.read_text(encoding="utf-8"))
    parts = []

    for w in works:
        path = CACHE / f"{w['id']}.html"
        if not path.exists():
            continue
        body = path.read_text(encoding="utf-8")
        if not is_hub(w, body):
            continue
        noun = part_noun(w["title"])
        for order, (part_id, label) in enumerate(sub_links(w, body), 1):
            if re.fullmatch(r"\d+", label.strip()):
                label = f"{noun} {label.strip()}"
            parts.append(
                {
                    "id": part_id,
                    "url": f"{BASE}{part_id}.htm",
                    "title": label or f"{noun} {order}",
                    "order": order,
                    "parent_id": w["id"],
                    "parent_title": w["title"],
                    "author": w["author"],
                    "author_dates": w.get("author_dates"),
                }
            )

    PARTS.parent.mkdir(parents=True, exist_ok=True)
    PARTS.write_text(json.dumps(parts, indent=2) + "\n", encoding="utf-8")
    hubs = len({p["parent_id"] for p in parts})
    print(f"{hubs} multi-part works -> {len(parts)} parts -> {PARTS}")


# --------------------------------------------------------------------------
# stage 2: fetch


def fetch(limit=None, only=None, parts=False):
    source = PARTS if parts else MANIFEST
    works = json.loads(source.read_text(encoding="utf-8"))
    if only:
        works = [w for w in works if w["id"] in only]
    if limit:
        works = works[:limit]

    fetched = cached = failed = 0
    for i, w in enumerate(works, 1):
        try:
            _, was_cached = cached_get(w["url"], CACHE / f"{w['id']}.html")
            cached += was_cached
            fetched += not was_cached
        except FetchError as e:
            print(f"  FAILED {w['id']} {w['title'][:40]}: {e}", file=sys.stderr)
            failed += 1
        if i % 25 == 0:
            print(f"  {i}/{len(works)} ({fetched} fetched, {cached} cached)")

    print(f"done: {fetched} fetched, {cached} already cached, {failed} failed")


# --------------------------------------------------------------------------
# stage 3: parse


def parse_provenance(body):
    """Pull translator/edition out of the 'About this page' footer."""
    idx = body.find("About this page")
    if idx < 0:
        return {}
    tail = clean_text(body[idx : idx + 900])
    source = re.search(r"Source\.\s*(.*?)(?:Contact information|$)", tail, re.S)
    if not source:
        return {}
    text = WS_RE.sub(" ", source.group(1)).strip()
    # Stop at the clause boundary, not the first period — translators are
    # routinely cited by initials ("S.D.F. Salmond").
    translator = re.search(r"Translated by (.+?)\.\s+(?:From|Edited|Revised|$)", text)
    edition = re.search(r"From (.+?)\.\s*(?:Edited|Revised|\()", text)
    year = re.search(r"\b(1[6-9]\d\d)\b", text)
    return {
        "citation": text[:400],
        "translator": translator.group(1).strip() if translator else None,
        "edition": edition.group(1).strip() if edition else None,
        "year": int(year.group(1)) if year else None,
    }


# Site furniture that sits inside the content region. The previous corpus
# ingested this verbatim as though it were patristic text.
CHROME_RE = re.compile(
    r"Please help support the mission of New Advent"
    r"|Includes the Catholic Encyclopedia"
    r"|Copyright\s*©"
    r"|Get the full contents of this website",
    re.I,
)


def paragraphs_of(fragment, with_legacy_length=False):
    kept = []
    for p in re.split(r"</?p[^>]*>", fragment):
        text = clean_text(p)
        if len(text) > 1 and not CHROME_RE.search(text):
            kept.append((text, len(clean_text(p, legacy=True)))
                        if with_legacy_length else text)
    return kept


def units_from_sections(region):
    """Preferred shape: one unit per <h2> section heading."""
    units = []
    for section in re.split(r"<h2[^>]*>", region)[1:]:
        parts = section.split("</h2>", 1)
        if len(parts) != 2:
            continue
        heading, rest = parts
        heading = clean_text(heading)
        if heading.lower().startswith("about this page"):
            continue

        content = "\n\n".join(paragraphs_of(rest))
        if not content.strip():
            continue

        # Headings are numbered in the source: "12. On the resurrection..."
        number_match = re.match(r"^(\d+)\.?\s*", heading)
        units.append(
            {
                "number": int(number_match.group(1)) if number_match else None,
                "title": heading[:300],
                "content": content,
            }
        )
    return units


def units_from_paragraphs(region, work_title):
    """Fallback: some works are a flat run of <p> with no section headings.

    Group paragraphs into units of roughly CHUNK_TARGET_CHARS, never splitting
    a paragraph, so passages stay coherent for both reading and retrieval.
    """
    units, chunk, size = [], [], 0

    def flush():
        if not chunk:
            return
        # These texts are usually numbered in the translation ("1. The true
        # Thesaurus…"); prefer the author's own numbering over an invented one.
        number_match = re.match(r"^(\d+)\.\s", chunk[0])
        number = int(number_match.group(1)) if number_match else len(units) + 1
        units.append(
            {
                "number": number,
                "title": f"{work_title} — {number}",
                "content": "\n\n".join(chunk),
            }
        )

    # Measured at the length each paragraph had before inline tags stopped
    # leaving a space behind. The cleaner text is about 1% shorter, and
    # measuring that instead moves the boundary between units in 18 works —
    # and a unit boundary is what a reader's highlights and notes hang on.
    # Grouping by the old length keeps every unit where it was, so the
    # corrected text can replace the old in place.
    for para, legacy_length in paragraphs_of(region, with_legacy_length=True):
        chunk.append(para)
        size += legacy_length
        if size >= CHUNK_TARGET_CHARS:
            flush()
            chunk, size = [], 0
    flush()
    return units


def parse_work(work, body, minimum=MIN_WORK_CHARS):
    """Split a work page into content units.

    Provenance is read before the ad-stripping pass, since the footer lives in
    a div adjacent to the ad slots.

    `minimum` is what counts as too little text to be a work at all. It is
    lowered to [MIN_PART_CHARS] for the parts of a multi-part work, where short
    really does mean short.
    """
    provenance = parse_provenance(body)
    body = JUNK_DIV_RE.sub(" ", body)

    # Content ends at the "About this page" footer; everything before the first
    # heading is site navigation.
    end = body.find("About this page")
    if end < 0:
        end = len(body)

    # Region starts after the <h1> title so nothing before it is lost; site
    # navigation sits above that.
    title_end = body.find("</h1>")
    start = title_end + 5 if 0 <= title_end < end else 0
    region = body[start:end]

    # Prefer section headings, but only when the work actually uses them
    # throughout. Some pages carry a single stray <h2> over a long flat body —
    # trusting it would silently discard everything before that heading.
    units = units_from_sections(region)
    section_chars = sum(len(u["content"]) for u in units)
    region_chars = sum(len(p) for p in paragraphs_of(region))

    if len(units) < 3 or section_chars < region_chars * 0.6:
        units = units_from_paragraphs(region, work["title"])

    total = sum(len(u["content"]) for u in units)
    if not units or total < minimum:
        return None

    return {
        "work_id": work["id"],
        "url": work["url"],
        "title": work["title"],
        "author": work["author"],
        "author_dates": work.get("author_dates"),
        "provenance": provenance,
        "units": units,
    }


def parse_multipart(work, parts, absent):
    """Assemble a hub work from its fetched parts into one record. The parts
    that weren't fetched are added to `absent`, and without them there is no
    record: the rest would read as the whole work."""
    units, provenance = [], {}
    missing = [part for part in parts if not (CACHE / f"{part['id']}.html").exists()]
    if missing:
        absent.extend(f"{work['title']}, {part['title']}" for part in missing)
        return None

    for part in sorted(parts, key=lambda p: p["order"]):
        path = CACHE / f"{part['id']}.html"
        record = parse_work(
            part, path.read_text(encoding="utf-8"), minimum=MIN_PART_CHARS
        )
        if record is None:
            continue
        provenance = provenance or record["provenance"]
        for unit in record["units"]:
            # Keep the part label so "Homily 12" stays distinguishable once the
            # units are flattened into one source.
            title = unit["title"]
            if not title.startswith(part["title"]):
                title = f"{part['title']} — {title}"
            units.append({**unit, "title": title[:300], "part": part["title"]})

    if not units:
        return None

    return {
        "work_id": work["id"],
        "url": work["url"],
        "title": work["title"],
        "author": work["author"],
        "author_dates": work.get("author_dates"),
        "provenance": provenance,
        "units": units,
    }


def withdrawn_ids():
    """Manifest ids deliberately not in the corpus.

    The manifest stays a faithful record of what New Advent holds, so nothing
    is struck from it. Works taken out of the corpus on editorial grounds are
    named in `withdrawn.json` and skipped here instead — without this the next
    rebuild silently re-ingests them and undoes the decision.
    """
    if not WITHDRAWN.exists():
        return {}
    entries = json.loads(WITHDRAWN.read_text(encoding="utf-8"))["withdrawn"]
    return {e["id"]: e for e in entries}


def corrected_credits():
    """Manifest id -> the title and author it has wrong, and the right ones.

    The manifest keeps New Advent's own words, for the reason `withdrawn_ids`
    gives, so a wrong credit is named in `newadvent_credits.json` instead.
    Without it the next parse would bring the wrong name back.
    """
    entries = json.loads(CREDITS.read_text(encoding="utf-8"))["corrected"]
    return {e["id"]: e for e in entries}


def with_corrected_credit(record, corrections):
    """`record` under its right title and author.

    Done to the finished record, not to the work before it is parsed: a page with
    no headings has its units named after the work ("Excerpts — 4"), and those
    names are in the corpus and on readers' notes already.
    """
    entry = corrections.get(record["work_id"])
    if entry is None:
        return record
    held = {key: record[key] for key in entry["was"]}
    if held != entry["was"]:
        sys.exit(f"{CREDITS.name} corrects {entry['was']}, but New Advent's "
                 f"{record['work_id']} now says {held}. Look at it again.")
    return {**record, **entry["now"]}


def parse_all():
    works = json.loads(MANIFEST.read_text(encoding="utf-8"))

    excluded = withdrawn_ids()
    if excluded:
        before = len(works)
        works = [w for w in works if w["id"] not in excluded]
        print(f"skipping {before - len(works)} withdrawn works "
              f"(tools/data/withdrawn.json)")

    parts_by_parent = {}
    if PARTS.exists():
        for part in json.loads(PARTS.read_text(encoding="utf-8")):
            parts_by_parent.setdefault(part["parent_id"], []).append(part)

    corrections = corrected_credits()
    parsed, skipped, multipart = [], 0, 0
    absent, unparted = [], []

    for w in works:
        path = CACHE / f"{w['id']}.html"
        if not path.exists():
            absent.append(w["title"])
            continue

        body = path.read_text(encoding="utf-8")
        if w["id"] in parts_by_parent:
            record = parse_multipart(w, parts_by_parent[w["id"]], absent)
            multipart += record is not None
        elif is_hub(w, body):
            # Its page is a list of links to its parts. Read as the work itself,
            # that list would go in as the text.
            unparted.append(w["title"])
            continue
        else:
            record = parse_work(w, body)

        if record is None:
            skipped += 1
            continue
        parsed.append(with_corrected_credit(record, corrections))

    if unparted:
        sys.exit(f"{len(unparted)} works are in several parts that "
                 f"{PARTS.name} does not list: {', '.join(unparted[:8])}. Run "
                 f"`expand` again, then `fetch --parts`.")
    if absent:
        print(f"{len(absent)} pages not fetched, and so not here:")
        for title in absent[:20]:
            print(f"    {title}")
        if not units_file.fewer_allowed():
            sys.exit("Nothing was written. Run `fetch` again, or, if the site no "
                     "longer has them, parse with ALLOW_FEWER=1.")
    units_file.write(UNITS, parsed)

    total_units = sum(len(r["units"]) for r in parsed)
    chars = sum(len(u["content"]) for r in parsed for u in r["units"])
    with_prov = sum(1 for r in parsed if r["provenance"].get("translator"))
    print(f"parsed {len(parsed)} works ({multipart} multi-part), {skipped} unparseable")
    print(f"  {total_units} content units, {chars / 1e6:.1f}M chars")
    print(f"  {with_prov}/{len(parsed)} works have translator provenance")
    print(f"  -> {UNITS}")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    sub = parser.add_subparsers(dest="command", required=True)
    sub.add_parser("manifest")
    sub.add_parser("expand")
    f = sub.add_parser("fetch")
    f.add_argument("--limit", type=int)
    f.add_argument("--only", nargs="*")
    f.add_argument("--parts", action="store_true")
    sub.add_parser("parse")

    args = parser.parse_args()
    if args.command == "manifest":
        build_manifest()
    elif args.command == "expand":
        build_parts()
    elif args.command == "fetch":
        fetch(limit=args.limit, only=args.only, parts=args.parts)
    elif args.command == "parse":
        parse_all()


if __name__ == "__main__":
    main()
