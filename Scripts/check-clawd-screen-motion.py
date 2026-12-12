#!/usr/bin/env python3
"""Check the screen rig plus connected skin in actual native WebKit frames.

Run CallScreenShare first, then this script with the app's Python (Pillow).
This inspects rendered evidence; it does not edit images or replace visual QA.
"""
from pathlib import Path
import hashlib
import json
import re
import xml.etree.ElementTree as ET
import sys

repo = Path(__file__).resolve().parents[1]
assets = repo / 'Resources/Clawd'
manifest = json.loads((assets / 'SCREEN-ASSETS.json').read_text())
for name, expected in manifest['files'].items():
    data = (assets / name).read_bytes()
    assert hashlib.sha256(data).hexdigest() == expected, name
    root = ET.fromstring(data)
    rig = next(e for e in root.iter() if e.get('id') == 'call-emotion-pose')
    crab = next(e for e in rig if e.get('class') == 'crab')
    for part in ['left-claw', 'right-claw']:
        assert any(e.get('class') == part for e in crab), (name, part, 'not in shared rig')
    style = next(e.text for e in root.iter() if e.tag.endswith('style'))
    # Body may translate. Limb keyframes stay joint rotations, not floating
    # position changes. Read only the actual limb animation names.
    for group in re.findall(r'\.(?:left|right)-claw\{animation:([\w-]+)', style):
        section = style.split('@keyframes ' + group, 1)[1].split('@keyframes', 1)[0]
        assert not re.search(r'translate|scale|skew|matrix',section.split('@media', 1)[0]), (name, group)
    assert 'shadow-js' not in data.decode() and 'handset' not in data.decode()

if '--assets-only' in sys.argv:
    print('PASS: 6 screen-sharing SVG poses, pinned generated hashes, shared rig and fixed shoulder joints')
    raise SystemExit(0)

from PIL import Image

path = repo / 'Artifacts/clawd-screen-share/screen-poses.gif'
movie = Image.open(path)
failures = []
for number in range(movie.n_frames):
    movie.seek(number)
    rgb = movie.convert('RGB')
    width, height = rgb.size
    pixels = rgb.load()
    for index, pose in enumerate(manifest['states']):
        left, right = index * width // 6, (index + 1) * width // 6
        skin = {(x, y) for y in range(height) for x in range(left, right)
                if abs(pixels[x, y][0] - 222) < 15 and abs(pixels[x, y][1] - 136) < 15 and abs(pixels[x, y][2] - 109) < 15}
        components = []
        while skin:
            pending, count = [skin.pop()], 0
            while pending:
                x, y = pending.pop()
                count += 1
                for dx, dy in [(1, 0), (-1, 0), (0, 1), (0, -1), (1, 1), (-1, 1), (1, -1), (-1, -1)]:
                    point = x + dx, y + dy
                    if point in skin:
                        skin.remove(point)
                        pending.append(point)
            if count > 10: components.append(count)
        if len(components) != 1:
            failures.append(dict(frame=number, pose=pose, components=components))
result = dict(passed=not failures, frames=movie.n_frames, poses=6,
              sharedRig=True, shoulderAnchors=True, detachedSkinComponents=failures[:12])
(path.parent / 'limb-continuity.json').write_text(json.dumps(result, indent=2) + '\n')
print(json.dumps(result))
assert not failures, 'Detached limb in native rendered frames'
