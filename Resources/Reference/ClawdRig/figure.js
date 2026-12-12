import { loadParts } from './clean-sources.js';
import { createEffects } from './effects.js';
import { effectMarks } from './effect-policy.js';
import { createSecondary } from './secondary.js';
import { TINT, createActing, emotionOf } from './expressions.js';
import { clamp, lerp, move, pulse, spinView } from './moves.js';
// Clawd, the terracotta block: painted parts on a rig that follows the Coopanion kit. The kit walks, falls, carries and
// decides; this only draws. Parts sit in canvas px with the origin on the ground between the feet, 3 px to a logo unit.
const NS = 'http://www.w3.org/2000/svg';
const DEG = 180 / Math.PI;
const smooth = x => { x = clamp(x); return x * x * (3 - 2 * x); };
const envelope = (k, a, b) => smooth(k / a) * (1 - smooth((k - b) / (1 - b)));
const n2 = x => Math.round(x * 100) / 100;
// Which of the kit's two feet each of the four legs follows. In profile, diagonal pairs swing together.
const PAIRS = { side: [0, 1, 1, 0] }, ALTERNATE = [0, 1, 0, 1];
const BOIL = [0, 1, 2, 0, 2, 1];   // three drawings, never quite a loop
const ASYMMETRIC = ['angry', 'determined', 'sad', 'squeeze', 'swirl', 'cry'];   // the two eyes differ
const STILL_EYES = ['happy', 'closed', 'squeeze', 'cry', 'spark', 'heart', 'swirl'];   // line drawings: no pupil to move
const BLINKS = ['normal', 'wide'];
const OPEN_MOUTHS = ['wail', 'laugh', 'grin', 'teeth', 'open', 'O', 'yawn'];   // already open: talking just stretches them
const DANCES = ['bounce', 'roof', 'sway', 'spin', 'hop', 'wave'];
const TOOL_WORK = ['read', 'browse', 'search', 'write', 'delete', 'save', 'look', 'click', 'scroll', 'type', 'work'];   // frame.status kinds that aren't just thinking

export async function createClawdBody(base, opts) {
  const model = opts.model || await (await fetch(new URL('model.json', base))).json();
  const parts = await loadParts(model.part_registration, base, opts);
  const U = model.u, L = model.logo_scale, S = 1 / L, VIEWS = model.views, leg = model.leg_rig, arm = model.arm_rig;
  const hatOf = id => (model.hats.includes(id) ? id : null);
  const secondary = createSecondary(model.secondary_rig), acting = createActing(model.take_scale);
  let chosenHat = hatOf(opts.scheme), shownHat = null;

  let mounted = null, uid, root, rig, smearUse, bodyG, bodyUse, lidUse, tintRect, gloomG, gloomUse, faceG, blushG, blushUse, eyes, shadesUse, mouthG, mouthUse, whiskerUse;
  let hatG, hatUse, armsBack, armsFront, armNodes, legNodes, effects, view = null, drawnFlip = false;
  let lastT = null, lastMode = 'idle', dragK = 0, calmK = 1, heading = 0, armNow = [.2, .2], tintK = 0, tintName = null, blushK = 0, gloomK = 0, smearK = 0, dances = 0, danceStyle = 'bounce', lift = 0;

  const node = (tag, attrs = {}) => { const n = document.createElementNS(NS, tag); for (const [k, v] of Object.entries(attrs)) n.setAttribute(k, v); return n; };
  const use = (parent) => { const u = node('use', { display: 'none' }); parent.append(u); return u; };
  // Every drawing lives once in <defs>; a slot just points at the one it shows, so the boil never re-decodes an image.
  const show = (slot, name, frame = 0) => {
    const p = name && parts[name], id = p ? `#${uid}-${name}.${frame % p.frames}` : '';
    if (slot._id === id) return;
    slot._id = id;
    if (id) { slot.setAttribute('href', id); slot.removeAttribute('display'); } else slot.setAttribute('display', 'none');
  };

  function mount(g) {
    g.replaceChildren(); uid = 'clawd-' + Math.random().toString(36).slice(2);
    root = node('g', { 'data-figure': 'clawd' }); g.append(root);
    const defs = node('defs'); root.append(defs);
    for (const [name, { urls, boxes }] of Object.entries(parts)) urls.forEach((href, i) => {
      const [x, y, width, height] = boxes[i];
      defs.append(node('image', { id: `${uid}-${name}.${i}`, href, x, y, width, height }));
    });
    rig = node('g', { 'data-part': 'rig' }); root.append(rig);
    smearUse = use(rig);
    armsBack = node('g'); rig.append(armsBack);
    const legsG = node('g'); rig.append(legsG);
    legNodes = [0, 1, 2, 3].map(() => {
      const g2 = node('g'), slot = use(g2), tint = node('rect', { x: .12 * U, y: -2.3 * U, width: .76 * U, height: 1.95 * U, opacity: 0 });
      g2.append(tint); legsG.append(g2); return { g: g2, slot, tint };
    });
    bodyG = node('g', { 'data-part': 'body' }); rig.append(bodyG);
    bodyUse = use(bodyG); lidUse = use(bodyG);
    tintRect = node('rect', { opacity: 0 }); bodyG.append(tintRect);
    gloomG = node('g'); gloomUse = use(gloomG); bodyG.append(gloomG);
    faceG = node('g', { 'data-part': 'face' }); bodyG.append(faceG);
    blushG = node('g'); blushUse = use(blushG); faceG.append(blushG);
    eyes = [0, 1].map(() => { const e = node('g'); faceG.append(e); return { g: e, slot: use(e) }; });
    shadesUse = use(faceG);
    mouthG = node('g'); mouthUse = use(mouthG); faceG.append(mouthG);
    whiskerUse = use(faceG);
    hatG = node('g', { 'data-part': 'hat' }); hatUse = use(hatG); bodyG.append(hatG);
    armsFront = node('g'); rig.append(armsFront);
    armNodes = [0, 1].map(() => {
      const slot = node('g'), joint = node('g'), mirror = node('g'), sprite = use(mirror), tint = node('rect', { x: .1 * U, y: -.33 * U, width: 2 * U, height: .66 * U, opacity: 0 });
      mirror.append(tint); joint.append(mirror); slot.append(joint); return { slot, joint, mirror, sprite, tint };
    });
    const fx = node('g', { 'data-part': 'effects', 'pointer-events': 'none' }); root.append(fx);
    effects = createEffects(fx, { node, use, show });
    view = null; mounted = g;
  }

  // The arms' depth and side belong to the key view; everything else is set each frame.
  function setView(v) {
    view = v; const V = VIEWS[v];
    armNodes.forEach(a => { a.spec = null; a.slot.remove(); });
    for (const spec of V.arms) {
      const a = armNodes[spec[2] === 'L' ? 0 : 1];
      a.spec = spec; (spec[3] === 1 ? armsFront : armsBack).append(a.slot);
      if (spec[1] === 0) { a.mirror.removeAttribute('transform'); a.tint.setAttribute('x', -.1 * U); a.tint.setAttribute('width', 2.1 * U); }
      else { a.mirror.setAttribute('transform', `scale(${spec[1]} 1)`); a.tint.setAttribute('x', .1 * U); a.tint.setAttribute('width', 2 * U); }
    }
    const inset = model.tint_inset * U;
    Object.entries({ x: V.L * U + inset, y: -8 * U + inset, width: (V.R - V.L) * U - 2 * inset, height: 6 * U - 2 * inset }).forEach(([k, val]) => tintRect.setAttribute(k, val));
    const F = V.face;
    if (F) faceG.setAttribute('transform', `translate(${F.cx * U} 0) scale(${F.fw} 1)`);
    mouthG.setAttribute('transform', `translate(${F ? F.mx * U : 0} 0)`);
    gloomG.setAttribute('transform', `translate(${(V.L + V.R) / 2 * U} 0) scale(${(V.R - V.L) / 10} 1)`);
  }

  const figure = {
    colors: { z: model.palette.clay },
    gestures: ['nod', 'shake', 'wave', 'bow', 'spin', 'flap', 'chomp'],
    get extent() { const e = model.extent, up = dragK * model.drag_shift, hatTop = shownHat ? 256 + (model.hat_top[shownHat] - 2) * U / L : 256; return [e[0], Math.min(e[1], hatTop) - up, e[2], e[3] - up]; },
    get hits() { const low = model.seat_hit * lift, up = dragK * model.drag_shift; return model.hits.map(([x, y, r]) => [x, y + low - up, r]); },
    get anchors() {
      const a = model.anchors, up = dragK * model.drag_shift, top = Math.min(-10.6, shownHat ? model.hat_top[shownHat] - .4 : 0);   // clears the marks that sit over the head
      return { gaze: [a.gaze[0], a.gaze[1] - up], tear: [a.tear[0], a.tear[1] - up], tears: a.tears.map(([x, y]) => [x, y - up]), z: [a.z[0], a.z[1] - up], hearts: [a.hearts[0], a.hearts[1], a.hearts[2] - up],
        bubble: [128, 256 + top * U / L - up] };
    },
    setScheme(id) { chosenHat = hatOf(id); },
    draw(g, fc, o) {
      if (mounted !== g) mount(g);
      const t = o.t, dt = lastT === null ? 1 / 60 : clamp(t - lastT, 0, .05); lastT = t;
      const mode = o.mode, gest = o.gesture, boil = BOIL[Math.floor(t * model.boil_fps) % BOIL.length], E = emotionOf(o.face), pose = acting.step(o.face, t);
      const walking = mode === 'walk', running = mode === 'run';
      if (mode !== lastMode) { if (mode === 'land') secondary.impulse(1); if (mode === 'dance') danceStyle = DANCES[dances++ % DANCES.length]; lastMode = mode; }

      // ---- the block's own acting: an emotion moves the whole body only while the kit isn't moving it
      dragK += ((mode === 'drag' ? 1 : 0) - dragK) * (1 - Math.exp(-dt * 12));
      calmK += ((['idle', 'look', 'sit', 'sleep', 'wake', 'dizzy'].includes(mode) ? 1 : 0) - calmK) * (1 - Math.exp(-dt * 10));
      const seated = 1 - .7 * clamp(o.sit);
      let dx = (pose.dx || 0) * calmK * seated, dy = (pose.dy || 0) * calmK * seated, sq = (pose.sq || 0) * calmK, rot = (pose.rot || 0) * calmK, smearT = 0;
      const gaze = clamp((o.look?.[0] || 0) / 5, -1, 1);
      let lookX = gaze + (pose.lookX || 0), lookY = clamp((o.look?.[1] || 0) / 4, -1, 1) + (pose.lookY || 0);
      let aim = [lerp(.2, pose.aL ?? .2, calmK), lerp(.2, pose.aR ?? .2, calmK)], armRate = 14, headingTo = 0, spin = null, lid = 0, chill = 0, tipOver = 0;

      if (walking) { const s = (o.legs[0][2] - o.legs[0][0]) / 10; aim = [.2 + .35 * s, .2 - .35 * s]; headingTo = .125; }
      else if (running) { const s = (o.legs[0][2] - o.legs[0][0]) / 17; aim = [.8 * s, -.8 * s]; headingTo = .25; smearT = .55; }
      else if (mode === 'dance') {
        const d = move(danceStyle, t); dx = d.dx; dy = d.dy; sq = d.sq; rot = d.rot; aim = [d.aL, d.aR]; armRate = 22;
        if (d.spin) { spin = d.spin; smearT = d.smear; }
      } else if (mode === 'air') { const f = Math.sin(t * 14) * .2; aim = [1.05 + f, 1.05 - f]; }
      else if (mode === 'crouch') aim = [-.35, -.35];
      else if (mode === 'land') aim = [-.2, -.2];
      else if (mode === 'drag') aim = [1.2 + .25 * Math.sin(t * 10), 1.2 + .25 * Math.sin(t * 10 + 2)];
      else if ((mode === 'idle' || mode === 'look') && Math.abs(gaze) > .85) headingTo = .125 * Math.sign(gaze);   // turns ¾ toward what it's watching
      if (Math.abs(o.facing) < .92) headingTo = .25;   // a drawn turn goes through the side view, not a card flip

      if (gest) {
        const k = gest.k;
        if (gest.kind === 'wave') { const w = envelope(k, .12, .85); aim = [lerp(aim[0], -.2, w), lerp(aim[1], 1.1 + .5 * Math.sin(k * Math.PI * 6), w)]; dy -= .4 * w * Math.abs(Math.sin(k * Math.PI * 3)); armRate = 22; }
        else if (gest.kind === 'flap') { const w = envelope(k, .05, .75), f = Math.sin(k * Math.PI * 14); aim = [lerp(aim[0], 1 + .7 * f, w), lerp(aim[1], 1 + .7 * f, w)]; armRate = 40; }
        else if (gest.kind === 'bow') { const w = envelope(k, .25, .7); rot += .32 * w; tipOver = 3.5 * U * w; aim = [lerp(aim[0], -.9, w), lerp(aim[1], -.9, w)]; if (w > .02) headingTo = .125; }
        else if (gest.kind === 'nod') { const w = Math.abs(Math.sin(k * Math.PI * 2)); sq += .09 * w; lookY += .8 * w; }
        else if (gest.kind === 'shake') { const w = Math.sin(k * Math.PI * 6) * (1 - k * .6); lookX += w; rot += .05 * w; dx += .25 * w; }
        else if (gest.kind === 'shiver') { const w = envelope(k, .08, .85); chill = .5 * w; sq += .04 * w; aim = [lerp(aim[0], -.55, w), lerp(aim[1], -.55, w)]; }
        else if (gest.kind === 'spin') { spin = k; smearT = .55 * Math.sin(k * Math.PI); aim = [lerp(aim[0], .9, Math.sin(k * Math.PI)), lerp(aim[1], .9, Math.sin(k * Math.PI))]; }
        else if (gest.kind === 'chomp') { lid = Math.abs(Math.sin(k * Math.PI * 3)) * envelope(k, .06, .9); sq += .05 * lid; aim = [lerp(aim[0], .7, lid), lerp(aim[1], .7, lid)]; armRate = 22; }
      }

      // ---- which drawing: stepped key views, like a model sheet
      if (spin !== null) heading = spin; else { if (heading > .5) heading -= 1; heading += (headingTo - heading) * (1 - Math.exp(-dt * 12)); }
      const key = spinView(heading);
      if (key.view !== view) setView(key.view);
      const V = VIEWS[view], F = V.face, flipped = key.flip, dir = flipped ? -1 : 1;
      drawnFlip = flipped;
      smearK += (smearT - smearK) * (1 - Math.exp(-dt * 16));
      if (smearK > .03) { show(smearUse, spin !== null ? 'smear-both' : 'smear-side', boil); smearUse.setAttribute('opacity', n2(clamp(smearK * 1.6))); } else show(smearUse, null);
      const stretch = 1 + smearK * .35 * (spin !== null ? 1 : .3);

      // ---- whole figure. The kit holds a dragged body by logo (128, 36), far above a block's top edge, so the rig is lifted to meet the hand.
      const card = 1 / Math.max(.08, Math.abs(o.facing)), low = (o.low || 0) * L; lift = clamp(o.sit || 0);
      const dragUp = dragK * model.drag_shift * L, px = dx * U, py = dy * U - dragUp;
      root.setAttribute('transform', `translate(128 ${256 + model.ground_nudge}) scale(${(S * card).toFixed(4)} ${S.toFixed(4)})`);
      rig.setAttribute('transform', `translate(${n2(px)} ${n2(py)}) rotate(${n2(rot * DEG)} ${n2(tipOver)} 0) scale(${(dir * (1 + sq * .6) * stretch).toFixed(4)} ${(1 - sq).toFixed(4)})`);
      const lower = `translate(0 ${n2(low)})`;
      bodyG.setAttribute('transform', lower);

      // ---- arms
      secondary.step(o, dt);
      const lag = secondary.values();
      armNow = armNow.map((a, i) => a + (aim[i] + (i ? -lag.arm : lag.arm) - a) * (1 - Math.exp(-dt * armRate)));
      for (const [i, a] of armNodes.entries()) {
        if (!a.spec) continue;
        const [pivot, side] = a.spec, angle = a.spec[2] === 'L' ? armNow[0] : armNow[1];
        show(a.sprite, side === 0 ? 'arm-side' : a.spec[3] === 2 ? 'arm-shade' : 'arm', boil + i);
        if (side === 0) { a.slot.setAttribute('transform', `translate(${pivot * U} ${n2((-4.5 + .3) * U + low)})`); a.joint.setAttribute('transform', `rotate(${n2((arm.side_rest - angle) * DEG)})`); }
        else {
          // a raised (or dropped) arm slides its root out to the body's edge, so it stands beside the body instead of behind it
          a.slot.setAttribute('transform', `translate(${n2((pivot + side * arm.root_slide * clamp((Math.abs(angle) - .7) / .9)) * U)} ${n2(-4.5 * U + low)})`);
          a.joint.setAttribute('transform', `rotate(${n2((side < 0 ? angle : -angle) * DEG)})`);
        }
      }

      // ---- legs: the kit's feet, stepped under the body. A raised leg slides up behind the block, which is what shortens it.
      const pair = PAIRS[view] ?? ALTERNATE, gait = leg.stride[view] * L, free = 1 - clamp(o.sit || 0);
      legNodes.forEach((n, i) => {
        const [x, far] = V.legs[i], foot = o.legs[pair[i]];
        const tx = (foot[2] - foot[0]) * gait * free, ty = clamp(foot[3] - leg.rest_y, -leg.max_lift, leg.max_hang) * L * free;
        show(n.slot, far ? 'leg-far' : 'leg-near', boil + i);
        n.g.setAttribute('transform', `translate(${n2(x * U + tx)} ${n2(ty)})`);
      });

      // ---- colour
      const moodTint = chill > .05 ? 'pale' : E.tint || null, moodK = chill > .05 ? chill : (E.tintK ?? 1);
      const tintGoal = moodTint === tintName ? (moodTint ? moodK : 0) : 0;
      tintK += (tintGoal - tintK) * (1 - Math.exp(-dt * 9));
      if (moodTint !== tintName && tintK < .03) {
        tintName = moodTint;
        if (tintName) [tintRect, ...legNodes.map(l => l.tint), ...armNodes.map(a => a.tint)].forEach(r => r.setAttribute('fill', TINT[tintName]));
      }
      const wash = n2(tintK * .55);
      [tintRect, ...legNodes.map(l => l.tint), ...armNodes.map(a => a.tint)].forEach(r => { if (r._o !== wash) { r._o = wash; r.setAttribute('opacity', wash); } });
      blushK += (Math.max(fc.blush || 0, E.blush || 0) - blushK) * (1 - Math.exp(-dt * 8));
      gloomK += ((E.gloom || 0) - gloomK) * (1 - Math.exp(-dt * 8));

      // ---- body, or the lunchbox: its top 2.9u hinges open on a set of drawings
      const lidFrame = lid > .1 ? clamp(Math.floor(lid * 4), 0, 3) : -1, lunchbox = lidFrame >= 0;
      show(bodyUse, lunchbox ? null : 'body-' + view, boil);
      show(lidUse, lunchbox ? 'lid-' + lidFrame : null);
      if (gloomK > .02 && !lunchbox) { show(gloomUse, 'gloom', boil); gloomUse.setAttribute('opacity', n2(clamp(gloomK / .35))); } else show(gloomUse, null);
      tintRect.setAttribute('display', lunchbox ? 'none' : 'inline');

      // ---- face
      if (F && !lunchbox) {
        faceG.removeAttribute('display');
        if (blushK > .03) { show(blushUse, F.sides.length > 1 ? 'blush' : 'blush-side', boil); blushG.setAttribute('opacity', n2(clamp(blushK))); } else show(blushUse, null);
        let kinds = Array.isArray(E.eyes) ? E.eyes : [E.eyes || 'normal', E.eyes || 'normal'];
        if (o.face === 'content' || o.drowse > .75) { const d = o.drowse; kinds = d > .7 ? ['closed', 'closed'] : d > .35 ? ['sleepy', 'sleepy'] : kinds; }
        const squint = Math.max(pose.squint || 0, o.eyeClose || 0), shades = kinds[0] === 'shades' && squint < .8;
        show(shadesUse, shades ? (F.sides.length > 1 ? 'eye-shades' : 'eye-shades-side') : null, boil);
        for (const [i, e] of eyes.entries()) {
          const side = i ? 1 : -1, kind = kinds[i];
          if (shades || !F.sides.includes(side)) { show(e.slot, null); continue; }
          const part = squint > .8 ? 'eye-line' : (o.blink > .5 && BLINKS.includes(kind)) ? 'eye-blink' : ASYMMETRIC.includes(kind) ? `eye-${kind}-${i ? 'r' : 'l'}` : 'eye-' + kind;
          show(e.slot, part, kind === 'cry' ? Math.floor(t * 10.8) : boil);
          const moves = !STILL_EYES.includes(kind), lx = moves ? clamp(lookX, -1, 1) * U * .5 : 0, ly = moves ? clamp(lookY, -1, 1) * U * .4 : 0;
          let tr = `translate(${n2(side * 2.5 * U + lx)} ${n2(-6 * U + ly)})`;
          if (squint > 0 && squint <= .8) tr += ` scale(${n2(1 + squint * .15)} ${n2(1 - squint)})`;
          if (kind === 'swirl') tr += ` rotate(${n2(t * 343.8 * side)})`;
          else if (kind === 'spark') tr += ` scale(${n2(1 + .12 * Math.sin(t * 14))})`;
          else if (kind === 'heart') tr += ` scale(${n2(1 + .1 * pulse(t))})`;
          e.g.setAttribute('transform', tr);
        }
        // talking flaps a mouth open; the asset's Clawd has none at rest
        const talk = o.talk || 0, open = OPEN_MOUTHS.includes(E.mouth);
        const mouth = talk > .12 && !open ? (talk > .5 ? 'open' : 'o') : E.mouth;
        show(mouthUse, mouth ? 'mouth-' + mouth : null, boil);
        mouthUse.setAttribute('transform', open && talk > .05 ? `translate(0 ${n2(4.3 * U * .25 * talk)}) scale(1 ${n2(1 + .25 * talk)})` : '');   // stretched about the mouth, not the ground
      } else faceG.setAttribute('display', 'none');

      // ---- hats: the one picked in the dress-up row, or a hard hat and headphones for the job at hand
      const job = o.face === 'working' || TOOL_WORK.includes(o.status) ? 'hard' : o.face === 'listening' ? 'headphones' : null, h = job ?? chosenHat;
      if (h !== shownHat) { shownHat = h; secondary.impulse(1); }
      show(hatUse, h ? 'hat-' + h : null, boil);
      show(whiskerUse, h === 'cat' && F?.sides.length > 1 ? 'hat-cat-whiskers' : null, boil);
      const hinge = lunchbox ? ` rotate(${n2(-lidFrameAngle(lidFrame) * DEG)} ${-5 * U} ${-5.1 * U})` : '';
      hatG.setAttribute('transform', `${hinge} translate(${V.hat * U} 0) scale(${V.hw} 1) rotate(${n2(lag.hat)} 0 ${-8 * U})`);

      // ---- reaction marks
      effects.step(effectMarks(fc, o.face, E), E.fade ? E.emote : null, {
        t, boil, u: U, sq, x: px, y: py + low, topX: dir * V.hat * U, right: dir * (V.R + .4) * U, hatTop: h ? model.hat_top[h] * U : 0, flip: Math.sign(o.facing) || 1,
      });
    },
    dispose() { mounted = null; },
  };
  const lidFrameAngle = f => model.lids[f] * 1.25;   // lunchbox(): the lid's angle is its value × 1.25 rad

  const native = opts.kit.createBody(opts.host, { figure, words: model.words });
  // A short click kicks the hat and arms, on top of whatever the kit's poke does.
  let press = null;
  return {
    ...native,
    pointer(kind, p) {
      const before = native.layout();
      native.pointer(kind, p);
      if (kind === 'down') press = native.layout().pressing ? { x: p.x, y: p.y, at: performance.now() } : null;
      else if (kind === 'up') {
        if (press && before.mode !== 'drag' && Math.hypot(p.x - press.x, p.y - press.y) < 10 && performance.now() - press.at < 500) secondary.impulse(p.x < before.x ? -1 : 1);
        press = null;
      } else if (kind === 'cancel' || kind === 'leave') press = null;
    },
    visualState: () => ({ view, flipped: drawnFlip, heading, arms: [...armNow], dragK, hat: shownHat, secondary: secondary.values() }),
  };
}
