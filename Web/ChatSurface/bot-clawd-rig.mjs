// Adapted from Clawd 1.0.1 figure.js (AGPL-3.0-or-later). Source, credits and licenses
// are in Resources/Reference/ClawdRig. The painted rig and supporting performance tables are retained.
import model from '../../Resources/Reference/ClawdRig/model.json' with {type:'json'};
import { createEffects } from '../../Resources/Reference/ClawdRig/effects.js';
import { effectMarks } from '../../Resources/Reference/ClawdRig/effect-policy.js';
import { createSecondary } from '../../Resources/Reference/ClawdRig/secondary.js';
import { createActing, emotionOf, feel } from '../../Resources/Reference/ClawdRig/expressions.js';
import { clamp, lerp, move, pulse, spinView } from '../../Resources/Reference/ClawdRig/moves.js';
import { FACES } from '../../Resources/Companion/Coopanion/Source/packages/cortico-world-desktop-pet/web/kit/body.js';
import { createBotKitEffects } from './bot-clawd-kit-effects.mjs';
// Parts sit in canvas pixels with their origin on the ground between the feet, three pixels to a logo unit.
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
const ASSET_BASE = 'plaude-chat://reference/bot-clawd/';
const documents = new WeakMap();
const textureLoader = doc => doc.defaultView?.claudexBotTexture ?? doc.defaultView?.claudexWebsiteBotTexture;

function eyesFor(emotion, pose) {
  const source = emotion.eyes || 'normal';
  const drowse = pose.drowse || 0;
  if (pose.face === 'content' || drowse > .75) {
    if (drowse > .7) return ['closed', 'closed'];
    if (drowse > .35) return ['sleepy', 'sleepy'];
  }
  return Array.isArray(source) ? source : [source, source];
}

function eyeArt(kind, index) {
  return ASYMMETRIC.includes(kind) ? `eye-${kind}-${index ? 'r' : 'l'}` : 'eye-' + kind;
}

export function clawdNode(doc, name, attrs = {}) {
  const node = doc.createElementNS(NS, name);
  for (const [key, value] of Object.entries(attrs)) node.setAttribute(key, value);
  return node;
}

function documentArt(doc) {
  if (documents.has(doc)) return documents.get(doc);
  const svg = clawdNode(doc, 'svg', {
    'aria-hidden': 'true', focusable: 'false', width: 0, height: 0,
    style: 'position:absolute;width:0;height:0;pointer-events:none;overflow:hidden',
  });
  const defs = clawdNode(doc, 'defs');
  svg.append(defs);
  doc.body.append(svg);
  const art = { defs, parts: new Map(), loadTexture: textureLoader(doc) };
  documents.set(doc, art);
  return art;
}

function paintedPart(doc, name, frame) {
  // The pack's case-sensitive mouth slots collide on macOS. The wide O
  // uses the regular oval's original pixels at a larger scale.
  if (name === 'mouth-O') name = 'mouth-o';
  const part = model.part_registration[name];
  if (!part) return null;
  const index = frame % part.frames;
  const id = `bot-clawd-${name}.${index}`;
  const art = documentArt(doc);
  const existing = art.parts.get(id);
  if (existing) return existing;
  const [x, y, width, height] = part.boxes[index];
  const filename = part.frames > 1 ? `${name}.${index}.png` : `${name}.png`;
  const path = 'tex/' + filename.toLowerCase();
  if (art.loadTexture) {
    const record = { id, bounds:{ x, y, width, height }, ready:false };
    art.parts.set(id, record);
    record.loaded = art.loadTexture(path).then(
      bitmap => { record.bitmap = bitmap; record.ready = true; return true; },
      () => { record.failed = true; return false; },
    );
    return record;
  }
  const base = globalThis.__claudexBotClawdAssetBase || ASSET_BASE;
  const href = globalThis.__claudexBotClawdAssetURL?.(path) || base + path;
  const definition = clawdNode(doc, 'image', { id, href, x, y, width, height });
  const Image = doc.defaultView?.Image;
  const record = { id, ready: typeof Image?.prototype?.decode !== 'function' };
  art.parts.set(id, record);
  art.defs.append(definition);
  if (record.ready) return record;
  // An SVG <use> receives its pixels asynchronously on a cold WebKit cache.
  // Decode the image before redirecting a visible slot to the new definition.
  const bitmap = new Image();
  bitmap.src = href;
  record.loaded = bitmap.decode().then(
    () => { record.ready = true; return true; },
    () => { record.failed = true; return false; },
  );
  return record;
}

export function createClawdRig(doc, onAccessoryPainted) {
  const U = model.u, L = model.logo_scale, S = 1 / L, VIEWS = model.views, leg = model.leg_rig, arm = model.arm_rig;
  const hatOf = id => (model.hats.includes(id) ? id : null);
  const secondary = createSecondary(model.secondary_rig), acting = createActing(model.take_scale);
  let chosenHat = null, shownHat;

  let mounted = null, root, rig, smearUse, bodyG, bodyUse, lidUse, gloomG, gloomUse, faceG, blushG, blushUse, eyes, shadesUse, mouthG, mouthUse, whiskerUse;
  let hatG, hatUse, armsBack, armsFront, armNodes, legNodes, marksLayer, effects, kitEffects, view = null;
  let lastT = null, lastMode = 'idle', calmK = 1, heading = 0, turnTo = 0, mirrored = false;
  let armNow = [.2, .2], blushK = 0, gloomK = 0, smearK = 0, currentPose, lidFrame = -1;
  const canvasTextures = typeof textureLoader(doc) === 'function';
  let redraw, redrawQueued = false, disposed = false, painted = false, framePending = false, layerChanges;
  const waiting = new Set(), subscribed = new Set();
  function ready(part) {
    if (!part || part.ready) return true;
    if (part.failed) return false;
    waiting.add(part);
    if (!subscribed.has(part)) {
      subscribed.add(part);
      part.loaded.then(loaded => {
        subscribed.delete(part);
        if (!loaded || !waiting.has(part) || disposed || redrawQueued) return;
        redrawQueued = true;
        queueMicrotask(() => {
          redrawQueued = false;
          if (!disposed) redraw?.();
        });
      });
    }
    return false;
  }
  function readySet(name) {
    if (!name) return true;
    const { frames } = model.part_registration[name];
    let decoded = true;
    for (let index = 0; index < frames; index++) {
      if (!ready(paintedPart(doc, name, index))) decoded = false;
    }
    return decoded;
  }

  const node = (tag, attrs) => clawdNode(doc, tag, attrs);
  const use = (parent) => {
    const slot = canvasTextures ? node('foreignObject', {'data-clawd-slot': '', visibility:'hidden'}) : node('use', { display: 'none' });
    parent.append(slot);
    return slot;
  };
  // Paint the original pixels synchronously in a stable layer. A
  // decoded PNG still has an asynchronous paint boundary as an SVG image.
  function switchLayer(slot, part, id) {
    if (part) {
      if (!slot.canvas) {
        slot.canvas = doc.createElement('canvas');
        slot.canvas.style.cssText = 'display:block;width:100%;height:100%;pointer-events:none';
        const size = Math.max(part.bounds.width, part.bounds.height) > 180 ? 384 : 128;
        slot.canvas.width = slot.canvas.height = size;
        slot.context = slot.canvas.getContext('2d');
        slot.context.globalCompositeOperation = 'copy';
        slot.append(slot.canvas);
      }
      slot.context.drawImage(part.bitmap, 0, 0, slot.canvas.width, slot.canvas.height);
      for (const [name, value] of Object.entries(part.bounds)) slot.setAttribute(name, value);
      slot.setAttribute('data-clawd-drawing', id);
      slot.removeAttribute('visibility');
    } else {
      slot.setAttribute('visibility', 'hidden');
      slot.removeAttribute('data-clawd-drawing');
    }
    slot._id = id;
  }
  // Missing frames retain the last decoded pixels on the same SVG slot.
  const show = (slot, name, frame = 0) => {
    const part = name ? paintedPart(doc, name, frame) : null;
    if (!ready(part)) {
      framePending = true;
      return;
    }
    const id = part?.id || '';
    if (slot._id === id) return;
    if (canvasTextures) {
      if (layerChanges) layerChanges.push([slot, part, id]);
      else switchLayer(slot, part, id);
      return;
    }
    slot._id = id;
    if (id) { slot.setAttribute('href', '#' + id); slot.removeAttribute('display'); } else slot.setAttribute('display', 'none');
  };

  function mount(g) {
    g.replaceChildren();
    root = node('g', { 'data-figure': 'clawd' }); g.append(root);
    if (canvasTextures) root.setAttribute('visibility', 'hidden');
    rig = node('g', { 'data-part': 'rig' }); root.append(rig);
    smearUse = use(rig);
    armsBack = node('g'); rig.append(armsBack);
    const legsG = node('g'); rig.append(legsG);
    legNodes = [0, 1, 2, 3].map(() => {
      const g2 = node('g'), slot = use(g2);
      legsG.append(g2); return { g: g2, slot };
    });
    bodyG = node('g', { 'data-part': 'body' }); rig.append(bodyG);
    bodyUse = use(bodyG); lidUse = use(bodyG);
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
      const slot = node('g'), joint = node('g'), mirror = node('g'), sprite = use(mirror);
      joint.append(mirror); slot.append(joint); return { slot, joint, mirror, sprite };
    });
    marksLayer = node('g', { 'data-part': 'effects', 'pointer-events': 'none' });
    root.append(marksLayer);
    effects = createEffects(marksLayer, { node, use, show });
    kitEffects = createBotKitEffects(g, node, model);
    view = null; mounted = g;
  }

  // The arms' depth and side belong to the key view; everything else is set each frame.
  function setView(v) {
    view = v; const V = VIEWS[v];
    armNodes.forEach(a => { a.spec = null; a.slot.remove(); });
    for (const spec of V.arms) {
      const a = armNodes[spec[2] === 'L' ? 0 : 1];
      a.spec = spec; (spec[3] === 1 ? armsFront : armsBack).append(a.slot);
      if (spec[1] === 0) a.mirror.removeAttribute('transform');
      else a.mirror.setAttribute('transform', `scale(${spec[1]} 1)`);
    }
    const F = V.face;
    if (F) faceG.setAttribute('transform', `translate(${F.cx * U} 0) scale(${F.fw} 1)`);
    mouthG.setAttribute('transform', `translate(${F ? F.mx * U : 0} 0)`);
    gloomG.setAttribute('transform', `translate(${(V.L + V.R) / 2 * U} 0) scale(${(V.R - V.L) / 10} 1)`);
  }

  return {
    get ready() { return painted; },
    get paintedAccessory() { return painted ? shownHat || 'none' : null; },
    get effectsActive() { return kitEffects?.active || false; },
    setAccessory(id) { chosenHat = hatOf(id); },
    impulse(direction) { secondary.impulse(direction); },
    destroy() { disposed = true; waiting.clear(); redraw = null; },
    draw(g, fc, o) {
      redraw = () => this.draw(g, fc, o);
      waiting.clear();
      framePending = false;
      layerChanges = canvasTextures ? [] : null;
      if (mounted !== g) mount(g);
      const t = o.t, dt = lastT === null ? 1 / 60 : clamp(t - lastT, 0, .05); lastT = t;
      const mode = o.mode, gest = o.gesture, boil = o.still ? 0 : BOIL[Math.floor(t * model.boil_fps) % BOIL.length];
      const E = emotionOf(o.face), pose = o.still ? feel(o.face, .21) : acting.step(o.face, t);
      let nextHat = shownHat;
      if (chosenHat !== shownHat) {
        const hatReady = readySet(chosenHat && 'hat-' + chosenHat);
        const whiskersReady = readySet(chosenHat === 'cat' && 'hat-cat-whiskers');
        if (hatReady && whiskersReady) nextHat = chosenHat;
      }
      if (!painted) {
        // The caller holds its clock at a fixed front pose until the baseline
        // can be painted together. Decodes never chase a moving eye or turn.
        const kinds = eyesFor(E, o);
        const firstParts = new Set(['body-front', 'leg-near', 'arm', 'eye-normal', ...kinds.map(eyeArt)]);
        if (E.mouth) firstParts.add('mouth-' + (E.mouth === 'O' ? 'o' : E.mouth));
        const frontReady = [...firstParts].map(readySet).every(Boolean);
        if (!frontReady || nextHat !== chosenHat) return;
      }
      const strength = o.strength ?? 1;
      const walking = mode === 'walk', running = mode === 'run';
      if (mode !== lastMode) { if (mode === 'land') secondary.impulse(1); lastMode = mode; }

      // ---- the block's own acting: an emotion moves the whole body only while the kit isn't moving it
      calmK += ((['idle', 'look', 'sit', 'sleep', 'wake', 'dizzy'].includes(mode) ? 1 : 0) - calmK) * (1 - Math.exp(-dt * 10));
      const seated = 1 - .7 * clamp(o.sit);
      let dx = o.still ? 0 : (pose.dx || 0) * calmK * seated * strength, dy = o.still ? 0 : (pose.dy || 0) * calmK * seated * strength;
      let sq = (pose.sq || 0) * calmK * strength, rot = (pose.rot || 0) * calmK * strength, smearT = 0;
      const gaze = clamp((o.look?.[0] || 0) / 5, -1, 1);
      let lookX = gaze + (pose.lookX || 0), lookY = clamp((o.look?.[1] || 0) / 4, -1, 1) + (pose.lookY || 0);
      let aim = [lerp(.2, pose.aL ?? .2, calmK), lerp(.2, pose.aR ?? .2, calmK)], armRate = 14, headingTo = 0, spin = null, lid = 0, tipOver = 0;

      if (walking) { const s = (o.legs[0][2] - o.legs[0][0]) / 10; aim = [.2 + .35 * s, .2 - .35 * s]; headingTo = .125 * o.direction; }
      else if (running) { const s = (o.legs[0][2] - o.legs[0][0]) / 17; aim = [.8 * s, -.8 * s]; headingTo = .25 * o.direction; smearT = .55; }
      else if (mode === 'dance') {
        const d = move(o.danceStyle || 'bounce', o.motionTime ?? t);
        dx = d.dx * strength; dy = d.dy * strength; sq = d.sq * strength; rot = d.rot * strength;
        aim = [lerp(.2, d.aL, strength), lerp(.2, d.aR, strength)]; armRate = 16;
        if (d.spin) { spin = d.spin; smearT = d.smear; }
      } else if (mode === 'air') { const f = Math.sin(t * 14) * .2; aim = [1.05 + f, 1.05 - f]; }
      else if (mode === 'crouch') aim = [-.35, -.35];
      else if (mode === 'land') aim = [-.2, -.2];
      else if (mode === 'drag') aim = [1.2 + .25 * Math.sin(t * 10), 1.2 + .25 * Math.sin(t * 10 + 2)];
      else if (mode === 'idle' || mode === 'look') {
        // Preserve the quarter-view as the visitor tracks a pointer at its edge.
        if (Math.abs(gaze) > .88) turnTo = .125 * Math.sign(gaze);
        else if (Math.abs(gaze) < .67) turnTo = 0;
        headingTo = turnTo;
      }
      if (Math.abs(o.facing) < .92) headingTo = .25;   // a drawn turn goes through the side view, not a card flip

      if (gest) {
        const k = gest.k;
        if (gest.kind === 'wave') { const w = envelope(k, .12, .85); aim = [lerp(aim[0], -.2, w), lerp(aim[1], 1.1 + .5 * Math.sin(k * Math.PI * 6), w)]; dy -= .4 * w * Math.abs(Math.sin(k * Math.PI * 3)); armRate = 22; }
        else if (gest.kind === 'flap') { const w = envelope(k, .08, .72) * strength, f = Math.sin(k * Math.PI * 8); aim = [lerp(aim[0], 1 + .6 * f, w), lerp(aim[1], 1 + .6 * f, w)]; armRate = 22; }
        else if (gest.kind === 'bow') { const w = envelope(k, .25, .7); rot += .32 * w; tipOver = 3.5 * U * w; aim = [lerp(aim[0], -.9, w), lerp(aim[1], -.9, w)]; if (w > .02) headingTo = .125; }
        else if (gest.kind === 'nod') { const w = Math.abs(Math.sin(k * Math.PI * 2)); sq += .09 * w; lookY += .8 * w; }
        else if (gest.kind === 'shake') { const w = Math.sin(k * Math.PI * 4) * envelope(k, .12, .8) * strength; lookX += w; rot += .05 * w; dx += .25 * w; }
        else if (gest.kind === 'shiver') { const w = envelope(k, .08, .85); sq += .04 * w; aim = [lerp(aim[0], -.55, w), lerp(aim[1], -.55, w)]; }
        else if (gest.kind === 'spin') { spin = k; smearT = .55 * Math.sin(k * Math.PI); aim = [lerp(aim[0], .9, Math.sin(k * Math.PI)), lerp(aim[1], .9, Math.sin(k * Math.PI))]; }
        else if (gest.kind === 'chomp') { lid = Math.abs(Math.sin(k * Math.PI * 3)) * envelope(k, .06, .9); sq += .05 * lid; aim = [lerp(aim[0], .7, lid), lerp(aim[1], .7, lid)]; armRate = 22; }
      }

      // Preserve the pack's drawn turns while keeping their angular speed
      // bounded when hover, a state change or a returning window redirects one.
      const target = spin ?? headingTo;
      const delta = target - heading - Math.round(target - heading);
      heading = o.still ? 0 : heading + clamp(delta * (1 - Math.exp(-dt * 20)), -dt * .92, dt * .92);
      const key = spinView(heading);
      if (key.view !== view || key.flip !== mirrored) {
        const next = VIEWS[key.view];
        const needed = new Set(['body-' + key.view, ...next.legs.map(([,far]) => far ? 'leg-far' : 'leg-near'),
          ...next.arms.map(([,side,,depth]) => side === 0 ? 'arm-side' : depth === 2 ? 'arm-shade' : 'arm')]);
        if (!view && next.face) needed.add('eye-normal');
        if ([...needed].map(readySet).every(Boolean)) {
          if (key.view !== view) setView(key.view);
          mirrored = key.flip;
          root.setAttribute('data-clawd-view', key.view);
        }
      }
      if (!view) return;
      const V = VIEWS[view], F = V.face, dir = mirrored ? -1 : 1;
      smearK = o.still ? 0 : smearK + (smearT - smearK) * (1 - Math.exp(-dt * 16));
      if (smearK > .03) { show(smearUse, spin !== null ? 'smear-both' : 'smear-side', boil); smearUse.setAttribute('opacity', n2(clamp(smearK * 1.6))); } else show(smearUse, null);
      const stretch = 1 + smearK * .35 * (spin !== null ? 1 : .3);

      // ---- whole figure. The kit holds a dragged body by logo (128, 36), far above a block's top edge, so the rig is lifted to meet the hand.
      // Inline Bot figures stay anchored under direct pointer interaction.
      sq += o.compression || 0; rot += o.tilt || 0;
      const targetPose = [(dx + (o.offsetX || 0)) * U, (dy + (o.offsetY || 0)) * U, sq, rot, tipOver, (o.low || 0) * L];
      currentPose = !currentPose || o.still ? targetPose :
        currentPose.map((value, index) => lerp(value, targetPose[index], 1 - Math.exp(-dt * 24)));
      const [px, py, bodySquash, bodyRotation, pivot, low] = currentPose;
      root.setAttribute('transform', `translate(128 ${256 + model.ground_nudge}) scale(${S})`);
      rig.setAttribute('transform', `translate(${n2(px)} ${n2(py)}) rotate(${n2(bodyRotation * DEG)} ${n2(pivot)} 0) scale(${(dir * (1 + bodySquash * .6) * stretch).toFixed(4)} ${(1 - bodySquash).toFixed(4)})`);
      const lower = `translate(0 ${n2(low)})`;
      bodyG.setAttribute('transform', lower);

      // ---- arms
      if (!o.still) secondary.step(o, dt);
      const lag = o.still ? { hat: 0, arm: 0 } : secondary.values();
      armNow = armNow.map((a, i) => o.still ? aim[i] : a + (aim[i] + (i ? -lag.arm : lag.arm) - a) * (1 - Math.exp(-dt * armRate)));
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

      // ---- facial accents retain the painted palette
      blushK += (Math.max(fc.blush || 0, E.blush || 0) - blushK) * (1 - Math.exp(-dt * 8));
      gloomK += ((E.gloom || 0) - gloomK) * (1 - Math.exp(-dt * 8));
      if (o.still) { blushK = E.blush || 0; gloomK = E.gloom || 0; }

      // ---- body, or the lunchbox: its top 2.9u hinges open on a set of drawings
      const nextLid = lid > .1 ? clamp(Math.floor(lid * 4), 0, 3) : -1;
      if (nextLid < 0 || ready(paintedPart(doc, 'lid-' + nextLid, 0))) lidFrame = nextLid;
      const lunchbox = lidFrame >= 0;
      show(bodyUse, lunchbox ? null : 'body-' + view, boil);
      show(lidUse, lunchbox ? 'lid-' + lidFrame : null);
      if (gloomK > .02 && !lunchbox) { show(gloomUse, 'gloom', boil); gloomUse.setAttribute('opacity', n2(clamp(gloomK / .35))); } else show(gloomUse, null);

      // ---- face
      if (F && !lunchbox) {
        faceG.removeAttribute('display');
        if (blushK > .03) { show(blushUse, F.sides.length > 1 ? 'blush' : 'blush-side', boil); blushG.setAttribute('opacity', n2(clamp(blushK))); } else show(blushUse, null);
        const kinds = eyesFor(E, o);
        const squint = Math.max(pose.squint || 0, o.eyeClose || 0);
        const shade = kinds[0] === 'shades' && squint < .8 ? (F.sides.length > 1 ? 'eye-shades' : 'eye-shades-side') : null;
        const shadeReady = shade && ready(paintedPart(doc, shade, boil));
        const eyeParts = kinds.map((kind, i) => {
          if (!F.sides.includes(i ? 1 : -1)) return null;
          if (kind === 'shades') kind = 'normal';
          const name = squint > .8 ? 'eye-line' : (o.blink > .5 && BLINKS.includes(kind)) ? 'eye-blink' : eyeArt(kind, i);
          return {kind, name, frame:kind === 'cry' && !o.still ? Math.floor(t * 10.8) : boil};
        });
        const holdShades = shadesUse._id && (shade || !eyeParts.map(part => !part || ready(paintedPart(doc, part.name, part.frame))).every(Boolean));
        const shades = shadeReady || holdShades;
        if (shadeReady || !shades) show(shadesUse, shadeReady ? shade : null, boil);
        for (const [i, e] of eyes.entries()) {
          if (shades || !eyeParts[i]) { show(e.slot, null); continue; }
          const side = i ? 1 : -1, {kind, name, frame} = eyeParts[i];
          const partReady = ready(paintedPart(doc, name, frame));
          if (partReady) show(e.slot, name, frame);
          else if (!e.slot._id) show(e.slot, 'eye-normal', boil);
          const moves = !STILL_EYES.includes(kind), lx = moves ? clamp(lookX, -1, 1) * U * .5 : 0, ly = moves ? clamp(lookY, -1, 1) * U * .4 : 0;
          let tr = `translate(${n2(side * 2.5 * U + lx)} ${n2(-6 * U + ly)})`;
          if (squint > 0 && squint <= .8) tr += ` scale(${n2(1 + squint * .15)} ${n2(1 - squint)})`;
          if (kind === 'swirl' && !o.still) tr += ` rotate(${n2(t * 343.8 * side)})`;
          else if (kind === 'spark' && !o.still) tr += ` scale(${n2(1 + .12 * Math.sin(t * 14))})`;
          else if (kind === 'heart' && !o.still) tr += ` scale(${n2(1 + .1 * pulse(t))})`;
          e.g.setAttribute('transform', tr);
        }
        // talking flaps a mouth open; the asset's Clawd has none at rest
        const talk = o.talk || 0, open = OPEN_MOUTHS.includes(E.mouth);
        const mouth = talk > .12 && !open ? (talk > .5 ? 'open' : 'o') : E.mouth;
        show(mouthUse, mouth ? 'mouth-' + mouth : null, boil);
        const sx = mouth === 'O' ? 2.07 : 1, sy = sx * (open ? 1 + .25 * talk : 1);
        mouthUse.setAttribute('transform', sy !== 1 ? `translate(0 ${n2(4.3 * U * (sy - 1))}) scale(${sx} ${n2(sy)})` : '');
      } else faceG.setAttribute('display', 'none');

      // ---- the chosen hat remains part of this coworker in every state
      const h = nextHat;
      const hatChanged = h !== shownHat;
      show(hatUse, h ? 'hat-' + h : null, boil);
      show(whiskerUse, h === 'cat' && F?.sides.length > 1 ? 'hat-cat-whiskers' : null, boil);
      const hinge = lunchbox ? ` rotate(${n2(-lidFrameAngle(lidFrame) * DEG)} ${-5 * U} ${-5.1 * U})` : '';
      hatG.setAttribute('transform', `${hinge} translate(${V.hat * U} 0) scale(${V.hw} 1) rotate(${n2(lag.hat)} 0 ${-8 * U})`);
      if (canvasTextures) {
        const complete = !framePending;
        if (complete) for (const change of layerChanges) switchLayer(...change);
        layerChanges = null;
        if (!complete && !painted) return;
      }
      const hatCommitted = !canvasTextures || !framePending;
      if (hatCommitted) shownHat = h;
      if (!painted || (hatChanged && hatCommitted)) {
        painted = true;
        if (canvasTextures) root.removeAttribute('visibility');
        root.setAttribute('data-clawd-ready', 'true');
        onAccessoryPainted?.(h || 'none');
      }

      // ---- reaction marks
      if (o.still) marksLayer.setAttribute('display', 'none');
      else marksLayer.removeAttribute('display');
      const face = FACES[o.face]?.f(t) || {};
      const marks = o.still || !o.effects ? new Set() : effectMarks({ ...face, ...fc, think:o.think ?? fc.think }, o.face, E);
      if (o.effects && !o.still && mode === 'sleep') marks.add('zzz');
      // The wizard's tall hat fills the top of a compact avatar. Keep the
      // painted lightbulb beside the hat so it fits inside the native WK view.
      const besideHat = h === 'wizard' && marks.has('bulb');
      effects.step(marks, E.fade ? E.emote : null, {
        t, boil, u: U, sq, x: px, y: py + low, topX: dir * (besideHat ? V.R + .45 : V.hat) * U,
        right: dir * (V.R + .4) * U, hatTop: h && !besideHat ? model.hat_top[h] * U : 0, flip: Math.sign(o.facing) || 1,
      });
      kitEffects.draw(o, face, { dt, x:px, y:py + low, sq:bodySquash, facing:dir });
    },
  };
}
const lidFrameAngle = frame => model.lids[frame] * 1.25;
