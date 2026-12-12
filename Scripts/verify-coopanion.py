#!/usr/bin/env python3
"""Check the reviewed Coopanion input, including files not compiled at runtime."""
from pathlib import Path
import hashlib, json
root = Path(__file__).resolve().parents[1]/'Resources/Companion/Coopanion'
manifest = json.loads((root/'UPSTREAM.json').read_text())
assert manifest['commit'] == '8829fd4fd0916f2c65f824daa63e503eff042b8a'
for entry in manifest['files']:
    file = (root/entry['file']).resolve()
    assert file.is_relative_to(root), entry['file']
    assert hashlib.sha256(file.read_bytes()).hexdigest() == entry['sha256'], entry['file']
assert (root/'LICENSE').read_bytes() == (root/'Source/LICENSE').read_bytes()
print(f"Verified {len(manifest['files'])} pinned Coopanion inputs ({manifest['release']})")
