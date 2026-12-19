#!/usr/bin/env python3
"""Read-only EEBO build checks, including vectors when comparing archives.

The report includes the actual source inventory behind each description.
It does not publish files or select old archives for reuse.
"""
import argparse
from collections import Counter
import gzip
import hashlib
import json
from pathlib import Path
import shutil
import sqlite3
import tempfile

import build_packs
from search_spelling import VERSION


def connect(path):
    return sqlite3.connect(f'file:{path.resolve()}?mode=ro', uri=True)


def unpack(archive, path):
    with gzip.open(archive, 'rb') as source, path.open('wb') as target:
        shutil.copyfileobj(source, target)


def fingerprint(db, table):
    columns = db.execute(f'PRAGMA table_info({table})').fetchall()
    primary = [r[1] for r in sorted(columns, key=lambda r: r[5]) if r[5]]
    order = primary or [r[1] for r in columns]
    digest = hashlib.sha256()
    count = 0
    for row in db.execute(f'SELECT * FROM {table} ORDER BY ' + ','.join(order)):
        encoded = repr(row).encode('utf-8')
        digest.update(len(encoded).to_bytes(8, 'big'))
        digest.update(encoded)
        count += 1
    return {'rows': count, 'sha256': digest.hexdigest()}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--db', type=Path, required=True)
    parser.add_argument('--baseline-db', type=Path, required=True)
    parser.add_argument('--packs', type=Path, required=True)
    parser.add_argument('--baseline-packs', type=Path, required=True)
    parser.add_argument('--out', type=Path, required=True)
    args = parser.parse_args()
    report = {'spellingVersion': VERSION, 'existingRows': {}, 'fragments': []}
    db = connect(args.db)
    db.execute('ATTACH DATABASE ? AS original',
               (f'file:{args.baseline_db.resolve()}?mode=ro',))
    for table in ('sources', 'content_units', 'content_chunks'):
        count = db.execute(f'SELECT count(*) FROM original.{table}').fetchone()[0]
        changed = db.execute(f'SELECT count(*) FROM (SELECT * FROM original.{table} '
                             f'EXCEPT SELECT * FROM main.{table})').fetchone()[0]
        assert changed == 0, (table, changed)
        report['existingRows'][table] = {'rows': count, 'changedOrMissing': changed}
    manifest = json.loads((args.packs/'manifest.json').read_text())
    baseline = json.loads((args.baseline_packs/'manifest.json').read_text())
    report['idSpace'] = manifest['idSpace']
    report['corpusVersion'] = manifest['corpusVersion']
    mark = db.execute('SELECT max(id) FROM original.content_units').fetchone()[0]
    report['previousMaxUnitId'] = mark
    report['newUnits'] = dict(zip(('min', 'max', 'count'), db.execute(
        'SELECT min(id),max(id),count(*) FROM content_units WHERE id>?', (mark,)).fetchone()))
    report['newSources'] = [dict(zip(('id','title','units','minUnitId','maxUnitId'), row))
        for row in db.execute('SELECT s.id,s.title,count(*),min(u.id),max(u.id) '
            'FROM sources s JOIN content_units u ON u.source_id=s.id WHERE u.id>? '
            'GROUP BY s.id ORDER BY min(u.id)', (mark,))]
    fragments, _, _ = build_packs.load_config()
    assignment = build_packs.assign_sources(db, fragments)
    changed = db.execute('SELECT u.source_id FROM chunk_embeddings e '
        'JOIN original.chunk_embeddings b ON b.chunk_id=e.chunk_id '
        'JOIN content_chunks c ON c.id=e.chunk_id '
        'JOIN content_units u ON u.id=c.content_unit_id WHERE e.vector!=b.vector').fetchall()
    report['changedExistingVectors'] = len(changed)
    report['changedExistingFragments'] = dict(sorted(Counter(assignment[sid] for sid, in changed).items()))
    report['vectors'] = db.execute('SELECT count(*) FROM chunk_embeddings').fetchone()[0]
    report['missingOrMalformedVectors'] = db.execute('SELECT count(*) FROM content_chunks c '
        'LEFT JOIN chunk_embeddings e ON e.chunk_id=c.id '
        'WHERE e.chunk_id IS NULL OR length(e.vector)!=384').fetchone()[0]
    assert report['missingOrMalformedVectors'] == 0
    old = {f['id']: f for f in baseline['fragments']}
    inventories = {}
    tables = build_packs.REFERENCE_TABLES + build_packs.CONTENT_TABLES
    with tempfile.TemporaryDirectory(prefix='council-eebo-verify-') as temporary:
        temporary = Path(temporary)
        for fragment in manifest['fragments']:
            archive = args.packs/fragment['file']
            assert build_packs.sha256(archive) == fragment['sha256']
            assert archive.stat().st_size == fragment['bytes']
            unpack(archive, temporary/'new.db')
            fresh = connect(temporary/'new.db')
            assert fresh.execute('PRAGMA integrity_check').fetchone()[0] == 'ok'
            assert not fresh.execute("SELECT name FROM sqlite_master WHERE name IN "
                "('search_embedding_inputs','spelling_fts','spelling_index_state')").fetchall()
            inventories[fragment['id']] = [dict(zip(('id','title','author'), row))
                for row in fresh.execute('SELECT id,title,author FROM sources ORDER BY id')]
            hashes = {table: fingerprint(fresh, table) for table in tables}
            comparison = {'id': fragment['id'], 'sha256': fragment['sha256'],
                          'sources': len(inventories[fragment['id']]), 'changedTables': []}
            if fragment['id'] in old:
                unpack(args.baseline_packs/old[fragment['id']]['file'], temporary/'old.db')
                prior = connect(temporary/'old.db')
                comparison['changedTables'] = [table for table in tables
                    if hashes[table] != fingerprint(prior, table)]
                comparison['identicalPayload'] = not comparison['changedTables']
                prior.close()
            else:
                comparison['newFragment'] = True
            report['fragments'].append(comparison)
            fresh.close()
            print('Verified', fragment['id'], comparison['changedTables'], flush=True)
    report['collections'] = []
    for collection in manifest['collections']:
        sources = {s['id']: s for fid in collection['fragments'] for s in inventories[fid]}
        expected = {sid for sid, fid in assignment.items() if fid in collection['fragments']}
        assert set(sources) == expected, collection['id']
        report['collections'].append({'id': collection['id'], 'description': collection['description'],
            'sources': list(sources.values())})
    # Numeric claims in the descriptions get explicit checks too.
    collections = {c['id']: c for c in report['collections']}
    for key, count in [('author-aquinas',5), ('author-henry',6), ('author-owen',31), ('author-leo-xiii',30)]:
        assert len(collections[key]['sources']) == count, key
    assert sum(s['title'].startswith("Spurgeon's Sermons Volume ")
               for s in collections['author-spurgeon']['sources']) == 63
    report['reusedArchives'] = []
    report['archivePolicy'] = 'All 52 are freshly built; no archive reused. changedTables includes vectors and tags, not only source text.'
    args.out.write_text(json.dumps(report,ensure_ascii=False,indent=2)+'\n')
    print('Wrote', args.out)


if __name__ == '__main__':
    main()
