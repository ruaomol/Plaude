// Secondary motion: what hangs off the block lags behind it. A hat that jiggles and arms that trail, on bounded springs,
// driven by the kit's horizontal swing, and kicked by a poke or a landing.
import { clamp } from './moves.js';

export function createSecondary(config) {
  const hat = { x: 0, v: 0, c: config.hat }, arm = { x: 0, v: 0, c: config.arm };
  const spring = (s, target, dt) => {
    const h = Math.min(dt, .05) / 4;
    for (let i = 0; i < 4; i++) { s.v += ((target - s.x) * s.c.k - s.v * s.c.damping) * h; s.x = clamp(s.x + s.v * h, -s.c.limit, s.c.limit); }
  };
  return {
    impulse(dir = 1) { hat.v += dir * config.hat.impulse; arm.v += dir * config.arm.impulse; },
    step(o, dt) {
      const swing = clamp((o.swing || 0) / 26, -1.6, 1.6);
      spring(hat, config.hat.swing * swing + config.hat.idle * Math.sin(o.t * 1.7) + (o.mode === 'air' ? config.hat.air : 0), dt);
      spring(arm, config.arm.swing * swing, dt);
    },
    values: () => ({ hat: hat.x, arm: arm.x }),
  };
}
