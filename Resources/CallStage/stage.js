"use strict";

(() => {
  const stageRoot = document.getElementById("stage-root");
  const canvas = document.getElementById("portrait");
  const earphoneSvg = document.getElementById("earphone-layer");
  const SVG_NS = "http://www.w3.org/2000/svg";
  const outfits = new Set(["shihuku", "seihuku"]);

  // Each rig has calibrated transparent headroom above the hair, expression mapping,
  // and character-tailored JK wired earphone anatomy & palette.
  const roles = {
    iroha: {
      prefix: "iro",
      headTop: 0.129,
      expressions: {
        neutral: 0, happy: 1, amused: 1, shy: 11, sad: 10,
        annoyed: 9, angry: 3, surprised: 8, curious: 5, tired: 5,
      },
      earphones: {
        // Coordinates calibrated at 4x magnification directly inside Iroha's visible ear canals.
        leftEar: { x: -0.0346, y: 0.0985 },
        rightEar: { x: 0.0375, y: 0.1004 },
        collarL: { x: -0.026, y: 0.192 },
        collarR: { x: 0.027, y: 0.192 },
        split: { x: 0.002, y: 0.256 },
        remoteSide: "right",
        remoteT: 0.56,
        tailEnd: { x: 0.014, y: 0.390 },
        palette: {
          body: "#FFFDFB",
          shade: "#EFE5E2",
          ink: "#5B4844",
          cord: "#FAF5F2",
          cordShadow: "#C9B7B3",
          accent: "#E8A090",
          accentDeep: "#C97867",
          noteA: "#FFE4D8",
          noteB: "#F8B6A0",
        },
      },
    },
    yukino: {
      prefix: "yuk",
      headTop: 0.120,
      expressions: {
        neutral: 0, happy: 1, amused: 13, shy: 11, sad: 10,
        annoyed: 9, angry: 2, surprised: 8, curious: 7, tired: 4,
      },
      earphones: {
        // Calibrated at 4x magnification inside Yukino's ears (left behind fingertips, right behind side hair).
        leftEar: { x: -0.0412, y: 0.1077 },
        rightEar: { x: 0.0335, y: 0.1077 },
        collarL: { x: -0.026, y: 0.193 },
        collarR: { x: 0.025, y: 0.193 },
        split: { x: 0.001, y: 0.252 },
        remoteSide: "right",
        remoteT: 0.56,
        tailEnd: { x: 0.010, y: 0.390 },
        palette: {
          body: "#FAFCFF",
          shade: "#E2E9F5",
          ink: "#374158",
          cord: "#F4F7FC",
          cordShadow: "#A9B6CE",
          accent: "#8EA8EC",
          accentDeep: "#5A74B8",
          noteA: "#DCE6FF",
          noteB: "#9CB7FA",
        },
      },
    },
    yui: {
      prefix: "yui",
      headTop: 0.111,
      expressions: {
        neutral: 0, happy: 1, amused: 1, shy: 11, sad: 10,
        annoyed: 9, angry: 2, surprised: 8, curious: 7, tired: 4,
      },
      earphones: {
        // Calibrated at 4x magnification directly inside Yui's visible pink-framed ear canals.
        leftEar: { x: -0.0370, y: 0.1106 },
        rightEar: { x: 0.0380, y: 0.1116 },
        collarL: { x: -0.027, y: 0.198 },
        collarR: { x: 0.028, y: 0.198 },
        split: { x: -0.011, y: 0.260 },
        remoteSide: "left",
        remoteT: 0.55,
        tailEnd: { x: -0.019, y: 0.394 },
        palette: {
          body: "#FFFDFC",
          shade: "#F4E4E8",
          ink: "#5D4249",
          cord: "#FFF7F8",
          cordShadow: "#CFAFB7",
          accent: "#F095AC",
          accentDeep: "#CE6B86",
          noteA: "#FFE3EC",
          noteB: "#F59EB7",
        },
      },
    },
  };

  const MOUTH_PARAM = "PARAM_MOUTH_OPEN_Y";
  const MOUTH_SCALE_X = "PARAM_MOUTH_SCALE_X";
  const EYE_PARAMS = ["PARAM_EYE_L_OPEN", "PARAM_EYE_R_OPEN"];
  const HAIR_SPRING_PARAMS = [
    { id: "PARAM_HAIR_FRONT", scale: 0.14, freq: 1.7, phase: 0.0 },
    { id: "PARAM_HAIR_FRONT_HUWA", scale: 0.10, freq: 2.1, phase: 0.8 },
    { id: "PARAM_HAIR_SIDE", scale: 0.22, freq: 1.5, phase: 1.4 },
    { id: "PARAM_HAIR_BACK", scale: 0.18, freq: 1.3, phase: 2.2 },
    { id: "PARAM_HAIR_BACK_HUWA", scale: 0.11, freq: 1.9, phase: 2.9 },
    { id: "PARAM_RIBBON_R", scale: 0.26, freq: 2.2, phase: 0.5 },
    { id: "PARAM_RIBBON_L", scale: 0.26, freq: 2.2, phase: 1.9 },
    { id: "PARAM_BAG_01", scale: 0.16, freq: 1.4, phase: 0.3 },
    { id: "PARAM_BAG_02", scale: 0.12, freq: 1.8, phase: 1.1 },
  ];

  // Smooth native 60fps cadence (no uneven 30fps frame skipping on 60/120Hz displays).
  const FRAME_INTERVAL = 1000 / 60;
  const MAX_DELTA_MS = 64;
  const MAX_CACHED_MODELS = 4;
  const SWAP_OUT_OUTFIT_MS = 105;
  const SWAP_OUT_ROLE_MS = 130;

  let app;
  let desired;
  let current;
  let transitionSeq = 0;
  let swapTimer = 0;
  let enterFrame = 0;
  let pendingSwapKey = null;
  let loadingKey = null;
  let failedRequest;
  let presentedRequest;
  let graphicsLost = false;
  let animationFrame = 0;
  let lastFrameTime;
  let clockMs = 0;
  let draws = 0;
  let preloadTimer = 0;

  // In-memory caches prevent repeated .moc3 / texture / exp3 reloads and eliminate hard cuts.
  const modelCache = new Map(); // key ("role:outfit") -> entry
  const expressionCache = new Map(); // "role:cue" -> { params: [{id, value, blend}] }
  const expressionPending = new Map();

  // Smooth camera state (interpolates cleanly across iphone / compact / camera framings).
  const camera = { initialized: false, scale: 1, x: 0, y: 0 };

  // Reusable earphone SVG DOM handles (zero per-frame DOM churn).
  let earphoneState = null;

  function modelKey(role, outfit) {
    return `${role}:${outfit}`;
  }

  function post(type, request) {
    const message = request === undefined ? { type } : { type, request };
    if (window.webkit?.messageHandlers?.callStage?.postMessage) {
      window.webkit.messageHandlers.callStage.postMessage(message);
    } else if (window.claudexAndroidCallStage?.postMessage) {
      window.claudexAndroidCallStage.postMessage(JSON.stringify(message));
    }
  }

  function sameModel(first, second) {
    return first?.role === second?.role && first?.outfit === second?.outfit;
  }

  function visible() {
    return Boolean(desired?.active && !graphicsLost && !document.hidden && canvas.clientWidth > 0 && canvas.clientHeight > 0);
  }

  function clamp(v, lo, hi) {
    return Math.min(hi, Math.max(lo, v));
  }

  function easeOutCubic(t) {
    const u = 1 - clamp(t, 0, 1);
    return 1 - u * u * u;
  }

  function smoothFactor(dtMs, tauMs) {
    if (tauMs <= 0 || dtMs <= 0) return 1;
    return -Math.expm1(-dtMs / tauMs);
  }

  function syncSvgViewport() {
    if (!app) return;
    const { width, height } = app.renderer.screen;
    if (width > 0 && height > 0) {
      earphoneSvg.setAttribute("viewBox", `0 0 ${width} ${height}`);
    }
  }

  function startRenderer() {
    if (app) return;
    const pixi = window.PIXI;
    if (!pixi?.live2d || !pixi.utils.isWebGLSupported()) throw new Error("Live2D WebGL unavailable");
    pixi.live2d.config.sound = false;
    const w = Math.max(1, canvas.clientWidth || window.innerWidth || 386);
    const h = Math.max(1, canvas.clientHeight || window.innerHeight || 612);
    app = new pixi.Application({
      view: canvas,
      width: w,
      height: h,
      backgroundAlpha: 0,
      autoStart: false,
      antialias: true,
      powerPreference: "high-performance",
      resolution: Math.min(2, window.devicePixelRatio || 1),
    });
    app.stage.interactiveChildren = false;
    syncSvgViewport();
  }

  function targetPose(entry) {
    const { width, height } = app.renderer.screen;
    const bounds = entry.localBounds;
    const headTop = roles[entry.role].headTop;
    const framing = desired?.framing || "iphone";

    let crop;
    let widthRatio;
    let topRatio;
    if (framing === "camera") {
      // Intimate FaceTime chest-up close-up inside compact square PiP.
      crop = 0.34;
      widthRatio = 0.56;
      topRatio = 0.085;
    } else if (framing === "mobile") {
      // Smartphone full-bleed portrait: intimate waist-up presence, generous top clearance
      // below the status bar + single-row header so hair/buns are never overlapped, and lower
      // hem melts naturally into the elevated thumb-zone vignette with zero empty void.
      const aspect = height / Math.max(1, width);
      crop = aspect > 1.85 ? 0.50 : 0.46;
      widthRatio = aspect > 1.85 ? 0.44 : 0.48;
      topRatio = aspect > 1.85 ? 0.168 : 0.145;
    } else if (framing === "mobile-compact") {
      // Raised framing when smartphone keyboard, task sheet, or bottom control sheet is open.
      const aspect = height / Math.max(1, width);
      crop = aspect > 1.85 ? 0.56 : 0.50;
      widthRatio = aspect > 1.85 ? 0.50 : 0.54;
      topRatio = aspect > 1.85 ? 0.118 : 0.100;
    } else if (framing === "compact") {
      // Framed cleanly in the upper portrait band while Tasks / Screen Share sheet is open.
      crop = Math.min(0.42, 0.32 + height / 1500);
      widthRatio = 0.62;
      topRatio = 0.072;
    } else {
      // Full-bleed iPhone hero portrait (inspired by eidolon-sc: intimate head-to-waist presence).
      const aspect = height / Math.max(1, width);
      crop = aspect > 1.35 ? 0.44 : Math.min(0.42, 0.32 + height / 1700);
      widthRatio = aspect > 1.35 ? 0.58 : 0.64;
      topRatio = aspect > 1.35 ? 0.112 : 0.072;
    }

    const scale = Math.min(width / (bounds.width * widthRatio), height / (bounds.height * crop));
    const x = width * 0.5;
    const y = height * topRatio - bounds.height * headTop * scale;
    return { scale, x, y };
  }

  function applyCamera(entry, dtMs, snap) {
    const target = targetPose(entry);
    if (snap || !camera.initialized || desired?.reduced) {
      camera.scale = target.scale;
      camera.x = target.x;
      camera.y = target.y;
      camera.initialized = true;
    } else {
      const k = smoothFactor(dtMs, 90);
      camera.scale += (target.scale - camera.scale) * k;
      camera.x += (target.x - camera.x) * k;
      camera.y += (target.y - camera.y) * k;
    }
    entry.model.anchor.set(0.5, 0);
    entry.model.scale.set(camera.scale);
    entry.model.position.set(camera.x, camera.y);
  }

  function resize() {
    if (!app || !visible()) return;
    const w = canvas.clientWidth;
    const h = canvas.clientHeight;
    if (w > 0 && h > 0 && (app.renderer.screen.width !== w || app.renderer.screen.height !== h)) {
      app.renderer.resize(w, h);
    }
    syncSvgViewport();
    if (current) {
      applyCamera(current, 0, true);
      draw(0);
    }
  }

  async function loadExpressionData(role, cue) {
    const cacheKey = `${role}:${cue}`;
    if (expressionCache.has(cacheKey)) return expressionCache.get(cacheKey);
    if (expressionPending.has(cacheKey)) return expressionPending.get(cacheKey);
    const { prefix, expressions } = roles[role];
    const index = Object.hasOwn(expressions, cue) ? expressions[cue] : expressions.neutral;
    const url = `models/${role}/expressions/${prefix}_em${index}.exp3.json`;
    const promise = fetch(url)
      .then(res => (res.ok ? res.json() : null))
      .then(json => {
        const params = Array.isArray(json?.Parameters)
          ? json.Parameters.map(p => ({ id: p.Id, value: Number(p.Value) || 0, blend: p.Blend || "Add" }))
          : [];
        const data = { cue, params };
        expressionCache.set(cacheKey, data);
        return data;
      })
      .catch(() => ({ cue, params: [] }))
      .finally(() => expressionPending.delete(cacheKey));
    expressionPending.set(cacheKey, promise);
    return promise;
  }

  function ensureExpression(entry) {
    const { expressions } = roles[entry.role];
    const cue = Object.hasOwn(expressions, desired?.expression) ? desired.expression : "neutral";
    if (entry.targetCue === cue) return;
    entry.targetCue = cue;
    entry.exprAgeMs = 0;
    const cached = expressionCache.get(`${entry.role}:${cue}`);
    if (cached) {
      entry.targetExpr = cached;
      entry.expression = cue;
      if (desired?.reduced) {
        snapExpressionWeights(entry);
        if (entry === current && visible()) draw(0);
      }
      return;
    }
    loadExpressionData(entry.role, cue).then(data => {
      if (entry.disposed || entry.targetCue !== cue) return;
      entry.targetExpr = data;
      entry.expression = cue;
      if (desired?.reduced && entry === current && visible()) {
        snapExpressionWeights(entry);
        draw(0);
      }
    });
  }

  function snapExpressionWeights(entry) {
    entry.exprWeights.clear();
    if (!entry.targetExpr) return;
    for (const p of entry.targetExpr.params) {
      entry.exprWeights.set(p.id, { value: p.value, blend: p.blend });
    }
  }

  function applySmoothExpression(entry, dtMs) {
    const core = entry.core;
    const reduced = Boolean(desired?.reduced);
    const speaking = Boolean(desired?.speaking);

    if (!reduced) {
      entry.exprAgeMs = (entry.exprAgeMs || 0) + dtMs;
      if (speaking) {
        entry.quietMs = 0;
      } else {
        entry.quietMs = (entry.quietMs || 0) + dtMs;
      }
    }

    const targetMap = new Map();
    let closesEyes = false;
    if (entry.targetExpr) {
      for (const p of entry.targetExpr.params) {
        targetMap.set(p.id, p);
        if ((p.id === "PARAM_EYE_L_OPEN" || p.id === "PARAM_EYE_R_OPEN") && p.value <= -0.5) {
          closesEyes = true;
        }
      }
    }

    // Natural eye-contact recovery: never stay permanently stuck squinting/closed-eyed!
    // Hold closed-eye smiles briefly (~1.65s) for an expressive laugh, then gently reopen
    // her sparkling eyes while keeping a warm smile; also softly relax idle faces back
    // toward attentive open-eyed neutral after 3.2s of silence.
    let eyeCloseScale = 1;
    let idleScale = 1;
    if (!reduced) {
      if (closesEyes) {
        const holdMs = speaking ? 1700 : 1200;
        if (entry.exprAgeMs > holdMs) {
          const reopen = clamp((entry.exprAgeMs - holdMs) / 550, 0, 1);
          eyeCloseScale = 1 - reopen;
        }
      }
      if (!speaking && entry.quietMs > 3200) {
        const relax = clamp((entry.quietMs - 3200) / 1400, 0, 1);
        idleScale = 1 - relax * 0.85;
      }
    }

    // Union of active and target parameters so previous expression params smoothly decay back to neutral.
    const allIds = new Set([...entry.exprWeights.keys(), ...targetMap.keys()]);
    const alpha = reduced ? 1 : smoothFactor(dtMs, 155);

    for (const id of allIds) {
      const target = targetMap.get(id);
      const existing = entry.exprWeights.get(id);
      const blend = target?.blend || existing?.blend || "Add";
      const restVal = blend === "Multiply" ? 1 : 0;
      let goalVal = target ? target.value : restVal;

      if (target && !reduced && blend === "Add") {
        if ((id === "PARAM_EYE_L_OPEN" || id === "PARAM_EYE_R_OPEN") && goalVal < -0.2) {
          goalVal *= eyeCloseScale * idleScale;
        } else if ((id === "PARAM_EYE_L_SMILE" || id === "PARAM_EYE_R_SMILE") && closesEyes && eyeCloseScale < 0.99) {
          // Keep a soft warm smile crinkle once eyes reopen instead of pinching shut.
          goalVal *= (0.32 + 0.68 * eyeCloseScale) * idleScale;
        } else if ((id === "PARAM_BROW_L_Y" || id === "PARAM_BROW_R_Y") && closesEyes && goalVal < 0 && eyeCloseScale < 0.99) {
          // Relax downward worried brows as her eyes open back up.
          goalVal *= (0.25 + 0.75 * eyeCloseScale) * idleScale;
        } else {
          goalVal *= idleScale;
        }
      }

      const prevVal = existing ? existing.value : restVal;
      const nextVal = prevVal + (goalVal - prevVal) * alpha;

      if (!target && Math.abs(nextVal - restVal) < 0.002) {
        entry.exprWeights.delete(id);
        continue;
      }
      entry.exprWeights.set(id, { value: nextVal, blend });

      if (Math.abs(nextVal - restVal) < 0.0005) continue;
      if (blend === "Add") {
        core.addParameterValueById(id, nextVal);
      } else if (blend === "Multiply") {
        core.multiplyParameterValueById(id, nextVal);
      } else {
        core.setParameterValueById(id, nextVal);
      }
    }
  }

  function safeAddParam(core, id, delta) {
    if (!delta || !Number.isFinite(delta)) return;
    try {
      core.addParameterValueById(id, delta);
    } catch (_) {}
  }

  function safeGetParam(core, id) {
    try {
      return core.getParameterValueById(id) || 0;
    } catch (_) {
      return 0;
    }
  }

  function paintModel(entry) {
    const { core } = entry;
    const reduced = Boolean(desired?.reduced);
    const dt = entry.delta;
    const t = clockMs / 1000;

    // 1. Apply smoothly interpolated anime facial expression (no Cubism ExpressionManager deadlocks).
    applySmoothExpression(entry, dt);

    // 2. Voice-driven lip-sync with natural fast-attack / warm-release envelope.
    const speaking = Boolean(desired?.speaking);
    const volume = speaking ? desired.level : 0;
    const opening = 0.94 * Math.pow(clamp((volume - 0.01) / 0.22, 0, 1), 0.62);
    const mouthTau = opening > entry.mouth ? 26 : 64;
    entry.mouth = reduced ? 0 : entry.mouth + (opening - entry.mouth) * smoothFactor(dt, mouthTau);
    if (entry.mouth < 0.003) entry.mouth = 0;
    core.setParameterValueById(MOUTH_PARAM, entry.mouth);
    entry.mouth = core.getParameterValueById(MOUTH_PARAM);
    if (!reduced && entry.mouth > 0.02) {
      safeAddParam(core, MOUTH_SCALE_X, -entry.mouth * 0.14);
    }

    if (reduced) {
      entry.liveHead = { ax: 0, ay: 0, az: 0, breath: 0, bx: 0 };
      return;
    }

    // 3. Organic continuous life: breathing, attentive micro-sway, speaking nods, music rhythm.
    const musicActive = Boolean(desired?.music);
    const musicPlaying = Boolean(desired?.musicPlaying);
    const activity = desired?.activity || "listening";

    const breath = 0.5 + 0.5 * Math.sin(t * 1.85 + entry.phase);
    core.setParameterValueById("PARAM_BREATH", breath);

    // Target subtle head/body posture offsets by call activity.
    let targetAx = Math.sin(t * 0.48 + entry.phase) * 2.4 + Math.sin(t * 1.07) * 0.8;
    let targetAy = Math.sin(t * 0.62 + entry.phase * 0.7) * 1.8;
    let targetAz = Math.sin(t * 0.41 + entry.phase * 1.3) * 1.9;
    let targetBx = Math.sin(t * 0.44 + entry.phase) * 1.1;
    let targetBy = (breath - 0.5) * 1.6;
    let targetBz = Math.sin(t * 0.39 + entry.phase) * 1.1;

    if (activity === "thinking" || activity === "working") {
      targetAx += 3.2;
      targetAy += 2.2;
      targetAz += 3.6;
    } else if (speaking) {
      const nod = Math.sin(t * 5.6) * entry.mouth * 3.8;
      targetAy += nod;
      targetAz += Math.sin(t * 2.9) * entry.mouth * 2.4;
      targetAx += Math.sin(t * 2.1) * entry.mouth * 2.2;
    }

    if (musicActive && musicPlaying) {
      // Gentle JK music-listening rhythm sway & adorable head bob.
      const beat = Math.sin(t * 4.35);
      const sway = Math.sin(t * 2.175);
      targetAz += sway * 4.2;
      targetAy += Math.abs(beat) * -2.6 + 1.0;
      targetAx += sway * 2.1;
      targetBz += sway * 2.1;
    } else if (musicActive) {
      targetAz += 1.4;
    }

    const lifeK = smoothFactor(dt, 210);
    const prevAx = entry.life.ax;
    const prevAz = entry.life.az;
    entry.life.ax += (targetAx - entry.life.ax) * lifeK;
    entry.life.ay += (targetAy - entry.life.ay) * lifeK;
    entry.life.az += (targetAz - entry.life.az) * lifeK;
    entry.life.bx += (targetBx - entry.life.bx) * lifeK;
    entry.life.by += (targetBy - entry.life.by) * lifeK;
    entry.life.bz += (targetBz - entry.life.bz) * lifeK;

    safeAddParam(core, "PARAM_ANGLE_X", entry.life.ax);
    safeAddParam(core, "PARAM_ANGLE_Y", entry.life.ay);
    safeAddParam(core, "PARAM_ANGLE_Z", entry.life.az);
    safeAddParam(core, "PARAM_BODY_ANGLE_X", entry.life.bx);
    safeAddParam(core, "PARAM_BODY_ANGLE_Y", entry.life.by);
    safeAddParam(core, "PARAM_BODY_ANGLE_Z", entry.life.bz);

    // 4. Natural eye saccades (soft micro-glances, returning toward viewer while speaking).
    entry.untilGaze -= dt;
    if (entry.untilGaze <= 0) {
      if (speaking || Math.random() < 0.62) {
        entry.gazeTarget.x = (Math.random() - 0.5) * 0.16;
        entry.gazeTarget.y = (Math.random() - 0.5) * 0.12;
      } else if (activity === "thinking" || activity === "working") {
        entry.gazeTarget.x = (Math.random() < 0.5 ? -1 : 1) * (0.28 + Math.random() * 0.16);
        entry.gazeTarget.y = 0.16 + Math.random() * 0.12;
      } else {
        entry.gazeTarget.x = (Math.random() - 0.5) * 0.34;
        entry.gazeTarget.y = (Math.random() - 0.5) * 0.22;
      }
      entry.untilGaze = 1800 + Math.random() * 2800;
    }
    const gazeK = smoothFactor(dt, 140);
    entry.gaze.x += (entry.gazeTarget.x - entry.gaze.x) * gazeK;
    entry.gaze.y += (entry.gazeTarget.y - entry.gaze.y) * gazeK;
    safeAddParam(core, "PARAM_EYE_BALL_X", entry.gaze.x);
    safeAddParam(core, "PARAM_EYE_BALL_Y", entry.gaze.y);

    // 5. Secondary spring-damper physics for hair strands, ribbons, and shoulder bag.
    const dtSec = Math.max(0.001, dt / 1000);
    const velX = clamp((entry.life.ax - prevAx) / dtSec, -40, 40);
    const velZ = clamp((entry.life.az - prevAz) / dtSec, -40, 40);
    const drive = clamp((-velX * 0.012 - velZ * 0.018), -0.9, 0.9);
    const stiffness = 26;
    const damping = 6.2;
    const accel = (drive - entry.hairSpring.pos) * stiffness - entry.hairSpring.vel * damping;
    entry.hairSpring.vel += accel * dtSec;
    entry.hairSpring.pos = clamp(entry.hairSpring.pos + entry.hairSpring.vel * dtSec, -1, 1);

    for (const h of HAIR_SPRING_PARAMS) {
      const breeze = Math.sin(t * h.freq + h.phase + entry.phase) * h.scale;
      const sway = entry.hairSpring.pos * (h.scale * 2.4) + breeze;
      safeAddParam(core, h.id, sway);
    }

    // 6. Natural asymmetric blink (fast close 58ms, 22ms hold, smooth open 115ms + rare double blink).
    entry.untilBlink -= dt;
    if (entry.untilBlink <= 0) {
      const age = -entry.untilBlink;
      let eyeOpen = 1;
      if (age < 58) eyeOpen = 1 - age / 58;
      else if (age < 80) eyeOpen = 0;
      else if (age < 195) eyeOpen = (age - 80) / 115;
      else {
        const doubleBlink = !entry.justDoubleBlinked && Math.random() < 0.14;
        entry.justDoubleBlinked = doubleBlink;
        entry.untilBlink = doubleBlink ? 130 : 2500 + Math.random() * 3200;
      }
      eyeOpen = clamp(eyeOpen, 0, 1);
      for (const id of EYE_PARAMS) {
        const open = core.getParameterValueById(id);
        core.setParameterValueById(id, open * eyeOpen);
      }
    }

    // Track ONLY the relative live motion delta from the calibrated resting Idle pose
    // (avoids double-counting Yukino's resting PARAM_ANGLE_X = -10 or Iroha's Z = 4!).
    entry.liveHead = {
      ax: entry.life.ax,
      ay: entry.life.ay,
      az: entry.life.az,
      breath,
      bx: entry.life.bx,
    };
  }

  // ---------- JK Wired Earphones (Anime Cel-Shaded SVG Synced Every Frame) ----------

  function svgEl(tag, attrs = {}) {
    const el = document.createElementNS(SVG_NS, tag);
    for (const [k, v] of Object.entries(attrs)) el.setAttribute(k, String(v));
    return el;
  }

  function buildEarphoneDom(role) {
    const spec = roles[role].earphones;
    const p = spec.palette;
    earphoneSvg.replaceChildren();

    const defs = svgEl("defs");
    const cordGrad = svgEl("linearGradient", { id: "jk-cord-grad", x1: "0%", y1: "0%", x2: "0%", y2: "100%" });
    cordGrad.append(
      svgEl("stop", { offset: "0%", "stop-color": p.body }),
      svgEl("stop", { offset: "75%", "stop-color": p.cord }),
      svgEl("stop", { offset: "100%", "stop-color": p.shade })
    );
    const tailFade = svgEl("linearGradient", { id: "jk-tail-fade", x1: "0%", y1: "0%", x2: "0%", y2: "100%" });
    tailFade.append(
      svgEl("stop", { offset: "0%", "stop-color": p.cord, "stop-opacity": "1" }),
      svgEl("stop", { offset: "72%", "stop-color": p.cord, "stop-opacity": "0.92" }),
      svgEl("stop", { offset: "100%", "stop-color": p.shade, "stop-opacity": "0" })
    );
    const tailInkFade = svgEl("linearGradient", { id: "jk-tail-ink-fade", x1: "0%", y1: "0%", x2: "0%", y2: "100%" });
    tailInkFade.append(
      svgEl("stop", { offset: "0%", "stop-color": p.ink, "stop-opacity": "0.72" }),
      svgEl("stop", { offset: "70%", "stop-color": p.ink, "stop-opacity": "0.58" }),
      svgEl("stop", { offset: "100%", "stop-color": p.ink, "stop-opacity": "0" })
    );
    const budGrad = svgEl("radialGradient", { id: "jk-bud-grad", cx: "35%", cy: "30%", r: "70%" });
    budGrad.append(
      svgEl("stop", { offset: "0%", "stop-color": "#FFFFFF" }),
      svgEl("stop", { offset: "58%", "stop-color": p.body }),
      svgEl("stop", { offset: "100%", "stop-color": p.shade })
    );
    defs.append(cordGrad, tailFade, tailInkFade, budGrad);
    earphoneSvg.append(defs);

    // Subtle soft cord shadows (gives depth against white shirts & coats).
    const shadowGroup = svgEl("g", { fill: "none", "stroke-linecap": "round", "stroke-linejoin": "round", opacity: "0.34" });
    const leftCordShadow = svgEl("path", { stroke: p.cordShadow });
    const rightCordShadow = svgEl("path", { stroke: p.cordShadow });
    const tailCordShadow = svgEl("path", { stroke: p.cordShadow, opacity: "0.45" });
    shadowGroup.append(leftCordShadow, rightCordShadow, tailCordShadow);

    // Main anime-inked cords (delicate thin cel ink + inner pearlescent white wire).
    const cordInkGroup = svgEl("g", { fill: "none", "stroke-linecap": "round", "stroke-linejoin": "round" });
    const leftCordInk = svgEl("path", { stroke: p.ink, opacity: "0.72" });
    const rightCordInk = svgEl("path", { stroke: p.ink, opacity: "0.72" });
    const tailCordInk = svgEl("path", { stroke: "url(#jk-tail-ink-fade)" });
    cordInkGroup.append(leftCordInk, rightCordInk, tailCordInk);

    const cordFillGroup = svgEl("g", { fill: "none", "stroke-linecap": "round", "stroke-linejoin": "round" });
    const leftCordFill = svgEl("path", { stroke: "url(#jk-cord-grad)" });
    const rightCordFill = svgEl("path", { stroke: "url(#jk-cord-grad)" });
    const tailCordFill = svgEl("path", { stroke: "url(#jk-tail-fade)" });
    cordFillGroup.append(leftCordFill, rightCordFill, tailCordFill);

    // Earbuds (delicate Japanese high-school white wired in-ear EarPods silhouette tucked gently into the ear).
    function makeBud(side) {
      const g = svgEl("g");
      const dir = side === "left" ? -1 : 1;
      // Sleek slender downward stem peeking softly beneath her side hair.
      const stem = svgEl("path", {
        d: `M ${dir * 0.85} 1.0 L ${dir * 0.35} 7.6 C ${dir * 0.25} 8.6 ${dir * -0.7} 8.6 ${dir * -0.8} 7.6 L ${dir * -0.95} 1.4 Z`,
        fill: "url(#jk-bud-grad)",
        stroke: p.ink,
        "stroke-width": "0.72",
      });
      // Compact rounded glossy earpiece nestled inward against the ear canal.
      const head = svgEl("ellipse", {
        cx: dir * -0.35,
        cy: 0.3,
        rx: 2.35,
        ry: 2.85,
        transform: `rotate(${dir * -16})`,
        fill: "url(#jk-bud-grad)",
        stroke: p.ink,
        "stroke-width": "0.78",
      });
      // Subtle accent acoustic ring & specular pearl highlight.
      const accentDot = svgEl("circle", { cx: dir * 0.35, cy: 0.25, r: 0.62, fill: p.accent });
      const specular = svgEl("ellipse", { cx: dir * -0.85, cy: -0.85, rx: 0.68, ry: 1.15, fill: "#FFFFFF", opacity: "0.88" });
      const stemRing = svgEl("rect", { x: -0.9, y: 5.8, width: 1.8, height: 0.9, rx: 0.45, fill: p.accent, opacity: "0.9" });
      g.append(stem, head, accentDot, specular, stemRing);
      return g;
    }

    const leftBud = makeBud("left");
    const rightBud = makeBud("right");

    // Inline remote / mic capsule welded right along the cord curve.
    const remoteGroup = svgEl("g");
    remoteGroup.append(
      svgEl("rect", { x: -1.65, y: -4.4, width: 3.3, height: 8.8, rx: 1.6, fill: "url(#jk-bud-grad)", stroke: p.ink, "stroke-width": "0.72" }),
      svgEl("circle", { cx: 0, cy: -1.7, r: 0.5, fill: p.accentDeep, opacity: "0.85" }),
      svgEl("rect", { x: -0.7, y: -0.35, width: 1.4, height: 1.4, rx: 0.4, fill: p.accent }),
      svgEl("circle", { cx: 0, cy: 2.25, r: 0.42, fill: p.ink, opacity: "0.48" })
    );

    // Dainty Y-splitter bead where left & right cords meet cleanly.
    const splitterGroup = svgEl("g");
    splitterGroup.append(
      svgEl("rect", { x: -1.75, y: -2.1, width: 3.5, height: 4.8, rx: 1.6, fill: "url(#jk-bud-grad)", stroke: p.ink, "stroke-width": "0.72" }),
      svgEl("rect", { x: -1.25, y: -0.3, width: 2.5, height: 1.0, rx: 0.5, fill: p.accent })
    );

    // Floating delicate anime musical notes (visible only while musicPlaying === true).
    const notesGroup = svgEl("g");
    const noteA = svgEl("g", { class: "jk-note jk-note-a" });
    noteA.append(
      svgEl("path", {
        d: "M 0 0 L 0 -10 L 6.5 -12 L 6.5 -8.8 L 1.8 -7.4 L 1.8 0 Z",
        fill: p.noteA,
        stroke: p.accentDeep,
        "stroke-width": "0.75",
        "stroke-linejoin": "round",
      }),
      svgEl("ellipse", { cx: -1.4, cy: 0.4, rx: 2.7, ry: 2.0, transform: "rotate(-18 -1.4 0.4)", fill: p.noteA, stroke: p.accentDeep, "stroke-width": "0.75" })
    );

    const noteB = svgEl("g", { class: "jk-note jk-note-b" });
    noteB.append(
      svgEl("path", {
        d: "M 0 0 L 0 -10.5 L 9.5 -12.8 L 9.5 -2.2 L 7.8 -2.2 L 7.8 -9.5 L 1.7 -8.0 L 1.7 0 Z",
        fill: p.noteB,
        stroke: p.accentDeep,
        "stroke-width": "0.75",
        "stroke-linejoin": "round",
      }),
      svgEl("ellipse", { cx: -1.2, cy: 0.4, rx: 2.4, ry: 1.8, transform: "rotate(-18 -1.2 0.4)", fill: p.noteB, stroke: p.accentDeep, "stroke-width": "0.75" }),
      svgEl("ellipse", { cx: 7.4, cy: -1.8, rx: 2.4, ry: 1.8, transform: "rotate(-18 7.4 -1.8)", fill: p.noteB, stroke: p.accentDeep, "stroke-width": "0.75" })
    );

    const noteC = svgEl("g", { class: "jk-note jk-note-c" });
    noteC.append(
      svgEl("path", {
        d: "M 0 0 L 0 -8.5 L 5.2 -10 L 5.2 -7.4 L 1.6 -6.3 L 1.6 0 Z",
        fill: p.noteA,
        stroke: p.accentDeep,
        "stroke-width": "0.7",
        "stroke-linejoin": "round",
      }),
      svgEl("ellipse", { cx: -1.1, cy: 0.3, rx: 2.2, ry: 1.6, transform: "rotate(-18 -1.1 0.3)", fill: p.noteA, stroke: p.accentDeep, "stroke-width": "0.7" })
    );

    const noteAnchorA = svgEl("g");
    noteAnchorA.append(noteA);
    const noteAnchorB = svgEl("g");
    noteAnchorB.append(noteB);
    const noteAnchorC = svgEl("g");
    noteAnchorC.append(noteC);
    notesGroup.append(noteAnchorA, noteAnchorB, noteAnchorC);

    earphoneSvg.append(shadowGroup, cordInkGroup, cordFillGroup, leftBud, rightBud, remoteGroup, splitterGroup, notesGroup);

    earphoneState = {
      role,
      leftCordShadow, rightCordShadow, tailCordShadow,
      leftCordInk, rightCordInk, tailCordInk,
      leftCordFill, rightCordFill, tailCordFill,
      leftBud, rightBud, remoteGroup, splitterGroup,
      noteAnchorA, noteAnchorB, noteAnchorC,
    };
  }

  function updateEarphones(entry) {
    const show = Boolean(desired?.music && entry && visible());
    earphoneSvg.classList.toggle("visible", show);
    earphoneSvg.classList.toggle("playing", Boolean(show && desired?.musicPlaying));
    earphoneSvg.classList.toggle("reduced", Boolean(desired?.reduced));
    if (!show) return;
    syncSvgViewport();

    if (!earphoneState || earphoneState.role !== entry.role) {
      buildEarphoneDom(entry.role);
    }

    const spec = roles[entry.role].earphones;
    const headTop = roles[entry.role].headTop;
    const unit = entry.localBounds.height * entry.model.scale.x;
    const originX = entry.model.position.x;
    const originY = entry.model.position.y + headTop * unit;

    const lh = entry.liveHead || { ax: 0, ay: 0, az: 0, breath: 0, bx: 0 };
    const headDx = lh.ax * 0.00085 * unit;
    const headDy = -lh.ay * 0.00070 * unit;
    const headTilt = lh.az * 0.32;
    const bodyDx = lh.bx * 0.00075 * unit;
    const breathDy = -lh.breath * 0.0014 * unit;

    const pt = (p, headWeight) => ({
      x: originX + p.x * unit + headDx * headWeight + bodyDx * (1 - headWeight),
      y: originY + p.y * unit + headDy * headWeight + breathDy * (1 - headWeight),
    });

    const L = pt(spec.leftEar, 1.0);
    const R = pt(spec.rightEar, 1.0);
    const cL = pt(spec.collarL, 0.34);
    const cR = pt(spec.collarR, 0.34);
    const S = pt(spec.split, 0.14);
    const end = pt(spec.tailEnd, 0.05);

    const kScale = clamp(unit / 1060, 0.48, 1.65);
    const stemDrop = 7.4 * kScale;

    // Exact cubic Bezier endpoints & control points so the inline remote is welded directly onto the cord.
    const pL0 = { x: L.x - 0.3 * kScale, y: L.y + stemDrop };
    const pL1 = { x: L.x - 2.4 * kScale, y: cL.y - 6 * kScale };
    const pL2 = { x: cL.x - 1.5 * kScale, y: cL.y + 11 * kScale };
    const pR0 = { x: R.x + 0.3 * kScale, y: R.y + stemDrop };
    const pR1 = { x: R.x + 2.4 * kScale, y: cR.y - 6 * kScale };
    const pR2 = { x: cR.x + 1.5 * kScale, y: cR.y + 11 * kScale };

    function evalBezier(p0, p1, p2, p3, t) {
      const u = 1 - t;
      const x = u * u * u * p0.x + 3 * u * u * t * p1.x + 3 * u * t * t * p2.x + t * t * t * p3.x;
      const y = u * u * u * p0.y + 3 * u * u * t * p1.y + 3 * u * t * t * p2.y + t * t * t * p3.y;
      const dx = 3 * u * u * (p1.x - p0.x) + 6 * u * t * (p2.x - p1.x) + 3 * t * t * (p3.x - p2.x);
      const dy = 3 * u * u * (p1.y - p0.y) + 6 * u * t * (p2.y - p1.y) + 3 * t * t * (p3.y - p2.y);
      return { x, y, angleDeg: (Math.atan2(dy, dx) * 180) / Math.PI - 90 };
    }

    const sway = desired?.reduced ? 0 : Math.sin(clockMs / 950) * 1.0 * kScale;
    const leftD = `M ${pL0.x.toFixed(1)} ${pL0.y.toFixed(1)} C ${pL1.x.toFixed(1)} ${pL1.y.toFixed(1)}, ${pL2.x.toFixed(1)} ${pL2.y.toFixed(1)}, ${S.x.toFixed(1)} ${S.y.toFixed(1)}`;
    const rightD = `M ${pR0.x.toFixed(1)} ${pR0.y.toFixed(1)} C ${pR1.x.toFixed(1)} ${pR1.y.toFixed(1)}, ${pR2.x.toFixed(1)} ${pR2.y.toFixed(1)}, ${S.x.toFixed(1)} ${S.y.toFixed(1)}`;
    const tailD = `M ${S.x.toFixed(1)} ${(S.y + 2.0 * kScale).toFixed(1)} C ${(S.x + sway).toFixed(1)} ${((S.y + end.y) * 0.5).toFixed(1)}, ${(end.x - sway * 0.6).toFixed(1)} ${(end.y - 16 * kScale).toFixed(1)}, ${end.x.toFixed(1)} ${end.y.toFixed(1)}`;

    const inkW = (2.15 * kScale).toFixed(2);
    const fillW = (1.3 * kScale).toFixed(2);
    const shadowW = (2.8 * kScale).toFixed(2);

    const st = earphoneState;
    for (const [el, d] of [[st.leftCordShadow, leftD], [st.rightCordShadow, rightD], [st.tailCordShadow, tailD]]) {
      el.setAttribute("d", d);
      el.setAttribute("stroke-width", shadowW);
      el.setAttribute("transform", `translate(${(0.75 * kScale).toFixed(1)} ${(0.95 * kScale).toFixed(1)})`);
    }
    for (const [el, d] of [[st.leftCordInk, leftD], [st.rightCordInk, rightD], [st.tailCordInk, tailD]]) {
      el.setAttribute("d", d);
      el.setAttribute("stroke-width", inkW);
    }
    for (const [el, d] of [[st.leftCordFill, leftD], [st.rightCordFill, rightD], [st.tailCordFill, tailD]]) {
      el.setAttribute("d", d);
      el.setAttribute("stroke-width", fillW);
    }

    st.leftBud.setAttribute("transform", `translate(${L.x.toFixed(1)} ${L.y.toFixed(1)}) rotate(${(headTilt - 7).toFixed(1)}) scale(${kScale.toFixed(3)})`);
    st.rightBud.setAttribute("transform", `translate(${R.x.toFixed(1)} ${R.y.toFixed(1)}) rotate(${(headTilt + 7).toFixed(1)}) scale(${kScale.toFixed(3)})`);
    st.splitterGroup.setAttribute("transform", `translate(${S.x.toFixed(1)} ${S.y.toFixed(1)}) scale(${kScale.toFixed(3)})`);

    // Weld inline remote precisely onto the chosen cord at its exact local tangent!
    const remSample = spec.remoteSide === "left"
      ? evalBezier(pL0, pL1, pL2, S, spec.remoteT)
      : evalBezier(pR0, pR1, pR2, S, spec.remoteT);
    st.remoteGroup.setAttribute("transform", `translate(${remSample.x.toFixed(1)} ${remSample.y.toFixed(1)}) rotate(${remSample.angleDeg.toFixed(1)}) scale(${kScale.toFixed(3)})`);

    // Position floating music notes gracefully outside her side hair!
    const noteScale = (kScale * 1.05).toFixed(3);
    st.noteAnchorA.setAttribute("transform", `translate(${(L.x - 36 * kScale).toFixed(1)} ${(L.y - 18 * kScale).toFixed(1)}) scale(${noteScale})`);
    st.noteAnchorB.setAttribute("transform", `translate(${(R.x + 38 * kScale).toFixed(1)} ${(R.y - 24 * kScale).toFixed(1)}) scale(${noteScale})`);
    st.noteAnchorC.setAttribute("transform", `translate(${(R.x + 30 * kScale).toFixed(1)} ${(R.y + 4 * kScale).toFixed(1)}) scale(${(kScale * 0.90).toFixed(3)})`);
  }

  // ---------- Frame Loop & Zero-Overlap Single-Model GPU Transitions ----------

  function clearSwapClasses() {
    if (!stageRoot) return;
    stageRoot.classList.remove("swap-instant", "swap-out-role", "swap-in-role", "swap-out-outfit", "swap-in-outfit");
  }

  function cancelPendingSwap() {
    transitionSeq += 1;
    pendingSwapKey = null;
    if (swapTimer) {
      clearTimeout(swapTimer);
      swapTimer = 0;
    }
    if (enterFrame) {
      cancelAnimationFrame(enterFrame);
      enterFrame = 0;
    }
  }

  function draw(delta) {
    if (!current || !visible()) return;
    const dt = desired?.reduced ? 0 : delta;
    clockMs += dt;

    applyCamera(current, dt, false);
    current.delta = dt;
    current.model.update(dt);

    updateEarphones(current);
    app.render();
    draws += 1;
  }

  function animate(time) {
    animationFrame = 0;
    if (!current || !visible() || desired?.reduced) return;
    const elapsed = lastFrameTime === undefined ? FRAME_INTERVAL : time - lastFrameTime;
    if (elapsed >= FRAME_INTERVAL - 2) {
      lastFrameTime = time;
      draw(Math.min(MAX_DELTA_MS, elapsed));
    }
    animationFrame = requestAnimationFrame(animate);
  }

  function updateAnimation() {
    if (current && visible() && !desired?.reduced) {
      if (!animationFrame) animationFrame = requestAnimationFrame(animate);
    } else if (animationFrame) {
      cancelAnimationFrame(animationFrame);
      animationFrame = 0;
      lastFrameTime = undefined;
    }
  }

  function trimCache() {
    if (modelCache.size <= MAX_CACHED_MODELS) return;
    const protectedKeys = new Set();
    if (current) protectedKeys.add(modelKey(current.role, current.outfit));
    const entries = [...modelCache.entries()].sort((a, b) => a[1].lastUsed - b[1].lastUsed);
    for (const [key, entry] of entries) {
      if (modelCache.size <= MAX_CACHED_MODELS) break;
      if (protectedKeys.has(key)) continue;
      modelCache.delete(key);
      disposeEntry(entry);
    }
  }

  function disposeEntry(entry) {
    if (!entry || entry.disposed) return;
    entry.disposed = true;
    try {
      app?.stage?.removeChild(entry.model);
      entry.model.destroy({ children: true, texture: true, baseTexture: true });
    } catch (_) {}
  }

  function copyLiveState(from, to) {
    if (!from || !to) return;
    to.phase = from.phase;
    to.mouth = from.mouth;
    to.untilBlink = from.untilBlink;
    to.life = { ...from.life };
    to.gaze = { ...from.gaze };
    to.gazeTarget = { ...from.gazeTarget };
    to.hairSpring = { ...from.hairSpring };
    to.exprAgeMs = from.exprAgeMs || 0;
    to.quietMs = from.quietMs || 0;
  }

  /// Strictly enforces a SINGLE Live2DModel in `app.stage` (pixi-live2d-display ignores
  /// `model.alpha` in its Cubism WebGL shader, so multi-model staging always overlaps).
  function mountSingleModel(entry, roleChanged) {
    entry.lastUsed = performance.now();
    const prev = current;
    if (prev && prev !== entry && !roleChanged) {
      copyLiveState(prev, entry);
    } else if (roleChanged) {
      // Fresh character greets with bright open-eyed gaze instead of inheriting stale squint age.
      entry.exprAgeMs = desired?.speaking ? 0 : 2400;
      entry.quietMs = desired?.speaking ? 0 : 3400;
    }

    // Remove EVERY existing child before adding the new model -> 0% possibility of double-character overlap.
    app.stage.removeChildren();
    entry.model.alpha = 1;
    app.stage.addChild(entry.model);

    current = entry;
    ensureExpression(entry);
    applyCamera(entry, 0, true);
    draw(0);
    acknowledge();
    trimCache();
    scheduleSiblingPreload(entry);
  }

  function activateEntry(entry) {
    const targetKey = modelKey(entry.role, entry.outfit);
    if (pendingSwapKey === targetKey && swapTimer) return;
    cancelPendingSwap();
    const seq = transitionSeq;
    const prev = current;
    const roleChanged = Boolean(prev && prev.role !== entry.role);

    if (!prev || prev === entry || desired?.reduced || !stageRoot) {
      clearSwapClasses();
      if (stageRoot) stageRoot.classList.add("swap-instant");
      mountSingleModel(entry, roleChanged);
      if (stageRoot) {
        void stageRoot.offsetWidth;
        stageRoot.classList.remove("swap-instant");
      }
      return;
    }

    // Smooth GPU-composited 2-phase dissolve: fade out current cleanly -> swap at opacity 0 -> rise in new!
    const outClass = roleChanged ? "swap-out-role" : "swap-out-outfit";
    const inClass = roleChanged ? "swap-in-role" : "swap-in-outfit";
    const outMs = roleChanged ? SWAP_OUT_ROLE_MS : SWAP_OUT_OUTFIT_MS;

    pendingSwapKey = targetKey;
    clearSwapClasses();
    stageRoot.classList.add(outClass);

    swapTimer = setTimeout(() => {
      swapTimer = 0;
      pendingSwapKey = null;
      if (seq !== transitionSeq || entry.disposed || !desired?.active) {
        clearSwapClasses();
        return;
      }
      clearSwapClasses();
      stageRoot.classList.add(inClass);
      mountSingleModel(entry, roleChanged);
      // Force layout commit on the hidden enter keyframe, then trigger smooth GPU ease-in on next frame.
      void stageRoot.offsetWidth;
      enterFrame = requestAnimationFrame(() => {
        enterFrame = 0;
        if (seq !== transitionSeq) return;
        clearSwapClasses();
      });
    }, outMs);
  }

  function scheduleSiblingPreload(entry) {
    if (preloadTimer) {
      clearTimeout(preloadTimer);
      preloadTimer = 0;
    }
    if (desired?.reduced || !entry) return;
    const siblingOutfit = entry.outfit === "shihuku" ? "seihuku" : "shihuku";
    const key = modelKey(entry.role, siblingOutfit);
    if (modelCache.has(key) || loadingKey === key) return;
    preloadTimer = setTimeout(() => {
      preloadTimer = 0;
      if (!visible() || loadingKey || !current || current.role !== entry.role) return;
      preloadModel({ role: entry.role, outfit: siblingOutfit });
    }, 900);
  }

  async function buildEntry(target) {
    startRenderer();
    const { Live2DModel, MotionPreloadStrategy, MotionPriority } = window.PIXI.live2d;
    const model = await Live2DModel.from(`models/${target.role}/${target.role}_${target.outfit}.model3.json`, {
      autoUpdate: false,
      autoInteract: false,
      motionPreload: MotionPreloadStrategy.NONE,
    });

    // Lock the authored Idle pose seamlessly so pixi-live2d-display NEVER fades out
    // arms/shoulders or replays/stutters every 3.3s when the loop boundary arrives!
    const motionManager = model.internalModel.motionManager;
    const motion = await motionManager.loadMotion("Idle", 0);
    if (!motion) throw new Error("Live2D idle motion unavailable");
    motion.setIsLoop?.(true);
    motion.setIsLoopFadeIn?.(false);
    motion.setFadeInTime?.(0);
    motion.setFadeOutTime?.(0);
    await model.motion("Idle", 0, MotionPriority.IDLE);
    // Advance one micro-step so localBounds reflects the posed rig rather than unposed arms.
    model.update(1);

    const entry = {
      role: target.role,
      outfit: target.outfit,
      model,
      core: model.internalModel.coreModel,
      localBounds: model.getLocalBounds(),
      delta: 0,
      mouth: 0,
      phase: Math.random() * Math.PI * 2,
      untilBlink: 1400 + Math.random() * 1400,
      justDoubleBlinked: false,
      untilGaze: 1200 + Math.random() * 1600,
      gaze: { x: 0, y: 0 },
      gazeTarget: { x: 0, y: 0 },
      life: { ax: 0, ay: 0, az: 0, bx: 0, by: 0, bz: 0 },
      hairSpring: { pos: 0, vel: 0 },
      liveHead: { ax: 0, ay: 0, az: 0, breath: 0, bx: 0 },
      targetCue: null,
      targetExpr: null,
      expression: null,
      exprWeights: new Map(),
      exprAgeMs: 0,
      quietMs: 0,
      lastUsed: performance.now(),
      disposed: false,
    };

    model.internalModel.on("beforeModelUpdate", () => paintModel(entry));
    return entry;
  }

  async function preloadModel(target) {
    const key = modelKey(target.role, target.outfit);
    if (modelCache.has(key) || loadingKey) return;
    loadingKey = key;
    try {
      const entry = await buildEntry(target);
      if (graphicsLost || !desired?.active) {
        disposeEntry(entry);
        return;
      }
      modelCache.set(key, entry);
      trimCache();
    } catch (_) {
      // Background preload failures are non-fatal; foreground load handles retries.
    } finally {
      if (loadingKey === key) loadingKey = null;
      reconcile();
    }
  }

  function acknowledge() {
    if (!desired || presentedRequest === desired.request || !visible() || !sameModel(current, desired)) return;
    draw(desired.reduced ? 0 : 1);
    presentedRequest = desired.request;
    post("presented", presentedRequest);
  }

  function reconcile() {
    updateAnimation();
    if (!visible()) return;
    if (current) ensureExpression(current);
    if (sameModel(current, desired)) {
      if (pendingSwapKey) {
        cancelPendingSwap();
        clearSwapClasses();
      }
      acknowledge();
      updateEarphones(current);
      return;
    }

    const key = modelKey(desired.role, desired.outfit);
    if (modelCache.has(key)) {
      activateEntry(modelCache.get(key));
      updateAnimation();
      return;
    }

    if (loadingKey || failedRequest === desired.request) return;
    loadModel({ role: desired.role, outfit: desired.outfit });
  }

  async function loadModel(target) {
    const key = modelKey(target.role, target.outfit);
    loadingKey = key;
    let entry;
    try {
      const initialCue = Object.hasOwn(roles[target.role].expressions, desired?.expression)
        ? desired.expression
        : "neutral";
      const [built] = await Promise.all([
        buildEntry(target),
        loadExpressionData(target.role, initialCue),
      ]);
      entry = built;
      if (graphicsLost || !desired?.active) {
        disposeEntry(entry);
        return;
      }
      modelCache.set(key, entry);
      if (sameModel(target, desired)) {
        activateEntry(entry);
      } else {
        trimCache();
      }
    } catch (error) {
      console.warn("Call stage model:", error);
      if (entry) disposeEntry(entry);
      if (sameModel(target, desired) && desired?.active) {
        failedRequest = desired.request;
        post("failed", failedRequest);
      }
    } finally {
      if (loadingKey === key) loadingKey = null;
      reconcile();
    }
  }

  function update(snapshot) {
    if (!snapshot || !Object.hasOwn(roles, snapshot.role) || !outfits.has(snapshot.outfit)) return;
    if (!Number.isSafeInteger(snapshot.request) || snapshot.request < (desired?.request ?? 0)) return;
    const previous = desired;
    desired = {
      role: snapshot.role,
      outfit: snapshot.outfit,
      speaking: snapshot.speaking === true,
      level: Number.isFinite(snapshot.level) ? clamp(snapshot.level, 0, 1) : 0,
      expression: snapshot.expression,
      reduced: snapshot.reduced === true,
      active: snapshot.active === true,
      request: snapshot.request,
      music: snapshot.music === true,
      musicPlaying: snapshot.musicPlaying === true,
      activity: typeof snapshot.activity === "string" ? snapshot.activity : "listening",
      framing: typeof snapshot.framing === "string" ? snapshot.framing : "iphone",
    };

    if (stageRoot) {
      stageRoot.dataset.framing = desired.framing;
    }
    if (current && previous) {
      const reducedChanged = previous.reduced !== desired.reduced;
      const musicChanged = previous.music !== desired.music || previous.musicPlaying !== desired.musicPlaying;
      const framingChanged = previous.framing !== desired.framing;
      if (reducedChanged || musicChanged || (framingChanged && desired.reduced)) {
        if (desired.reduced) {
          ensureExpression(current);
          snapExpressionWeights(current);
          applyCamera(current, 0, true);
          draw(0);
        } else if (reducedChanged) {
          draw(1);
        } else {
          updateEarphones(current);
        }
      }
    }
    reconcile();
  }

  function inspect() {
    return {
      role: current?.role ?? null,
      outfit: current?.outfit ?? null,
      expression: current?.expression ?? null,
      mouth: current?.mouth ?? 0,
      animated: animationFrame !== 0,
      draws,
      width: app?.renderer.screen.width ?? 0,
      height: app?.renderer.screen.height ?? 0,
      music: Boolean(desired?.music),
      musicPlaying: Boolean(desired?.musicPlaying),
      framing: desired?.framing ?? "iphone",
      cached: modelCache.size,
    };
  }

  const observer = new ResizeObserver(() => {
    resize();
    reconcile();
  });
  observer.observe(document.documentElement);
  document.addEventListener("visibilitychange", () => {
    resize();
    reconcile();
  });
  canvas.addEventListener("webglcontextlost", () => {
    graphicsLost = true;
    updateAnimation();
    post("failed");
  });
  window.plaudeCallStage = Object.freeze({ update, inspect });
  post("ready");
})();
