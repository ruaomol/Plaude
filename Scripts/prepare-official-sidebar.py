#!/usr/bin/env python3
"""Install the project's retained sidebar SVGs, without an external app dependency."""
import hashlib
import json
from pathlib import Path
source = Path(__file__).resolve().parents[1] / 'Resources/Reference/ClaudeUI/runtime/native/Activity/Sidebar'
target = Path.home() / 'Library/Application Support/Plaude/Activity/Sidebar'
target.mkdir(parents=True, exist_ok=True)
manifest = {}
for name in ['session-progress', 'session-artifacts', 'session-context']:
    for suffix in ['', '-dark']:
        filename = name + suffix + '.svg'
        data = (source / filename).read_bytes()
        (target / filename).write_bytes(data)
        manifest[filename] = {'source': 'runtime/native/Activity/Sidebar/' + filename, 'sha256': hashlib.sha256(data).hexdigest()}
(target / 'manifest.json').write_text(json.dumps(manifest, indent=2) + '\n')
print(f'Prepared {len(manifest)} original SVGs in {target}')
