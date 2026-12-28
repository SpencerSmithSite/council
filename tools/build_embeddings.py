#!/usr/bin/env python3
"""Precompute a semantic embedding for every chunk.

FTS5 is lexical: "how is a person saved?" shares no words with "justification by
faith" and so does not match it. Embeddings fix that, and the vectors can be
computed once at build time and shipped — only the query needs encoding at
runtime.

The model here (all-MiniLM-L6-v2, quantized) is the *same file the app ships*.
That is not incidental: document and query vectors must come from one model, so
precomputing with a different or unquantized model would silently degrade every
search.

Vectors are L2-normalized then quantized to int8, which makes cosine similarity
a plain dot product and costs 384 bytes per chunk instead of 1,536.

    python3 tools/build_embeddings.py            # report
    python3 tools/build_embeddings.py --incremental --write  # update the corpus
    python3 tools/build_embeddings.py --rebuild --write      # replace all vectors

Vectors are also kept in .cache/, by the text they were made from, so loading a
work again after putting a backup back doesn't compute them twice (see
embedding_cache.py). --rebuild computes every one again and keeps the new ones.
COUNCIL_EMBEDDING_CACHE names another file, for sharing one between checkouts.
"""

import argparse
import os
import sqlite3
import sys
import time
from pathlib import Path

import numpy as np
import onnxruntime as ort
from tokenizers import Tokenizer
from embedding_cache import EmbeddingCache
from search_spelling import normalize, INDEX_MATCH, VERSION as SPELLING_VERSION
import hashlib

ROOT = Path(__file__).resolve().parent.parent
DB_PATH = ROOT / "assets" / "theology.db"
MODEL_DIR = ROOT / "assets" / "model"
CACHE_PATH = Path(os.environ.get("COUNCIL_EMBEDDING_CACHE") or ROOT / ".cache" / "embeddings.db")

DIMS = 384
MAX_TOKENS = 256
BATCH = 64

SCHEMA = """
CREATE TABLE IF NOT EXISTS chunk_embeddings (
    chunk_id INTEGER PRIMARY KEY,
    vector BLOB NOT NULL,
    FOREIGN KEY (chunk_id) REFERENCES content_chunks(id)
);
CREATE TABLE IF NOT EXISTS search_embedding_inputs (
    chunk_id INTEGER PRIMARY KEY,
    version INTEGER NOT NULL,
    input_hash TEXT NOT NULL
);
"""


def read_texts(conn, chunk_ids):
    """These chunks' texts, in the order given."""
    marks = ",".join("?" * len(chunk_ids))
    texts = dict(conn.execute(
        f"""SELECT c.id, substr(cu.content, c.char_start + 1, c.char_end - c.char_start)
            FROM content_chunks c JOIN content_units cu ON c.content_unit_id = cu.id
            WHERE c.id IN ({marks})""", chunk_ids))
    return [texts[cid] for cid in chunk_ids]


def load_model():
    tokenizer = Tokenizer.from_file(str(MODEL_DIR / "tokenizer.json"))
    tokenizer.enable_truncation(max_length=MAX_TOKENS)
    tokenizer.enable_padding(length=None)

    session = ort.InferenceSession(
        str(MODEL_DIR / "model_quantized.onnx"),
        providers=["CPUExecutionProvider"],
    )
    return tokenizer, session


def embed(tokenizer, session, texts):
    """Mean-pooled, L2-normalized embeddings for a batch of texts."""
    encodings = tokenizer.encode_batch([normalize(text) for text in texts])

    ids = np.array([e.ids for e in encodings], dtype=np.int64)
    mask = np.array([e.attention_mask for e in encodings], dtype=np.int64)
    types = np.zeros_like(ids)

    hidden = session.run(
        None,
        {"input_ids": ids, "attention_mask": mask, "token_type_ids": types},
    )[0]

    # Mean-pool over real tokens only — padding must not drag the vector.
    weights = mask[..., None].astype(np.float32)
    pooled = (hidden * weights).sum(axis=1) / np.clip(weights.sum(axis=1), 1e-9, None)

    norms = np.linalg.norm(pooled, axis=1, keepdims=True)
    return pooled / np.clip(norms, 1e-9, None)


def quantize(vectors):
    """Normalized floats in [-1, 1] -> int8, so cosine becomes a dot product."""
    return np.clip(np.rint(vectors * 127.0), -127, 127).astype(np.int8)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--db", type=Path, default=DB_PATH)
    parser.add_argument("--write", action="store_true")
    parser.add_argument("--limit", type=int,
                        help="only process N chunks, leaving the other vectors as they are")
    strategy = parser.add_mutually_exclusive_group()
    strategy.add_argument("--incremental", action="store_true",
                          help="embed missing vectors and changed spelling-normalised inputs")
    strategy.add_argument("--rebuild", action="store_true",
                          help="recompute all vectors, replacing the existing index")
    args = parser.parse_args()
    if args.rebuild and args.limit is not None:
        parser.error("--rebuild cannot be combined with --limit")
    if args.limit is not None and args.limit < 1:
        parser.error("--limit must be at least 1")
    if args.write and not (args.incremental or args.rebuild or args.limit):
        parser.error("--write requires --incremental for a corpus update, "
                     "or --rebuild to recompute every vector")

    mode = "" if args.write else "?mode=ro"
    conn = sqlite3.connect(f"file:{args.db}{mode}", uri=True)

    # Chunks are stored as offsets; slice the parent unit to get the text.
    has_inputs = conn.execute("SELECT 1 FROM sqlite_master WHERE name='search_embedding_inputs'").fetchone()
    recorded = dict(conn.execute('SELECT chunk_id, input_hash FROM search_embedding_inputs')) if has_inputs else {}
    existing = {r[0] for r in conn.execute('SELECT chunk_id FROM chunk_embeddings')}
    has_fts = conn.execute("SELECT 1 FROM sqlite_master WHERE name='content_fts'").fetchone()
    predicate, parameters = '', []
    if args.incremental and has_fts:
        recorded_clause = ' OR c.id IN (SELECT chunk_id FROM search_embedding_inputs)' if has_inputs else ''
        predicate = f'''WHERE NOT EXISTS(SELECT 1 FROM chunk_embeddings e WHERE e.chunk_id=c.id)
            OR c.content_unit_id IN (SELECT rowid FROM content_fts WHERE content_fts MATCH ?)
            {recorded_clause}'''
        parameters = [INDEX_MATCH]
    # Read as it goes, and only the ids kept: held at once, the texts are the
    # whole corpus twice over. `embed` applies the same spelling to them.
    chunks = conn.execute(
        f"""SELECT c.id, substr(cu.content, c.char_start + 1, c.char_end - c.char_start)
            FROM content_chunks c
            JOIN content_units cu ON c.content_unit_id = cu.id
            {predicate} ORDER BY c.id""", parameters,
    )
    rows, input_hashes = [], {}
    for cid, text in chunks:
        folded = normalize(text)
        # Only altered inputs need a fingerprint. Keeping one also lets a
        # later table revision restore a word to its original model input.
        fingerprint = hashlib.sha256(folded.encode()).hexdigest() if folded != text or cid in recorded else None
        changed = fingerprint is not None and recorded.get(cid) != fingerprint
        if not args.incremental or cid not in existing or changed:
            rows.append(cid)
            if fingerprint is not None: input_hashes[cid] = fingerprint
    if args.limit:
        rows = rows[: args.limit]

    print(f"{len(rows)} chunks, {DIMS} dims int8 "
          f"-> {len(rows) * DIMS / 1048576:.1f} MB")

    if not args.write:
        print("\ndry run — use --incremental --write to update, or --rebuild --write to replace every vector")
        return

    model = load_model() if rows and args.rebuild else None
    conn.executescript(SCHEMA)
    removed_inputs = conn.execute(
        'DELETE FROM search_embedding_inputs WHERE chunk_id NOT IN (SELECT id FROM content_chunks)'
    ).rowcount
    if args.rebuild:
        conn.execute("DELETE FROM chunk_embeddings")
        conn.execute("DELETE FROM search_embedding_inputs")

    if rows:
        cache = EmbeddingCache(CACHE_PATH, MODEL_DIR / "model_quantized.onnx", MAX_TOKENS)
    reused = 0
    started = time.monotonic()
    for offset in range(0, len(rows), BATCH):
        batch = rows[offset : offset + BATCH]
        # What `embed` gives the model, so that is what a vector is kept under.
        texts = [normalize(text) for text in read_texts(conn, batch)]
        vectors = {} if args.rebuild else cache.get(texts)
        missing = [text for text in dict.fromkeys(texts) if text not in vectors]
        reused += len(texts) - len(missing)
        if missing:
            model = model or load_model()
            made = {text: vector.tobytes()
                    for text, vector in zip(missing, quantize(embed(*model, missing)))}
            cache.put(made)
            vectors.update(made)

        conn.executemany(
            "INSERT OR REPLACE INTO chunk_embeddings (chunk_id, vector) VALUES (?, ?)",
            [(cid, vectors[text]) for cid, text in zip(batch, texts)],
        )
        conn.executemany(
            'INSERT OR REPLACE INTO search_embedding_inputs VALUES (?, ?, ?)',
            [(cid, SPELLING_VERSION, input_hashes[cid]) for cid in batch if cid in input_hashes],
        )

        done = offset + len(batch)
        if done % (BATCH * 25) == 0 or done == len(rows):
            rate = done / (time.monotonic() - started)
            remaining = (len(rows) - done) / rate
            print(f"  {done}/{len(rows)}  {rate:.0f}/s  "
                  f"~{remaining / 60:.1f} min left", flush=True)
            conn.commit()

    conn.commit()
    if rows:
        cache.close()
    if reused:
        print(f"  {reused} of them were computed before and kept")
    if rows or removed_inputs or args.rebuild:
        conn.execute("VACUUM")

    stored = conn.execute("SELECT count(*) FROM chunk_embeddings").fetchone()[0]
    print(f"stored {stored} embeddings in {(time.monotonic() - started) / 60:.1f} min")
    conn.close()


if __name__ == "__main__":
    main()
