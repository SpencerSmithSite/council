"""Readers for the Gutenberg books that are not simply chapters.

Dictionaries, a gazetteer printed as a table, a harmony printed in columns,
and the volumes of Luther's Works from which only some pieces are taken. Each
reader takes (ebook number, work, log) and returns units; `ingest_gutenberg_
library.py` checks them the same way as every other book's.
"""

import bisect
import re

import gutenberg_structure as structure
import ingest_gutenberg as gutenberg
import ingest_gutenberg_library as library
from gutenberg_structure import MAX, SMALL, TOKEN


def book_blocks(number, work, log):
    body = gutenberg.body_of(library.source_text(number), number)
    if work.get("tables"):
        body, dropped = structure.tables(body)
        log.append(("diagrams left out", "", dropped))
    body = structure.without_apparatus(body, work.get("pages"), log)
    return structure.blocks_of(body)


def notes_after_chapters(blocks):
    """Teresa's notes stand unheaded at the end of each chapter, numbered "1."
    exactly as her own paragraphs are. What tells them apart is the gap: two
    blank lines before the list, and one between its members."""
    edges = [i for i, b in enumerate(blocks) if b.gap >= 3] + [len(blocks)]
    for start, end in zip(edges, edges[1:]):
        lists = [i for i in range(start + 1, end)
                 if blocks[i].gap == 2 and re.match(r"\d+\. ", blocks[i].text)]
        body_starts = next((i for i in range(start + 1, end) if len(blocks[i].text) > 200), start)
        # Several lists can follow in one division (the Relations): each runs
        # until the next gap of two.
        for i in lists:
            if i <= body_starts or not re.match(r"1\. ", blocks[i].text):
                continue
            marked = any("[1]" in b.text for b in blocks[start:i])
            if not marked:
                continue
            for j in range(i, end):
                if j > i and blocks[j].gap >= 2 and not re.match(r"\d+\. ", blocks[j].text):
                    break
                blocks[j].text = re.sub(r"^(\d+)\. ", r"[\1] ", blocks[j].text)
    return blocks


# --- dictionaries ------------------------------------------------------------

def sort_key(word):
    return re.sub(r"[^a-z]", "", word.lower().replace("æ", "ae").replace("œ", "oe")
                  .replace("é", "e").replace("ë", "e"))


def in_order(candidates):
    """The longest run of candidates in alphabetical order. A capitalised line
    inside an article ("CANONS OF 1603") is out of its place in the alphabet,
    which is how it is told from a headword."""
    tails, tail_at, before = [], [], [None] * len(candidates)
    for i, (_, key) in enumerate(candidates):
        place = bisect.bisect_right(tails, key)
        before[i] = tail_at[place - 1] if place else None
        if place == len(tails):
            tails.append(key)
            tail_at.append(i)
        else:
            tails[place], tail_at[place] = key, i
    chosen, i = [], tail_at[-1] if tail_at else None
    while i is not None:
        chosen.append(candidates[i][0])
        i = before[i]
    return set(chosen)


def dictionary(number, work, log):
    blocks = book_blocks(number, work, log)
    begin = next(i for i, b in enumerate(blocks) if b.text.startswith(work["first"])
                 and len(b.text) > 40)
    last = re.compile(work["last_page"])
    end = next((i for i in range(begin + 100, len(blocks)) if last.match(blocks[i].text)),
               len(blocks))
    front, back = blocks[:begin], blocks[end:]
    log.append(("before the first headword", front[0].text[:60] if front else "", sum(len(b.text) for b in front)))
    log.append(("after the last page", back[0].text[:60] if back else "", sum(len(b.text) for b in back)))
    blocks, notes, _ = structure.lift_footnotes(blocks[begin:end] + [
        b for b in blocks[end:] if re.match(r"^Footnote|^\[Footnote", b.text)],
        define=("word",))

    pattern = re.compile(work["headword"])
    found = []
    for i, block in enumerate(blocks):
        match = pattern.match(structure.plain(TOKEN.sub("", block.text), "="))
        if match and len(match.group(1).strip()) > 1:
            word = re.sub(r"\s+", " ", match.group(1)).strip(" ,.-—")
            found.append((i, word))
    chosen = in_order([(i, sort_key(word)[:2]) for i, word in found])
    passed = [w for i, w in found if i not in chosen]
    log.append(("capitals not taken as headwords", "; ".join(passed[:12]), len(passed)))

    units = preface_units(front, work, notes)
    entries, current = [], None
    words = dict(found)
    for i, block in enumerate(blocks):
        if re.fullmatch(r"[A-Z]\.?", block.text):
            continue                       # the letter over each section
        if i in chosen:
            current = [structure.title_case(words[i]), []]
            entries.append(current)
        if current is None:
            raise SystemExit(
                f"REFUSED: {block.text[:60]!r} comes before the first headword. "
                f"Check the work's `first` and `headword`.")
        current[1].append(block)
    log.append(("headwords", "", len(entries)))

    run = []

    def flush():
        if run:
            title = run[0][0] if len(run) == 1 else f"{run[0][0]} – {run[-1][0]}"
            units.append([title, [t for _, ts in run for t in ts]])
            run.clear()

    held = 0
    for word, own in entries:
        texts = structure.reader_text(own, "=")
        size = sum(map(len, texts))
        if size < SMALL or (run and held < SMALL):
            run.append((word, texts))
            held += size
            if held >= SMALL:
                # Very short entries share a unit until it is worth a page.
                flush()
                held = 0
            continue
        flush()
        held = 0
        units.append([word, texts])
    flush()
    if work.get("tail"):
        units.extend(tail_units(back, *work["tail"]))
    return library.finish(units, notes)


def tail_units(blocks, name, start, then, stop):
    """Watson's list of proper names, and his tables of weights and measures."""
    begin = next(i for i, b in enumerate(blocks) if re.match(start, b.text.strip()))
    middle = next(i for i in range(begin, len(blocks)) if re.match(then, blocks[i].text))
    end = next((i for i in range(middle, len(blocks)) if re.match(stop, blocks[i].text)), len(blocks))
    lines = []
    for line in (line for b in blocks[begin:middle] for line in b.lines):
        if re.match(r"^\s{3,}", line) and lines:      # set in: carries on the one above
            lines[-1] += " " + line.strip()
        else:
            lines.append(line.strip())
    lines, units = [structure.plain(line) for line in lines], []
    for at in range(0, len(lines), 100):
        run = lines[at:at + 100]
        first, last = (re.split(r"[,.]", line.replace("´", ""))[0] for line in (run[0], run[-1]))
        units.append([f"{name}: {structure.title_case(first)} – {structure.title_case(last)}",
                      ["\n".join(run)]])
    tables = ["\n".join(line.rstrip() for line in b.lines) if re.search(r"\S {3,}\S", b.lines[0])
              else structure.plain(b.text) for b in blocks[middle:end]]
    units.append([structure.title_case(tables[0]).rstrip("."), tables])
    return units


def preface_units(front, work, notes):
    units = []
    for part in structure.divisions(front, 4, re.compile(r"^(?:PREFACE|Preface|ADVERTISEMENT)\b")):
        title = library.title_of(part, work)
        if re.match(r"^(?:preface|advertisement)", title, re.I) and part.size > 300:
            units.append([title, structure.reader_text(part.blocks, "=")])
    return units


# --- a gazetteer -------------------------------------------------------------

def gazetteer(number, work, log):
    body = gutenberg.body_of(library.source_text(number), number)
    preface = structure.without_apparatus(body[body.index("PREFACE."):body.index("OLD TESTAMENT SITES")])
    blocks = [b for b in structure.blocks_of(preface)][1:]
    units = [["Preface", structure.reader_text(blocks, "=")]]
    rows, section, entries = 0, "", []
    for line in body[body.index("OLD TESTAMENT SITES"):].split("\n"):
        stripped = line.strip()
        if re.search(r"_THE SURVEY OF WESTERN PALESTINE", stripped):
            break
        if re.fullmatch(r"(OLD|NEW) TESTAMENT SITES\.?", stripped):
            section = structure.title_case(stripped.rstrip("."))
            continue
        cells = line.split("|")
        if len(cells) != 5 or re.match(r"^[-+ ]+$", line):
            if entries and stripped and "|" in line and not re.match(r"^[-+| ]+$", line):
                rows += 1
            continue
        if re.search(r"Bible and|Apocrypha *$|Name\. *$", cells[0]) and "=" not in cells[0]:
            continue
        if re.match(r"\s*=", cells[0]) and re.match(r"=", cells[0].strip()) and not cells[0].startswith("  "):
            entries.append((section, [[], [], [], [], []]))
        if not entries:
            continue
        for held, cell in zip(entries[-1][1], cells):
            if cell.strip():
                held.append(cell.strip())
    log.append(("table rows of another width", "", rows))
    log.append(("places", "", len(entries)))
    labels = ("", "", "Modern identification: ", "Sheet ", "")
    run, size, name = [], 0, None

    def flush():
        nonlocal run, size
        if run:
            units.append([f"{name}: {run[0][0]} – {run[-1][0]}" if len(run) > 1
                          else f"{name}: {run[0][0]}", [t for _, t in run]])
        run, size = [], 0

    for place, cells in entries:
        texts = [structure.plain(unwrapped(cell), "=") for cell in cells]
        word = structure.title_case(re.split(r"[,()]", texts[0].strip("( "))[0].strip(" .?"))
        said = [label + text.rstrip(" .") + "." for label, text in zip(labels, texts) if text]
        text = " ".join(said)
        if place != name or size > 3000:
            flush()
            name = place
        run.append((word, text))
        size += len(text)
    flush()
    return library.finish(units, structure.Notes())


def unwrapped(lines):
    """Join a cell's lines, closing words the column broke at a hyphen."""
    text = ""
    for line in lines:
        if text.endswith("-") and line[:1].islower():
            text = text[:-1] + line
        else:
            text = f"{text} {line}".strip()
    return text


# --- a harmony in columns ----------------------------------------------------

GOSPEL = r"(?:Matt|Matthew|Mark|Luke|John|Acts|I Cor|1 Cor)\.? ?\d"
REFERENCE = re.compile(rf"^{GOSPEL}(?:[\d:;,. -]|to)*(?:\(.*\))?$")


class Stream:
    """One Gospel's account under a section, wherever the page put its lines."""

    def __init__(self, reference=""):
        self.text = ""
        self.names(reference)

    def names(self, reference):
        self.reference = reference
        numbers = [int(n) for n in re.findall(r"\d+", reference.split(":", 1)[-1])]
        self.last = numbers[0] - 1 if numbers else 0
        chapters = len(re.findall(r"\d+:", reference))          # "Matt. 19:16 to 20:16"
        self.end = numbers[-1] if numbers and chapters < 2 else 999

    def awaits(self, verse):
        """Whether the account breaks off just before this verse."""
        return verse == self.last + 1 <= self.end or (
            verse == 1 and len(re.findall(r"\d+:", self.reference)) > 1)

    def add(self, line):
        cell = line.strip()
        if not self.text and self.reference.endswith((";", ",")) and re.match(r"^\d+:\d[\d-]*$", cell):
            return self.names(f"{self.reference} {cell}")
        number = re.match(r"^(\d{1,2}(?::\d+)?)\s+(\S.*)$", cell)
        if number:
            self.last = int(number.group(1).split(":")[-1])
        self.text += " " + (verse_number(self.text, *number.groups()) if number else cell)


def in_columns(line):
    return "|" in line


def full_width(line):
    return bool(re.match(r"^ {2,}\S", line)) and "|" not in line and not line.lstrip().startswith("[Footnote")


def harmony(number, work, log):
    """Robertson prints parallel accounts side by side, and lets a lone account
    run the full width before and after. On a phone columns are unreadable, so
    each Gospel's account is gathered and read through before the next."""
    text = gutenberg.body_of(library.source_text(number), number)
    text = structure.without_apparatus(text)
    begin = re.search(r"^PART I\n", text, re.M).start()
    lines, out, i = text[begin:].split("\n"), [], 0
    streams, open_now, layout, moved, gap = [], [], {}, 0, 0

    def flush():
        nonlocal streams, open_now, layout
        for stream in streams:
            body = re.sub(r"\s+", " ", stream.text).strip()
            out.extend(["", stream.reference, ""] if stream.reference else [""])
            if body:
                out.extend([body, ""])
        streams, open_now, layout = [], [], {}

    while i < len(lines):
        line = lines[i]
        if line.strip() and (in_columns(line) or streams and full_width(line)
                             or REFERENCE.match(line.strip()) and line.startswith(" ")):
            gap = 0
        if in_columns(line):
            shape = [m.start() for m in re.finditer(r"\|", line)]
            j = i
            while j < len(lines) and [m.start() for m in re.finditer(r"\|", lines[j])] == shape:
                j += 1
            rows = [[row[a:b].strip("|") for a, b in zip([0, *[e + 1 for e in shape]], [*shape, 999])]
                    for row in lines[i:j]]
            held = columns_of(rows, streams, open_now, layout.get(len(shape), []))
            layout[len(shape)] = held
            ends = [k for k in range(len(held)) if any(r[k].strip() for r in rows[-1:])]
            open_now = [held[k] for k in ends if held[k]] or open_now
            moved += 1
            i = j
        elif not line.strip():
            gap += 1
            i += 1
        elif REFERENCE.match(line.strip()) and line.startswith(" "):
            streams.append(Stream(line.strip()))
            open_now = [streams[-1]]
            i += 1
        elif streams and full_width(line):
            j = i
            while j < len(lines) and full_width(lines[j]) and not REFERENCE.match(lines[j].strip()):
                j += 1
            open_now = columns_of([[row] for row in lines[i:j]], streams, open_now, [])
            i = j
        else:
            flush()
            out.extend([""] * gap)
            out.append(line)
            gap = 0
            if line.lstrip().startswith("[Footnote"):
                depth = line.count("[") - line.count("]")
                while depth > 0 and i + 1 < len(lines):
                    i += 1
                    out.append(lines[i])
                    depth += lines[i].count("[") - lines[i].count("]")
            i += 1
    flush()
    log.append(("runs of columns read through", "", moved))
    blocks = structure.blocks_of("\n".join(out))
    blocks, notes, _ = structure.lift_footnotes(blocks, define=("word",))
    parts = structure.divisions(blocks, 4, re.compile(r"^Sect\. \d+"))
    for part, after in zip(parts, parts[1:]):
        # "In sections 55 to 58 we see": a remark on what follows, not a heading.
        if re.match(r"_?In sect(?:ion)?s?\.? \d", part.printed or (part.blocks[0].text if part.blocks else ""), re.I):
            after.blocks[:0] = part.head + part.blocks
            part.head, part.blocks = [], []
    parts = [p for p in parts if p.head or p.blocks]
    preface = structure.blocks_of(text[text.index("\nPREFACE\n"):text.index("\nCONTENTS\n")])
    parts[:0] = structure.divisions(preface, 99)
    own = {**work, "start": r"^preface", "stop": r"^by professor"}
    units = library.division_units(library.keep(parts, own, log), notes, work)
    return library.finish(units, notes)


def columns_of(rows, streams, open_now, before):
    """Which Gospel each column of a run belongs to. A column that opens with a
    reference is a new account; one that has text in the first row carries on
    what was being read; any other is the account it last held."""
    width = len(rows[0])
    held = [None] * width
    first = [next((r[k].strip() for r in rows if r[k].strip()), "") for k in range(width)]
    carrying = list(open_now)
    for k in range(width):                     # the verse numbers settle most
        verse = next((int(m.group(1)) for r in rows for m in [re.match(r"\s*(\d{1,2}) +\S", r[k])] if m), None)
        fits = [s for s in streams if s not in held and verse and s.awaits(verse)]
        if first[k] and not REFERENCE.match(first[k]) and len(fits) == 1:
            held[k] = fits[0]
            if fits[0] in carrying:
                carrying.remove(fits[0])
    for k in range(width):
        if held[k] is None and first[k] and not REFERENCE.match(first[k]) and rows[0][k].strip() and carrying:
            held[k] = carrying.pop(0)
    for k in range(width):
        if held[k] is None and first[k] and not REFERENCE.match(first[k]):
            same = before[k] if k < len(before) else None
            spare = [s for s in streams if s not in held]
            held[k] = same if same and same not in held else (spare[-1] if spare else None)
            if held[k] is None:
                streams.append(Stream())
                held[k] = streams[-1]
        elif held[k] is None and not first[k] and k < len(before):
            held[k] = before[k]
    for row in rows:
        for k in range(width):
            cell = row[k].strip()
            if REFERENCE.match(cell):
                streams.append(Stream(cell))
                held[k] = streams[-1]
            elif cell:
                held[k].add(row[k])
    return held


def verse_number(before, number, line):
    """The Revised Version prints its verse numbers in the margin, against the
    line a verse begins in. Run on, the number belongs where the verse begins:
    at the line's own start if a sentence has just closed, and otherwise after
    the strongest stop inside it."""
    note = before.rfind("[") > before.rfind("]")
    if not note and (not before.strip() or re.search(r"[.?!:;][\"'”’)\]\d]*$", before)):
        return f"{number} {line}"
    for stops in (r"[.?!]", r"[:;]", r","):
        for found in re.finditer(stops + r"[\"'”’)]*\s+(?=[\[\w\"'“‘(])", line):
            held = line[:found.start()]
            if held.count("[") <= held.count("]") + note:
                return f"{line[:found.end()]}{number} {line[found.end():]}"
    return f"{number} {line}"


# --- single pieces out of a volume -------------------------------------------

def philadelphia(number, work, log):
    blocks = book_blocks(number, work, log)
    blocks, notes, _ = structure.lift_footnotes(blocks, define=("bracket",))
    start, stop = (re.compile(p, re.I) for p in work["piece"])

    def flat(block):
        return re.sub(r"\s+", " ", TOKEN.sub("", block.text))

    # The theses stand between two of the letters about them.
    skip = work.get("skip")
    if skip:
        out = next(i for i, b in enumerate(blocks) if i > 60 and re.match(skip[0], flat(b), re.I)
                   and re.match(r"^OCTOBER", flat(blocks[i + 1])))
        back = next(i for i in range(out, len(blocks)) if re.match(skip[1], flat(blocks[i]), re.I))
        log.append(("the theses between the letters, left out", flat(blocks[out])[:60],
                    sum(len(b.text) for b in blocks[out:back])))
        blocks = blocks[:out] + blocks[back:]
    begin = next(i for i, b in enumerate(blocks) if (b.gap >= 2 or skip) and start.match(flat(b)))
    end = next(i for i in range(begin + 5, len(blocks))
               if blocks[i].gap >= 2 and stop.match(flat(blocks[i])))
    chosen = blocks[begin:end]
    chosen[0].gap = 4
    capitals = re.compile(r"^(?!JESUS|[A-Z. ]*\b(?:JACOBS|NEVE|SCHINDEL|STEIMLE|LAMBERT|STEINHAEUSER)\b"
                          r"|LUTHERAN THEO|MT\. AIRY|AMEN)[A-Z][A-Z' ,.:;()-]{4,}$")
    parts = structure.divisions(chosen, 4, capitals)
    parts = [p for p in parts if p.blocks or not re.fullmatch(r"[IVX]+", p.printed)]
    units = library.division_units(parts, notes, {**work, "parents": "next"})
    for unit in units:
        # The year and the invocation under a title are not part of its name.
        unit[0] = re.sub(r"(?:^|\. | — )(?:\d{4}|Jesus)\b(?:\. Jesus)?$", "", unit[0]) or work["title"]
    return library.finish(units, notes)
