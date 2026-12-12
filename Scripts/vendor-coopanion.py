#!/usr/bin/env python3
"""Refresh the reviewed, immutable Coopanion frontend input from a Git checkout."""
from pathlib import Path
import hashlib, json, shutil, subprocess, sys

ROOT = Path(__file__).resolve().parents[1]
COMMIT = '8829fd4fd0916f2c65f824daa63e503eff042b8a'
source = Path(sys.argv[1]).resolve()
assert subprocess.check_output(['git', 'rev-parse', 'HEAD'], cwd=source, text=True).strip() == COMMIT
target = ROOT / 'Resources/Companion/Coopanion'
paths = ['LICENSE', 'package.json']
paths += [str(p.relative_to(source)) for p in sorted((source/'packages/cortico-world-desktop-pet/web').rglob('*')) if p.is_file()]
paths += ['tests/'+name for name in ['pet-actions.test.js', 'swap-motion.test.js', 'scale-slider.test.js', 'scale-slider-drag.test.js']]
files = []
for name in paths:
    data = (source/name).read_bytes()
    # Never pin a modified working copy as upstream.
    original = subprocess.check_output(['git', 'show', COMMIT+':'+name], cwd=source)
    assert data == original, name
    destination = target/'Source'/name
    destination.parent.mkdir(parents=True, exist_ok=True)
    destination.write_bytes(data)
    files.append({'file': 'Source/'+name, 'upstreamPath': name, 'sha256': hashlib.sha256(data).hexdigest()})
manifest = {'repository': 'https://github.com/Pal-AI-Lab/Coopanion', 'commit': COMMIT, 'release': 'v0.2.20',
            'license': 'AGPL-3.0-or-later', 'files': files,
            'runtime': ['Original kit createPet simulation', 'Original hover component and pointer-entry hold', 'Original size spring'],
            'adapter': 'Web/ChatSurface/coopanion-source.mjs extracts exact functions; native AppKit windows/editor and Pi own actions and sessions. Other source files are reference/test inputs only.'}
(target/'UPSTREAM.json').write_text(json.dumps(manifest, ensure_ascii=False, indent=2)+'\n')
shutil.copyfile(source/'LICENSE', target/'LICENSE')
print(f'Pinned {len(files)} Coopanion inputs at {COMMIT}')
