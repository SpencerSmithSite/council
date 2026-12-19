#!/usr/bin/env python3
"""Stdlib checks for search-only spelling equivalences and authentic passages."""
import json
import unittest
from pathlib import Path

from search_spelling import normalize, VARIANTS
from build_corpus import tags_for


class SearchSpellingTests(unittest.TestCase):
    def test_whole_words_and_idempotence(self):
        for old, modern in VARIANTS.items():
            self.assertEqual(normalize(old), modern)
            self.assertEqual(normalize(modern), modern)
        original = 'true clue duel bee doe wee sin sincere lover loue_more éloue loue\u0301 Νίκαια ὁμοούσιος'
        self.assertEqual(normalize(original), original)
        self.assertEqual(normalize('Vertue HEAUEN sinne iustifie loue'), 'Virtue HEAVEN sin justify love')

    def test_ambiguous_vs_and_powre_stay_unchanged(self):
        for original in ('vs', 'vs.', 'VS', 'Calvin vs Arminius', 'John 3, vs. 16',
                         'powre', 'Powre out thy wrath', 'POWRE'):
            self.assertEqual(normalize(original), original)
        self.assertNotIn('vs', VARIANTS)
        self.assertNotIn('powre', VARIANTS)

    def test_real_passages(self):
        cases = json.loads((Path(__file__).resolve().parent.parent/'shared/search/cases.json').read_text())
        for case in cases:
            self.assertIn(case['phrase'], case['text'])
            self.assertIn(case['modernPhrase'], normalize(case['text']))
            self.assertEqual(normalize(case['word']), case['modern'])
            self.assertTrue(case['url'].startswith('https://'))

    def test_build_time_tags_use_search_spelling(self):
        tags = {'sin': 1, 'salvation': 2, 'baptism': 3, 'faith': 4}
        self.assertEqual(tags_for('Sinnes, saluation, baptisme and faithe.', tags),
                         tags_for('Sins, salvation, baptism and faith.', tags))


if __name__ == '__main__': unittest.main()
