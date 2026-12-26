#!/usr/bin/env python3
"""Opt-in real-model check: .venv/bin/python tools/test_search_spelling_embeddings.py."""
import json
import os
import sqlite3
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

import numpy as np
from build_embeddings import load_model, embed, quantize
from search_spelling import normalize

ROOT = Path(__file__).resolve().parent.parent


class SearchSpellingEmbeddingTests(unittest.TestCase):
    def test_real_document_inputs_and_incremental_refresh(self):
        cases = json.loads((ROOT/'shared/search/cases.json').read_text())
        tokenizer, session = load_model()
        for case in cases:
            vectors = embed(tokenizer, session, [case['text'], normalize(case['text'])])
            np.testing.assert_array_equal(vectors[0], vectors[1])
        with tempfile.TemporaryDirectory(prefix='council-spelling-') as directory:
            path = Path(directory)/'test.db'
            conn = sqlite3.connect(path)
            conn.executescript('''
                CREATE TABLE content_units(id INTEGER PRIMARY KEY,content TEXT);
                CREATE TABLE content_chunks(id INTEGER PRIMARY KEY,content_unit_id INTEGER,char_start INTEGER,char_end INTEGER);
                CREATE TABLE chunk_embeddings(chunk_id INTEGER PRIMARY KEY,vector BLOB);
            ''')
            old = cases[-1]['text']
            conn.executemany('INSERT INTO content_units VALUES(?,?)', [(1, old), (2, 'Ordinary modern prose.')])
            conn.executemany('INSERT INTO content_chunks VALUES(?,?,?,?)', [(1001,1,0,len(old)), (2001,2,0,22)])
            conn.executemany('INSERT INTO chunk_embeddings VALUES(?,?)', [(1001,b'\x77'*384), (2001,b'\x33'*384)])
            conn.commit()
            before = conn.execute('SELECT * FROM content_units').fetchall()
            args = [sys.executable, str(ROOT/'tools/build_embeddings.py'), '--db', str(path), '--incremental', '--write']
            env = dict(os.environ, COUNCIL_EMBEDDING_CACHE=str(Path(directory)/'cache.db'))
            subprocess.run(args, check=True, capture_output=True, text=True, env=env)
            self.assertEqual(conn.execute('SELECT * FROM content_units').fetchall(), before)
            self.assertEqual(conn.execute('SELECT vector FROM chunk_embeddings WHERE chunk_id=2001').fetchone()[0], b'\x33'*384)
            expected = quantize(embed(tokenizer, session, [normalize(old)]))[0].tobytes()
            self.assertEqual(conn.execute('SELECT vector FROM chunk_embeddings WHERE chunk_id=1001').fetchone()[0], expected)
            again = subprocess.run(args, check=True, capture_output=True, text=True, env=env)
            self.assertIn('0 chunks,', again.stdout)
            conn.close()


if __name__ == '__main__': unittest.main()
