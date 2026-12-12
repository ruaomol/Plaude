// Loads the painted parts. The host's sandbox only hands images out through opts.loadImage, so each one is read into a
// data URL once, the way the reference pack does it, and SVG <image>s are built from those.
const cache = new Map();   // one page load; reset or a second mount never re-encodes unchanged art

export const partFile = (name, frames, i) => frames > 1 ? `tex/${name}.${i}.png` : `tex/${name}.png`;

export async function loadParts(registration, base, opts) {
  const asset = opts.asset || (p => new URL(p, base));
  const load = opts.loadImage || (url => new Promise((ok, bad) => { const im = new Image(); im.onload = () => ok(im); im.onerror = bad; im.src = url; }));
  const out = {};
  await Promise.all(Object.entries(registration).flatMap(([name, { frames, boxes }]) => Array.from({ length: frames }, async (_, i) => {
    const url = asset(partFile(name, frames, i)), key = String(url);
    if (!cache.has(key)) {
      const im = await load(url), c = document.createElement('canvas');
      c.width = im.naturalWidth || im.width; c.height = im.naturalHeight || im.height;
      c.getContext('2d').drawImage(im, 0, 0);
      cache.set(key, c.toDataURL('image/png'));
    }
    (out[name] ??= { frames, boxes, urls: [] }).urls[i] = cache.get(key);
  })));
  return out;
}
