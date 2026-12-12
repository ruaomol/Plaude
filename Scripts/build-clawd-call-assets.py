#!/usr/bin/env python3
"""Extend the original Clawd drawing on its own grid; never redraw the mascot."""
from pathlib import Path
import hashlib,json,re
root=Path(__file__).resolve().parents[1]/'Resources/Clawd'
base=(root/'clawd-idle-follow.svg').read_text()
css='''
      .call-hand{transform-origin:13px 9px;animation:call-hold 3.2s ease-in-out infinite}
      @keyframes call-hold{50%{transform:rotate(-3deg) translateY(.15px)}}
      .call-dialing .call-hand{animation:call-dial .72s ease-in-out infinite}
      @keyframes call-dial{25%{transform:rotate(-7deg)}75%{transform:rotate(3deg)}}
      .call-dialing .call-signal{animation:call-signal 1.4s ease-out infinite}
      @keyframes call-signal{0%,80%,100%{opacity:0}35%{opacity:.55}}
      .call-receiving #body-js{transform-origin:12px 13px;animation:call-attend 2s ease-in-out infinite}
      .call-receiving #eyes-js{transform:translate(.55px,.1px)}
      @keyframes call-attend{0%,100%{transform:rotate(0)}45%{transform:rotate(3deg) translate(.2px,.2px)}}
      .call-receiving .call-hand{animation:call-attend 2s ease-in-out infinite}
      .call-thinking #eyes-js{animation:call-think-eyes 4s ease-in-out infinite}
      @keyframes call-think-eyes{0%,100%{transform:translate(0,0)}25%,65%{transform:translate(-.6px,-.5px)}}
      .call-thinking #call-left-arm{transform-origin:2px 10px;animation:call-chin 4s ease-in-out infinite}
      @keyframes call-chin{25%,65%{transform:translate(1px,-1px) rotate(-12deg)}}
      .call-thinking #body-js{transform-origin:8px 13px;animation:call-consider 4s ease-in-out infinite}
      @keyframes call-consider{25%,65%{transform:rotate(-3deg) translateY(-.2px)}}
      .call-working #eyes-js{animation:call-scan 3.6s ease-in-out infinite}
      @keyframes call-scan{0%,100%{transform:translate(-.5px,.4px)}35%,55%{transform:translate(.5px,.4px)}}
      .call-working #call-left-arm{transform-origin:2px 10px;animation:call-work-tap 1.6s ease-in-out infinite}
      @keyframes call-work-tap{20%,45%{transform:translate(.3px,-.8px)}32%,58%{transform:translate(.1px,.1px)}}
      .call-working #body-js{transform-origin:8px 13px;animation:call-work-lean 3.6s ease-in-out infinite}
      @keyframes call-work-lean{35%,65%{transform:rotate(1.5deg) translateY(.25px)}}
      .call-transcribing .call-dot{animation:call-dots 1.2s ease-in-out infinite}
      .call-transcribing .call-dot:nth-child(2){animation-delay:.16s}
      .call-transcribing .call-dot:nth-child(3){animation-delay:.32s}
      @keyframes call-dots{0%,65%,100%{opacity:.2;transform:translateY(0)}30%{opacity:.75;transform:translateY(-.45px)}}
      .call-typing #eyes-js{animation:call-read 3s ease-in-out infinite}
      @keyframes call-read{20%,65%{transform:translate(-.5px,.45px)}}
      .call-typing #call-left-arm{animation:call-tap 1.5s steps(2,end) infinite}
      @keyframes call-tap{35%,55%{transform:translateY(.5px)}}
      .call-speaking .call-mouth{transform-origin:8px 11.5px;animation:call-mouth .34s steps(2,end) infinite}
      @keyframes call-mouth{50%{transform:scaleY(.35)}}
      .call-speaking .breathe-anim{animation:call-talk 1.5s ease-in-out infinite}
      .call-speaking .call-hand{animation:call-talk 1.5s ease-in-out infinite}
      @keyframes call-talk{30%{transform:translateY(-.5px) rotate(-1deg)}65%{transform:translateY(.2px) rotate(.6deg)}}
      .call-ended .call-hand{animation:none;transform:translateY(2px) rotate(14deg)}
      .call-task-completed #call-left-arm{transform-origin:2px 10px;animation:call-done-claw 1.2s ease-in-out 1}
      @keyframes call-done-claw{0%,100%{transform:translate(0,0)}28%,52%{transform:translate(.3px,-1.2px) rotate(-12deg)}72%{transform:translate(0,-.3px)}}
      .call-task-completed #body-js{transform-origin:8px 13px;animation:call-done-nod 1.2s ease-in-out 1}
      .call-task-completed .call-hand{transform-origin:13px 9px;animation:call-done-nod 1.2s ease-in-out 1}
      @keyframes call-done-nod{0%,100%{transform:translateY(0)}30%{transform:translateY(-.45px) rotate(-2deg)}55%{transform:translateY(.2px)}75%{transform:translateY(-.1px)}}
      .call-task-completed #eyes-js{transform-origin:8px 9px;animation:call-done-eyes 1.2s ease-in-out 1}
      @keyframes call-done-eyes{0%,100%{transform:translate(0,0)}28%,50%{transform:translate(.2px,-.3px) scaleY(.8)}}
      @media(prefers-reduced-motion:reduce){*{animation:none!important}}
'''
phone='''<g class="call-hand" shape-rendering="crispEdges">
    <path d="M14 5h2v1h1v2h-2v3h2v2h-1v1h-2v-1h-1V6h1Z" fill="#77766F"/>
    <path d="M14 6h2v1h-2zm0 6h2v1h-2z" fill="#E7E4DA"/>
    <rect x="12" y="9" width="2" height="2" fill="#DE886D"/>
  </g>'''
files={}
states=['dialing','listening','receiving','transcribing','thinking','working','typing','speaking','ended','task-completed']
for state in states:
    # NSImage's reduced-motion SVG renderer has incomplete descendant-selector
    # support. Include only this state's rules, with ordinary direct selectors,
    # so another pose cannot leak into the static fallback.
    local=css
    for other in states:
        if other != state: local=re.sub(r'\s*\.call-'+other+r'\s+[^{}]+\{[^{}]*\}','',local)
    local=local.replace('.call-'+state+' ','')
    source=base.replace('<svg ',f'<svg class="call-{state}" ',1).replace('</style>',local+'    </style>')
    source=source.replace('<rect x="0" y="9"','<rect id="call-left-arm" x="0" y="9"',1)
    extra=phone
    if state=='dialing': extra+='<path class="call-signal" d="M18 4h1v1h1v2h-1V5h-1Z" fill="#AAA79E" opacity=".4"/>'
    if state=='transcribing': extra+='<g fill="#AAA79E">'+''.join(f'<rect class="call-dot" x="{x}" y="3" width=".7" height=".7"/>' for x in [5,7.5,10])+'</g>'
    if state=='speaking':
        source=source.replace('<!-- Left Arm -->','<rect class="call-mouth" x="7" y="11" width="2" height="1" fill="#814B3B"/>\n      <!-- Left Arm -->')
    source=source.replace('</svg>',extra+'\n</svg>')
    name=f'clawd-call-{state}.svg';(root/name).write_text(source)
    files[name]=hashlib.sha256(source.encode()).hexdigest()
(root/'CALL-ASSETS.json').write_text(json.dumps(dict(base='clawd-idle-follow.svg',baseUnmodified=True,style='Original character grid and palette; restrained telephone gestures and ten animated states',files=files),indent=2)+'\n')
