#!/usr/bin/env python3
"""Read the structure of a Project Gutenberg plain-text file.

Used by `ingest_gutenberg_library.py`, which takes some 140 volumes at once.
Writing a heading pattern for each would be 140 chances to miss a chapter
silently, and it is not needed: Gutenberg's proofreaders lay their files out to
a rule. Four blank lines stand before a chapter and two before a section, so
the gaps *are* the structure, and a work only needs its own setting where it
departs from that.

The file is read as blocks (a run of lines, and the number of blank lines
above it). Footnotes are lifted out first and each is put back at the end of
the unit that holds its marker, because a note printed at the back of a
1,000-page book is no use to a reader who has been sent to one passage.
"""

import re

import ingest_gutenberg as gutenberg

MAX = gutenberg.MAX_UNIT_CHARS
TARGET = 6000          # where a long division is cut, at a paragraph end
SMALL = 200            # below this a unit is joined to its neighbour

ROMAN = r"[IVXLCDM]+"
SMALL_WORDS = {"a", "an", "and", "as", "at", "by", "for", "from", "in", "into",
               "nor", "of", "on", "or", "the", "to", "upon", "with", "unto",
               "de", "his", "her", "their", "its", "that", "which", "is", "be"}
SUPERSCRIPT = "⁰¹²³⁴⁵⁶⁷⁸⁹"

# Headings of matter that is not the work: the transcriber's, the printer's
# and the bookseller's, and the lists of pages that mean nothing on a screen.
NOT_THE_WORK = re.compile(
    r"^(?:(?:the )?(?:table of )?contents\b(?! of the bible)|transcriber.{0,3}s? note"
    r"|(?:brief |general |greek |analytical )?index\b|indexes\b|produced by|e-?text prepared"
    r"|(?:the )?end of (?:the )?(?:project|vol)|end of vol|printed (?:by|in|at)\b"
    r"|(?:list of )?illustrations|errat|by the same author|works by|corrigend"
    r"|other works|transcribed from|copyright|entered according"
    r"|the works of the re|page [{a-z]|●|footnotes?\W*$|\[?cover)", re.I)
FOOTNOTE_HEAD = re.compile(r"^\W*FOOT-?NOTES?\W*$", re.I)


ROW = "\ue010"         # opens a table's row, whose line end is to be kept


class Block:
    __slots__ = ("gap", "lines", "text", "verse", "head")

    def __init__(self, gap, lines):
        self.gap, self.lines = gap, lines
        self.verse = is_verse(lines) or lines[0].startswith(ROW)
        if lines[0].startswith(ROW):
            self.lines = lines = [line.lstrip(ROW) for line in lines]
        self.text = joined(lines, self.verse)
        # Heading lines, kept apart: "CHAPTER 1" and "On Silence" are two things.
        self.head = joined(lines, True)

    def __repr__(self):
        return f"<{self.gap}:{self.text[:50]}>"


def is_verse(lines):
    """A stanza, whose line ends are the author's, not the typist's. Prose is
    wrapped at about 72 columns, so its first line is never short."""
    if len(lines) < 2:
        return False
    widths = [len(line.strip()) for line in lines]
    return max(widths) <= 56 and max(widths[:-1]) - min(widths) >= 1


def joined(lines, verse=False):
    if verse:
        return "\n".join(re.sub(r"\s+", " ", line).strip() for line in lines)
    return re.sub(r"\s+", " ", " ".join(line.strip() for line in lines)).strip()


def blocks_of(body):
    found, gap, lines = [], 9, []
    for line in body.split("\n"):
        if line.strip():
            lines.append(line)
            continue
        if lines:
            found.append(Block(gap, lines))
            lines, gap = [], 0
        gap += 1
    if lines:
        found.append(Block(gap, lines))
    return found


# --- what Gutenberg added ----------------------------------------------------

def drop_bracketed(text, opening, log=None):
    """Remove `[Illustration ...]`-style matter, brackets inside it included.

    One that never closes stays, and goes in the log: nothing says where the
    matter ends and the author's words begin again."""
    out, at = [], 0
    for mark in re.finditer(re.escape("[") + opening, text, re.I):
        if mark.start() < at:
            continue
        depth, end = 0, mark.start()
        while end < len(text) and end - mark.start() <= 6000:
            depth += {"[": 1, "]": -1}.get(text[end], 0)
            end += 1
            if depth == 0:
                break
        if depth:
            if log is not None:
                log.append(("a bracket that never closes, kept",
                            text[mark.start():mark.start() + 60].split("\n")[0], 1))
            continue
        out.append(text[at:mark.start()])
        at = end
    out.append(text[at:])
    return "".join(out)


def tables(body):
    """Printed tables as lines a phone can show, a row to a line. A family tree
    or a plan drawn in strokes cannot be read that way, and is left out."""
    lines, out, i, dropped = body.replace("│", "|").split("\n"), [], 0, 0
    drawn = re.compile(r"^[\s|+\-=_─┼┬┴├┤┌┐└┘╌═╪╤╧]+$")
    while i < len(lines):
        if "|" not in lines[i]:
            out.append(lines[i])
            i += 1
            continue
        j = i
        while j < len(lines) and (lines[j].strip() and ("|" in lines[j] or drawn.match(lines[j])) or (
                not lines[j].strip() and any("|" in x for x in lines[j + 1:j + 2]))):
            j += 1
        run = [line for line in lines[i:j] if line.strip()]
        i = j
        strokes = [line for line in run if "|" in line and drawn.match(line)]
        barred = [line for line in run if "|" in line and not drawn.match(line)]
        if len(run) < 2:
            out.extend(run)
            continue
        if len(strokes) > len(run) * 0.2 or any(re.search(r"\|[+|]|[+|]\|-", line) for line in run):
            dropped += 1
            continue
        rows = []
        for line in barred:
            cells = [c.strip() for c in line.strip().strip("|").split("|")] if line.strip().startswith("|") \
                and line.strip().endswith("|") else [c.strip() for c in line.split("|")]
            lead = len(line) - len(line.lstrip(" |"))
            if rows and (not cells[0] or lead > rows[0][1] + 2) and len(cells) == len(rows[-1][0]):
                rows[-1][0] = [f"{a} {b}".strip() for a, b in zip(rows[-1][0], cells)]
            else:
                rows.append([cells, lead])
        out.append("")
        out.extend(ROW + " | ".join(c for c in cells if c) for cells, _ in rows)
        out.append("")
    return "\n".join(out), dropped


def without_apparatus(body, pages=None, log=None):
    """Page marks, picture captions, transcriber's boxes and rules, gone.

    With `log`, records how much went and any transcriber's note cut from the
    back, so the report shows every removal (cubic on PR 202)."""
    before = len(body)
    body = re.sub(r"[ \t\u00a0]+$", "", body, flags=re.M)
    body = re.sub(r"^\ufeff", "", body)
    body = re.sub(r"\(_(\d+)_\)", r"(\1)", body)      # an italic footnote marker
    # Transcribers' boxes, and the one-line notes Wesley's and Whitefield's
    # transcribers key to card suits.
    body = re.sub(r"^ *[┌│└├╔║╚].*$", "", body, flags=re.M)
    body = re.sub(r"^ +[♦♠♥♣] .*(?:\n(?! *$).*)*", "", body, flags=re.M)
    body = re.sub(r"[♦♠♥♣⭘]", "", body)
    body = re.sub(r"^ *Illustration:.*(?:\n(?! *$).*)*", "", body, flags=re.M)
    for tag in ("Illustration", "Transcriber", "Sidenote", "Side-?note", "Cover Art", "Picture:",
                "TN:", "Frontispiece", "Handwritten"):
        body = drop_bracketed(body, tag, log)
    body = re.sub(r"\{(?:Transcriber|T\. ?N\.)[^}]*\}|\[Processor.s note:[^\]]*\]", "", body)
    body = re.sub(r"^ *_?Printed (?:by|in)\b[^\n]*\n?[^\n]*\b(?:Aylesbury|Edinburgh|London|Great Britain|U\. ?S\. ?A)\b\.?_?\]? *$",
                  "", body, flags=re.M | re.I)
    for m in re.finditer(r"^[ *\[]*Transcr?i\w*er[’'`]?s?[’'`]? (?:Notes?|Changes)\b.*$|^ *Obvious punctuation and spelling errors",
                         body, re.M | re.I):                    # what the transcriber says at the back
        rest = body[m.start():]
        if len(rest) < len(body) * 0.05 and not re.search(r"^ *(?:FOOTNOTES?|NOTES)\b", rest, re.M | re.I):
            if log is not None:
                log.append(("transcriber's note at the back left out", m.group(0).strip()[:60], len(rest)))
            body = body[:m.start()]
            break
    if pages == "pg":
        mark = r"\[[Pp]g\.?\s*[\dxvil]+\]"
        body = re.sub(rf"\n\n *{mark} *(?=\n\n)|^ *{mark} *\n", "", body, flags=re.M)
        body = re.sub(rf"(?<! ){mark}(?! )", " ", body)
        body = re.sub(mark, "", body)
    elif pages == "brace":
        body = re.sub(r" ?\{(?:\d+|[xvil]+)\} ?", " ", body)
    # Rules and rows of stars.
    body = re.sub(r"^[ \t]*(?:[*•·.] *){3,}$", "", body, flags=re.M)
    body = re.sub(r"^ *_?END OF (?:THE )?(?:[A-Z]+ VOLUME|VOL(?:UME|\.) ?[IVX\d]*)\.?_?\.? *$", "", body, flags=re.M)
    body = re.sub(r"^[ \t]*[-_=—~+]{3,}[ \t]*$", "", body, flags=re.M)
    body = re.sub(r"\^\{([^}\n]{1,40})\}", lambda m: m.group(1).replace("_", ""), body)
    body = re.sub(r"\^(\d+)", lambda m: m.group(1).translate(str.maketrans("0123456789", SUPERSCRIPT)), body)
    body = re.sub(r"(?<=\w)\^(?=[A-Za-z*])", "", body)            # J^m V^c
    if log is not None:
        log.append(("page marks, captions and transcribers' boxes left out", "characters", before - len(body)))
    return body


def plain(text, strip=""):
    """Drop typographic marks: _italic_, =bold=, +spaced+."""
    for mark in "_" + strip:
        if mark == "~":
            text = text.replace("~", "")
            continue
        text = re.sub(rf"{re.escape(mark)}([^{re.escape(mark)}]+?){re.escape(mark)}",
                      r"\1", text)
        if mark == "_":            # an italic run that a cut left open
            text = re.sub(r"(?<![_\w])_(?=\w)|(?<=[\w.,;:?!)’”])_(?![_\w])", "", text)
        else:
            text = re.sub(rf"(?<!\S){re.escape(mark)}+(?=\w)|(?<=[\w.,;:])"
                          rf"{re.escape(mark)}+(?!\S)", "", text)
    text = re.sub(r" +([,;:.?!])(?=\s|$)", r"\1", text)
    return re.sub(r"[ \t]{2,}", " ", text).strip()


# --- footnotes ---------------------------------------------------------------

LABEL = r"(?:[ivxlc]+-)?\d{1,4}[a-zA-Z]?|[A-Za-z]{1,2}|[*†‡§]{1,3}"
DEFINITIONS = {
    "bracket": re.compile(rf"^\[({LABEL})\][.:]?\s*(?=\S)"),
    "word": re.compile(rf"^\[?Footnote ({LABEL})[:.]\s*"),
    "super": re.compile(rf"^([{SUPERSCRIPT}]+) (?=\S)"),
    "number": re.compile(r"^(\d{1,4}) +(?=\S)"),
    "dotted": re.compile(r"^(\d{1,3})\. +(?=\S)"),
    "dash": re.compile(r"^(\d{1,4}) – +(?=\S)"),
    "paren": re.compile(r"^\((\d{1,4})\) +(?=\S)"),
    "brace": re.compile(r"^\{(\d{1,4})\} +(?=\S)"),
}
MARKERS = {
    "bracket": re.compile(rf"\[({LABEL})\]"),
    "super": re.compile(rf"([{SUPERSCRIPT}]+)"),
    "paren": re.compile(r"(?<=[^\s(])\((\d{1,4})\)"),
    "brace": re.compile(r"\{(\d{1,4})\}"),
}
# \ue000n\ue001 is a marker the reader sees; \ue002n\ue003 is one that stood in a
# heading, which brings its note along without printing a number.
TOKEN = re.compile("[\ue000\ue002](\\d+)[\ue001\ue003]")


class Notes:
    """Every footnote in a book, and the marker each belongs to."""

    def __init__(self):
        self.text, self.label, self.used = [], [], set()

    def add(self, label, text):
        self.label.append(label)
        self.text.append(text)
        return len(self.text) - 1


def lift_footnotes(blocks, define=("bracket", "word", "super"),
                   mark="bracket", heading_only=()):
    """Take footnotes out of the text. Returns (blocks, notes); markers in the
    text become private-use tokens naming the note, so that cutting a chapter
    into parts afterwards cannot lose which note is whose.

    `heading_only` lists definition styles that are believed only under a
    FOOTNOTES heading: a paragraph opening "12 " is a footnote there and
    ordinary text anywhere else.
    """
    notes, kept, placed = Notes(), [], []     # placed: (note index, position)
    in_section, current, closing = False, None, False
    for block in blocks:
        if FOOTNOTE_HEAD.match(block.text):
            in_section, current = True, None
            continue
        if in_section and block.gap >= 4 and not any(
                DEFINITIONS[s].match(block.text) for s in (*define, *heading_only)):
            in_section = False
        elif in_section and block.gap >= 2 and is_heading(block) and not any(
                DEFINITIONS[s].match(block.text) for s in (*define, *heading_only)):
            in_section, current = False, None
        found = None
        for style in (*define, *(heading_only if in_section else ())):
            found = DEFINITIONS[style].match(block.text)
            if found and style in ("bracket",) and not in_section:
                # "[1] text" in the open must be set as a note is set.
                if len(found.group(0)) == len(block.text):
                    found = None
            if found:
                break
        if found:
            body = block.text[found.end():]
            closing = block.text.startswith("[Footnote")
            if closing and balanced(block.text):
                body, closing = body.rstrip().removesuffix("]"), False
            current = notes.add(found.group(1), body)
            placed.append((current, len(kept)))
            continue
        if closing and current is not None:
            text = block.text
            done = balanced(text, 1)
            notes.text[current] += "\n\n" + (text.rstrip().removesuffix("]") if done else text)
            closing = not done
            continue
        indented = all(line.startswith("    ") for line in block.lines)
        if current is not None and block.gap <= 1 and (in_section or (
                indented and style_indents(kept))):
            notes.text[current] += "\n\n" + block.text
            continue
        if in_section and current is not None and block.gap < 4:
            notes.text[current] += "\n\n" + block.text
            continue
        current = None
        kept.append(block)

    by_label = {}
    for index, position in placed:
        by_label.setdefault(notes.label[index], []).append((position, index))
    pattern = MARKERS[mark]

    def resolver(position):
        def swap(match):
            choices = by_label.get(match.group(1))
            if not choices:
                return match.group(0)
            after = [i for p, i in choices if p > position]
            index = after[0] if after else choices[-1][1]
            return f"\ue000{index}\ue001"
        return swap

    for position, block in enumerate(kept):
        block.text = pattern.sub(resolver(position), block.text)
        block.head = pattern.sub(resolver(position), block.head)
    for index, position in placed:
        notes.text[index] = pattern.sub(resolver(position - 1), notes.text[index])
    return kept, notes, placed


def style_indents(kept):
    """A note's second paragraph is only told from a block quotation if the
    text around it is set full out."""
    return bool(kept) and not kept[-1].lines[0].startswith("  ")


def balanced(text, depth=0):
    for char in text:
        depth += {"[": 1, "]": -1}.get(char, 0)
    return depth <= 0


def notes_in(text, notes, seen=None):
    """The notes a passage marks, and the notes those notes mark."""
    seen = [] if seen is None else seen
    for match in TOKEN.finditer(text):
        index = int(match.group(1))
        if index not in seen:
            seen.append(index)
            notes_in(notes.text[index], notes, seen)
    return seen


def rendered(text, notes):
    text = re.sub("\ue002\\d+\ue003", "", text)
    return TOKEN.sub(lambda m: f"[{notes.label[int(m.group(1))]}]", text)


# --- cutting to size ---------------------------------------------------------

def sentences(text, limit):
    """Cut one over-long paragraph at sentence ends, never inside a word."""
    pieces, start = [], 0
    while len(text) - start > limit:
        window = text[start:start + limit]
        ends = [m.end() for m in re.finditer(r"[.?!;:][\"'”’)\]\ue001]*\s", window)]
        cut = next((e for e in reversed(ends) if e > limit // 3), None)
        cut = cut or window.rfind(" ") + 1 or limit
        pieces.append(text[start:start + cut].strip())
        start += cut
    pieces.append(text[start:].strip())
    return [p for p in pieces if p]


def pack(paragraphs, notes, limit=MAX, target=TARGET):
    """Paragraphs into parts no longer than `limit`, notes included."""
    items = []
    for text in paragraphs:
        cost = len(rendered(text, notes)) + sum(
            len(rendered(notes.text[i], notes)) + 8 for i in notes_in(text, notes))
        if cost <= limit - 200:
            items.append(text)
            continue
        size = max(700, int((limit - 400) * len(text) / max(cost, 1)))
        items.extend(sentences(text, min(size, target)))

    parts, body, foot, size = [], [], [], 0

    def close():
        nonlocal body, foot, size
        if body or foot:
            parts.append("\n\n".join([*body, *foot]))
        body, foot, size = [], [], 0
        shown.clear()          # a note marked again in the next part is printed again

    shown = set()
    for text in items:
        clean = rendered(text, notes)
        for attempt in (1, 2):
            wanted = [i for i in notes_in(text, notes) if i not in shown]
            lines = [f"[{notes.label[i]}] {rendered(notes.text[i], notes)}" for i in wanted]
            cost = len(clean) + 2 + sum(len(line) + 2 for line in lines)
            if attempt == 1 and body and (size + cost > limit or size >= target):
                close()
            else:
                break
        shown.update(wanted)
        notes.used.update(wanted)
        body.append(clean)
        size += len(clean) + 2
        for line in lines:
            for piece in sentences(line, limit - 400) if len(line) > limit - 400 else [line]:
                if size + len(piece) + 2 > limit:
                    close()
                foot.append(piece)
                size += len(piece) + 2
    close()
    if len(parts) > 1 and len(parts[-1]) < 1200 and len(parts[-1]) + len(parts[-2]) < limit - 2:
        # A last part of a line or two reads as a mistake.
        tail = parts.pop()
        parts[-1] += "\n\n" + tail
    return parts


# --- headings ----------------------------------------------------------------

def is_roman(word):
    """A numeral, and not CIVIL, MILD or MIX, which only use its letters."""
    word = word.strip(".,:;")
    return bool(word) and word not in ("MIX", "DI", "MI") and bool(re.fullmatch(
        r"M{0,4}(?:CM|CD|D?C{0,4})(?:XC|XL|L?X{0,4})(?:IX|IV|V?I{0,4})", word))


def upper_share(text):
    letters = [c for c in text if c.isalpha()]
    return sum(c.isupper() for c in letters) / len(letters) if letters else 0


def title_case(text):
    """Printed capitals as a title. Mixed-case headings are left as printed."""
    text = re.sub(r"\s+", " ", TOKEN.sub("", text)).strip()
    text = re.sub(r"\s*--+\s*|(?<=\.)—(?=\w)", " — ", text)
    words, out = text.split(" "), []
    lower_whole = upper_share(text) > 0.55
    for i, word in enumerate(words):
        core = word.strip("“”\"'‘’()[].,:;—-–?!")
        if not lower_whole or is_roman(core) and len(core) < 16 and core not in ("I",) or not core:
            out.append(word)
        elif "-" in core and all(is_roman(x) or x.strip(".").isdigit() for x in core.split("-") if x.strip(".")):
            out.append(word)                       # "IX-XI", "17-VI"
        elif core == "I" or re.fullmatch(r"[ivxlc]+", core) and core not in ("i", "civil", "mix"):
            out.append(word)
        elif re.fullmatch(r"(?:[A-Z]\.)+[A-Z]?", core) or re.fullmatch(r"A\.?D|B\.?C", core):
            out.append(word)
        elif i and core.lower() in SMALL_WORDS and not out[-1].endswith((".", ":", "—")):
            out.append(word.lower())
        else:
            low = word.lower()
            low = re.sub(r"(^'?|[-—“\"(‘.\[/]'?)([^\W\d_])", lambda m: m.group(1) + m.group(2).upper(), low)
            out.append(low)
    return " ".join(out)


NUMBERED = re.compile(rf"^(?:chap(?:ter)?|part|book|letter|sermon|lesson|section|sect|article|"
                      rf"psalm|note|appendix|relation|lecture|hymn|ode|quest(?:ion)?)?\.? ?"
                      rf"(?:the )?(?:{ROMAN}|\d+|[A-Z]|first|second|third|fourth|fifth)\.?$", re.I)


def tidy_title(parts):
    """A heading's blocks as one title: "Chapter I — Of Prayer. Its Use"."""
    lines = []
    for part in parts:
        number = None
        for line in plain(part, "=+").split("\n"):
            line = title_case(line).strip(" ,;:—-")
            if not line:
                continue
            if number is None and lines and not lines[-1][1]:
                lines.append([line, False])
            elif number is None or number:
                lines.append([line, False])
            else:                          # the same phrase, carried on
                lines[-1][0] += " " + (line if not line.split(" ")[0].lower() in SMALL_WORDS
                                       else line[0].lower() + line[1:])
            number = bool(NUMBERED.match(line))
            lines[-1][1] = number
    lines = [text.strip(" .,:;—-") for text, _ in lines]
    lines = [text for text in lines if text]
    if not lines:
        return ""
    rest = ". ".join(lines[1:])
    return f"{lines[0]} — {rest}" if rest else lines[0]


def is_heading(block, limit=170):
    """Whether a block is set as a heading rather than as text."""
    text = TOKEN.sub("", block.text).strip()
    if not text or len(text) > limit or not re.search(r"\w", text):
        return False
    bare = plain(text, "=+")
    if upper_share(bare) > 0.6 or re.fullmatch(r"\d{1,4}[a-z]?\.?", bare):
        return True
    if re.match(rf"^(?:chap(?:ter)?|book|part|sect(?:ion)?|letter|sermon|psalm|quest(?:ion)?|"
                rf"article|lesson|appendix|note|lecture|§)\b\.? ?(?:{ROMAN}|\d+|the)?", bare, re.I) \
            and len(bare) < 110:
        return True
    if text.startswith(("_", "=")) and text.rstrip(".").endswith(("_", "=")) and len(text) < 130:
        return True
    return False


def is_subject(block, after):
    """Under a bare "Chapter IV." a short block set apart is its subject, even
    in ordinary type; a salutation or a text of scripture is not."""
    text = TOKEN.sub("", block.text).strip()
    longest = 380 if text.startswith("_") and text.endswith("_") else 200
    return bool(after) and len(text) <= longest and not block.verse and block.gap < 4 \
        and not text.endswith((",", ";", ":")) and not re.match(r"[\W_]*[\"“‘']", text) \
        and not re.search(r"\d+[:.] ?\d+\W*$|\b[xvil]+\. ?\d+[\d, -]*\W*$", text) \
        and (after[0].gap >= 2 or len(text) < 110) and bool(re.match(r"\W*[A-Z]", text))


class Division:
    """A chapter-sized piece: its printed heading, and the blocks under it."""

    def __init__(self, head, blocks, start):
        self.head, self.blocks, self.start = head, blocks, start

    @property
    def printed(self):
        return " ".join(TOKEN.sub("", b.text).replace("\n", " ") for b in self.head).strip()

    @property
    def size(self):
        return sum(len(b.text) for b in self.blocks)


def take_head(blocks, limit=230, sure=False):
    """Split a division into heading blocks and text. The heading is the first
    block, and what follows it while that is still set as a heading."""
    head, used = [], 0
    for i, block in enumerate(blocks):
        if used + len(block.text) > (420 if sure and i == 0 or i == 1 else limit):
            break
        if i == 0:
            alone = len(blocks) > 1 and len(block.text) < 150 and (blocks[1].gap >= 2 or (
                block.gap >= 4 and len(block.lines) == 1 and len(block.text) < 75
                and re.match(r"[A-Z]", block.text) and not block.text.endswith((",", ";"))))
            if not (is_heading(block) or alone or sure):
                break
        elif i == 1 and NUMBERED.match(plain(TOKEN.sub("", blocks[0].text), "=+")) \
                and not re.match(r"\W*\d", blocks[0].text) and is_subject(block, blocks[2:]):
            pass
        elif not is_heading(block, 200) or used + len(block.text) > limit or (i > 1 and block.gap >= 4):
            break
        elif i >= 1 and block.gap >= 2 and re.match(rf"^{ROMAN}\.?$|^\d+\.?$|^SECTION|^§", block.text) and i > 0:
            break
        head.append(block)
        used += len(block.text)
    return head, blocks[len(head):]


def divisions(blocks, gap=4, head=None, head_gap=1):
    """Cut at every gap of `gap` blank lines, and at any block matching `head`."""
    groups = []
    for index, block in enumerate(blocks):
        named = bool(head is not None and block.gap >= head_gap and head.match(
            plain(TOKEN.sub("", block.text), "=+").replace("\n", " ")))
        if named or block.gap >= gap or not groups:
            groups.append((index, [], named))
        groups[-1][1].append(block)
    out = []
    for start, group, named in groups:
        top, rest = take_head(group, sure=named)
        out.append(Division(top, rest, start))
    return out


def sections(blocks, smallest=900, sub=None):
    """Cut a long division at its own sub-headings: a block set as a heading
    with two or more blank lines above it. [(title or '', blocks)]"""
    def opens(block):
        return block.gap >= 2 and (is_heading(block, 120) or bool(
            sub and sub.match(plain(TOKEN.sub("", block.text), "=+"))))

    cuts = []
    for i, block in enumerate(blocks):
        if opens(block) and i + 1 < len(blocks):
            cuts.append(i)
    if not cuts:
        return [("", blocks)]
    edges = sorted({0, *cuts, len(blocks)})
    groups = [blocks[a:b] for a, b in zip(edges, edges[1:])]
    pieces = []
    for group in groups:
        top, rest = take_head(group, sure=True) if opens(group[0]) else ([], group)
        title = tidy_title([TOKEN.sub("", b.head) for b in top])
        rest = with_heading_notes(top, rest)
        size = sum(len(b.text) for b in rest)
        if pieces and (size < smallest or pieces[-1][2] < smallest):
            pieces[-1][1].extend(group)
            pieces[-1][2] += size
        else:
            pieces.append([title, rest, size])
    return [(t, b) for t, b, _ in pieces]


def with_heading_notes(top, rest):
    """A footnote marked in a heading goes with the first paragraph under it."""
    carried = "".join(f"\ue002{n}\ue003" for b in top for n in TOKEN.findall(b.text))
    if carried and rest:
        rest[0].text += carried
    return rest


def reader_text(blocks, strip="", verse=True):
    """Blocks as paragraphs, typographic marks removed."""
    out = []
    for block in blocks:
        text = plain(block.text, strip) if not (verse and block.verse) else \
            "\n".join(plain(line, strip) for line in plain(block.text, strip).split("\n"))
        if re.search(r"\w", TOKEN.sub("", text)) or TOKEN.search(text):
            out.append(text)
    return out
