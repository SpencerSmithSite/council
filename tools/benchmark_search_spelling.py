#!/usr/bin/env python3
"""Prepare an isolated full-corpus benchmark; never write to the input database.

python3 tools/benchmark_search_spelling.py --db assets/theology.db \
    --units /path/to/eebo_units.json --out dist/spelling/benchmark.db
Then run the opt-in Swift SearchSpellingBenchmarkTests against that output.
"""
import argparse
import hashlib
import json
import sqlite3
import subprocess
import sys
from pathlib import Path


def unit_digest(conn):
    digest = hashlib.sha256()
    for row in conn.execute('SELECT * FROM content_units ORDER BY id'):
        digest.update(json.dumps(row, ensure_ascii=False).encode())
        digest.update(b'\n')
    return digest.hexdigest()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--db', type=Path, required=True)
    parser.add_argument('--units', type=Path)
    parser.add_argument('--out', type=Path, required=True)
    args = parser.parse_args()
    if args.out.exists(): raise SystemExit('Output already exists; choose a fresh path')
    args.out.parent.mkdir(parents=True, exist_ok=True)
    source = sqlite3.connect(f'file:{args.db.resolve()}?mode=ro', uri=True)
    target = sqlite3.connect(args.out)
    source.backup(target)
    source.close(); target.close()
    if args.units:
        with args.out.with_suffix('.load.log').open('w') as log:
            subprocess.run([sys.executable, str(Path(__file__).with_name('load_ccel.py')),
                '--db', str(args.out), '--units', str(args.units), '--write'],
                stdout=log, stderr=subprocess.STDOUT, check=True)
    conn = sqlite3.connect(args.out)
    for table in ['spelling_fts', 'spelling_index_state']:
        conn.execute(f'DROP TABLE IF EXISTS {table}')
    conn.commit()
    conn.execute('VACUUM')
    result = {'database': str(args.out.resolve()), 'unitDigest': unit_digest(conn),
        'sources': conn.execute('SELECT count(*) FROM sources').fetchone()[0],
        'units': conn.execute('SELECT count(*) FROM content_units').fetchone()[0],
        'characters': conn.execute('SELECT sum(length(content)) FROM content_units').fetchone()[0]}
    args.out.with_suffix('.before.json').write_text(json.dumps(result, indent=2)+'\n')
    print(json.dumps(result), flush=True)
    conn.close()


if __name__ == '__main__': main()
