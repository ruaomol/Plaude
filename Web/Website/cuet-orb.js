// Canvas port of SiriOrb.mark, OrbVoiceStroke and the voice portion of
// OrbUniforms.encodeStroke. The static clips are the Mac app's DuetMarkArt.
function createCuetOrb(button) {
  const ctx = button.querySelector("canvas").getContext("2d");
  const motion = matchMedia("(prefers-reduced-motion: reduce)");
  const dark = matchMedia("(prefers-color-scheme: dark)");
  const paths = new Map();
  const pressure = [0, 0, 0, 0];
  const { sin, cos, exp, PI } = Math;
  let clip = "idle", drive = 0, envelope = 0, body = 0, accent = 0;
  let elapsed = 0, phase = 0, speed = 0, index = -1;
  let visible = false, request = 0, last = 0, tiltX = 0, tiltY = 0;
  const step = (from, to, dt, rate) => from + (to - from) * (1 - exp(-rate * dt));

  function voice(dt, ink) {
    const speaking = clip === "speaking";
    const old = envelope;
    envelope = step(envelope, drive, dt, drive > envelope ? 72 : 20);
    body = step(body, drive, dt, 48);
    accent = step(accent, Math.max(0, envelope - old) * 2, dt, 64);
    const amp = Math.min(1, envelope + .28 * accent + .18 * body);
    const level = speaking ? envelope : amp;
    speed = step(speed, speaking ? .91 + level * .98 : .98 + envelope * .94, dt, 6);
    phase += speed * dt;
    for (let i = 0; i < 4; ++i) {
      pressure[i] = step(pressure[i], i ? pressure[i - 1] : envelope, dt, i ? 24 : 65);
    }
    // Render in units of the paper disc radius.
    ctx.scale(40, 40);
    ctx.beginPath();
    for (let i = 0; i <= 90; i++) {
      const a = 2 * PI * i / 90;
      let r = .36 + .0065 * sin(3*a + .65 + phase*.9) + .005 * cos(5*a - phase*.8);
      r += speaking
        ? .026 + .084*level + .024*level*cos(5*a - 1.9*phase)
        : .024 + .072*body + .052*amp + .022*(accent + amp*.5)*cos(3*a - phase*2.4);
      ctx.lineTo(r*cos(a), r*sin(a) + .012);
    }
    ctx.fillStyle = "#d97757";
    ctx.fill();
    ctx.strokeStyle = ink;
    ctx.lineCap = "round";
    let previous;
    for (let i = 0; i <= 48; i++) {
      const t = i / 48, x = 2*t - 1, e = 1 - x*x;
      const a = speaking ? 1 - t : t, b = 1 - a;
      const [p,q,r,s] = pressure;
      const weight = p*b*b*b + 3*q*a*b*b + 3*r*a*a*b + s*a*a*a;
      const signal = speaking
        ? (.105*level + .150*weight)*sin((3.9 + 1.5*level)*x + 4.8*phase)
          + (.042*level + .030*weight)*sin((6.6 + 1.1*level)*x - 3.6*phase + .90)
        : (.095*amp + .145*weight)*sin(x*(4.2 + 1.8*amp) - 5.2*phase)
          + (.036*accent + .028*body)*sin(x*(6.8 + 1.2*accent) - 3.6*phase + .75);
      const y = -.095*sin(3.85*x + .52) - .006 + .014*x + e**.72*signal;
      const point = [.595*x, y];
      if (previous) {
        ctx.lineWidth = 2 * (.040 + .010*weight*e + .005*sin(4.2*x - .25)) * (.72 + .28*e**.42);
        ctx.beginPath();
        ctx.moveTo(...previous);
        ctx.lineTo(...point);
        ctx.stroke();
      }
      previous = point;
    }
  }

  function draw(dt) {
    const still = motion.matches;
    const frames = DuetFrames[still ? "idle" : clip];
    const next = still ? 0 : Math.floor(elapsed / .083) % (frames?.length || 1);
    if (frames && next === index) return;
    index = next;
    const ink = dark.matches ? "#f5f4ef" : "#141413";
    ctx.setTransform(3, 0, 0, 3, 120, 120);
    ctx.clearRect(-40,-40,80,80);
    if (!still) ctx.translate(tiltX * 1.92, tiltY * 1.92);
    if (!frames) return voice(dt, ink);
    const pair = frames[index];
    if (!paths.has(pair)) paths.set(pair, pair.map(d => new Path2D(d)));
    const [dot, line] = paths.get(pair);
    ctx.fillStyle = "#d97757";
    ctx.fill(dot);
    ctx.fillStyle = ink;
    ctx.fill(line);
  }
  function tick(now) {
    // The first frame's timestamp can precede sync() in the same paint.
    const dt = Math.max(0, Math.min(.05, (now - last) / 1000));
    last = now;
    elapsed += dt;
    draw(dt);
    request = requestAnimationFrame(tick);
  }
  function sync() {
    cancelAnimationFrame(request);
    last = performance.now();
    index = -1;
    draw(0);
    if (visible && !document.hidden && !motion.matches) request = requestAnimationFrame(tick);
  }
  new IntersectionObserver(([entry]) => { visible = entry.isIntersecting; sync(); }).observe(button);
  document.addEventListener("visibilitychange", sync);
  motion.addEventListener("change", sync);
  dark.addEventListener("change", sync);
  button.addEventListener("pointermove", e => {
    const rect = button.getBoundingClientRect();
    tiltX = Math.max(-1, Math.min(1, 2*(e.clientX - rect.left)/rect.width - 1));
    tiltY = Math.max(-1, Math.min(1, 2*(e.clientY - rect.top)/rect.height - 1));
    index = -1;
  });
  button.addEventListener("pointerleave", () => { tiltX = tiltY = 0; index = -1; });
  sync();
  return {
    set(state) {
      clip = state;
      elapsed = 0;
      index = -1;
      button.dataset.state = state;
      draw(0);
    },
    level(value) { drive = value; },
  };
}
