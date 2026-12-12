#!/usr/bin/env python3
"""Verify the reviewed desktop pointer and side-dock reference snapshots."""
import hashlib
import json
from pathlib import Path

root = Path(__file__).resolve().parents[1]
for name in ('OpenBitFun', 'Daozai'):
    folder = root / 'Resources/Companion' / name
    manifest = json.loads((folder / 'UPSTREAM.json').read_text())
    assert len(manifest['commit']) == 40 and manifest['license'] == 'MIT'
    for rel, digest in manifest['files'].items():
        assert hashlib.sha256((folder / 'Source' / rel).read_bytes()).hexdigest() == digest, (name, rel)
    assert (folder / 'Source/LICENSE').read_bytes() == (root / 'Resources/ThirdPartyNotices' / (name + '-LICENSE.txt')).read_bytes()
    print(f"PASS: {name} {manifest['commit']}: {len(manifest['files'])} pinned sources and MIT notice")
