import test from 'node:test';
import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import {runInNewContext} from 'node:vm';
import {parseHTML} from 'linkedom';
import {ACCESSORIES, BotCharacter, BotGroupCharacter, CLAWD_SIGNATURES, CLAWD_WORDS, STATES} from '../bot-character.mjs';

function setup(options, Group = BotCharacter, blockedTextures) {
 const {document,window}=parseHTML('<html><body><button id="control"><span id="actor"></span></button></body></html>');
 const pending = new Map();
 if (blockedTextures) window.Image.prototype.decode = function() {
  const asset = this.src.split('/').at(-1);
  if (!blockedTextures.test(asset)) return Promise.resolve();
  return new Promise(resolve => pending.set(asset, resolve));
 };
 globalThis.requestAnimationFrame=()=>1;
 globalThis.cancelAnimationFrame=()=>{};
 const host=document.getElementById('actor'), control=document.getElementById('control');
 const actor=new Group(host,options);
 return {document,window,host,control,actor,pending};
}

function sample(actor, seconds, start = 1000) {
 for (let i=0;i<=seconds*60;i++) actor.tick(start+i*1000/60);
}

function hat(avatar) {
 const layer=avatar.querySelector('[data-part="hat"] use');
 return layer?.getAttribute('display')==='none' ? '' : layer?.getAttribute('href')?.split('.')[0];
}

test('the website holds the painted layers while the replacement pixels are being decoded', async () => {
 const {document, window}=parseHTML('<html><body><span id="actor"></span></body></html>');
 const loadTexture=window.claudexWebsiteBotTexture;
 const create=document.createElement.bind(document);
 const delayed=new Map();
 const painted=new WeakMap();
 window.claudexWebsiteBotTexture=path => /^tex\/(?:body-front|hat-beanie)\.0\.png$/.test(path)
  ? new Promise(resolve => delayed.set(path, () => resolve(path))) : Promise.resolve(path);
 document.createElement=(tag, ...options) => {
  const node=create(tag, ...options);
  if (tag==='canvas') node.getContext=()=>({clearRect(){}, drawImage(bitmap){painted.set(node, bitmap);}});
  return node;
 };
 const actor=new BotCharacter(document.getElementById('actor'), {shape:'wizard',paused:true,reduced:true});
 window.claudexWebsiteBotTexture=loadTexture;
 try {
  const settle=()=>new Promise(resolve => setImmediate(resolve));
  await settle();
  const figure=actor.svg.querySelector('[data-figure]');
  assert.equal(figure.getAttribute('visibility'),'hidden');
  assert.equal(actor.rig.ready,false);
  delayed.get('tex/body-front.0.png')();
  await settle();
  assert.equal(actor.rig.ready,true);
  const hat=figure.querySelector('[data-part="hat"] canvas');
  const body=figure.querySelector('[data-clawd-drawing="bot-clawd-body-front.0"] canvas');
  assert.equal(painted.get(hat),'tex/hat-wizard.0.png');
  actor.update({shape:'beanie'});
  await settle();
  assert.equal(painted.get(hat),'tex/hat-wizard.0.png');
  delayed.get('tex/hat-beanie.0.png')();
  await settle();
  assert.equal(figure.querySelector('[data-part="hat"] canvas'),hat);
  assert.equal(painted.get(hat),'tex/hat-beanie.0.png');
  assert.equal(painted.get(body),'tex/body-front.0.png');
 } finally {
  actor.destroy();
 }
});

test('all 14 coworker looks have distinct animated signatures and keep their saved hat through real states',()=>{
 const poses=new Set();
 for (const id of Object.keys(ACCESSORIES)) {
  const {actor,host}=setup({shape:id,ambient:false});
  const {svg}=actor;
  assert.equal(hat(svg),id==='none'?'':'#bot-clawd-hat-'+id);
  assert.equal(actor.playSignature(),true);
  sample(actor,.65);
  assert.equal(host.dataset.clawdAction,id);
  poses.add(svg.querySelector('[data-part="rig"]').getAttribute('transform')+'|'+svg.querySelector('[data-clawd-face]').getAttribute('data-clawd-face'));
  for (const [index,state] of [...STATES.slice(1), 'idle'].entries()) {
   actor.update({state,level:.73});
   sample(actor,.33,2500+index*500);
   assert.equal(host.dataset.botState,state);
   assert.equal(host.dataset.clawdAction,'');
   assert.equal(hat(svg),id==='none'?'':'#bot-clawd-hat-'+id);
   assert.equal(actor.svg,svg);
   assert.doesNotMatch(svg.outerHTML,/NaN|Infinity/);
  }
  actor.destroy();
 }
 assert.equal(Object.keys(CLAWD_SIGNATURES).length,14);
 assert.equal(poses.size,14);
});

test('every pack action can be previewed without replacing the figure or spawning app actions',()=>{
 const {actor,host}=setup({shape:'party',ambient:false});
 const {svg}=actor;
 assert.ok(CLAWD_WORDS.length>=40);
 for (const [index,{id}] of CLAWD_WORDS.entries()) {
  assert.equal(actor.play(id),true,id);
  sample(actor,.9,1200+index*1300);
  assert.equal(actor.svg,svg);
  assert.equal(hat(svg),'#bot-clawd-hat-party');
  assert.doesNotMatch(svg.outerHTML,/NaN|Infinity/);
 }
 assert.equal(actor.play('invented-action'),false);
 actor.update({state:'working'});
 assert.equal(actor.playSignature(),false);
 assert.equal(host.dataset.botState,'working');
 actor.destroy();
});

test('pairing keeps the same headset animated after its nod until the surface is hidden',()=>{
 const {actor,host}=setup({shape:'headphones',state:'collaborating',ambient:false});
 const {svg}=actor;
 const rig=svg.querySelector('[data-part="rig"]');
 const transform=()=>rig.getAttribute('transform');
 const face=()=>svg.querySelector('[data-clawd-face]').getAttribute('data-clawd-face');
 actor.update({state:'pairing-ready'});
 sample(actor,1.6);
 const started=actor.stateStarted;
 const afterNod=transform();
 actor.update({state:'pairing-ready'});
 sample(actor,1.2,2800);
 assert.equal(host.dataset.botState,'pairing-ready');
 assert.equal(actor.stateStarted,started);
 assert.equal(actor.svg,svg);
 assert.equal(hat(svg),'#bot-clawd-hat-headphones');
 assert.equal(face(),'listening');
 assert.notEqual(transform(),afterNod);

 actor.update({surfaceHidden:true});
 const hiddenAt=actor.time;
 sample(actor,1,4500);
 assert.equal(actor.time,hiddenAt);
 actor.update({surfaceHidden:false});
 sample(actor,.5,6000);
 assert.ok(actor.time>hiddenAt);

 actor.update({reduced:true});
 const staticPose=transform();
 sample(actor,1,7000);
 assert.equal(transform(),staticPose);
 assert.equal(face(),'listening');

 actor.update({state:'receiving',reduced:false});
 sample(actor,1.6,8500);
 const receivedAt=actor.time;
 sample(actor,1,10400);
 assert.equal(actor.time,receivedAt);
 actor.destroy();
});

test('pointer interaction preserves the owner control and reduced motion freezes the figure',()=>{
 const {actor,window,host,control}=setup({shape:'cat',paused:true,ambient:false});
 const {svg}=actor;
 const click=new window.Event('click',{bubbles:true});
 let clicks=0;
 control.addEventListener('click',()=>clicks++);
 control.dispatchEvent(new window.Event('pointerenter'));
 sample(actor,.65);
 assert.equal(host.dataset.clawdAction,'cat');
 host.dispatchEvent(click);
 assert.equal(clicks,1);
 actor.setPointer(.8,-.2);
 actor.tick(2000);
 const before=svg.outerHTML;
 actor.visible=false;actor.sync();
 sample(actor,1,4000);
 assert.equal(svg.outerHTML,before);
 actor.visible=true;actor.update({reduced:true});
 const still=svg.outerHTML;
 assert.equal(actor.playSignature(),false);
 sample(actor,1,6000);
 assert.equal(svg.outerHTML,still);
 actor.destroy();
 assert.equal(host.children.length,0);
});

test('room portraits retain keyed member rigs and original art across reorder',()=>{
 const members=['cat','halo','crown','wizard','top'].map(id=>({id,avatarShape:id}));
 const {actor}=setup({members,maxMembers:6},BotGroupCharacter);
 const {svg}=actor;
 const cat=svg.querySelector('[data-member-accessory="cat"]');
 assert.equal(svg.querySelectorAll('[data-member-id]').length,5);
 const grouped=cat.getAttribute('transform');
 actor.update({expanded:true});
 sample(actor,1);
 assert.notEqual(cat.getAttribute('transform'),grouped);
 actor.update({members:[members[2],members[0],members[4]]});
 assert.equal(svg.querySelectorAll('[data-member-id]').length,3);
 assert.equal(svg.querySelectorAll('[data-member-id]')[1],cat);
 actor.update({reduced:true});
 const still=svg.outerHTML;sample(actor,1,4000);
 assert.equal(svg.outerHTML,still);
 actor.destroy();
});

test('roomy group portraits preserve roster order, original rigs, and only member artwork',()=>{
 const members=['wizard','headphones','crown','top','cat','hard'].map(id=>({id,avatarShape:id}));
 const {actor}=setup({members:members.slice(0,4),maxMembers:6,reduced:true},BotGroupCharacter);
 const original=[...actor.svg.children];
 actor.update({members});
 const figures=[...actor.svg.children];
 assert.equal(figures.length,6);
 assert.deepEqual(figures.slice(0,4),original);
 assert.deepEqual(figures.map(figure=>figure.getAttribute('data-member-id')),members.map(member=>member.id));
 assert.equal(actor.svg.getAttribute('data-roster-count'),'6');
 actor.destroy();
});

test('group icons fit more members as their surface grows without remounting existing figures',()=>{
 const members=['wizard','headphones','crown','top','cat','hard'].map(id=>({id,avatarShape:id}));
 const {actor,host}=setup({members,reduced:true},BotGroupCharacter);
 const first=actor.svg.children[0];
 assert.equal(actor.svg.getAttribute('data-member-count'),'2');
 for (const [width,count] of [[40,3],[48,4],[70,6]]) {
  host.getBoundingClientRect=()=>({width,height:width});
  actor.update();
  assert.equal(actor.svg.children.length,count);
  assert.equal(actor.svg.children[0],first);
 }
 actor.destroy();
});

test('cold hat tiles replace the old hat only when the latest choice is completely decoded',async ()=>{
 const settled=()=>new Promise(resolve=>setImmediate(resolve));
 const {actor,pending}=setup({shape:'wizard',ambient:false,paused:true},BotCharacter,/^hat-(?:cat|cat-whiskers|beanie)\./);
 const {svg}=actor;
 await settled();
 assert.equal(hat(svg),'#bot-clawd-hat-wizard');
 actor.update({shape:'cat'});
 actor.update({shape:'beanie'});
 for (const [asset,decode] of pending) if (asset.startsWith('hat-cat')) decode();
 await settled();
 assert.equal(hat(svg),'#bot-clawd-hat-wizard','the abandoned hat never paints');
 for (const [asset,decode] of pending) if (/hat-beanie\.[01]\./.test(asset)) decode();
 await settled();
 assert.equal(hat(svg),'#bot-clawd-hat-wizard','the old hat stays until every boil drawing is ready');
 assert.equal(pending.size,9);
 pending.get('hat-beanie.2.png')();
 await settled();
 assert.equal(hat(svg),'#bot-clawd-hat-beanie','a resting actor repaints after decoding without a motion loop');
 assert.equal(actor.svg,svg);
 actor.destroy();
});

test('a cold single portrait publishes every front layer together before starting a greeting',async ()=>{
 const settled=()=>new Promise(resolve=>setImmediate(resolve));
 const {actor,pending}=setup({shape:'cat',paused:true,ambient:false},BotCharacter,/^(?:eye-normal|hat-cat|hat-cat-whiskers|arm)\./);
 const {svg}=actor;
 const painted=()=>[...svg.querySelectorAll('use[href]:not([display="none"])')];
 const release=async name=>{
  for (const [asset,decode] of pending) if (asset.startsWith(name+'.')) decode();
  await settled();
 };
 assert.equal(actor.playSignature(),true);
 await settled();
 assert.equal(painted().length,0);
 await release('arm');
 await release('eye-normal');
 await release('hat-cat');
 sample(actor,4);
 assert.equal(actor.time,0);
 assert.equal(painted().length,0,'no body, limb, face, or hat is visible before the last whisker texture');
 await release('hat-cat-whiskers');
 assert.equal(actor.rig.ready,true);
 assert.equal(svg.querySelector('[data-clawd-ready="true"]').getAttribute('data-clawd-view'),'front');
 assert.equal(hat(svg),'#bot-clawd-hat-cat');
 const hrefs=painted().map(use=>use.getAttribute('href'));
 assert.equal(hrefs.filter(href=>href.startsWith('#bot-clawd-body-')).length,1);
 assert.equal(hrefs.filter(href=>href.startsWith('#bot-clawd-leg-')).length,4);
 assert.equal(hrefs.filter(href=>href.startsWith('#bot-clawd-arm.')).length,2);
 assert.equal(hrefs.filter(href=>href.startsWith('#bot-clawd-eye-normal.')).length,2);
 assert.equal(hrefs.filter(href=>href.startsWith('#bot-clawd-hat-cat-whiskers.')).length,1);
 assert.equal(actor.time,0);
 sample(actor,.2,9000);
 assert.equal(actor.host.dataset.clawdAction,'cat');
 assert.ok(actor.time>0 && actor.time<.3);
 actor.destroy();
});

test('a cold reduced-motion group stays hidden until every initial member is complete',async ()=>{
 const settled=()=>new Promise(resolve=>setImmediate(resolve));
 const members=[{id:'one',avatarShape:'band'},{id:'two',avatarShape:'wizard'}];
 const {actor,pending}=setup({members,maxMembers:6,reduced:true,paused:true},BotGroupCharacter,/^hat-wizard\./);
 const {svg}=actor;
 await settled();
 assert.equal(svg.getAttribute('visibility'),'hidden');
 assert.equal(svg.querySelectorAll('[data-clawd-ready="true"]').length,1);
 for (const resolve of pending.values()) resolve();
 await settled();
 assert.equal(svg.hasAttribute('visibility'),false);
 assert.equal(svg.querySelectorAll('[data-clawd-ready="true"]').length,2);
 assert.equal(actor.time,0);
 actor.destroy();
});

test('cold automatic turns and boil frames hold their last decoded body',async ()=>{
 const settled=()=>new Promise(resolve=>setImmediate(resolve));
 const {actor,pending}=setup({shape:'party',ambient:false,paused:true},BotCharacter,/^body-(?:front\.[12]|(?:q|side|qback|back)\.[012])\./);
 const body=()=>actor.svg.querySelector('[data-part="body"]>use')?.getAttribute('href');
 await settled();
 for(const [asset,decode] of pending) if (asset.startsWith('body-front')) decode();
 await settled();
 assert.match(body(),/^#bot-clawd-body-front\./);
 actor.update({state:'collaborating',paused:false});
 sample(actor,.25);
 assert.match(body(),/^#bot-clawd-body-front\./,'an automatic cut cannot wipe the previous contour');
 assert.equal([...pending.keys()].filter(asset=>asset.startsWith('body-q.')).length,3);
 for(const [asset,decode] of pending) if (!asset.startsWith('body-front.')) decode();
 await settled();
 assert.match(body(),/^#bot-clawd-body-(?:q|side)\./);
 actor.destroy();
});

test('hover, keyboard focus and press share one paced greeting and reentry cannot restart it',()=>{
 const {actor,control,window}=setup({shape:'band',ambient:false,paused:true});
 control.dispatchEvent(new window.Event('pointerenter'));
 const greeting=actor.action;
 assert.equal(greeting.id,'band');
 assert.ok(greeting.seconds>CLAWD_SIGNATURES.band.seconds);
 control.dispatchEvent(new window.Event('focusin'));
 control.dispatchEvent(new window.Event('pointerdown'));
 control.dispatchEvent(new window.Event('pointerleave'));
 control.dispatchEvent(new window.Event('pointerenter'));
 assert.equal(actor.action,greeting);
 sample(actor,2);
 assert.equal(actor.action,null);
 control.dispatchEvent(new window.Event('focusout'));
 control.dispatchEvent(new window.Event('pointerleave'));
 control.dispatchEvent(new window.Event('pointerenter'));
 assert.equal(actor.action,null);
 actor.greetingAt=0;
 control.dispatchEvent(new window.Event('pointerleave'));
 control.dispatchEvent(new window.Event('pointerenter'));
 assert.notEqual(actor.action,greeting);
 assert.equal(actor.action.id,'nod','A later deliberate encounter uses the next contextual acknowledgement');
 actor.destroy();
});

test('cold lunchbox and sunglasses keep the underlying body and eyes until decoded',async ()=>{
 const settled=()=>new Promise(resolve=>setImmediate(resolve));
 const {actor,pending}=setup({shape:'fedora',ambient:false,paused:true},BotCharacter,/^(?:lid-\d|eye-shades(?:-side)?\.\d)\.png$/);
 const visible=selector=>actor.svg.querySelector(selector+':not([display="none"])');
 await settled();
 assert.equal(actor.play('chomp'),true);
 sample(actor,.25);
 assert.ok(visible('[data-part="body"]>use[href^="#bot-clawd-body-"]'));
 assert.equal(visible('[data-part="body"]>use[href^="#bot-clawd-lid-"]'),null);
 for(const [asset,decode] of pending) if (asset.startsWith('lid-')) decode();
 await settled();
 assert.ok(visible('[data-part="body"]>use[href^="#bot-clawd-lid-"]'));
 assert.equal(actor.play('cool'),true);
 sample(actor,.35,1500);
 assert.ok(visible('[data-part="face"] use[href^="#bot-clawd-eye-normal."]'));
 assert.equal(visible('[data-part="face"] use[href^="#bot-clawd-eye-shades."]'),null);
 for(const [asset,decode] of pending) if (asset.startsWith('eye-shades')) decode();
 await settled();
 assert.ok(visible('[data-part="face"] use[href^="#bot-clawd-eye-shades."]'));
 assert.equal(visible('[data-part="face"] use[href^="#bot-clawd-eye-normal."]'),null);
 actor.destroy();
});

test('explicit words preserve the pack marks and standalone motion effects',()=>{
 const cases=[
  ['thinking',.55,'[data-emote="dots"]'],
  ['worried',.46,'[data-emote="sweat"]'],
  ['love',.48,'[data-kit-particle="heart"]'],
  ['sad',.21,'[data-kit-particle="tear"]'],
  ['cry',.31,'[data-kit-particle="tear"]'],
  ['dance',.68,'[data-kit-particle="note"]'],
  ['run',.45,'[data-kit-particle="dust"]'],
  ['jump',1.04,'[data-kit-particle="dust"]'],
 ];
 for (const [word,seconds,selector] of cases) {
  const {actor}=setup({shape:'band',paused:true});
  assert.equal(actor.play(word),true);
  sample(actor,seconds);
  assert.ok(actor.svg.querySelector(selector),word);
  actor.update({reduced:true});
  assert.equal(actor.svg.querySelector('[data-kit-particle]'),null);
  assert.equal(actor.svg.querySelector('[data-part="ground-shadow"]').getAttribute('display'),'none');
  actor.destroy();
 }
});

test('explicit turn reaches the opposite view and spin passes all five original drawings',()=>{
 for (const [word,expected] of [['turn',5],['spin',5]]) {
  const {actor}=setup({shape:'band',paused:true});
  assert.equal(actor.play(word),true);
  const views=new Set();
  const ends=actor.action.seconds;
  for(let i=0; i<=ends*60; i++) {
   actor.tick(1000+i*1000/60);
   views.add(actor.svg.querySelector('[data-clawd-view]').getAttribute('data-clawd-view'));
  }
  assert.equal(views.size,expected,word);
  assert.ok(views.has('back'));
  actor.destroy();
 }
});
