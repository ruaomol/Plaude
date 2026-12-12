#!/usr/bin/env python3
"""Draw the two persistent vertical co-watching rigs, with native pose projection."""
from pathlib import Path
import hashlib
import json
import sys

root=Path(__file__).resolve().parents[1]/'Resources/Clawd'
states=['opening','watching','focusing','listening','speaking','guiding']
files={}
for edge in ['left','right']:
    mirror='translate(15 0) scale(-1 1)' if edge=='right' else 'translate(0 0)'
    svg=f'''<svg xmlns="http://www.w3.org/2000/svg" viewBox="-3 1 21 18" width="500" height="500" data-side-edge="{edge}" data-motion="watching">
<defs><style>
/* The same rig stays mounted. Pose targets interpolate from the current
   computed transform; the breathing and blink clocks never restart. */
#side-attention{{transform-origin:7.5px 13px;transition:transform 420ms cubic-bezier(.22,.65,.3,1)}}
#side-grip{{transform-origin:12.65px 10px;transition:transform 460ms cubic-bezier(.22,.65,.3,1)}}
#side-gaze{{transition:transform 300ms ease-out}}
.crab{{transform-origin:7.5px 13px;animation:breathe 6.8s ease-in-out infinite}}
.scan{{transform-origin:12.65px 10px;animation:scan 9.2s ease-in-out infinite}}
.blink{{transform-origin:7.5px 9px;animation:blink 7.3s ease-in-out infinite}}
[data-motion="opening"] #side-attention{{transform:translateY(.35px) rotate(-1deg)}}
[data-motion="opening"] #side-grip{{transform:rotate(-8deg)}}
[data-motion="focusing"] #side-attention{{transform:translateY(.15px) rotate(-2deg)}}
[data-motion="focusing"] #side-grip{{transform:rotate(-7deg)}}
[data-motion="focusing"] #side-gaze{{transform:translate(.2px,-.1px)}}
[data-motion="listening"] #side-attention{{transform:translateY(-.2px) rotate(1deg)}}
[data-motion="listening"] #side-grip{{transform:rotate(11deg)}}
[data-motion="speaking"] #side-attention{{transform:translateY(-.2px) rotate(-.8deg)}}
[data-motion="speaking"] #side-grip{{transform:rotate(17deg)}}
[data-motion="guiding"] #side-attention{{transform:rotate(-1.5deg)}}
[data-motion="guiding"] #side-grip{{transform:rotate(-12deg)}}
[data-motion="guiding"] #side-gaze{{transform:translate(.3px,.15px)}}
@keyframes breathe{{0%,100%{{transform:translateY(0)}}50%{{transform:translateY(.22px)}}}}
@keyframes scan{{0%,18%,55%,100%{{transform:rotate(0)}}30%,42%{{transform:rotate(-3deg)}}72%,84%{{transform:rotate(3deg)}}}}
@keyframes blink{{0%,47%,52%,100%{{transform:scaleY(1)}}49%{{transform:scaleY(.12)}}}}
@media(prefers-reduced-motion:reduce){{*{{animation:none!important;transition:none!important}}}}
</style></defs>
<g transform="{mirror}"><g id="call-emotion-pose"><g id="side-attention"><g class="crab">
<g id="legs" fill="#DE886D"><rect x="3" y="11" width="1" height="4"/><rect x="5" y="11" width="1" height="4"/><rect x="9" y="11" width="1" height="4"/><rect x="11" y="11" width="1" height="4"/></g>
<g id="body-js"><rect id="torso" x="2" y="6" width="11" height="7" fill="#DE886D"/>
<rect x="0" y="9" width="2.3" height="2" fill="#DE886D"/>
<g id="side-gaze"><g id="eyes-js" fill="#000000"><g class="blink"><rect x="4" y="8" width="1" height="2"/><rect x="10" y="8" width="1" height="2"/></g></g></g></g>
<!-- Lens, handle and short gripping claw share one shoulder transform. -->
<g id="side-grip"><g class="scan">
<path d="M12.15 10.35 14.15 12.35" fill="none" stroke="#77766F" stroke-width="1.05" stroke-linecap="round"/>
<circle cx="10.5" cy="8.65" r="2.45" fill="#FCFCFB" fill-opacity=".08" stroke="#77766F" stroke-width=".62"/>
<path d="M8.9 8.25a1.65 1.65 0 0 1 .85-1.05" fill="none" stroke="#E7E4DA" stroke-width=".32" stroke-linecap="round"/>
<path d="M12.65 9.35h1.25v1.35h.8v1.25h-1.45v-.85h-.6Z" fill="#DE886D"/>
</g></g>
</g></g></g></g></svg>
'''
    name=f'clawd-side-{edge}.svg';data=svg.encode();files[name]=hashlib.sha256(data).hexdigest()
    if '--check' in sys.argv: assert (root/name).read_bytes()==data,name
    else: (root/name).write_bytes(data)
manifest=json.dumps(dict(basis='Original telephone 11×7 torso, four short feet and square eyes. Two new mirrored magnifier rigs for co-watching only; ordinary compact voice calls use the original telephone artwork. A short shoulder-connected grip carries the circular neutral lens and handle together. Six state targets interpolate in the same SVG document, preserving breathing and blink phase.',states=states,edges=['left','right'],files=files),ensure_ascii=False,indent=2)+'\n'
if '--check' in sys.argv: assert (root/'SIDE-ASSETS.json').read_text()==manifest
else: (root/'SIDE-ASSETS.json').write_text(manifest)
print('PASS: two persistent magnifier SVG rigs, six native pose targets and source hashes')
