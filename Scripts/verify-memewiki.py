#!/usr/bin/env python3
"""Verify the pinned dictionary and the unchanged reusable upstream methods."""
import ast
import hashlib
import json
from pathlib import Path
import sqlite3

base = Path(__file__).resolve().parents[1] / 'Resources/RuntimeBridge/Vendor/MemeWiki'
pin = json.loads((base / 'SOURCE.json').read_text())
assert pin['commit'] == '59ac494940158675307b11bc44a8436e3406a668'
for row in pin['files'] + pin.get('hostFiles', []):
    path = (base / row['path']).resolve()
    assert path.is_relative_to(base.resolve())
    assert hashlib.sha256(path.read_bytes()).hexdigest() == row['sha256'], row['path']

def members(path, name):
    cls = next(n for n in ast.parse(path.read_text()).body if isinstance(n, ast.ClassDef) and n.name == name)
    return {n.name if isinstance(n, ast.FunctionDef) else n.targets[0].id: ast.dump(n, include_attributes=False)
            for n in cls.body if isinstance(n, ast.FunctionDef) or isinstance(n, ast.Assign) and isinstance(n.targets[0], ast.Name)}

original = members(base / 'upstream_main.py', 'MemeWiki')
adapted = members(base / 'core.py', 'MemeWikiCore')
for name in pin['reusedMethods'] + pin['reusedAttributes']:
    assert original[name] == adapted[name], name
with sqlite3.connect((base / 'memes.db').as_uri() + '?mode=ro&immutable=1', uri=True) as db:
    assert db.execute('PRAGMA quick_check').fetchone()[0] == 'ok'
    count = db.execute('SELECT COUNT(*) FROM memes').fetchone()[0]
    assert count == pin['entryCount'] == 6660
    evidence = json.loads((base / 'usage-evidence.json').read_text())
    assert evidence['formatVersion'] == 1
    for slug, rows in evidence['entries'].items():
        assert db.execute('SELECT 1 FROM memes WHERE slug=?', (slug,)).fetchone()
        assert 0 < len(rows) <= 2
        assert all(set(row) == {'kind', 'text', 'url', 'retrievedAt'} and row['url'].startswith('https://')
                   and 0 < len(row['text']) <= 160 for row in rows)
    with sqlite3.connect((base / 'call-search.db').as_uri() + '?mode=ro&immutable=1', uri=True) as search:
        assert search.execute('PRAGMA quick_check').fetchone()[0] == 'ok'
        assert search.execute('SELECT COUNT(*) FROM entries').fetchone()[0] == count
        assert {row[0] for row in search.execute('SELECT title FROM entries')} == {row[0] for row in db.execute('SELECT title FROM memes')}
        for name in ('memes.db', 'usage-evidence.json'):
            assert search.execute('SELECT value FROM meta WHERE key=?', (name + '.sha256',)).fetchone()[0] == hashlib.sha256((base / name).read_bytes()).hexdigest()
        source_text = (base.parents[1] / 'call_memes.py').read_text()
        module = ast.parse(source_text)
        tokenizer = ast.get_source_segment(source_text, next(n for n in module.body if isinstance(n, ast.FunctionDef) and n.name == 'search_terms')).strip()
        assert search.execute("SELECT value FROM meta WHERE key='tokenizer.sha256'").fetchone()[0] == hashlib.sha256(tokenizer.encode()).hexdigest()
print(f'PASS: MemeWiki {pin["version"]}, {count} original entries, MIT/source pin and {len(pin["reusedMethods"])} unchanged lookup/formatting methods')
