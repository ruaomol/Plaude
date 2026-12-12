#!/usr/bin/env python3
"""Hand-drawn faces on Clawd's existing 15×15 pixel grid; no new body or props."""
import hashlib
import json
from pathlib import Path

root = Path(__file__).resolve().parents[1] / 'Resources/Clawd'
# Straight horizontal/vertical bars only. Personality comes from gaze, aperture
# and the existing performance, not stepped curves, chevrons or drawn eyebrows.
# Each pair is (initial reaction, quiet holding face), in source-grid rectangles.
faces = {
    'happy': ([(4,9,2,1),(10,9,2,1)],[(4,8,1,2),(10,8,1,2)]),
    'amused': ([(3,9,3,1),(9,9,3,1)],[(4,9,2,1),(10,9,2,1)]),
    'shy': ([(4,9,1,1),(10,9,1,1)],[(4,8,1,2),(10,9,1,1)]),
    'sad': ([(4,10,1,1),(10,10,1,1)],[(4,9,1,2),(10,9,1,2)]),
    'annoyed': ([(3,9,3,1),(9,9,3,1)],[(4,9,2,1),(10,9,2,1)]),
    'angry': ([(4,8,2,1),(10,8,2,1)],[(4,8,1,2),(10,8,1,2)]),
    'surprised': ([(4,7,1,3),(10,7,1,3)],[(4,8,1,2),(10,8,1,2)]),
    'curious': ([(4,8,1,2),(10,9,1,1)],[(4,8,1,2),(10,8,1,2)]),
    'tired': ([(3,10,3,1),(9,10,3,1)],[(4,10,2,1),(10,10,2,1)]),
}

def bars(rectangles):
    return ''.join(f'<rect x="{x}" y="{y}" width="{width}" height="{height}"/>' for x,y,width,height in rectangles)

files = {}
for name, (eyes, rest) in faces.items():
    svg = ('<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 15 15" shape-rendering="crispEdges">\n'
           f'  <g class="face-peak"><g class="eyes-blink" fill="#000000">{bars(eyes)}</g></g>\n'
           f'  <g class="face-rest" style="display:none"><g class="eyes-blink" fill="#000000">{bars(rest)}</g></g>\n</svg>\n')
    filename = f'clawd-call-face-{name}.svg'
    (root / filename).write_text(svg)
    files[filename] = hashlib.sha256(svg.encode()).hexdigest()
(root / 'CALL-EXPRESSIONS.json').write_text(json.dumps({
    'style': 'Straight horizontal/vertical eye bars only; no stepped curves, chevrons, brows or added mouths. Original palette, body, phone and continuous activity motion.',
    'files': files,
    'performance': {'file':'call-performance.js','sha256':hashlib.sha256((root/'call-performance.js').read_bytes()).hexdigest()},
}, indent=2) + '\n')
print(f'Built {len(files)} matching call expressions')
