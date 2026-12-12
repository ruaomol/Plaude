#!/usr/bin/env python3
"""Verify the fixed upstream inputs actually compiled into the companion."""
import hashlib
import json
from pathlib import Path

root = Path(__file__).resolve().parents[1] / 'Resources/Companion/OrbCordis'
manifest = json.loads((root / 'UPSTREAM.json').read_text())
assert manifest['commit'] == '317ec4a134c859738402ffc64eac03176d9170d6'
assert manifest['repository'] == 'https://github.com/mini-yifan/dsh-orb-cordis'
for entry in manifest['files']:
    path = (root / entry['file']).resolve()
    assert path.is_relative_to(root.resolve()), entry
    assert hashlib.sha256(path.read_bytes()).hexdigest() == entry['sha256'], entry['file']
print(f"PASS: {len(manifest['files'])} pinned Orb Cordis inputs; original native selection, transcript and geometry sources")
