"""Extract the phone's static vectors from the pinned public Duet presentation."""
import hashlib
import json
from pathlib import Path
import re
import sys

root = Path(__file__).resolve().parents[1] / 'Resources/Reference/Duet'
manifest = json.loads((root / 'SOURCE.json').read_text())
source = next(item for item in manifest['files'] if item['path'] == 'duet-mark.json')
chunk = Path(sys.argv[1]).read_bytes()
assert hashlib.sha256(chunk).hexdigest() == source['sourceSha256']
icons = {}
# The public page chooses onDuetPage's d[] icons. The similarly named
# fallback set in v belongs to the generic presentation.
for name in ['Menu', 'Add', 'Microphone', 'Voice', 'Chat', 'ChatFilled', 'Tasks', 'TasksFilled',
             'Create', 'Laptop', 'Lightbulb', 'Search', 'Document', 'PinFilled', 'Ticket']:
    paths = re.search(rf"\b{name}:'([^']+)'", chunk.decode()).group(1)
    icons[name] = f'<svg viewBox="0 0 20 20">{paths}</svg>'
for name in ['channels', 'channel', 'mark', 'apps']:
    icons[name] = re.search(rf"\b{name}:'(<svg[^']+</svg>)'", chunk.decode()).group(1)
data = (json.dumps(icons, indent=2) + '\n').encode()
file = 'phone-icons.json'
entry = dict(path=file, source=source['source'], page=source['page'], sourceSha256=source['sourceSha256'],
             selection='Module 329094, onDuetPage branch, d paths in the original 20-unit viewport, C drawer and q.apps SVG strings. No remote player or mock data.',
             sha256=hashlib.sha256(data).hexdigest())
manifest['files'] = [item for item in manifest['files'] if item['path'] != file] + [entry]
(root / file).write_bytes(data)
(root / 'SOURCE.json').write_text(json.dumps(manifest, ensure_ascii=False, indent=2) + '\n')
