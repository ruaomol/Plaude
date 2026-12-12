// Inline viewport adapter for the pinned Coopanion kit's logo anchors,
// particle paths and trajectories (web/kit/body.js, AGPL-3.0-or-later).
import { DROP, heartD } from '../../Resources/Companion/Coopanion/Source/packages/cortico-world-desktop-pet/web/kit/body.js';
import { clamp } from '../../Resources/Reference/ClawdRig/moves.js';

const HEART = heartD(0, 0, 1);
const n = value => Math.round(value * 100) / 100;
const interval = { heart:.45, tear:.8, tears:.22, note:.6, dust:.26 };

export function createBotKitEffects(scene, node, model) {
 const shadow = node('ellipse', { 'data-part':'ground-shadow', fill:'#1b1626', display:'none' });
 const group = node('g', { 'data-part':'kit-effects', 'pointer-events':'none' });
 scene.prepend(shadow);
 scene.append(group);
 let particles = [], previousKind, previousMode, serial = 0, nextAt = 0;
 const { anchors, logo_scale:L, palette } = model;

 function emit(kind, x, y, facing) {
  const turn = serial++, side = turn % 2 ? 1 : -1;
  let fx, vx, vy, life;
  if (kind === 'heart') {
   fx = node('path', { d:HEART, fill:'none', stroke:'#F0567A', 'stroke-width':5, 'stroke-linejoin':'round' });
   x += anchors.hearts[turn % 2] - 20 * side;
   y += anchors.hearts[2];
   vx = side * 12; vy = -52; life = 1.6;
  } else if (kind === 'tear' || kind === 'tears') {
   fx = node('path', { d:DROP, fill:'#5AAEF0' });
   const [anchorX, anchorY] = kind === 'tears' ? (anchors.tears || [anchors.tear])[turn % (anchors.tears?.length || 1)] : anchors.tear;
   x += anchorX; y += anchorY;
   vx = facing * (kind === 'tear' ? 18 : 25 * side); vy = kind === 'tear' ? -20 : -37;
   life = 3;
  } else if (kind === 'dust') {
   fx = node('circle', { fill:'none', stroke:'#A39DB0', 'stroke-width':2 });
   x += 128 + 25 * side; y = 250;
   vx = 15 * side - facing * 28; vy = -16; life = .52;
  } else {
   fx = node('g');
   fx.append(node('path', { d:'M3 4V-9L9 -6', fill:'none', stroke:palette.clay, 'stroke-width':2.4, 'stroke-linecap':'round' }),
    node('circle', { cx:0, cy:4.5, r:1.8, fill:'none', stroke:palette.clay, 'stroke-width':3.6 }));
   x += anchors.z[0]; y += anchors.z[1];
   vx = facing * 18; vy = -34; life = 1.8;
  }
  fx.setAttribute('data-kit-particle', kind === 'tears' ? 'tear' : kind);
  fx.setAttribute('opacity', '0');
  group.append(fx);
  particles.push({fx, x, y, vx, vy, life, age:0, kind});
 }

 return {
  get active() { return particles.length > 0; },
  draw(o, face, { dt, x, y, sq, facing }) {
   const airborne = o.mode === 'air' || o.mode === 'crouch' || o.mode === 'land';
   if (o.still || !o.effects) {
    shadow.setAttribute('display','none');
    if (particles.length) { group.replaceChildren(); particles = []; }
    previousKind = previousMode = undefined;
    return;
   }
   if (airborne || o.mode === 'dance' || o.mode === 'run') {
    const k = clamp(1 + Math.min(0, y / L) / 160, .3, 1);
    shadow.removeAttribute('display');
    shadow.setAttribute('cx', n(128 + x / L));
    shadow.setAttribute('cy', '256');
    shadow.setAttribute('rx', n(64 * k * (1 + sq * .5)));
    shadow.setAttribute('ry', n(6 * k + 1));
    shadow.setAttribute('opacity', n(.12 * k));
   } else shadow.setAttribute('display','none');

   const anchorX = x / L, anchorY = y / L;
   const kind = face.emit === 'z' ? null : face.emit || (o.mode === 'dance' ? 'note' : o.mode === 'run' ? 'dust' : null);
   if (kind !== previousKind) { previousKind = kind; nextAt = o.t; }
   if (kind && o.t >= nextAt) {
    emit(kind, anchorX, anchorY, facing);
    nextAt = o.t + interval[kind];
   }
   if (o.mode === 'land' && previousMode === 'air') {
    for (let i = 0; i < 3; i++) emit('dust', anchorX + (i - 1) * 12, anchorY, facing);
   }
   previousMode = o.mode;

   for (let i = particles.length - 1; i >= 0; i--) {
    const p = particles[i], kind = p.kind;
    p.age += dt; p.x += p.vx * dt; p.y += p.vy * dt;
    if (kind === 'tear' || kind === 'tears') {
     p.vy += 900 * dt;
     if (p.y > 256) p.age = p.life;
    } else if (kind === 'dust') p.vx *= Math.exp(-dt * 4);
    if (p.age >= p.life) { p.fx.remove(); particles.splice(i, 1); continue; }
    const a = p.age / p.life;
    if (kind === 'dust') {
     p.fx.setAttribute('cx', n(p.x)); p.fx.setAttribute('cy', n(p.y));
     p.fx.setAttribute('r', n(3 + 8 * a)); p.fx.setAttribute('opacity', n(.7 * (1 - a)));
    } else {
     const swell = kind === 'heart' ? .45 + .35 * a : kind === 'note' ? .8 + .4 * a : .9;
     const sway = kind === 'heart' ? Math.sin(p.age * 4) * 5 : kind === 'note' ? Math.sin(p.age * 3) * 8 : 0;
     const opacity = kind === 'heart' ? 1 - a * a : kind === 'note' ? Math.min(a / .15, (1 - a) / .85) : 1;
     p.fx.setAttribute('opacity', n(opacity));
     p.fx.setAttribute('transform', `translate(${n(p.x + sway)} ${n(p.y)}) scale(${n(swell)})`);
    }
   }
  },
 };
}
