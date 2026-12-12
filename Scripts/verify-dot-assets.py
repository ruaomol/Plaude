"""Check the pinned Duet artwork before staging. Does not need an installed app."""
import hashlib
import json
from pathlib import Path
import re
import sys

root = Path(sys.argv[1]) if len(sys.argv) > 1 else Path(__file__).resolve().parents[1] / 'Resources/Reference/Duet'
manifest = json.loads((root / 'SOURCE.json').read_text())
files = {item['path']: item for item in manifest['files']}
assert set(files) == {'DotArtwork.bundle/Contents/Resources/Assets.car', 'aibo_morning_drawings.json',
                      'work-captions.json', 'login-captions.json', 'duet-mark.json', 'phone-icons.json',
                      'notification-app-icon.svg'}
for name, item in files.items():
    assert hashlib.sha256((root / name).read_bytes()).hexdigest() == item['sha256'], name
icons = json.loads((root / 'phone-icons.json').read_text())
assert set(icons) == set('Menu Add Microphone Voice Chat ChatFilled Tasks TasksFilled Create Laptop Lightbulb Search Document PinFilled Ticket channels channel mark apps'.split())
assert all(svg.startswith('<svg ') and 'viewBox=' in svg and svg.endswith('</svg>') and '<path ' in svg for svg in icons.values())
notice = (root / 'notification-app-icon.svg').read_text()
assert 'viewBox="0 0 100 100"' in notice and notice.count('<path ') == 2
assert all(color in notice for color in ('#FAFAF8', '#D97757', '#141413'))
assert not re.search(r'<(?:script|image|use)\b|\bhref\s*=', notice)

captions = json.loads((root / 'work-captions.json').read_text())
assert set(captions) == {'zh-CN', 'ja-JP', 'en-US'}
for table in captions.values():
    assert len(table) == 9 and table.keys() == captions['en-US'].keys()
    assert all(key.startswith('aibo_work_caption_') and text for key, text in table.items())
login = json.loads((root / 'login-captions.json').read_text())
assert login.keys() == captions.keys()
for table in login.values():
    assert set(table) == {'aibo_login_can_' + k for k in ('plan_week', 'make_things', 'take_actions')}
    assert all(text.strip() for text in table.values())
mark = json.loads((root / 'duet-mark.json').read_text())
assert {key: len(value) for key, value in mark.items()} == dict(idle=35, work=20, write=15, done=19)
point = r'-?\d+(?:\.\d+)? -?\d+(?:\.\d+)?'
outline = re.compile(rf'(?:M{point}(?:L{point})+Z)+')
for clip in mark.values():
    for frame in clip:
        assert len(frame) == 2 and all(outline.fullmatch(path) for path in frame)
sheet = json.loads((root / 'aibo_morning_drawings.json').read_text())
drawings = sheet['drawings']
assert (sheet['side'], sheet['fps'], len(drawings)) == (320, 12, 78)
assert sum(len(art['frames']) for art in drawings.values()) == 2150
for name, art in drawings.items():
    for frame in art['frames']:
        assert frame.keys() <= {'ink', 'shape', 'paper'} and 'ink' in frame
        for path in frame.values():
            assert re.fullmatch(r'[Mlz0-9 \-]*', path), name
print('PASS: Duet', manifest['version'], 'catalog, 27 work and 9 login captions, 19 phone icons, exact notification badge, 89 web mark frames and 78 drawings, 2150 frames at 12 fps')
