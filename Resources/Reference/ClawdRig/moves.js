// Timing helpers, key-view turns and dances, ported from ClaudeAnimationBase (src/core.js, src/clawd.js).
// MIT License, Copyright (c) 2026 John Heibel. See UPSTREAM.json.
export const TAU = Math.PI * 2;
const BPM = 100, BEAT = 60 / BPM;
export const clamp = (x, a = 0, b = 1) => Math.max(a, Math.min(b, x));
export const lerp = (a, b, x) => a + (b - a) * x;
export const ease = x => { x = clamp(x); return x * x * (3 - 2 * x); };
export const easeOut = x => 1 - Math.pow(1 - clamp(x), 3);
export const backOut = x => { x = clamp(x); const s = 1.9; return 1 + (s + 1) * Math.pow(x - 1, 3) + s * Math.pow(x - 1, 2); };
export const seg = (t, a, b) => clamp((t - a) / (b - a));
export const frac = x => x - Math.floor(x);
export const bpOf = t => t / BEAT;
export const beatN = t => Math.floor(bpOf(t));
export const pulse = (t, k = 6) => Math.exp(-frac(bpOf(t)) * k);
export const pulse2 = (t, k = 6) => Math.exp(-frac(bpOf(t) * 2) * k);
export { BEAT };

// A surprise "take" peaking at t0: a big stretch up that springs back. A pet cannot see its next face coming, so the
// asset's anticipating squash before t0 is left out.
export function take(t, t0, amt = 1) {
  if (t < t0) return { sq: 0, dy: 0 };
  const a = t - t0;
  return { sq: -.26 * amt * Math.exp(-6 * a) * Math.cos(16 * a), dy: -1.2 * amt * Math.exp(-7 * a) * Math.max(0, Math.cos(9 * a)) };
}

// Key view for a heading in turns: 0 = front, .25 = facing right, .5 = back, .75 (or -.25) = facing left. It snaps to the
// nearest eighth, which is how a drawn turn works: front → q → side, one drawing per step, never a rotated box.
const KEYS = [['front', 0], ['q', 0], ['side', 0], ['qback', 0], ['back', 0], ['qback', 1], ['side', 1], ['q', 1]];
export function spinView(a) {
  const [view, f] = KEYS[((Math.round(a * 8) % 8) + 8) % 8];
  return { view, flip: !!f };
}

// Beat-locked dances: returns pose offsets, plus a heading (`spin`) for the one that turns.
export function move(style, t, seed = 0) {
  const bp = bpOf(t), bi = Math.floor(bp), bf = bp - bi, hit = Math.max(0, 1 - bf * 3.5), s1 = Math.sin(bp * Math.PI), ab = Math.abs(s1);
  const o = { dy: 0, sq: 0, aL: .2, aR: .2, rot: 0, dx: 0 };
  if (style === 'mix') style = ['bounce', 'roof', 'sway', 'spin', 'hop', 'wave'][(Math.floor(bp / 8) + seed) % 6];
  switch (style) {
    case 'bounce': o.dy = -ab * 1.6; o.sq = hit * .12; o.aL = .4 + s1; o.aR = .4 - s1; break;
    case 'hop': o.dy = -ab * 4; o.sq = hit * .18; o.aL = o.aR = .3 + ab * 1.1; break;
    case 'roof': o.dy = -ab * 1.2; o.sq = hit * .1; o.aL = o.aR = 1.25 + .3 * Math.sin(bp * TAU); break;
    case 'sway': o.dx = s1 * 3; o.rot = s1 * .12; o.aL = .5 + .6 * s1; o.aR = .5 - .6 * s1; o.sq = hit * .08; break;
    case 'spin': {
      const ph = (((bi % 4) + 4) % 4 === 3) ? bf : 0;
      o.spin = ph; o.smear = ph > .1 && ph < .9 ? .5 : 0;
      o.dy = -Math.sin(ph * Math.PI) * 3 - ab; o.aL = o.aR = .6 + ph; o.sq = hit * .1; break;
    }
    case 'wave': o.dy = -ab; o.aL = 1.1 + .5 * Math.sin(bp * TAU * 2); o.aR = -.2; o.sq = hit * .08; break;
  }
  return o;
}
