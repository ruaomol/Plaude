/* Unmodified VoiceClock from Pal-AI-Lab/Coopanion, AGPL-3.0-or-later.
 * Revision 04ce022a8c1e96e6053d9cbbe8f6dc555aa93f33, web/speech.js.
 * Full license: Resources/Companion/UPSTREAM-LICENSE. */
const MAX_LAG = 1;
const VOICE_GAP = {
  ',': .14, '，': .14, '、': .14, ';': .2, '；': .2, ':': .2, '：': .2,
  '.': .45, '。': .45, '!': .5, '！': .5, '?': .5, '？': .5, '…': .3, '~': .1, '～': .1,
};
class VoiceClock {
  constructor() { this.reset(0); }
  reset(now) { this.last = -Infinity; this.end = now; this.free = now; this.gap = 0; }
  /** A pause mark revealed: the next unit starts no sooner than this mark's silence after the voice ends. */
  mark(ch) { this.gap += VOICE_GAP[ch] ?? 0; this.free = this.end + this.gap; }
  /** The start of a unit `len` seconds long, or null to drop it; `final` = among its phrase's last two. */
  place(now, { weak, final }, unitsPerSecond, len) {
    const t = Math.max(now, this.last + 1 / unitsPerSecond, this.free);
    const lag = t - now;
    if (!final && (lag > 2 * MAX_LAG || (lag > MAX_LAG && weak))) return null;
    this.last = t; this.end = Math.max(this.end, t + len); this.gap = 0;
    return t;
  }
}

