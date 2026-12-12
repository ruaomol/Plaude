// Clawd's painted reaction marks: the asset's emote(), as parts moved by the same formulas (ported from
// ClaudeAnimationBase src/clawd.js, MIT License, Copyright (c) 2026 John Heibel). Never lettering.
import { TAU, backOut, clamp, frac, pulse, seg } from './moves.js';

// Marks that sit over the head; the rest sit by its top corner.
const TOP = ['stars', 'cloud', 'bulb'];
const SINGLE = { '!': 'emote-bang', '?': 'emote-question', sweat: 'emote-sweat', spark: 'emote-spark', anger: 'emote-anger', music: 'emote-music', bulb: 'emote-bulb', cloud: 'emote-cloud' };
const LOOPS = { 'emote-cloud': 2.4 };   // loops per second of a part painted as a six-drawing cycle

export function createEffects(parent, rig) {
  const live = new Map();
  const make = kind => {
    const g = rig.node('g', { 'data-emote': kind }), bits = [];
    const n = kind === 'dots' || kind === 'stars' || kind === 'zzz' ? 3 : 1;
    for (let i = 0; i < n; i++) { const b = rig.node('g'), use = rig.use(b); g.append(b); bits.push({ b, use }); }
    parent.append(g);
    return { g, bits, t0: 0, out: null, gone: false };
  };
  return {
    // the marks wanted now; where the top of the head is; `u` body unit, `hatTop` the height a hat adds; `flip` undoes the
    // host's mirroring, so a question mark never reads backwards
    step(wanted, fadeOne, { t, boil, u, sq, x, y, topX, right, hatTop, flip }) {
      for (const kind of wanted) {
        let m = live.get(kind);
        if (!m) { m = make(kind); m.t0 = t; live.set(kind, m); }
        if (m.gone || m.out !== null) { m.t0 = t; m.out = null; m.gone = false; m.g.removeAttribute('display'); }
      }
      for (const [kind, m] of live) {
        if (m.gone) continue;
        if (!wanted.has(kind) && m.out === null) m.out = t;
        if (m.out !== null && t - m.out > .16) { m.gone = true; m.g.setAttribute('display', 'none'); continue; }
        const age = t - m.t0, s = u * .9, top = TOP.includes(kind);
        const fade = kind === fadeOne ? 1 - seg(age, 1.4, 1.8) : 1;
        let k = backOut(seg(age, .06, .32)) * fade;
        if (m.out !== null) k *= 1 - seg(t - m.out, 0, .16);
        const ex = x + (top ? topX : right), ey = y + (Math.min(top ? -10.4 * u : -8.6 * u, top ? hatTop - 1.6 * u : 0)) * (1 - sq);
        m.g.setAttribute('transform', `translate(${ex.toFixed(1)} ${ey.toFixed(1)}) scale(${(k * flip).toFixed(3)} ${k.toFixed(3)})`);
        const bit = (i, part, frame, transform) => { rig.show(m.bits[i].use, part, frame); m.bits[i].b.setAttribute('transform', transform || ''); };
        if (kind === 'dots') {
          const ph = frac(age / 1.8);
          for (let i = 0; i < 3; i++) { const q = backOut(clamp((ph - i * .22) * 6)); bit(i, 'emote-dot', boil, `translate(${((i - 1) * 1.3 * s).toFixed(1)} 0) scale(${q.toFixed(3)})`); }
        } else if (kind === 'stars') {
          for (let i = 0; i < 3; i++) { const a = age * 5 + i * TAU / 3, d = .75 + .25 * Math.sin(a); bit(i, 'emote-star', boil, `translate(${(Math.cos(a) * 4.2 * s).toFixed(1)} ${(Math.sin(a) * s).toFixed(1)}) rotate(${(age * 170).toFixed(1)}) scale(${d.toFixed(3)})`); }
        } else if (kind === 'zzz') {
          for (let i = 0; i < 3; i++) {
            const ph = frac(age * .4 + i / 3), a = Math.sin(ph * Math.PI), z = (.8 + ph * .7) * Math.min(1, a * 1.6);
            bit(i, 'emote-z', boil, `translate(${(ph * 2.6 * s).toFixed(1)} ${(-ph * 4.2 * s).toFixed(1)}) rotate(${(-8 + 6 * Math.sin(age * 2 + i)).toFixed(1)}) scale(${Math.max(0, a < .12 ? 0 : z).toFixed(3)})`);
          }
        } else {
          const part = SINGLE[kind], loop = LOOPS[part], frame = loop ? Math.floor(frac(age * loop) * 6) : boil;
          let tr = '';
          if (kind === '!' || kind === '?') tr = `rotate(${(4.6 * Math.sin(age * 16) * Math.exp(-age * 3)).toFixed(2)})`;
          else if (kind === 'anger') tr = `scale(${(1 + .15 * pulse(age, 8)).toFixed(3)})`;
          else if (kind === 'music') tr = `translate(0 ${(Math.sin(age * 5) * .3 * s).toFixed(1)}) rotate(${(5.7 * Math.sin(age * 5)).toFixed(2)})`;
          else if (kind === 'sweat') tr = `translate(0 ${(.25 * s * frac(age * 1.2)).toFixed(1)})`;
          else if (kind === 'spark') tr = `scale(${(1 + .15 * Math.sin(age * 12)).toFixed(3)})`;
          else if (kind === 'bulb') tr = `scale(${(1 + .05 * Math.sin(age * 10)).toFixed(3)})`;
          bit(0, part, frame, tr);
        }
      }
    },
  };
}
