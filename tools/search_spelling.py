"""Search-only spelling equivalences, shared with both apps. Never edit a unit."""
import json
import re
import unicodedata
from pathlib import Path

DATA = json.loads((Path(__file__).resolve().parent.parent / 'shared/search/spelling.json').read_text())
VERSION = DATA['version']
VARIANTS = DATA['variants']
INDEX_MATCH = ' OR '.join('"' + value + '"' for value in VARIANTS)
PATTERN = re.compile(r'(?<!\w)(?:' + '|'.join(map(re.escape, VARIANTS)) + r')(?!\w)', re.I)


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
