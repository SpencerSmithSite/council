"""Turning HTML into text without inventing spaces.

Every HTML ingester here once replaced each tag with a space. That is right
for a block tag — two paragraphs must not run together — and wrong for an
inline one: a browser shows `<a>proud</a>,` as "proud,", and the space put a
gap before nearly every punctuation mark that follows a link. New Advent links
almost every noun to its encyclopedia, so the Fathers and the Summa carried
some 368,000 of them — "the witness of his sin ,", "rest in You ." — and the
Orthodox ingest had the same fault on a smaller scale. (Wikisource has it too,
but there a unit is cut by length, and the shorter text would move unit
boundaries; see TODO.md.)
"""

import re

# Inline elements. A run of them is deleted, not spaced — see `drop_inline_tags`.
# <sup> is deliberately absent: "word<sup>1</sup>" must not become "word1".
INLINE_TAG_RE = re.compile(
    r"(?:</?(?:a|abbr|b|cite|em|font|i|q|quote|small|span|strong|u)"
    r"(?:\s[^>]*)?>)+", re.I)


def drop_inline_tags(fragment):
    """Delete inline tags, except where they are all that parts two words.

    Sources sometimes close a link flush against the next word —
    `<a>minor orders</a>by way of exception` — which a browser would show as
    "ordersby". Where a run of inline tags has a letter or digit on both sides
    it is replaced by a space, as every tag used to be, so no word joins are
    made that were not there before. The cost is that a link around part of a
    word ("doubt</a>less") stays split as it always was. Everywhere else —
    beside punctuation, a space or a line break — the tags simply go.
    """
    def replace(match):
        before = fragment[match.start() - 1] if match.start() else ""
        after = fragment[match.end()] if match.end() < len(fragment) else ""
        return " " if before.isalnum() and after.isalnum() else ""
    return INLINE_TAG_RE.sub(replace, fragment)


# A space between a word and the punctuation after it, where no tag put it:
# New Advent's transcriptions keep the old printers' spaced punctuation in
# places ("not a Creator out of nothing ; if", "which is in him ?"). A full
# stop that begins an ellipsis (". . .") is left alone.
SPACED_PUNCTUATION = re.compile(
    r"(?<=\w)[ \t ]+([,;:?!]|\.(?!\s*\.))(?=\s|$|[\"'’”)\]])")


def tidy_punctuation(text):
    """Close up a space before , ; : ? ! or a full stop that follows a word."""
    return SPACED_PUNCTUATION.sub(r"\1", text)
