#!/usr/bin/env python3
"""Pin the installed Grok Bot's inert UI inputs; never read account data."""
import hashlib
import json
import plistlib
import struct
from pathlib import Path

root = Path(__file__).resolve().parents[1]
app = Path('/Applications/Grok Bot.app')
info = plistlib.loads((app / 'Contents/Info.plist').read_bytes())
if info['CFBundleShortVersionString'] != '1.1.0':
    raise SystemExit('Inspect this application version before changing the UI source lock')
files = ['index.eager-app-Cji2jV06.js', 'index-BkOHlEB9.css',
         'index.eager-platform-B-dP4sqR.js', 'index.eager-vendor-4K645d8W.js',
         'chunk-view-CFxM1i_V.js', 'chunk-receipt-shell-DcjWiAZW.js']
destination = root / 'Resources/Reference/BotMode/GrokBot110'
destination.mkdir(parents=True, exist_ok=True)
with (app / 'Contents/Resources/app.asar').open('rb') as source:
    header = struct.unpack('<4I', source.read(16))
    tree = json.loads(source.read(header[3]))
    offset = 8 + header[1]
    hashes = {}
    for name in files:
        entry = tree
        for part in ('dist/renderer/assets/' + name).split('/'):
            entry = entry['files'][part]
        source.seek(offset + int(entry['offset']))
        data = source.read(entry['size'])
        (destination / name).write_bytes(data)
        hashes[name] = hashlib.sha256(data).hexdigest()
(destination / 'SOURCE.json').write_text(json.dumps({
    'application': 'Grok Bot', 'version': info['CFBundleShortVersionString'],
    'bundleID': info['CFBundleIdentifier'], 'archive': 'Contents/Resources/app.asar',
    'files': hashes, 'scope': 'Static renderer UI only. No application stores, account data, telemetry or network initializers execute.'
}, indent=2) + '\n')
print('Pinned Grok Bot 1.1.0 message, preview, call, receipt, button, sleep and stylesheet inputs')
