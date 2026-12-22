#!/usr/bin/env python3
"""Ingest the Project Gutenberg shortlist: about 140 volumes, 40 shortlist entries.

Captain asked on 2026-12-20 for every work on "Project Gutenberg works Council
could add". They are official texts of a tradition, works by the writers a
tradition is defined by, and study aids (in scope since the ruling of the same
day). What was left out, and why, is in LEFT_OUT below so that nobody has to
work it out again.

    python3 tools/ingest_gutenberg_library.py fetch
    python3 tools/ingest_gutenberg_library.py parse            # every group
    python3 tools/ingest_gutenberg_library.py parse --group expositors_bible
    python3 tools/ingest_gutenberg_library.py report 38116     # how it was cut

`gutenberg_structure.py` does the reading. This file says what each book is,
on what ground it is in the public domain, and where it departs from the usual
layout. Units follow each book's own divisions, and are cut again only where a
division is too long to read as one passage.
"""

import argparse
import difflib
import json
import re
import subprocess
import sys
import time
from datetime import date
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))

import gutenberg_structure as structure  # noqa: E402
import ingest_gutenberg as gutenberg  # noqa: E402
from gutenberg_library_works import GROUPS, LEFT_OUT, WORKS  # noqa: E402,F401
from gutenberg_structure import MAX, SMALL, TOKEN  # noqa: E402

CACHE = gutenberg.ROOT / ".cache" / "gutenberg-library"
DATA = gutenberg.ROOT / "tools" / "data"

# Generic on purpose: the address says nothing about who is asking.
USER_AGENT = "corpus-text-fetcher/0.1 (offline reading library)"

# Front matter worth keeping when it stands before the table of contents.
AUTHORS_OWN = re.compile(
    r"^\W*(?:.{0,30}\b)?(?:preface|introduct|foreword|dedicat|to the reader|advertisement"
    r"|prefatory|preliminary|protest|petition|notice|prologue|summary|reader,|approbation"
    r"|episcopal address|life of|arguments)", re.I)
# Matter at the back that sells other books.
BOOKSELLING = re.compile(
    r"^\W*(?:the expositors?.?s?.? bible|(?:_|=)*(?:other )?works? (?:by|published)|by the (?:same|rev)"
    r"|.{0,40}(?:new york|publish(?:ers?|ed)|hodder|bungay|albemarle|general list|crown 8vo|fcap|8vo)"
    r"|now in press|dr\. moule.s comm|twenty-first thousand|a series of simple exp"
    r"|the survey of western|oxford: horace|end of|the end\W*$)", re.I)


class Missing(SystemExit):
    pass


def ids_of(work):
    return work["id"] if isinstance(work["id"], (list, tuple)) else [work["id"]]


def source_text(number):
    path = CACHE / f"{number}.txt"
    if not path.exists():
        raise Missing(f"missing {path}: run fetch first")
    text = path.read_text(encoding="utf-8-sig").replace("\r\n", "\n")
    gutenberg.assert_public_domain(text, number)
    return text


def fetch(works):
    CACHE.mkdir(parents=True, exist_ok=True)
    for number in sorted({n for w in works for n in ids_of(w)}):
        path = CACHE / f"{number}.txt"
        if path.exists():
            continue
        result = subprocess.run(
            ["curl", "-fsSL", "--max-time", "180", "--retry", "3", "-A", USER_AGENT,
             f"https://www.gutenberg.org/cache/epub/{number}/pg{number}.txt"],
            capture_output=True)
        if result.returncode != 0:
            print(f"  FAILED  {number}: curl exit {result.returncode}", file=sys.stderr)
            continue
        path.write_bytes(result.stdout)
        print(f"  fetched {number} ({len(result.stdout):,} bytes)")
        time.sleep(gutenberg.DELAY_SECONDS)


# --- one volume to divisions -------------------------------------------------

def volume(number, work, log):
    """The kept divisions of one ebook, and its footnotes."""
    body = gutenberg.body_of(source_text(number), number)
    body = re.split(r"^\W*End of (?:the |this )?Project Gutenberg", body, flags=re.M | re.I)[0]
    for old, new in work.get("replace", ()):
        body, count = re.subn(old, new, body, flags=re.M)
        if not count:
            raise SystemExit(f"{number}: nothing matches {old!r}")
        log.append(("replaced" if new else "removed", old[:60], count))
    if work.get("tables"):
        body, dropped = structure.tables(body)
        log.append(("diagrams left out", "", dropped))
    body = structure.without_apparatus(body, work.get("pages"), log)
    if work.get("references"):
        work["passages"] = passages(body)
    blocks = structure.blocks_of(body)
    if work.get("prepare"):
        blocks = getattr(READERS, work["prepare"])(blocks)
    blocks, notes, placed = structure.lift_footnotes(
        blocks, define=work.get("define", ("bracket", "word", "super")),
        mark=work.get("mark", "super" if "super" in work.get("define", ()) else "bracket"),
        heading_only=work.get("heading_only", ()))
    head = re.compile(work["head"]) if work.get("head") else None
    parts = structure.divisions(blocks, work.get("gap", 4), head, work.get("head_gap", 1))
    parts = keep(parts, work, log)
    return parts, notes


def letters(text):
    return re.sub(r"[^a-z0-9]", "", text.lower())


def passages(body):
    """The Scripture each sermon expounds, which only the contents names."""
    found = {}
    for start in re.finditer(r"^ *_?(?:CONTENTS|Contents|EXPOSITIONS OF HOLY SCRIPTURES?\b)", body, re.M):
        listing = body[start.end():start.end() + 9000]
        listing = re.sub(r"(?<=\n\n)[^(\n]+\n(?=\n)", "", listing)      # a Bible book's name
        listing = re.sub(r"\s+", " ", listing)
        for m in re.finditer(r"([^a-z()]{3,}?) ?\(((?:[1-3I]+\.? )?[A-Z][A-Za-z]+\.? [^()]*\d[^()]*)\)", listing):
            held = found.setdefault(letters(m.group(1)), [])
            if m.group(2).replace("--", "-") not in held:
                held.append(m.group(2).replace("--", "-"))
    return found


def keep(parts, work, log):
    """Drop the title page, the lists and the advertisements; log every one."""
    drop = re.compile(work["drop"], re.I) if work.get("drop") else None
    start = re.compile(work["start"], re.I) if work.get("start") else None
    stop = re.compile(work["stop"], re.I) if work.get("stop") else None
    hold = re.compile(work["keep"], re.I) if work.get("keep") else None

    def named(part):
        lead = part.printed or (part.blocks[0].text if part.blocks else "")
        return re.sub(r"\s+", " ", structure.plain(TOKEN.sub("", lead), "=+")).strip()

    names = [named(p) for p in parts]
    contents = next((i for i, n in enumerate(names)
                     if re.match(r"^\W*(?:the )?(?:table of )?contents\b", n, re.I)
                     and i < len(parts) * 0.6), None)
    if contents and max(p.size for p in parts[:contents]) > 6000:
        contents = None                        # the second half's, not the book's
    if start:
        begin = next((i for i, n in enumerate(names) if start.search(n)), None)
        if begin is None:
            raise SystemExit(f"{work['id']}: no division matches start {work['start']!r}")
    kept, ended, followed, runs_on = [], False, False, 0
    merge = re.compile(work["merge"], re.I) if work.get("merge") else None
    for i, (part, name) in enumerate(zip(parts, names)):
        why = None
        if hold and hold.search(name):
            pass
        elif ended or (stop and stop.search(name) and (not start or i > begin)):
            ended, why = True, "after the end"
        elif start and i < begin:
            why = "before the start"
        elif structure.NOT_THE_WORK.match(name) or (drop and drop.search(name)):
            why = "not the work"
        elif not start and contents is not None and i < contents and not (
                AUTHORS_OWN.search(name) and part.size > 250):
            why = "title page"
        elif not start and contents is None and i < 6 and part.size < 700 and not AUTHORS_OWN.search(name) \
                and not re.match(r"^(?:chap|part|book|letter|sermon|psalm|i\b)", name, re.I):
            why = "title page"
        elif i > len(parts) * 0.8 and BOOKSELLING.match(name) and not work.get("no_adverts"):
            ended, why = True, "bookseller's list"
        elif contents is not None and contents < i < contents + 8 and page_list(part):
            why = "contents list"
        if why:
            log.append((why, name[:70], part.size))
        elif followed and not (hold and hold.search(name)) and not work.get("first_line") and (
                not part.head or (merge and merge.search(name))):
            # Extra space inside a chapter, not the start of another.
            kept[-1].blocks.extend(part.head + part.blocks)
            runs_on += 1
        else:
            kept.append(part)
        followed = not why
    if runs_on:
        log.append(("untitled pieces joined to the chapter before", "", runs_on))
    return kept


def page_list(part):
    """A stretch of the contents that a gap cut off from its heading."""
    lines = [line for b in part.head + part.blocks for line in b.lines]
    return len(lines) > 2 and sum(bool(re.search(r"(?:\.{2,}|\s) ?\d{1,3}$|^\.{3,}", line))
                                  for line in lines) >= len(lines) * 0.4


# --- divisions to units ------------------------------------------------------

UNPARENTED = re.compile(r"^(?:appendi|note|conclu|epilogue|additional|postscript|supplement)", re.I)


def passage_for(title, known):
    if not known or not title:
        return None
    names = [letters(n) for n in (title, title.split(" — ")[-1], title.split(" — ")[0])]
    for name in names:
        if name in known:
            return known[name]
    for key in known:                          # a book's name run on before the first sermon
        if len(names[1]) > 9 and key.endswith(names[1]):
            return known[key]
    near = difflib.get_close_matches(names[1], known, 1, 0.88)    # a slip of the scanner's
    return known[near[0]] if near else None


def title_of(part, work):
    texts = [TOKEN.sub("", b.head) for b in part.head]
    title = structure.tidy_title(texts)
    for old, new in work.get("rename", ()):
        title = re.sub(old, new, title)
    title = re.sub(r"\s*\[Footnote:[^\]]*\]", "", title)
    passage = passage_for(title, work.get("passages"))
    if passage:
        title = f"{title} ({passage.pop(0) if len(passage) > 1 else passage[0]})"
    return re.sub(r"\.,? — ", " — ", title)


def bare_number(title):
    return bool(re.fullmatch(rf"(?:{structure.ROMAN}|\d+)[a-z]?", title.strip(". "), re.I))


def division_units(parts, notes, work):
    units, parent, waiting, spent, last = [], "", [], False, ""
    strip = work.get("strip", "=")
    names_following = re.compile(work["parent"]) if work.get("parent") else None
    items = re.compile(work["items"]) if work.get("items") else None
    subhead = re.compile(work["subhead"]) if work.get("subhead") else None
    for part in parts:
        title = title_of(part, work)
        aside = re.findall(r"\[Footnote:[^\]]*\]", " ".join(b.text for b in part.head))
        structure.with_heading_notes(part.head, part.blocks)
        paragraphs = structure.reader_text(part.blocks, strip)
        if aside and paragraphs:
            paragraphs[:0] = [structure.plain(a, strip) for a in aside]
        size = sum(map(len, paragraphs))
        if title and size < 60 and not work.get("flat"):
            # A heading alone: the name of what follows it.
            parent, spent = "" if same_name(title, work["title"]) else title, False
            waiting.extend(paragraphs)
            continue
        if not paragraphs:
            continue
        if waiting:
            paragraphs, waiting = waiting + paragraphs, []
        if UNPARENTED.match(title) or (title and same_name(title, work["title"])):
            parent = ""
        if parent and title and (same_kind(parent, title) or (
                spent and single_use(parent) and not any(re.match(k, title) for k in (*KINDS, r"\d")))):
            parent = ""
        if names_following and names_following.search(title):
            # A named series whose first member shares its heading.
            parent = ""
            series = re.sub(rf" — {structure.ROMAN}\.?$", "", title)
        else:
            series = None
        if work.get("first_line"):
            title, paragraphs = hymn(title, paragraphs, strip, part)
        name = title or work.get("untitled") or ""
        if bare_number(name) and not parent and last and not work.get("first_line"):
            name = under(last, name, ": ")
        elif name:
            last = name
        if parent and work.get("parents", True) and parent.lower() not in name.lower():
            name = under(parent, name, " — ")
            spent = True
            if work.get("parents") == "next":
                parent = ""
        name = name or opening(paragraphs)
        if len(name) > NAME:                   # the title will be cut: print it whole
            printed = structure.reader_text(part.head, strip)
            paragraphs = [*printed, *paragraphs]
            part.blocks[:0] = part.head
        if series:
            parent = series
        if items:
            units.extend(split_items(items, name, paragraphs))
        elif (size > MAX * 0.8 or work.get("always")) and not work.get("whole"):
            pieces = structure.sections(part.blocks, work.get("smallest", 1500), subhead)
            siblings = above([sub for sub, _ in pieces], name)
            for sub, blocks in pieces:
                inner = structure.reader_text(blocks, strip)
                if inner:
                    units.append([under(siblings, sub, ": ") if sub else name, inner])
        else:
            units.append([name, paragraphs])
    if waiting and units:
        units[-1][1].extend(waiting)
    return units


NAME = 160             # a unit's title is cut beyond this


def opening(paragraphs):
    """An untitled piece is known by its first words."""
    text = re.sub(r"\s+", " ", TOKEN.sub("", paragraphs[0]))
    return text if len(text) <= 60 else text[:60].rsplit(" ", 1)[0].rstrip(" ,;:—-") + "…"


def under(parent, name, joint):
    """A section's title with its chapter's. Where both will not fit, the
    chapter is reduced to its number, which is how it is cited anyway."""
    if not name:
        return parent
    if len(parent) + len(name) > NAME - 5:
        whole = parent
        steps = [re.match(r"^[^—:.]{1,24}(?=\.? ?[—:.]|$)", step) for step in re.split(r" — (?=Chap|Sect|Part|Book)", parent)]
        parent = ", ".join(step.group(0) for step in steps
                           if step and re.search(rf"\b(?:{structure.ROMAN}|\d+)$", step.group(0)))
        if not parent and len(name) < 40:      # "3" alone would name nothing
            parent = shorten(whole, NAME - 10 - len(name))
    return f"{parent}{joint}{name}" if parent else name


def single_use(parent):
    return bool(re.match(r"^(?:chap|letter|sermon|psalm|lecture)", parent, re.I)) or \
        " — Chap" in parent


KINDS = (r"Part [IVXLC]+\b", r"Section [IVXLC\d]+\b", r"[IVXLC]+\. ", r"[A-Z]\. ", r"\d+\. ")


def above(subs, name):
    """What a chapter's sections belong to. Its own title often runs on into
    the name of its first section ("Chapter I — I. Of Faith"), which is no part
    of the name of the second."""
    for kind in KINDS:
        if sum(bool(re.match(kind, sub)) for sub in subs) >= 1:
            found = re.search(rf"(?: — |\. |: )(?={kind})", name)
            if found:
                return name[:found.start()]
    return name


def same_kind(one, other):
    """"Chapter 5" does not belong to "Chapter 4", nor one epistle to another."""
    label = r"^(?:the )?(chapter|part|book|letter|sermon|lecture|section|appendix|psalm|note|prophet)\b"
    a, b = re.match(label, one, re.I), re.match(label, other, re.I)
    return bool(a and b and a.group(1).lower() == b.group(1).lower()) or \
        bool(re.search(r"\bepistle\b.* of ", one, re.I) and re.search(r"\bepistle\b.* of ", other, re.I))


def same_name(one, other):
    """Whether a heading only repeats the book's own name."""
    a, b = (set(re.findall(r"[a-z]{3,}", t.lower())) - {"the", "and", "for", "from", "vol"} for t in (one, other))
    return bool(a and b) and (len(a & b) / len(a) >= 0.6 or (
        len(a & b) >= 2 and len(a & b) / min(len(a), len(b)) >= 0.75))


def hymn(title, paragraphs, strip, part):
    """Hymns are found by their first line. The printed heading (a number, a
    Greek opening in English letters) stays with the text."""
    stanzas = [p for p in paragraphs if "\n" in p]
    if len(stanzas) * 2 < len([p for p in paragraphs if len(p) > 6]):
        return title or first_line(paragraphs), paragraphs
    line = first_line(stanzas)
    numbered = re.fullmatch(r"(\d+[a-z]?)(?: — (.*))?", title)
    if numbered:                           # the metre, "C. M.", stands under it
        return f"{numbered.group(1)}. {line}", \
            [f"{numbered.group(2)}."] * bool(numbered.group(2)) + paragraphs
    if "{" in title:
        printed = [structure.plain(TOKEN.sub("", b.text), strip) for b in part.head]
        return line, printed + paragraphs
    if bare_number(title):
        return line, [title, *paragraphs]
    return (f"{title}: {line}" if title else line), paragraphs


def split_items(pattern, name, paragraphs):
    """A catechism's lesson into its questions. The question stays in the text:
    the unit's title only repeats it."""
    units = [[name, []]]
    for text in paragraphs:
        found = pattern.match(TOKEN.sub("", text))
        if found:
            asked = re.sub(r"\s+", " ", found.group(2)).strip()
            units.append([f"{name} — Question {found.group(1)}: {asked}", []])
        units[-1][1].append(text)
    return [u for u in units if u[1]]


def first_line(paragraphs):
    for text in paragraphs:
        text = TOKEN.sub("", text)
        for line in text.split("\n"):
            if re.search(r"[a-z]{3}", line) and not line.startswith(("{", "(")):
                return line.strip(" ,;:.—-\"“”'‘’")[:90]
    return ""


def shorten(title, limit=NAME + 15):
    title = re.sub(r"\s+", " ", title).strip()
    if len(title) <= limit:
        return title
    return title[:limit].rsplit(" ", 1)[0].rstrip(" ,;:—-") + "…"


def finish(units, notes, strip="=+", small=None):
    """Join slivers to a neighbour, cut to size, number and name."""
    notes.text = [structure.plain(text, strip) for text in notes.text]
    if small is None:
        small = SMALL
    joined = []
    for title, paragraphs in units:
        size = sum(map(len, paragraphs))
        if joined and joined[-1][2]:            # the one before was a sliver
            before = joined.pop()
            paragraphs = [before[0], *before[1], *paragraphs] if before[0] != title else \
                [*before[1], *paragraphs]
            size += sum(map(len, before[1]))
        joined.append([title, paragraphs, size < small])
    if len(joined) > 1 and joined[-1][2]:
        title, paragraphs, _ = joined.pop()
        joined[-1][1].extend([title, *paragraphs])
    result = []
    for title, paragraphs, _ in joined:
        parts = structure.pack(paragraphs, notes)
        for i, content in enumerate(parts, 1):
            name = shorten(title)
            if len(parts) > 1:
                name = f"{shorten(title, 165)} ({i} of {len(parts)})"
            result.append({"number": len(result) + 1, "title": name, "content": content})
    return result


# --- whole works -------------------------------------------------------------

def rights_for(work):
    """The ground each work stands on, checked against today's cutoff."""
    cutoff = date.today().year - 95
    published = work["published"]
    if published >= cutoff and not work.get("not_renewed"):
        raise SystemExit(f"{work['id']}: published {published}, not before {cutoff}: refusing")
    ground = work.get("not_renewed") or (
        f"{work.get('basis') or f'published {published}'}, before the US cutoff of publication "
        f"plus 95 years")
    return (f"Public domain in the US: {ground}; Project Gutenberg's collection "
            f"statement agrees")


def assert_printed(work):
    """A date we claim the book prints must be in the file."""
    for number, *lines in [(ids_of(work)[0], *work.get("printed", ()))]:
        text = re.sub(r"\s+", " ", source_text(number))
        missing = [line for line in lines if line not in text]
        if missing:
            raise SystemExit(f"{number}: the file does not print {missing}")


def parse_work(work, log=None):
    log, work = [] if log is None else log, dict(work)
    assert_printed(work)
    reader = getattr(READERS, work["reader"]) if work.get("reader") else None
    units = []
    for number in ids_of(work):
        if reader:
            units.extend(reader(number, work, log))
            continue
        parts, notes = volume(number, work, log)
        cut = finish(division_units(parts, notes, work), notes, work.get("strip", "="), work.get("sliver"))
        lost = [i for i in range(len(notes.text)) if i not in notes.used]
        if lost:
            log.append(("unplaced notes", ", ".join(
                f"[{notes.label[i]}] {notes.text[i][:40]}" for i in lost[:4]), len(lost)))
        units.extend(cut)
    for i, unit in enumerate(units, 1):
        unit["number"] = i
        if work.get("capitals"):
            unit["title"] = re.sub(r"\b(?![IVXLCDM]+\b)[A-Z][A-Z’']{2,}\b", lambda m: m[0].capitalize(), unit["title"])
            unit["title"] = re.sub(r"\bfarther Appeal", "Farther Appeal", unit["title"])
        for old, new in work.get("retitle", ()):
            unit["title"] = re.sub(old, new, unit["title"])
    check_units(work, units)
    main = ids_of(work)[0]
    ebooks = ", ".join(str(n) for n in ids_of(work))
    return {
        "title": work["title"], "author": work["author"], "date": work["date"],
        "tradition": work["tradition"], "kind": work["kind"],
        "url": f"https://www.gutenberg.org/ebooks/{main}",
        "rights": rights_for(work), "translator": work.get("translator"),
        "collection": f"Project Gutenberg eBook{'s' if len(ids_of(work)) > 1 else ''} {ebooks}",
        "notes": work.get("notes"), "units": units,
    }


BOILERPLATE = re.compile(r"project gutenberg|gutenberg\.org|pgdp\.net|distributed proofread", re.I)


def check_units(work, units):
    label = f"{work['id']} {work['title'][:40]}"
    if not units:
        raise SystemExit(f"{label}: no units")
    for unit in units:
        if len(unit["content"]) > MAX:
            raise SystemExit(f"{label}: {unit['title']!r} is {len(unit['content'])} characters")
        if not re.search(r"\w", unit["content"]):
            raise SystemExit(f"{label}: {unit['title']!r} is empty")
        if BOILERPLATE.search(unit["content"]) or BOILERPLATE.search(unit["title"]):
            raise SystemExit(f"{label}: Gutenberg's own words in {unit['title']!r}")
        if TOKEN.search(unit["content"]) or "\ue000" in unit["content"]:
            raise SystemExit(f"{label}: a footnote token was left in {unit['title']!r}")


import gutenberg_library_readers as READERS  # noqa: E402


def parse(groups):
    for group in groups:
        records = []
        for work in WORKS:
            if work["group"] != group:
                continue
            record = parse_work(work)
            records.append(record)
            print(f"  {ids_of(work)[0]:<6} {record['title'][:62]:<64} {len(record['units']):>5} units "
                  f"{sum(len(u['content']) for u in record['units']):>10,} chars")
        path = DATA / f"{group}_units.json"
        path.write_text(json.dumps(records, indent=2, ensure_ascii=False) + "\n", encoding="utf-8")
        print(f"-> {path.name}: {len(records)} works, "
              f"{sum(len(r['units']) for r in records):,} units, "
              f"{path.stat().st_size / 1e6:.1f} MB\n")


def report(numbers, limit):
    for work in WORKS:
        if not set(map(str, ids_of(work))) & set(numbers):
            continue
        log = []
        record = parse_work(work, log)
        units = record["units"]
        sizes = [len(u["content"]) for u in units]
        raw = sum(len(source_text(n)) for n in ids_of(work))
        print(f"\n=== {ids_of(work)} {record['title']} | {len(units)} units, {sum(sizes):,} chars "
              f"({100 * sum(sizes) // raw}% of file), min {min(sizes)}, max {max(sizes)}")
        for why, name, size in log:
            print(f"    - {why}: {name} <{size}>")
        shown = []
        for u in units:
            name = re.sub(r" \((\d+) of (\d+)\)$", "", u["title"])
            if shown and shown[-1][0] == name:
                shown[-1][1] += 1
            else:
                shown.append([name, 1, len(u["content"])])
        odd = [n for n, _, _ in shown if n == record["title"] or len(n) > 150]
        if odd:
            print(f"    - {len(odd)} units named only by the book, or very long: {odd[:3]}")
        half = limit // 2
        lines = shown if len(shown) <= limit else [*shown[:half], ["…", 0, 0], *shown[-half:]]
        print("    " + " | ".join(f"{n}{f' x{c}' if c > 1 else ''}<{s}>" for n, c, s in lines))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("command", choices=["fetch", "parse", "report"])
    parser.add_argument("ids", nargs="*")
    parser.add_argument("--group", choices=GROUPS)
    parser.add_argument("--limit", type=int, default=40)
    args = parser.parse_args()
    if args.command == "fetch":
        fetch(WORKS)
    elif args.command == "parse":
        parse([args.group] if args.group else GROUPS)
    else:
        report(args.ids, args.limit)


if __name__ == "__main__":
    main()
