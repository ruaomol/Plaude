#!/usr/bin/env python3
"""Retain the actual Orb Cordis algorithms and native selection reader.

Usage: python3 Scripts/vendor-orb-cordis.py /path/to/verified/upstream/checkout
No runtime, credentials, avatars, binaries or dsh agent are imported.
"""
import hashlib
import json
from pathlib import Path
import shutil
import subprocess
import sys

COMMIT = '317ec4a134c859738402ffc64eac03176d9170d6'
ROOT = Path(__file__).resolve().parents[1]
SOURCE = Path(sys.argv[1]).resolve()
assert subprocess.check_output(['git', '-C', str(SOURCE), 'rev-parse', 'HEAD'], text=True).strip() == COMMIT
DEST = ROOT / 'Resources/Companion/OrbCordis'
FILES = {
    'LICENSE': 'LICENSE',
    'THIRD-PARTY-NOTICES.md': 'THIRD-PARTY-NOTICES.md',
    'packages/helper/assets/transcript-model.js': 'Source/transcript-model.js',
    'packages/helper/src/lasso-geometry.ts': 'Source/lasso-geometry.ts',
    'packages/helper/src/overlay-geometry.ts': 'Source/overlay-geometry.ts',
    'packages/native-selection/src/macos-selection.swift': 'Source/macos-selection.swift',
    'packages/host/src/selection.ts': 'Source/selection-controller.ts',
    'packages/helper/tests/transcript-model.test.ts': 'Tests/transcript-model.test.ts',
    'packages/helper/tests/lasso-geometry.test.ts': 'Tests/lasso-geometry.test.ts',
    'packages/helper/tests/overlay-geometry.test.ts': 'Tests/overlay-geometry.test.ts',
}
entries = []
for original, relative in FILES.items():
    data = (SOURCE / original).read_bytes()
    destination = DEST / relative
    destination.parent.mkdir(parents=True, exist_ok=True)
    destination.write_bytes(data)
    entries.append({'upstream': original, 'file': relative, 'sha256': hashlib.sha256(data).hexdigest()})
(DEST / 'UPSTREAM.json').write_text(json.dumps({
    'repository': 'https://github.com/mini-yifan/dsh-orb-cordis', 'commit': COMMIT,
    'license': 'MIT', 'files': entries,
    'integration': 'Original transcript models, lasso and toolbar geometry, native macOS selection reader and host selection lifecycle. Pi owns all conversations, tools, permissions, models and background execution. Claude components and Clawd artwork own presentation.',
}, ensure_ascii=False, indent=2) + '\n')
print(f'Retained {len(entries)} fixed upstream inputs in {DEST}')
