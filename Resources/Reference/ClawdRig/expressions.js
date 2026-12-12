// Clawd's emotions: each is a face AND a way of moving, locked to the beat. The table below is the asset's EMO, ported
// from ClaudeAnimationBase src/clawd.js (MIT License, Copyright (c) 2026 John Heibel. See UPSTREAM.json); entries marked
// "pet" are additions for faces the Coopanion kit asks for that the asset never had.
import { BEAT, TAU, backOut, beatN, bpOf, clamp, ease, easeOut, frac, lerp, pulse, pulse2, seg, take } from './moves.js';

const _b = t => { const bp = bpOf(t), s1 = Math.sin(bp * Math.PI); return { bp, s1, ab: Math.abs(s1), hit: pulse(t), s2: Math.sin(bp * TAU), f: frac(bp) }; };
const EMO = {
  neutral:    { eyes: 'normal', take: .3, body: t => { const b = _b(t); return { dy: -.25 * b.ab, sq: .03 * b.hit, aL: .15 + .05 * b.s1, aR: .15 - .05 * b.s1 }; } },
  happy:      { eyes: 'happy', mouth: 'smile', blush: .3, take: .6, body: t => { const b = _b(t); return { dy: -1.2 * b.ab, sq: .1 * b.hit, aL: .4 + .4 * b.s1, aR: .4 - .4 * b.s1 }; } },
  excited:    { eyes: 'wide', mouth: 'open', emote: 'spark', take: 1, body: t => { const b = _b(t), h = Math.abs(b.s2); return { dy: -2.4 * h, sq: .16 * pulse2(t) - .06 * h, aL: 1 + .5 * Math.sin(b.bp * TAU * 2), aR: 1 - .5 * Math.sin(b.bp * TAU * 2) }; } },
  laugh:      { eyes: 'squeeze', mouth: 'laugh', blush: .45, take: .8, only: true, body: t => { const c = Math.abs(Math.sin(t * TAU * 5)); return { dy: -.45 * c, sq: .08 * c - .04, rot: -.07 + .03 * Math.sin(t * TAU * 5), aL: -.35 + .12 * c, aR: -.35 + .12 * c }; } },
  love:       { eyes: 'heart', mouth: 'cat', blush: .8, tint: 'rosy', tintK: .5, take: .7, body: t => { const b = _b(t), s = Math.sin(b.bp * Math.PI / 2); return { rot: .08 * s, dx: .5 * s, dy: -.6 * b.ab, sq: .05 * b.hit, aL: -.1 + .15 * b.s1, aR: -.1 - .15 * b.s1 }; } },
  shy:        { eyes: 'normal', mouth: 'wobble', blush: 1, take: .3, body: t => { const b = _b(t), s = Math.sin(b.bp * Math.PI / 2); return { lookX: -.7, lookY: .8, sq: .06, rot: -.05 + .02 * s, dx: .15 * s, aL: -.55 + .15 * Math.sin(t * TAU * 1.5), aR: -.6 - .12 * Math.sin(t * TAU * 1.5) }; } },
  proud:      { eyes: 'closed', mouth: 'smile', tint: 'gold', tintK: .3, emote: 'spark', take: .5, only: true, body: t => { const b = _b(t); return { sq: -.1 - .03 * b.ab, dy: -.3 * b.hit, aL: -.9, aR: -.9, rot: .02 * b.s1 }; } },
  smug:       { eyes: 'narrow', mouth: 'smirk', take: .4, body: t => { const b = _b(t), s = Math.sin(b.bp * Math.PI / 2); return { lookX: .4, rot: -.06 + .03 * s, dy: -.2 * b.ab, aL: -.5, aR: .5 + .15 * s }; } },
  sad:        { eyes: 'sad', mouth: 'frown', tint: 'blue', tintK: .35, gloom: .35, emote: 'cloud', take: .3, body: t => { const b = _b(t), s = Math.sin(b.bp * Math.PI / 4); return { sq: .08 + .02 * s, rot: .03 * s, aL: -.75, aR: -.75, lookY: .5 }; } },
  cry:        { eyes: 'cry', mouth: 'wail', tint: 'blue', tintK: .2, take: .8, body: t => { const b = _b(t), sob = Math.sin(b.f * Math.PI) * Math.exp(-b.f * 2); return { sq: .14 * sob - .02, dy: -.7 * sob, aL: .9 + .15 * Math.sin(t * TAU * 6), aR: .9 - .15 * Math.sin(t * TAU * 6), rot: .03 * b.s1 }; } },
  angry:      { eyes: 'angry', mouth: 'teeth', tint: 'flush', tintK: .45, emote: 'anger', take: .8, body: t => { const b = _b(t); return { sq: .12 * b.hit, aL: -.3 + .1 * b.hit, aR: -.3 + .1 * b.hit }; } },
  scared:     { eyes: 'scared', mouth: 'wobble', tint: 'pale', tintK: .6, emote: 'sweat', take: 1.1, body: t => ({ sq: -.06, aL: 1 + .08 * Math.sin(t * TAU * 17), aR: 1 + .08 * Math.sin(t * TAU * 19), lookX: .6 * Math.sign(Math.sin(t * 2.3)) }) },
  surprised:  { eyes: 'wide', mouth: 'O', emote: '!', fade: true, take: 1.3, body: t => { const b = _b(t); return { sq: -.12, dy: -.3 - .15 * b.ab, aL: 1.1 + .05 * b.s2, aR: 1.1 - .05 * b.s2 }; } },
  confused:   { eyes: ['narrow', 'wide'], mouth: 'wobble', emote: '?', take: .6, body: t => { const b = _b(t); return { rot: .1 * Math.sin(b.bp * Math.PI / 4), aL: .1, aR: 1.5 + .15 * Math.sin(t * TAU * 3), dy: -.15 * b.ab }; } },
  thinking:   { eyes: 'normal', mouth: 'flat', emote: 'dots', take: .4, body: t => { const b = _b(t); return { lookX: .5, lookY: -.8, rot: .05, aR: .9, aL: -.3 + .25 * Math.sin(b.f * Math.PI), dy: -.1 * b.ab }; } },
  idea:       { eyes: 'shine', mouth: 'grin', emote: 'bulb', take: 1.1, only: true, body: t => { const b = _b(t); return { dy: -1 * b.ab, sq: -.05 + .1 * b.hit, aR: 1.55 + .1 * b.s2, aL: .2 + .2 * b.s1 }; } },
  determined: { eyes: 'determined', mouth: 'flat', take: .7, body: t => { const b = _b(t), p1 = Math.sin(b.f * Math.PI), p2 = Math.abs(Math.cos(b.f * Math.PI)); return { rot: .06, sq: -.04 + .06 * b.hit, dy: -.3 * b.ab, aL: .1 + .7 * p1, aR: .1 + .7 * p2 }; } },
  sleepy:     { eyes: 'sleepy', mouth: 'o', emote: 'zzz', take: .2, body: t => { const br = Math.sin(t * TAU * .3); return { sq: .05 + .05 * br, rot: .06 * Math.sin(t * .8), aL: -.6, aR: -.6 }; } },
  nervous:    { eyes: 'normal', mouth: 'wobble', tint: 'pale', tintK: .2, emote: 'sweat', take: .5, body: t => { const b = _b(t); return { lookX: beatN(t) % 2 ? .8 : -.8, dx: .3 * b.s1, sq: .04, aL: -.1 + .2 * Math.sin(t * TAU * 5), aR: -.1 + .2 * Math.sin(t * TAU * 5 + 1) }; } },
  dizzy:      { eyes: 'swirl', mouth: 'wobble', emote: 'stars', take: .7, body: t => { const a = t * TAU * .8; return { rot: .12 * Math.sin(a), dx: .7 * Math.sin(a), dy: -.3 * Math.abs(Math.cos(a)), aL: .3 + .6 * Math.sin(a * 1.3), aR: .3 - .6 * Math.sin(a * 1.3) }; } },
  cool:       { eyes: 'shades', mouth: 'smirk', emote: 'music', take: .4, only: true, body: t => { const b = _b(t); return { rot: .04 * b.hit, dy: -.35 * b.hit, sq: .06 * b.hit, aL: -.4, aR: .7 + .1 * b.s1 }; } },
  starstruck: { eyes: 'spark', mouth: 'open', tint: 'gold', tintK: .3, take: 1, only: true, body: t => { const b = _b(t), h = Math.abs(b.s2); return { dy: -1.6 * h, sq: .1 * pulse2(t), aL: 1.1 + .35 * Math.sin(b.bp * TAU * 2), aR: 1.1 + .35 * Math.sin(b.bp * TAU * 2) }; } },
  playful:    { eyes: ['happy', 'normal'], mouth: 'tongue', take: .6, body: t => { const b = _b(t), side = beatN(t) % 2 ? 1 : -1, k = lerp(-side, side, easeOut(clamp(b.f * 3))); return { dx: .8 * k, dy: -1.4 * b.ab, rot: .1 * k, sq: .1 * b.hit, aL: .65 + .55 * k, aR: .65 - .55 * k }; } },

  // pet: the kit's faces the asset has no entry for, built from its eyes and mouths
  pout:      { eyes: 'normal', mouth: 'pout', blush: .6, take: .4, body: t => { const b = _b(t); return { lookX: -.6, lookY: -.1, sq: .05, rot: -.05, aL: -.45, aR: -.45 + .1 * b.ab }; } },
  flustered: { eyes: 'squeeze', mouth: 'wobble', blush: 1, emote: 'sweat', take: .7, body: t => ({ dx: .15 * Math.sin(t * TAU * 6), sq: .04, aL: .8 + .35 * Math.sin(t * TAU * 5), aR: .8 - .35 * Math.sin(t * TAU * 5) }) },
  sleep:     { eyes: 'closed', take: 0, body: t => { const br = Math.sin(t * 1.7); return { sq: .06 + .03 * br, aL: -.7, aR: -.7 }; } },
  dragged:   { eyes: 'squeeze', mouth: 'wobble', emote: 'sweat', take: .5, body: () => ({}) },
  content:   { eyes: 'normal', take: .2, body: t => { const b = _b(t); return { sq: .02 * b.hit, aL: -.35, aR: -.35 }; } },
  waking:    { eyes: 'sleepy', mouth: 'yawn', take: .3, body: () => ({ aL: .6, aR: .6 }) },
  squeeze:   { eyes: 'squeeze', take: .3, body: () => ({ aL: -.2, aR: -.2 }) },
  bowing:    { eyes: 'closed', take: 0, body: () => ({ aL: -.9, aR: -.9 }) },
  run:       { eyes: 'normal', mouth: 'smile', take: 0, body: () => ({}) },
  listening: { eyes: 'normal', mouth: 'flat', take: .3, body: t => { const b = _b(t); return { lookX: .3, lookY: -.5, rot: -.05, dy: -.1 * b.ab, aL: .1, aR: .1 }; } },
  working:   { eyes: 'narrow', mouth: 'flat', take: .4, body: t => { const r = Math.sin(t * TAU * 2.4); return { lookX: .4, lookY: .5, sq: .03 * Math.abs(r), aL: -.1 + .28 * r, aR: -.1 - .28 * r }; } },
};
// The kit's face names that go by another name in the table.
const SAME = { wink: 'playful', worried: 'nervous' };
export const emotionOf = name => EMO[SAME[name] ?? name] ?? EMO.neutral;

export function feel(name, t) {
  const E = emotionOf(name);
  return { ...E, ...(E.body ? E.body(t) : {}) };
}

// Colour shifts of the asset's TINT table, laid over the wash.
export const TINT = { pale: '#F6E6D2', flush: '#E23E36', blue: '#6D86BE', rosy: '#EF8EA8', green: '#98B25E', gold: '#F0BE46' };

// An emotion with acted changes (the asset's emotions(), run forward in time): the eyes squeeze and open again as the face
// swaps, the body lerps into its new motion with overshoot, and a take fires, sized to the new emotion.
export function createActing(takeScale = .6) {
  let cur = 'neutral', prev = null, t0 = 0;
  return {
    step(name, t) {
      if (name !== cur) { prev = cur; cur = name; t0 = t; }
      const age = t - t0, E = emotionOf(cur), now = feel(cur, t);
      let squint = 0;
      if (prev && age < .14) squint = 1 - age / .14;
      if (prev && age < .5) {
        const before = feel(prev, t), base = { dy: 0, sq: 0, aL: .2, aR: .2, rot: 0, dx: 0, lookX: 0, lookY: 0 }, k = backOut(seg(age, 0, .4));
        for (const f in base) now[f] = lerp(before[f] ?? base[f], now[f] ?? base[f], k);
      }
      const hit = prev ? take(t, t0, (E.take ?? .6) * takeScale) : { sq: 0, dy: 0 };
      now.sq = (now.sq || 0) + hit.sq; now.dy = (now.dy || 0) + hit.dy; now.squint = squint; now.age = age;
      return now;
    },
  };
}
export { BEAT, ease };
