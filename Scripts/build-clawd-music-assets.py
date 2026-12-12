#!/usr/bin/env python3
"""New restrained music poses on Clawd's original grid, separate from upstream art."""
from pathlib import Path
import hashlib,json
root=Path(__file__).resolve().parents[1]/'Resources/Clawd'
poses={
'listening':''' .body{animation:listen-body 3s ease-in-out infinite;transform-origin:7.5px 13px}.leg-left{animation:listen-foot 3s ease-in-out infinite}.eyes{animation:blink 6s ease-in-out infinite}.arm-right{animation:listen-hand 3s ease-in-out infinite}
@keyframes listen-body{0%,100%{transform:translateY(0) rotate(-1deg)}45%{transform:translateY(.13px) rotate(1.5deg)}75%{transform:translateY(-.08px) rotate(.5deg)}}
@keyframes listen-foot{45%{transform:translateY(-.25px)}}@keyframes listen-hand{45%{transform:translateY(-.15px)}}''',
'paused':''' .body{animation:pause-settle .48s ease-out both}.eyes{animation:blink 7s ease-in-out infinite}@keyframes pause-settle{from{transform:translateY(-.18px) rotate(-1.4deg)}to{transform:translateY(0) rotate(0)}}''',
'starting':''' .body{animation:start-body .85s ease-in-out both;transform-origin:7.5px 13px}.headset{animation:start-headset .85s ease-in-out both}.arm-right{animation:touch-cup .85s ease-in-out both}.eyes{animation:start-eyes .85s ease-in-out both}@keyframes start-body{0%{transform:translateY(0)}42%{transform:translateY(-.25px) rotate(-1.8deg)}100%{transform:translateY(.08px) rotate(.5deg)}}@keyframes start-headset{0%{transform:translateY(-.7px)}55%{transform:translateY(.08px)}100%{transform:translateY(0)}}@keyframes touch-cup{15%,50%{transform:translate(-.35px,-1.15px) rotate(-16deg)}100%{transform:translate(0,0)}}@keyframes start-eyes{35%{transform:scaleY(.45)}}''',
'switching':''' .body{animation:switch-body .9s ease-in-out both;transform-origin:7.5px 13px}.eyes{animation:switch-eyes .9s ease-in-out both}.arm-right{animation:switch-hand .9s ease-in-out both}@keyframes switch-body{20%{transform:translateX(.22px) rotate(2deg)}48%{transform:translateX(-.18px) rotate(-2deg)}100%{transform:translateX(0) rotate(0)}}@keyframes switch-eyes{15%,48%{transform:translateX(.45px)}72%{transform:scaleY(.5)}100%{transform:translateX(0)}}@keyframes switch-hand{15%,50%{transform:translate(-.25px,-1px) rotate(-12deg)}32%{transform:translate(-.25px,-.65px) rotate(-7deg)}100%{transform:translate(0,0)}}''',
'volume':''' .body{animation:volume-body .45s ease-out both;transform-origin:7.5px 13px}.arm-right{animation:volume-hand .38s ease-out both}.eyes{animation:volume-eyes .4s ease-out both}@keyframes volume-body{to{transform:rotate(1.4deg)}}@keyframes volume-hand{to{transform:translate(-.4px,-1.15px) rotate(-18deg)}}@keyframes volume-eyes{to{transform:translate(.3px,-.1px)}}'''
}
files={}
for state,motion in poses.items():
 source=f'''<svg xmlns="http://www.w3.org/2000/svg" viewBox="-15 -25 45 45" width="500" height="500" data-music-state="{state}">
<defs><style>
.eyes{{transform-origin:7.5px 9px}}.arm-right{{transform-origin:13.5px 10px}}
@keyframes blink{{0%,44%,49%,100%{{transform:scaleY(1)}}46%{{transform:scaleY(.12)}}}}
{motion}
@media(prefers-reduced-motion:reduce){{*{{animation:none!important}}}}
</style></defs>
<ellipse cx="7.5" cy="15.3" rx="5" ry=".45" fill="#1E1D1A" opacity=".055"/>
<g fill="#DE886D"><g class="leg-left"><rect x="3" y="12" width="1" height="3"/><rect x="5" y="12" width="1" height="3"/></g><rect x="9" y="12" width="1" height="3"/><rect x="11" y="12" width="1" height="3"/></g>
<g class="body"><rect x="2" y="6" width="11" height="7" fill="#DE886D"/>
<rect x="0" y="9" width="2" height="2" fill="#DE886D"/>
<g class="headset" shape-rendering="crispEdges">
<path d="M1 8V6.5H2V5.5H3.5V5H11.5V5.5H13V6.5H14V8H13V7H12V6.5H3V7H2V8Z" fill="#57554F"/>
<rect x="3.5" y="5.25" width="8" height=".25" fill="#817D73"/>
<path d="M.5 8H1V7.5H2V8H2.5V11H2V11.5H1V11H.5Z M12.5 8H13V7.5H14V8H14.5V11H14V11.5H13V11H12.5Z" fill="#4B4943"/>
<path d="M1.75 8H2.5V11H1.75Z M12.5 8H13.25V11H12.5Z" fill="#B6B0A3"/>
<path d="M.75 8.25H1.25V10.75H.75Z M13.75 8.25H14.25V10.75H13.75Z" fill="#747168"/>
</g>
<g class="arm-right"><rect x="14" y="10.75" width="1.5" height="1" fill="#DE886D"/></g>
<g class="eyes" fill="#10100E"><rect x="4" y="8" width="1" height="2"/><rect x="10" y="8" width="1" height="2"/></g>
</g></svg>'''
 name=f'clawd-music-{state}.svg';(root/name).write_text(source+'\n');files[name]=hashlib.sha256((root/name).read_bytes()).hexdigest()
(root/'MUSIC-ASSETS.json').write_text(json.dumps({'character':'Original Clawd body grid and DE886D palette; newly drawn matte headset, no upstream groove art reuse','states':list(poses),'motion':'small earcup gestures, restrained weight shifts, independent action cues; no fabricated audio beat','files':files},ensure_ascii=False,indent=2)+'\n')
