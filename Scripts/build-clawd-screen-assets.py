#!/usr/bin/env python3
"""Clawd co-watching: a character perched in the user's shared window.

Original body geometry/palette, new silhouettes and layered window choreography.
No handset/monitor prop reuse, floor line, raster conversion, or character timer.
"""
from pathlib import Path
import hashlib
import json

root = Path(__file__).resolve().parents[1] / 'Resources/Clawd'
poses = {
    'opening': {
        'motion': '''.window{animation:unfold .82s cubic-bezier(.22,.68,.24,1) both}.crab{animation:peek .9s cubic-bezier(.2,.7,.25,1) both}.left-claw{animation:catch-left .82s ease-out both}.right-claw{animation:catch-right .82s ease-out both}
@keyframes unfold{0%{opacity:0;transform:translateY(2px) scaleX(.22)}42%{opacity:1;transform:translateY(-.25px) scaleX(1.025)}100%{transform:translateY(0) scaleX(1)}}
@keyframes peek{0%,15%{transform:translateY(3.1px)}58%{transform:translateY(-.35px) rotate(-2deg)}100%{transform:translateY(0)}}
@keyframes catch-left{from{transform:rotate(18deg)}to{transform:rotate(0)}}@keyframes catch-right{from{transform:rotate(-18deg)}to{transform:rotate(0)}}''',
        'body': '',
    },
    'watching': {
        'motion': '''.crab{animation:settle 6.8s ease-in-out infinite}.gaze{animation:follow 8.4s ease-in-out infinite}.right-claw{animation:rest 6.8s ease-in-out infinite}
@keyframes settle{0%,100%{transform:translateY(.18px)}45%{transform:translateY(.42px) rotate(-.6deg)}}@keyframes follow{0%,100%{transform:translate(0,.1px)}22%,40%{transform:translate(-.4px,.4px)}65%,80%{transform:translate(.25px,.25px)}}@keyframes rest{45%{transform:rotate(2deg)}}''',
        'body': 'transform="translate(0 .2)"',
    },
    'focusing': {
        'motion': '''.crab{animation:peer 5.2s ease-in-out infinite}.gaze{animation:read-detail 5.2s ease-in-out infinite}.left-claw{animation:trace 5.2s ease-in-out infinite}.detail{animation:detail 5.2s ease-in-out infinite}
@keyframes peer{0%,100%{transform:translate(-.6px,.25px) rotate(-3deg)}32%,62%{transform:translate(-1px,.7px) rotate(-5deg)}}@keyframes read-detail{20%,45%{transform:translate(-.45px,.45px)}60%,78%{transform:translate(-.1px,.55px)}}@keyframes trace{30%,65%{transform:rotate(-8deg)}}@keyframes detail{0%,100%{opacity:.25}30%,70%{opacity:.65}}''',
        'body': 'transform="translate(-.65 .35) rotate(-3 7.5 13)"',
    },
    'listening': {
        'motion': '''.crab{animation:attend 5.6s ease-in-out infinite}.gaze{animation:look-up 5.6s ease-in-out infinite}.left-claw{animation:hold 5.6s ease-in-out infinite}
@keyframes attend{0%,100%{transform:translateY(-.65px) rotate(2deg)}45%{transform:translateY(-.85px) rotate(3deg)}}@keyframes look-up{40%,65%{transform:translate(.2px,-.2px)}}@keyframes hold{45%{transform:rotate(5deg)}}''',
        'body': 'transform="translate(0 -.65) rotate(2 7.5 13)"',
    },
    'speaking': {
        'motion': '''.crab{animation:turn-to-you 3.8s ease-in-out infinite}.left-claw{animation:tell 3.8s ease-in-out infinite}.gaze{animation:meet 3.8s ease-in-out infinite}
@keyframes turn-to-you{0%,100%{transform:translate(.45px,-.9px) rotate(1deg)}32%{transform:translate(.45px,-1.18px) rotate(-1deg)}66%{transform:translate(.45px,-.72px) rotate(1.2deg)}}@keyframes tell{0%,100%{transform:rotate(28deg)}30%,42%{transform:rotate(55deg)}65%{transform:rotate(34deg)}}@keyframes meet{30%,65%{transform:translate(.15px,-.1px)}}''',
        'body': 'transform="translate(.45 -.9)"',
    },
    'guiding': {
        'motion': '''.crab{animation:lean-over 4.4s ease-in-out infinite}.right-claw{animation:point-out 4.4s ease-in-out infinite}.gaze{animation:look-there 4.4s ease-in-out infinite}.detail{animation:target 4.4s ease-in-out infinite}
@keyframes lean-over{0%,100%{transform:translate(.8px,-.3px) rotate(3deg)}30%,60%{transform:translate(1.25px,-.5px) rotate(5deg)}}@keyframes point-out{0%,100%{transform:rotate(8deg)}30%,60%{transform:rotate(24deg)}}@keyframes look-there{20%,65%{transform:translate(.45px,.4px)}}@keyframes target{0%,100%{opacity:.2}30%,65%{opacity:.8}}''',
        'body': 'transform="translate(.8 -.3) rotate(3 7.5 13)"',
    },
}
files = {}
for name, pose in poses.items():
    svg = f'''<svg xmlns="http://www.w3.org/2000/svg" viewBox="-15 -25 45 45" width="500" height="500" data-screen-state="{name}">
<defs><clipPath id="upper-body"><rect x="-8" y="-10" width="36" height="21.25"/></clipPath><style>
.crab{{transform-origin:7.5px 13px}}.window{{transform-origin:7.5px 13px}}.left-claw{{transform-origin:2.65px 10px}}.right-claw{{transform-origin:12.35px 10px}}
.blink{{transform-origin:7.5px 9px;animation:blink 7.3s ease-in-out infinite}}@keyframes blink{{0%,47%,52%,100%{{transform:scaleY(1)}}49%{{transform:scaleY(.12)}}}}
{pose['motion']}
@media(prefers-reduced-motion:reduce){{*{{animation:none!important}}}}
</style></defs>
<!-- The window is behind the upper body. A shared rig owns both shoulders. -->
<g class="window">
<path d="M-.5 10.2h17.8v5.6H-.5Z" fill="#C9C5BA"/>
<path d="M-2.5 11.15h19.7v5.55H-2.5Z" fill="#817D73"/>
<path d="M-1.95 11.7h18.6v4.45h-18.6Z" fill="#F1EFE8"/>
<path d="M-1.95 11.7h18.6v.65h-18.6Z" fill="#DEDACF"/>
<rect x="-1.3" y="11.92" width=".28" height=".22" fill="#817D73"/><rect x="-.65" y="11.92" width=".28" height=".22" fill="#A29D91"/>
<path d="M-.9 13.1h5.6v2.2H-.9Z" fill="#D5D1C5"/><path d="M5.65 13.1h9.7v.45h-9.7zm0 1.05h6.7v.35h-6.7zm0 .9h8.3v.35h-8.3Z" fill="#BCB7AA"/>
<path class="detail" d="M-.95 12.95H4.9v2.5H-.95Z" fill="none" stroke="#B27D67" stroke-width=".3" opacity=".4"/>
</g>
<g id="call-emotion-pose"><g class="crab" {pose['body']}>
<g clip-path="url(#upper-body)"><g id="body-js">
<rect x="2" y="6" width="11" height="7" fill="#DE886D"/>
<g class="gaze"><g id="eyes-js" fill="#000000"><g class="blink"><rect x="4" y="8" width="1" height="2"/><rect x="10" y="8" width="1" height="2"/></g></g></g>
</g></g>
<!-- The root of each continuous limb overlaps the torso; only shoulder rotation
     changes the pose. Neither claw can translate away from its joint. -->
<g class="left-claw" transform="rotate({28 if name == 'speaking' else -5 if name == 'focusing' else 0} 2.65 10)" fill="#DE886D"><path d="M2.9 9.3H.4v1.6h.8v1.3h1.25v-1.05h.45Z"/></g>
<g class="right-claw" transform="rotate({12 if name == 'guiding' else 0} 12.35 10)" fill="#DE886D"><path d="M12.1 9.3h2.5v1.6h-.8v1.3h-1.25v-1.05h-.45Z"/></g>
</g></g>
</svg>
'''
    filename = f'clawd-screen-{name}.svg'
    (root / filename).write_text(svg)
    files[filename] = hashlib.sha256(svg.encode()).hexdigest()
for retired in root.glob('clawd-screen-*.svg'):
    if retired.name not in files:
        retired.unlink()
(root / 'SCREEN-ASSETS.json').write_text(json.dumps({
    'basis': 'Original Clawd 11 by 7 body, DE886D palette and square eyes. Entirely new shared-window composition and over-rim claws; no handset, handheld monitor or ground line.',
    'states': list(poses), 'files': files,
    'semantics': 'opening=capture starts; watching=co-watching; focusing=actual model reply; listening=user speech; speaking=actual speech; guiding=real background work',
}, ensure_ascii=False, indent=2) + '\n')
