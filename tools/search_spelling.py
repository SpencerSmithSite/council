"""Search-only spelling equivalences, shared with both apps. Never edit a unit."""
import json
import re
import unicodedata
from pathlib import Path

DATA = json.loads((Path(__file__).resolve().parent.parent / 'shared/search/spelling.json').read_text())
VERSION = DATA['version']
VARIANTS = DATA['variants']
INDEX_MATCH = ' OR '.join('"' + value + '"' for value in VARIANTS)


def shared_prefixes(words):
    """A pattern matching exactly `words`, with common beginnings written once.

    A plain `a|b|c` of every variant is tried word by word at the start of each
    word of text, which made this the slowest part of tagging the corpus.
    """
    tree = {}
    for value in words:
        node = tree
        for letter in value:
            node = node.setdefault(letter, {})
        node[''] = {}

    def pattern(node):
        branches = [re.escape(letter) + pattern(rest) for letter, rest in node.items() if letter]
        if not branches:
            return ''
        return '(?:' + '|'.join(branches) + ')' + ('?' if '' in node else '')
    return pattern(tree)


PATTERN = re.compile(r'(?<!\w)' + shared_prefixes(VARIANTS) + r'(?!\w)', re.I)


def word(value):
    return VARIANTS.get(value.lower(), value)


def normalize(text):
    def replace(match):
        original = match[0]
        if ((match.start() and unicodedata.category(text[match.start()-1]).startswith('M'))
                or (match.end() < len(text) and unicodedata.category(text[match.end()]).startswith('M'))):
            return original
        modern = VARIANTS.get(original.lower(), original)
        return modern.upper() if original.isupper() else modern.capitalize() if original[0].isupper() else modern
    return PATTERN.sub(replace, text)
