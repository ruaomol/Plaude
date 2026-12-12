#!/usr/bin/env python3
"""Verify the pinned, unmodified upstream theme and artwork before packaging."""
from pathlib import Path
import hashlib
import json
import xml.etree.ElementTree as ET

root = Path(__file__).resolve().parents[1] / "Resources" / "Clawd"
pin = json.loads((root / "UPSTREAM.json").read_text())
theme = json.loads((root / "theme.json").read_text())

def sha(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()

assert sha(root / "theme.json") == pin["themeSHA256"], "Upstream theme changed without repinning"
assert len(pin["assets"]) == 50
for name, expected in pin["assets"].items():
    assert Path(name).name == name and sha(root / name) == expected, f"Upstream artwork mismatch: {name}"

def references(value):
    if isinstance(value, str) and value.startswith("clawd-") and value.endswith(".svg"):
        yield value
    elif isinstance(value, list):
        for child in value:
            yield from references(child)
    elif isinstance(value, dict):
        for child in value.values():
            yield from references(child)

for name in references(theme):
    assert (root / name).is_file(), f"Missing state/reaction asset: {name}"
for name in ["ARTWORK-LICENSE", "UPSTREAM-LICENSE"]:
    assert (root / name).stat().st_size > 100
expressions = json.loads((root / 'CALL-EXPRESSIONS.json').read_text())
assert len(expressions['files']) == 9
for name, digest in expressions['files'].items():
    assert Path(name).name == name and sha(root/name) == digest, name
    svg=ET.parse(root/name)
    assert not list(svg.iter('{http://www.w3.org/2000/svg}path')), 'Call expressions use straight rectangular bars only'
    eyes=list(svg.iter('{http://www.w3.org/2000/svg}rect'))
    assert len(eyes)==4 and all(float(rect.attrib['width'])==1 or float(rect.attrib['height'])==1 for rect in eyes)
assert sha(root/expressions['performance']['file']) == expressions['performance']['sha256']
print(f"PASS: {len(pin['assets'])} original assets, theme references and licenses at {pin['revision']}")
