import manifest from '../../Resources/Reference/ClawdRig/figure.json' with {type:'json'};
import model from '../../Resources/Reference/ClawdRig/model.json' with {type:'json'};
import {clamp, ease, TAU} from '../../Resources/Reference/ClawdRig/moves.js';
import {attachBotInteraction} from './bot-character-interaction.mjs';
import {canonicalAccessory, STATES} from './bot-appearance-model.mjs';
import {botCompletionPose, botEncounterPose, botIdlePose} from './bot-performance-policy.mjs';
import {clawdNode, createClawdRig} from './bot-clawd-rig.mjs';

export {ACCESSORIES, COLORS, STATES} from './bot-appearance-model.mjs';

const VIEWBOX = '1 26 254 239';
const PORTRAIT_VIEWBOX = '1 18.5 254 254';
const PORTRAIT_CENTER = 145.5;
const ground = 256 + model.ground_nudge;
const bodyTop = Math.min(...model.part_registration['body-front'].boxes.map(box => box[1]));
const portraitCenters = new Map(['none', ...model.hats].map(accessory => {
 const hat = model.part_registration['hat-' + accessory];
 const top = hat ? Math.min(bodyTop, ...hat.boxes.map(box => box[1])) : bodyTop;
 return [accessory, ground + top / (2 * model.logo_scale)];
}));
const ACTIVE = new Set(['thinking', 'working', 'collaborating', 'listening', 'transcribing', 'speaking', 'sleeping', 'pairing-ready']);
const STANCES = {
 idle:'neutral', sleeping:'sleep', spawning:'waking', thinking:'thinking', working:'working',
 sending:'determined', receiving:'surprised', collaborating:'listening', approval:'confused',
 completed:'happy', error:'sad', retiring:'sleep', listening:'listening', transcribing:'thinking',
 speaking:'neutral', muted:'content', 'pairing-ready':'listening',
};

const signatures = {
 none:       {name:'招手打招呼', face:'happy', gesture:'wave', seconds:1.7, cadence:.7},
 band:       {name:'蓄力摇头', face:'determined', gesture:'shake', seconds:1.15, cadence:1.25, work:{lean:.07, sway:.04}},
 beanie:     {name:'打个哈欠', face:'waking', mode:'sit', seconds:2.15, cadence:.58, work:{lean:-.07}},
 bow:        {name:'轻轻鞠躬', face:'bowing', gesture:'bow', seconds:1.7, cadence:.82, work:{lean:.05}},
 cat:        {name:'探头眨眼', face:'playful', mode:'look', seconds:1.85, cadence:1.06, work:{gaze:4.6}},
 crown:      {name:'得意亮相', face:'proud', gesture:'nod', seconds:1.65, cadence:.75, work:{lean:-.04}},
 fedora:     {name:'侧身摆帽', face:'cool', mode:'look', seconds:1.9, cadence:.62, work:{lean:-.105, gaze:3}},
 flower:     {name:'开心摇摆', face:'happy', mode:'dance', danceStyle:'sway', seconds:2.4, cadence:1, work:{sway:.063}},
 halo:       {name:'星光漂浮', face:'starstruck', mode:'float', seconds:2.4, cadence:.53, work:{lift:.45}},
 hard:       {name:'站稳点头', face:'working', gesture:'nod', seconds:1.05, cadence:1.15, work:{lean:.08}},
 headphones: {name:'跟拍律动', face:'cool', mode:'dance', danceStyle:'roof', seconds:2.4, cadence:1.36, work:{sway:.048, lift:.26}},
 party:      {name:'跳起转圈', face:'excited', gesture:'spin', mode:'hop', seconds:1.4, cadence:1.4, work:{lift:.4}},
 top:        {name:'踮脚谢幕', face:'smug', gesture:'bow', mode:'tiptoe', seconds:1.75, cadence:.88, work:{lean:-.065, lift:.14}},
 wizard:     {name:'灵光一闪', face:'idea', gesture:'flap', seconds:1.55, cadence:.93, work:{gaze:2.4, sway:.035}},
};
export const CLAWD_SIGNATURES = Object.freeze(signatures);
export const CLAWD_WORDS = manifest.vocab;
const wordByID = new Map(CLAWD_WORDS.map(word => [word.id, word]));
const motionGestures = new Set(['nod', 'shake', 'spin', 'wave', 'bow', 'shiver', 'flap', 'chomp']);
const motionFaces = {sleep:'sleep', sit:'content', stand:'waking', dizzy:'dizzy', run:'run', bow:'bowing', wave:'happy', flap:'happy', dance:'happy', shiver:'scared', jump:'excited'};
const face = word => word.kind === 'expression' ? word.id : motionFaces[word.id] || 'neutral';
const motion = word => word.kind === 'expression' || motionGestures.has(word.id) ? 'idle' : word.id;
const finite = value => Number.isFinite(value) ? value : 0;
const restY = model.leg_rig.rest_y;
const restFeet = [[0, 0, 0, restY], [0, 0, 0, restY]];
const registries = new WeakMap();

function registry(doc) {
 let active = registries.get(doc);
 if (active) return active;
 const actors = new Set();
 let frame = null, ordinal = 0;
 const request = doc.defaultView?.requestAnimationFrame?.bind(doc.defaultView) || globalThis.requestAnimationFrame;
 const cancel = doc.defaultView?.cancelAnimationFrame?.bind(doc.defaultView) || globalThis.cancelAnimationFrame;
 const schedule = () => {
  if (frame !== null || doc.hidden || !actors.size || !request) return;
  frame = request(now => {
   frame = null;
   actors.forEach(actor => actor.tick(now));
   schedule();
  });
 };
 doc.addEventListener('visibilitychange', () => {
  if (doc.hidden) {
   if (frame !== null) cancel?.(frame);
   frame = null;
   actors.forEach(actor => { actor.last = null; });
  }
  schedule();
 });
 active = {
  phase() { return (++ordinal * .61803398875) % 1; },
  set(actor, enabled) {
   if (enabled) actors.add(actor);
   else {
    actors.delete(actor);
    actor.last = null;
    if (!actors.size && frame !== null) { cancel?.(frame); frame = null; }
   }
   schedule();
  },
 };
 registries.set(doc, active);
 return active;
}

function svgIn(host, viewBox, group = false) {
 const svg = clawdNode(host.ownerDocument, 'svg', {
  viewBox, 'aria-hidden':'true', focusable:'false', 'data-bot-avatar':group ? 'group' : 'single',
  style:'display:block;width:100%;height:100%;overflow:visible;pointer-events:none',
 });
 host.append(svg);
 return svg;
}

function observe(actor) {
 const observer = typeof IntersectionObserver === 'function' ? new IntersectionObserver(([entry]) => {
  actor.inView = entry?.isIntersecting !== false;
  actor.sync();
 }) : null;
 observer?.observe(actor.host);
 return observer;
}

function feet(mode, time) {
 if (mode !== 'walk' && mode !== 'run') return restFeet;
 const stride = mode === 'run' ? 13 : 7, phase = time * TAU * (mode === 'run' ? 3.2 : 2.2);
 return [phase, phase + Math.PI].map(phase => [0, 0, stride * Math.cos(phase), restY - Math.max(0, Math.sin(phase)) * stride]);
}

function stillPose(state) {
 return {
  t:0, mode:'idle', face:STANCES[state], look:[0, 0], sit:0, drowse:state === 'muted' ? .54 : 0,
  legs:restFeet, direction:1, facing:1, blink:0, talk:0, effects:false, still:true,
 };
}

function poseFor(actor) {
 const {options, time, stateStarted, action, pointer, presence, dragX, dragY, press, gaze, collaboration} = actor;
 const state = options.state, age = time - stateStarted, playAge = action ? time - action.start : 0;
 const activeAction = action && playAge < action.seconds ? action : null;
 const trait = signatures[options.accessory];
 const level = clamp(finite(options.level)), cadence = trait.cadence;
 let mode = 'idle', expression = STANCES[state], gesture = null, lookX = 0, lookY = 0, sit = 0, offsetY = 0, offsetX = 0, eyeClose = 0;
 let tilt = dragX * -.15, compression = press * .075, danceStyle, motionTime = age, strength = 1;
 const cue = (kind, seconds) => age < seconds ? {kind, k:age / seconds} : null;

 if (state === 'sleeping') { mode = 'sleep'; sit = .9; }
 if (state === 'spawning') {
  gesture = cue('flap', .65);
  offsetY = -.52 * Math.sin(Math.PI * clamp(age / .7));
  if (age > .65) expression = 'neutral';
 }
 if (state === 'working') {
  const beat = time * TAU * cadence, sway = Math.sin(beat), work = trait.work;
  tilt += (work?.lean || 0) + sway * (work?.sway || .025);
  offsetY -= (work?.lift || 0) * (.5 + .5 * sway);
  lookX += (work?.gaze || 0) * Math.sin(time * cadence);
  lookY += .4 * Math.cos(beat);
  compression += Math.abs(sway) * .025;
 }
 if (state === 'sending' && age < .72) mode = 'walk';
 if (state === 'receiving' || state === 'pairing-ready') {
  gesture = cue('nod', .92);
  if (age > .42) expression = 'listening';
 }
 if (state === 'pairing-ready') {
  const blend = ease((age - .55) / .7), breath = age * TAU / 4.3;
  tilt += blend * (trait.work?.sway ?? .04) * Math.sin(breath);
  compression += blend * .013 * (1 - Math.cos(breath));
  lookX += blend * 1.6 * Math.sin(age * TAU / 7.2);
 }
 if (state === 'collaborating') {
  const turn = options.accessory === 'party' ? .5 : .125;
  if (!pointer.active && collaboration < 1) {
   const arc = Math.sin(collaboration * Math.PI);
   mode = 'look'; lookX = arc * (trait.work?.gaze || 4); lookY = -arc;
   gesture = {kind:'spin', k:arc * turn};
  } else lookX = Math.sin(time * cadence * 1.4) * 2.1;
 }
 if (state === 'completed') {
  if (age < 1.3) {
   const celebration = botCompletionPose(options.accessory);
   expression = celebration.face; mode = celebration.mode || 'idle';
   gesture = celebration.gesture ? cue(celebration.gesture, 1.3) : null;
   danceStyle = celebration.danceStyle; strength = .62;
  }
  else expression = 'neutral';
 }
 if (state === 'retiring') { sit = ease(age * 2); compression += sit * .07; }
 if (state === 'muted') lookY = .6;
 if (state === 'idle') lookX = presence * Math.sin(time * .53) * 1.9;

 if (activeAction) {
  expression = activeAction.face;
  mode = activeAction.mode || 'idle';
  danceStyle = activeAction.danceStyle;
  const greeting = activeAction.greeting;
  motionTime = playAge * (greeting ? .69 : 1);
  const k = clamp(playAge / activeAction.seconds), arc = Math.sin(Math.PI * k);
  if (greeting) strength = .68 * (.4 + .6 * ease(Math.min(k * 7, (1 - k) * 5)));
  if (activeAction.gesture) gesture = {kind:activeAction.gesture, k};
  if (mode === 'look') { lookX = 5 * Math.sin(2 * Math.PI * k); lookY = -2 * arc; }
  if (mode === 'turn') gesture = {kind:'spin', k:clamp(k / .85) * .5};
  if (mode === 'sleep' || mode === 'sit' || mode === 'dizzy') sit = .95 * ease(arc * 2);
  if (mode === 'stand') sit = .85 * (1 - ease(k * 2));
  if (mode === 'hop' || mode === 'jump' || activeAction.id === 'flap') {
   const lift = mode === 'jump' ? 3 : 1.8;
   if (k < .18) {
    mode = 'crouch';
    compression += .115 * ease(k / .18);
   } else if (k < .76) {
    mode = 'air';
    const flight = (k - .18) / .58;
    offsetY -= lift * 4 * flight * (1 - flight) * (greeting ? .7 : 1);
   } else {
    mode = 'land';
    compression += .13 * Math.sin(Math.PI * ease((k - .76) / .24));
   }
  }
  if (mode === 'float' || mode === 'tiptoe') {
   offsetY -= (mode === 'float' ? 1.55 : .65) * arc * (greeting ? .7 : 1);
   if (mode === 'float') { tilt += .08 * Math.sin(k * TAU); offsetX = .65 * Math.sin(k * TAU); }
   if (mode === 'tiptoe') { tilt += -.14 * arc; compression -= .08 * arc; }
  }
  if (activeAction.id === 'beanie') { tilt -= .14 * arc; eyeClose = .45 * arc; }
  if (activeAction.id === 'fedora') tilt -= .17 * arc;
 }

 if (activeAction?.mode !== 'look') {
  lookX += (gaze.x * 5 - lookX) * gaze.weight;
  lookY += (gaze.y * 4 - lookY) * gaze.weight;
 }
 offsetX -= dragX * .44;
 offsetY += dragY * .47;
 // The selected coworker's cadence adds a small signature even during work.
 // Level remains native PCM and affects only current voice input/output.
 if (state === 'listening') compression -= level * .035;
 if (state === 'speaking') compression += level * .065;
 const eyePhase = (time + actor.seed) % (4.3 + actor.seed);
 const blink = eyePhase > 4.17 && eyePhase < 4.3 ? 1 : 0;
 return {
  t:time, mode, face:expression, gesture, danceStyle, motionTime, strength, look:[lookX, lookY], sit, blink, eyeClose,
  think:state === 'thinking' || activeAction?.id === 'thinking',
  talk:state === 'speaking' ? level : 0, drowse:state === 'muted' ? .54 : 0,
  legs:feet(mode, activeAction ? playAge : time),
  direction:gaze.weight > .5 && Math.abs(gaze.x) > .18 ? Math.sign(gaze.x) : 1,
  facing:1, low:sit * 22, tilt, compression, offsetX, offsetY,
  swing:dragX * 26 + (mode === 'dance' ? Math.sin(motionTime * TAU * 1.65) * 12 * strength : 0),
  effects:actor.size >= 38 || Boolean(activeAction) || actor.rig.effectsActive || state === 'thinking' || state === 'approval',
  still:false,
 };
}

function canAnimate(actor) {
 const {options, input, action, time} = actor;
 if (!actor.visible || !actor.inView || options.reduced || options.surfaceHidden) return false;
 const interactive = input.hovered || input.focused || input.pressed || input.dragging || options.hovered || options.pressed || options.dragging;
 const settling = time < actor.settleUntil || Math.abs(actor.dragX) + Math.abs(actor.dragY) + Math.abs(actor.press) > .01;
 return interactive || settling || actor.rig.effectsActive || Boolean(action && time - action.start < action.seconds) ||
   (!options.paused && (ACTIVE.has(options.state) || (options.state === 'idle' && actor.ambient())));
}

export class BotCharacter {
 constructor(host, options = {}) {
  this.host = host;
  this.doc = host.ownerDocument;
  this.animate = registry(this.doc);
  this.compactPortrait = options.framing === 'compact';
  this.svg = svgIn(host, this.compactPortrait ? PORTRAIT_VIEWBOX : VIEWBOX);
  this.scene = clawdNode(this.doc, 'g');
  this.svg.append(this.scene);
  this.rig = createClawdRig(this.doc, accessory => {
   this.framePortrait(accessory);
   this.sync();
   this.options.onAccessoryPainted?.(accessory);
  });
  this.options = {accessory:'none', state:'idle', level:0};
  this.pointer = {x:0, y:0, active:false};
  this.gaze = {x:0, y:0, weight:0};
  this.input = {};
  this.time = this.stateStarted = this.settleUntil = this.presence = this.dragX = this.dragY = this.press = 0;
  this.collaboration = 0;
  this.greetingAt = -Infinity;
  this.last = null;
  this.action = null;
  this.seed = this.animate.phase();
  this.dance = 0;
  this.encounters = this.idleVisits = 0;
  this.visible = this.inView = true;
  this.size = this.measure();
  this.nextAmbient = 6 + this.seed * 6;
  this.interaction = attachBotInteraction(host, input => {
   const engaged = this.engaged(), pressed = this.pressed();
   this.input = {...input};
   if (input.pointer && input.hovered) this.setPointer(input.pointer.x, input.pointer.y);
   else this.setPointer(0, input.focused ? -.18 : 0, input.focused);
   this.reactToEngagement(engaged, pressed);
   this.sync();
  });
  this.observer = observe(this);
  this.resize = typeof ResizeObserver === 'function' ? new ResizeObserver(() => {
   this.size = this.measure();
   this.sync();
  }) : null;
  this.resize?.observe(host);
  this.update(options);
 }

 measure() {
  const rect = this.host.getBoundingClientRect?.();
  return Math.min(rect?.width || 40, rect?.height || 40);
 }

 framePortrait(accessory, animate = true) {
  if (!this.compactPortrait || !portraitCenters.has(accessory)) return;
  // Registered front silhouettes align to the control center. The camera
  // stays still during a pose and adjusts only when painted appearance changes.
  const center = portraitCenters.get(accessory), previous = portraitCenters.get(this.framedAccessory);
  const priorTop = 2 * center - ground + PORTRAIT_CENTER - previous;
  // If a taller hat would initially inherit an offscreen crop, reframe as
  // soon as that hat is committed instead of briefly cutting it off.
  const transition = animate && priorTop >= 20 && !this.options.reduced
    && this.visible && this.inView;
  this.scene.style.transition = transition ? 'transform 240ms cubic-bezier(.22,.8,.34,1)' : 'none';
  this.scene.style.transform = `translateY(${PORTRAIT_CENTER - center}px)`;
  this.framedAccessory = accessory;
 }

 ambient() {
  return this.options.ambient ?? (this.size >= 64);
 }

 pressed() { return Boolean(this.input.pressed || this.options.pressed); }

 engaged() { return Boolean(this.input.hovered || this.input.focused || this.options.hovered || this.pressed()); }

 reactToEngagement(previouslyEngaged, previouslyPressed) {
  if (this.options.reduced || this.options.surfaceHidden) return;
  if (!previouslyEngaged && this.engaged()) this.playSignature('hover');
  if (!previouslyPressed && this.pressed()) this.rig.impulse(this.pointer.x < 0 ? -.45 : .45);
 }

 update(options = {}) {
  const previous = this.options;
  const engaged = this.engaged(), pressed = this.pressed();
  const next = {...previous, ...options};
  next.accessory = canonicalAccessory(options.accessory ?? options.shape ?? previous.accessory);
  next.state = STATES.includes(next.state) ? next.state : 'idle';
  this.options = next;
  if (next.reduced && !previous.reduced) this.framePortrait(this.framedAccessory, false);
  const identityChanged = previous.accessory !== next.accessory;
  const stateChanged = previous.state !== next.state;
  if (identityChanged || stateChanged || next.reduced || (next.paused && !previous.paused)) this.action = null;
  if (next.paused && !previous.paused) this.settleUntil = this.time;
  if (stateChanged) {
   this.stateStarted = this.time;
   this.collaboration = 0;
  }
  this.rig.setAccessory(next.accessory);
  this.host.dataset.botState = next.state;
  this.host.dataset.botShape = next.accessory;
  this.host.dataset.clawdAccessory = next.accessory;

  if (!next.reduced && !next.surfaceHidden) {
   this.reactToEngagement(engaged, pressed);
   if (!next.paused && (identityChanged || stateChanged)) {
    const settle = next.state === 'completed' ? 1.7 : next.state === 'spawning' ? 1.1 : .8;
    this.settleUntil = Math.max(this.settleUntil, this.time + settle);
   }
   if (previous.hovered && !next.hovered) this.settleUntil = Math.max(this.settleUntil, this.time + .25);
  }
  // Changes to the real state or accessory, the first frame and static/reduced
  // portraits appear immediately, even when this actor has no active clock.
  if (!this.drawn || identityChanged || stateChanged || next.reduced !== previous.reduced ||
      (next.paused && !previous.paused)) this.paint();
  this.sync();
 }

 playSignature(source = 'explicit') {
  if (this.action || !this.allowsPerformance()) return false;
  const signature = signatures[this.options.accessory];
  const greeting = source !== 'explicit';
  let performanceSpec = signature;
  if (greeting) {
   const now = performance.now();
   if (now < this.greetingAt) return false;
   performanceSpec = source === 'ambient' ? botIdlePose(this.options.accessory, this.idleVisits++) :
    botEncounterPose(this.options.accessory, this.encounters++) || signature;
   const seconds = performanceSpec.seconds * 1.25;
   this.greetingAt = now + (seconds + .75) * 1000;
  }
  this.action = {...performanceSpec, seconds:performanceSpec.seconds * (greeting ? 1.25 : 1),
   greeting, id:performanceSpec.id || this.options.accessory, start:this.time};
  this.sync();
  return true;
 }

 play(id) {
  const word = wordByID.get(id);
  if (!word || !this.allowsPerformance()) return false;
  // The drawn half/full turns need enough time for each key view to show at
  // the same bounded angular speed used by the rest of the avatar.
  const seconds = id === 'turn' ? .72 : id === 'spin' ? 1.25 : word.lasting ? 2.5 : word.seconds;
  this.action = {
   id, start:this.time, seconds,
   face:face(word), mode:motion(word), gesture:word.kind === 'motion' && motionGestures.has(id) ? id : null,
   danceStyle:id === 'dance' ? ['bounce', 'roof', 'sway', 'spin', 'hop', 'wave'][this.dance++ % 6] : undefined,
  };
  this.sync();
  return true;
 }

 allowsPerformance() {
  return this.options.state === 'idle' && !this.options.reduced && this.visible && this.inView && !this.options.surfaceHidden;
 }

 setPointer(x, y, active = true) {
  const next = {x:clamp(finite(x), -1, 1), y:clamp(finite(y), -1, 1), active};
  const changed = this.pointer.active !== next.active || this.pointer.x !== next.x || this.pointer.y !== next.y;
  this.pointer = next;
  if (changed && !this.options.reduced) {
   this.settleUntil = Math.max(this.settleUntil, this.time + .24);
   this.sync();
  }
 }

 sync() { this.animate.set(this, this.rig.ready && canAnimate(this)); }

 tick(now) {
  if (!Number.isFinite(now) || !this.rig.ready || !canAnimate(this)) return;
  const interval = 1000 / (this.size >= 64 ? 36 : 24);
  if (this.last !== null && now - this.last < interval - 1) return;
  const dt = this.last === null ? 1 / 60 : clamp((now - this.last) / 1000, 0, .065);
  this.last = now;
  this.time += dt;
  this.interaction.refresh();
  if (this.action && this.time - this.action.start >= this.action.seconds) {
   this.action = null;
   this.settleUntil = Math.max(this.settleUntil, this.time + .45);
   this.nextAmbient = this.time + 9 + this.seed * 7;
  } else if (this.ambient() && !this.options.paused && !this.pointer.active && !this.engaged() && this.time >= this.nextAmbient) {
   if (!this.playSignature('ambient')) this.nextAmbient = this.time + 1;
  }
  const {options, input} = this, following = options.dragging || input.dragging;
  const velocity = options.dragging ? options.velocity : input.velocity;
  const approached = (value, target, speed) => value + (target - value) * (1 - Math.exp(-dt * speed));
  this.dragX = approached(this.dragX, following ? clamp(finite(velocity?.x), -1, 1) : 0, 12);
  this.dragY = approached(this.dragY, following ? clamp(finite(velocity?.y), -1, 1) : 0, 12);
  this.press = approached(this.press, !following && (options.pressed || input.pressed) ? 1 : 0, 19);
  this.presence = approached(this.presence, this.ambient() && !this.pointer.active ? 1 : 0, 8);
  this.gaze.x = approached(this.gaze.x, this.pointer.x, 13);
  this.gaze.y = approached(this.gaze.y, this.pointer.y, 13);
  this.gaze.weight = approached(this.gaze.weight, Number(this.pointer.active), 13);
  if (options.state === 'collaborating' && !this.pointer.active) this.collaboration = Math.min(1, this.collaboration + dt / 1.5);
  this.paint();
  this.sync();
 }

 paint() {
  const animated = this.rig.ready && canAnimate(this);
  const pose = animated ? poseFor(this) : stillPose(this.options.state);
  if (!animated) pose.t = this.time;
  this.scene.setAttribute('data-clawd-face', pose.face);
  this.host.dataset.clawdAction = animated && this.action ? this.action.id : '';
  this.rig.draw(this.scene, {think:this.options.state === 'thinking'}, pose);
  this.drawn = true;
 }

 destroy() {
  this.visible = false;
  this.sync();
  this.resize?.disconnect();
  this.observer?.disconnect();
  this.interaction.destroy();
  this.rig.destroy();
  this.svg.remove();
 }
}

// Depth follows the roster order. The front figures cover part of the
// rear silhouettes while their faces and drawn accessories stay visible.
const GROUP_PORTRAITS = [
 [],
 [[50, 83, 68, 0]],
 [[34, 77, 57, -3], [66, 86, 58, 3]],
 [[51, 59, 53, 1], [29, 83, 49, -4], [70, 89, 50, 4]],
 [[34, 61, 46, -4], [67, 58, 46, 3], [29, 85, 48, -3], [68, 90, 51, 3]],
 [[28, 65, 43, -4], [51, 50, 44, 0], [73, 64, 42, 4], [33, 88, 46, -3], [67, 91, 47, 3]],
 [[25, 64, 40, -4], [50, 50, 42, -1], [74, 63, 40, 4], [25, 85, 40, -3], [50, 92, 43, 1], [75, 86, 40, 3]],
];

export class BotGroupCharacter {
 constructor(host, options = {}) {
  this.host = host;
  this.doc = host.ownerDocument;
  this.animate = registry(this.doc);
  this.svg = svgIn(host, '0 0 100 100', true);
  this.svg.setAttribute('visibility', 'hidden');
  this.initialPortrait = false;
  this.options = {members:[], state:'idle'};
  this.figures = [];
  this.input = {};
  this.time = this.spread = this.press = this.activity = 0;
  this.last = null;
  this.visible = this.inView = true;
  this.interaction = attachBotInteraction(host, input => { this.input = input; this.sync(); });
  this.observer = observe(this);
  this.update(options);
  this.resize = typeof ResizeObserver === 'function' ? new ResizeObserver(() => {
   if (this.limitForHost() !== this.limit) this.update();
  }) : null;
  this.resize?.observe(host);
 }

 limitForHost() {
  if (this.options.maxMembers === 6) return 6;
  const box = this.host.getBoundingClientRect?.();
  const size = box ? Math.min(box.width, box.height) : 0;
  return size >= 65 ? 6 : size >= 46 ? 4 : size >= 36 ? 3 : 2;
 }

 update(options = {}) {
  this.options = {...this.options, ...options};
  this.limit = this.limitForHost();
  const roster = this.options.members || [];
  const members = roster.slice(0, this.limit).map((member, index) => {
   const accessory = canonicalAccessory(member.accessory ?? member.avatarAccessory ?? member.shape ?? member.avatarShape);
   return {id:String(member.id ?? index), accessory};
  });
  const previous = new Map(this.figures.map(figure => [figure.id, figure]));
  this.figures = members.map(member => {
   const existing = previous.get(member.id);
   const figure = existing || {scene:clawdNode(this.doc, 'g', {'data-member-id':member.id}), rig:createClawdRig(this.doc, () => this.revealPortrait())};
   if (existing) previous.delete(member.id);
   const redraw = figure.accessory !== member.accessory;
   Object.assign(figure, member);
   if (redraw) {
    figure.scene.setAttribute('data-member-accessory', figure.accessory);
    figure.rig.setAccessory(figure.accessory);
    figure.rig.draw(figure.scene, {}, stillPose('idle'));
   }
   return figure;
  });
  for (const figure of previous.values()) { figure.rig.destroy(); figure.scene.remove(); }
  this.figures.forEach((figure, index) => {
   if (this.svg.children[index] !== figure.scene) this.svg.insertBefore(figure.scene, this.svg.children[index] || null);
  });
  this.revealPortrait();
  this.svg.setAttribute('data-member-count', this.figures.length);
  this.svg.setAttribute('data-roster-count', roster.length);
  this.host.dataset.botState = this.options.state;
  if (this.options.reduced) {
   this.spread = Number(Boolean(this.options.expanded));
   this.activity = this.press = 0;
  }
  this.paint();
  this.sync();
 }

 revealPortrait() {
  if (this.initialPortrait || !this.figures.every(figure => figure.rig.ready)) return;
  this.initialPortrait = true;
  this.svg.removeAttribute('visibility');
  this.sync();
 }

 setPointer(x, y, active = true) {
  this.pointerActive = active;
  this.sync();
 }

 targets() {
  const {options, input} = this;
  return [
   Number(Boolean(options.expanded || input.hovered || input.focused || this.pointerActive)),
   Number(Boolean(options.pressed || input.pressed)), Number(ACTIVE.has(options.state)),
  ];
 }

 moving() {
  if (!this.initialPortrait || this.options.reduced || this.options.paused || this.options.surfaceHidden || !this.visible || !this.inView) return false;
  const [spread, press, activity] = this.targets();
  return activity > 0 || Math.abs(spread - this.spread) + Math.abs(press - this.press) + Math.abs(activity - this.activity) > .004;
 }

 sync() { this.animate.set(this, this.moving()); }

 tick(now) {
  if (!Number.isFinite(now) || !this.moving() || this.last !== null && now - this.last < 40) return;
  const dt = this.last === null ? 1 / 60 : clamp((now - this.last) / 1000, 0, .065);
  this.last = now;
  this.time += dt;
  this.interaction.refresh();
  const [spread, press, activity] = this.targets(), tuning = 1 - Math.exp(-dt * 14);
  this.spread += (spread - this.spread) * tuning;
  this.press += (press - this.press) * tuning;
  this.activity += (activity - this.activity) * tuning;
  this.paint();
  this.sync();
 }

 paint() {
  const portrait = GROUP_PORTRAITS[this.figures.length];
  this.figures.forEach((figure, index) => {
   const [x, y, width, angle] = portrait[index];
   const shiftX = (x - 50) * this.spread * .055;
   const lift = this.activity * Math.sin(this.time * TAU * signatures[figure.accessory].cadence - index) * 1.2;
   const size = width / 254 * (1 - .04 * this.press);
   figure.scene.setAttribute('transform', `translate(${x + shiftX} ${y + lift + this.press * 1.2}) rotate(${angle}) scale(${size}) translate(-128 ${-ground})`);
  });
 }

 destroy() {
  this.visible = false;
  this.sync();
  this.interaction.destroy();
  this.observer?.disconnect();
  this.resize?.disconnect();
  for (const figure of this.figures) figure.rig.destroy();
  this.svg.remove();
 }
}
