#!/usr/bin/env python3
"""Prepare locally obtained, public reference sprites for native playback; never bundle them."""
import json
import re
import subprocess
from pathlib import Path
source = Path(__file__).resolve().parent.parent / 'Artifacts/reference-notes/official-web'
root = Path.home() / 'Library/Application Support/Plaude/Activity/TurnStatus'
root.mkdir(parents=True, exist_ok=True)
manifest = {}
for filename in ['c98f11b7a-C_r4KHf4.js', 'cca15fd43-BNa5X2kr.js']:
    text = (source / filename).read_text()
    entries = re.findall(r"(\w+):\{svg:'([^']+)',width:(\d+),height:(\d+),frameCount:(\d+),speed:(\d+)\}", text)
    if not entries:
        raise RuntimeError('Unexpected reference asset: ' + filename)
    for name, svg, width, height, frames, speed in entries:
        svg = svg.replace('<svg ', '<svg fill="#d97757" ', 1)
        (root / (name + '.svg')).write_text(svg)
        manifest[name] = dict(width=int(width), height=int(height), frameCount=int(frames), speed=int(speed))
(root / 'manifest.json').write_text(json.dumps(manifest, indent=2) + '\n')
print(json.dumps(manifest, indent=2))
subprocess.run(['swift', str(Path(__file__).with_name('rasterize-official-motion.swift'))], check=True)
