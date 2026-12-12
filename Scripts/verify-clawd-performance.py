#!/usr/bin/env python3
"""Verify the pinned offline speech runtime and attribution before packaging."""
import hashlib, json
from pathlib import Path
root = Path(__file__).resolve().parents[1] / 'Resources/Companion'
pin = json.loads((root/'UPSTREAM.json').read_text())
assert pin['revision'] == '04ce022a8c1e96e6053d9cbbe8f6dc555aa93f33'
for name, digest in pin['files'].items():
    assert hashlib.sha256((root/name).read_bytes()).hexdigest() == digest, name
bank = json.loads((root/'bank.json').read_text())
assert len(bank['units']) == 407
assert all(len(value) == 2 and value[0] >= 0 and 0 < value[1] < 1 for value in bank['units'].values())
for name in ['UPSTREAM-LICENSE','THIRD_PARTY_NOTICES.md','CMUDICT-LICENSE','IPADIC-COPYING','UNICODE-LICENSE']:
    assert (root/name).stat().st_size > 100, name
assert "clawdReadSpeechData" in (root/'phonemes.js').read_text()
fonts = json.loads((root/'Typography/provenance.json').read_text())
assert fonts['license'] == 'SIL OFL 1.1' and {x['size'] for x in fonts['files']} == {10, 12}
for entry in fonts['files']:
    assert hashlib.sha256((root/'Typography'/entry['file']).read_bytes()).hexdigest() == entry['sha256']
assert 'SIL OPEN FONT LICENSE' in (root/'Typography/LICENSE-OFL').read_text()
print('PASS: 407 speech units, offline pronunciation runtime, resource hashes and licenses')
print('PASS: original 10px/12px CJK pixel fonts, pinned hashes and OFL license')
