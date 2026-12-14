#!/usr/bin/env python3
"""Verify the original rules, their one declared adaptation and call assets."""
import hashlib,json
from pathlib import Path
root=Path(__file__).resolve().parents[1]
vendor=root/'Resources/Companion/Eidolon'
pin=json.loads((vendor/'UPSTREAM.json').read_text())
assert pin['revision']=='d952a11730be905408dc3fcbc8131e7ecd5dc09a'
rules=(vendor/'turn_taking.py').read_text().replace('Lang = Literal["ja", "zh"]  # The upstream type alias; no remote reply/TTS dependencies.','from eidolon.reply_format import Lang')
assert hashlib.sha256(rules.encode()).hexdigest()==pin['sourceFiles']['backend/src/eidolon/turn_taking.py']
assert hashlib.sha256((root/'Tests/Eidolon/test_upstream_turn_taking.py').read_bytes()).hexdigest()==pin['sourceFiles']['backend/tests/test_turn_taking.py']
assert (vendor/'LICENSE-AGPL-3.0').stat().st_size>30000
assets=json.loads((root/'Resources/Clawd/CALL-ASSETS.json').read_text())
assert len(assets['files'])==10
for name,digest in assets['files'].items():
    assert hashlib.sha256((root/'Resources/Clawd'/name).read_bytes()).hexdigest()==digest,name
print('PASS: original Eidolon state machine and tests; declared type-only adaptation; AGPL notice; ten animated phone assets')
