"""Vectors already computed, kept outside the corpus.

Embedding is the slow part of a corpus build. The vectors live in the corpus
database, so putting a backup back and loading a work again, which is how a
mistake found after the load is undone, threw away every vector the first load
had computed and computed the same ones again.

This keeps each vector under what it was made from: the model file, the token
limit and the text the model was given. A changed text or model finds nothing
here and is computed as before, so the file can be deleted at any time and is
never shipped. It also keeps rebuilt packs the same: the quantised model's
vectors move slightly with the batch they are computed in, and a vector that
moved is a pack every reader downloads again.

Stdlib only, so CI can test it without the model.
"""

import hashlib
import sqlite3
from pathlib import Path


class EmbeddingCache:
    def __init__(self, path, model_path, max_tokens):
        path = Path(path)
        path.parent.mkdir(parents=True, exist_ok=True)
        digest = hashlib.sha256(Path(model_path).read_bytes())
        digest.update(str(max_tokens).encode())
        self._made_by = digest.digest()
        self._db = sqlite3.connect(path)
        self._db.execute("CREATE TABLE IF NOT EXISTS vectors "
                         "(input BLOB PRIMARY KEY, vector BLOB NOT NULL) WITHOUT ROWID")

    def _key(self, text):
        return hashlib.sha256(self._made_by + text.encode()).digest()

    def get(self, texts):
        """{text: vector} for those of `texts` computed before."""
        keys = {self._key(text): text for text in texts}
        marks = ",".join("?" * len(keys))
        return {keys[key]: vector for key, vector in self._db.execute(
            f"SELECT input, vector FROM vectors WHERE input IN ({marks})", list(keys))}

    def put(self, vectors):
        """Keep {text: vector}, over anything kept for the same text."""
        self._db.executemany("INSERT OR REPLACE INTO vectors VALUES (?, ?)",
                             [(self._key(text), vector) for text, vector in vectors.items()])
        self._db.commit()

    def close(self):
        self._db.close()
