import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import vm from 'node:vm';
import {build} from 'esbuild';
import {parseHTML} from 'linkedom';
import {verifyCoopanionSource,originalDeclarations,hoverStyles,coopanionPlugin} from '../coopanion-source.mjs';
const program=fs.readFileSync(new URL('../../../.build/ChatSurface/companion-motion.js',import.meta.url),'utf8');
const runtime=()=>{const c=vm.createContext({console});vm.runInContext(program,c);return c.ClawdCoopanion;};
test('reviewed frontend declarations and complete source inputs remain pinned',()=>{
  assert.equal(verifyCoopanionSource().commit,'8829fd4fd0916f2c65f824daa63e503eff042b8a');
  assert.match(originalDeclarations(['heldByCursor']),/!previous \|\| !inRect\(previous, r\)/);
  assert.match(hoverStyles(),/animation-delay:calc\(var\(--i, 0\) \* 22ms\)/);
  assert.doesNotMatch(program,/WebSocket|\/api\/|CORTICO|Electron|fetch\(/);
});
test('the actual selected hover component renders and dispatches through its limited host',async()=>{
  const result=await build({stdin:{contents:"export {createHoverComponent} from 'coopanion:parts';",resolveDir:process.cwd()},write:false,bundle:true,format:'iife',globalName:'Controls',plugins:[coopanionPlugin()]});
  const {document}=parseHTML('<!doctype html><body><div id="tools" hidden></div></body>'),tools=document.getElementById('tools');
  tools.getBoundingClientRect=()=>({left:0,right:48,top:0,bottom:82});
  const c=vm.createContext({document,clearTimeout,setTimeout:(fn,ms)=>{const timer=setTimeout(fn,ms);timer.unref();return timer;}});
  vm.runInContext(result.outputFiles[0].text,c);
  const dispatched=[],actions={chat:{run:()=>dispatched.push('chat')},voice:{run:()=>dispatched.push('voice')}};
  let near=true;
  const control=c.Controls.createHoverComponent({environment:{matchMedia:()=>({matches:true})},tools,menu:{hidden:true},body:{hit:()=>near},at:()=>({pressing:false,busy:false}),prefs:{hoverButtons:['chat','voice']},sfx:{tick(){}},ACTIONS:actions,drawAction:(b,id)=>b.setAttribute('aria-label',id),available:id=>!!actions[id],refreshButtons(){},wireVoiceTool:b=>b.addEventListener('click',actions.voice.run),sizer:{active:false},overWheel:()=>false,overSizer:()=>false,clicksPass:()=>false,placeTools(){}});
  control.update({time:10,cursor:{x:10,y:10},prefs:{hoverButtons:['chat','voice']}});
  assert.equal(tools.hidden,false);assert.equal(tools.children.length,2);
  tools.querySelector('[data-action=chat]').click();tools.querySelector('[data-action=voice]').click();assert.deepEqual(dispatched,['chat','voice']);
  near=false;control.update({time:11,cursor:{x:200,y:200},prefs:{hoverButtons:['chat','voice']}});assert.equal(tools.hidden,true,'Reduced motion leaves at once, without a hidden animation wait');
  control.hide();assert.equal(tools.hidden,true);control.dispose();
});
test('a bubble moving under a stationary pointer never acquires a hover hold',()=>{
  const h=runtime().createBubbleHold(),p={x:20,y:20},outside={left:80,right:180,top:80,bottom:180},inside={left:0,right:100,top:0,bottom:100};
  h.open(p);assert.equal(h.step(p,outside),false);assert.equal(h.step(p,inside),false);
  assert.equal(h.step({x:120,y:20},inside),false);assert.equal(h.step(p,inside),true);
  assert.equal(h.step(p,inside),true);assert.equal(h.step({x:120,y:20},inside),false);
});
test('native size changes use the upstream interruptible spring',()=>{
  const s=runtime().springSize(1);s.set(1.6);for(let i=0;i<10;i++)s.step(1/60);
  const interrupted=s.value;s.set(.8);assert.equal(s.value,interrupted);
  for(let i=0;i<90;i++)s.step(1/60);assert.equal(s.value,.8);assert.equal(s.step(1/60),false);
});
test('the shipped kit accelerates and decelerates a two-dimensional native walk',()=>{
  const m=runtime().createMotion({bounds:{W:1400,H:900,floorY:892,S:.2},x:400,y:600});
  assert.equal(m.walk(800,450),true);let frame=m.frame(),previous=frame.x,largest=0;
  const speeds=[];
  for(let i=0;i<900;i++){frame=m.step(1/60);const speed=frame.x-previous;speeds.push(speed);largest=Math.max(largest,Math.abs(speed));previous=frame.x;if(frame.mode==='idle')break;}
  assert.equal(frame.mode,'idle');assert(Math.abs(frame.x-800)<1.5);assert(Math.abs(frame.y-450)<1.5);
  assert(largest<1.5);assert(speeds[1]<speeds[45]);assert(speeds.at(-2)<speeds[45]);
});
test('real pointer samples continue through free-ground flight, landing and rest',()=>{
  const m=runtime().createMotion({bounds:{W:1400,H:900,floorY:892,S:.2},x:400,y:600});
  m.pointer('down',{x:400,y:584,t:0});
  for(let i=1;i<=8;i++){m.pointer('move',{x:400+i*9,y:584-i*2,t:i*16});m.step(1/60);}
  const released=m.pointer('up',{x:472,y:568,t:144});assert.equal(released.mode,'air');
  let frame=released,airborne=false,landed=false;
  for(let i=0;i<480;i++){frame=m.step(1/60);assert(Number.isFinite(frame.tilt));assert(Number.isFinite(frame.scaleY));airborne ||= frame.mode==='air';landed ||= frame.sounds.some(s=>s.name==='land');if(frame.mode==='idle')break;}
  assert(airborne);assert(landed);assert.equal(frame.mode,'idle');assert.notEqual(frame.x,released.x);
});

function fling(rate=60,vx=500,vy=-280){
  const m=runtime().createMotion({bounds:{W:1400,H:1000,floorY:992,S:.2},x:400,y:400});
  m.pointer('down',{x:385,y:380,t:0});
  for(let i=1;i<=6;i++){
    m.pointer('move',{x:385+vx*i*.02,y:380+vy*i*.02,t:i*20});
    m.step(.02);
  }
  const released=m.pointer('up',{x:385+vx*.12,y:380+vy*.12,t:120});
  return {m,released};
}
test('native grips release in the measured direction without an artificial upward hop',()=>{
  for(const vy of [-350,0,350]){
    const {m,released}=fling(60,500,vy);
    assert.equal(released.mode,'air');
    assert(Math.abs(released.velocity.x-500)<1e-6);
    assert(Math.abs(released.velocity.y-vy)<1e-6);
    const next=m.step(1/120);
    assert.equal(Math.sign(next.y-released.y),vy<0?-1:1);
    assert(Math.abs(released.x-460)<1e-6,'Changing the grip moved the release position');
  }
});
test('a hand paused before release places the actor instead of replaying stale speed',()=>{
  const {m}=fling();
  m.pointer('down',{x:460,y:360,t:200});
  m.pointer('move',{x:500,y:350,t:240});m.step(.04);
  const up=m.pointer('up',{x:500,y:350,t:450}),land=m.step(1/60);
  assert.equal(up.velocity.x,0);assert.equal(up.velocity.y,0);
  assert.equal(land.x,up.x);assert.equal(land.y,up.y);
  assert.equal(land.mode,'land');
});
test('airborne time is preserved at 30, 60 and 120 Hz and over a dropped frame',()=>{
  const frames=[30,60,120].map(rate=>{const {m}=fling(rate);for(let i=0;i<rate/5;i++)m.step(1/rate);return m.frame();});
  for(const frame of frames.slice(1))for(const key of ['x','y','tilt','scaleX','scaleY'])assert(Math.abs(frame[key]-frames[0][key])<1e-6,key+' depended on display refresh rate');
  const a=fling().m,b=fling().m;a.step(.1);for(let i=0;i<12;i++)b.step(1/120);
  for(const key of ['x','y','tilt'])assert(Math.abs(a.frame()[key]-b.frame()[key])<1e-6,key+' lost elapsed time');
});
test('display rebasing and a compensated native release share the same world coordinates',()=>{
  const m=runtime().createMotion({bounds:{W:1400,H:900,floorY:892,S:.2},x:400,y:600});
  m.pointer('down',{x:390,y:580,t:0});
  m.pointer('move',{x:370,y:580,t:20});m.step(.02);
  m.resize({W:800,H:900,floorY:892,S:.2},800,0);
  const held=m.pointer('move',{x:200,y:580,t:40});
  assert.equal(held.x,210);
  const up=m.pointer('up',{x:200,y:580,t:50,position:{x:208.5,y:599.25}});
  assert.equal(up.x,208.5);assert.equal(up.y,599.25);
  for(let i=0;i<300;i++){const frame=m.step(1/60);assert(Number.isFinite(frame.x)&&Number.isFinite(frame.y));if(frame.mode==='idle')break;}
  assert.equal(m.frame().mode,'idle');
});
