#!/usr/bin/env python3
"""Build a public, read-only retrieval index; never read phone/user records."""
import hashlib
import inspect
import json
from pathlib import Path
import sqlite3
import sys

repo = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(repo / 'Resources/RuntimeBridge'))
from call_memes import search_terms

base = repo / 'Resources/RuntimeBridge/Vendor/MemeWiki'
target = base / 'call-search.db'
temporary = target.with_suffix('.building')
temporary.unlink(missing_ok=True)
pin = json.loads((base / 'SOURCE.json').read_text())
evidence = json.loads((base / 'usage-evidence.json').read_text())['entries']
with sqlite3.connect((base / 'memes.db').as_uri() + '?mode=ro&immutable=1', uri=True) as source, sqlite3.connect(temporary) as output:
    output.execute('CREATE TABLE entries(id INTEGER PRIMARY KEY, title TEXT UNIQUE NOT NULL)')
    output.execute('CREATE TABLE meta(key TEXT PRIMARY KEY, value TEXT NOT NULL)')
    output.execute("CREATE VIRTUAL TABLE passages USING fts5(title, usage, content='', tokenize='unicode61')")
    for identifier, (title, slug, usage, origin, other) in enumerate(source.execute('SELECT title, slug, usage, origin, other FROM memes ORDER BY title'), 1):
        text = '\n'.join([usage or '', origin or '', other or ''] + [row['text'] for row in evidence.get(slug or title, [])])
        output.execute('INSERT INTO entries VALUES (?,?)', (identifier, title))
        output.execute('INSERT INTO passages(rowid,title,usage) VALUES (?,?,?)',
                       (identifier, ' '.join(search_terms(title)), ' '.join(search_terms(text))))
    for name in ('memes.db', 'usage-evidence.json'):
        output.execute('INSERT INTO meta VALUES (?,?)', (name + '.sha256', hashlib.sha256((base / name).read_bytes()).hexdigest()))
    # Source text is stable across Python's version-specific AST fields.
    tokenizer = inspect.getsource(search_terms).strip()
    output.execute('INSERT INTO meta VALUES (?,?)', ('tokenizer.sha256', hashlib.sha256(tokenizer.encode()).hexdigest()))
    output.execute("INSERT INTO passages(passages) VALUES ('optimize')")
    output.commit()
    assert output.execute('PRAGMA quick_check').fetchone()[0] == 'ok'
temporary.replace(target)
pin['hostFiles'] = [row for row in pin.get('hostFiles', []) if row['path'] != target.name]
pin['hostFiles'].append({'path': target.name, 'sha256': hashlib.sha256(target.read_bytes()).hexdigest(),
                         'purpose': 'Derived title/usage retrieval index, rebuilt by Scripts/build-memewiki-search.py; no user data, trigger or reply policy.'})
for row in pin['hostFiles']:
    row['sha256'] = hashlib.sha256((base / row['path']).read_bytes()).hexdigest()
(base / 'SOURCE.json').write_text(json.dumps(pin, ensure_ascii=False, indent=2) + '\n')
print(f'Built {identifier} public usage passages: {target.stat().st_size:,} bytes')
