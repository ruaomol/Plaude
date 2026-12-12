import fs from 'node:fs';
import path from 'node:path';
import crypto from 'node:crypto';
import {ACCESSORIES} from './bot-appearance-model.mjs';

const source = new URL('../../Resources/Reference/ClawdRig/', import.meta.url);
const sourceSHA256 = '7c21d75fbc798b3d0cc4d17f1b785ba711aea748735f5e45e2bee1b4f2728a2c';
const provenance = ['LICENSE', 'LICENSE-ClaudeAnimationBase', 'README.md', 'SOURCE.json', 'UPSTREAM.json'];
const rig = ['model.json', 'figure.json', 'figure.js', 'clean-sources.js', 'effects.js', 'effect-policy.js', 'expressions.js', 'moves.js', 'secondary.js'];
const read = file => fs.readFileSync(new URL(file, source));
const sha256 = bytes => crypto.createHash('sha256').update(bytes).digest('hex');

export function botClawdFiles() {
 const model = JSON.parse(read('model.json'));
 const options = Object.keys(ACCESSORIES);
 if (model.hats.length !== options.length - 1 || model.hats.some(id => !Object.hasOwn(ACCESSORIES, id))) {
  throw Error('Bot Clawd source and appearance picker disagree');
 }
 const textures = new Set();
 for (const [name, {frames, boxes}] of Object.entries(model.part_registration)) {
  if (!/^[a-zA-Z0-9-]+$/.test(name) || boxes.length !== frames) throw Error('Invalid Clawd registration: ' + name);
  for (let frame = 0; frame < frames; frame++) textures.add(`tex/${name.toLowerCase()}${frames > 1 ? '.' + frame : ''}.png`);
 }
 const images = [...textures, ...options.map(id => `thumbs/${id}.png`)];
 const files = [...provenance, ...rig, ...images].sort().map(file => ({file, sha256: sha256(read(file))}));
 const digest = sha256(JSON.stringify(files));
 if (digest !== sourceSHA256) throw Error('Bot Clawd 1.0.1 input changed: ' + digest);
 return {files, digest, packaged: [...provenance, ...images].sort()};
}

export function copyBotClawd(reference, {files, digest, packaged}) {
 const root = path.join(reference, 'bot-clawd');
 for (const file of packaged) {
  const target = path.join(root, file);
  fs.mkdirSync(path.dirname(target), {recursive: true});
  fs.copyFileSync(new URL(file, source), target);
 }
 fs.writeFileSync(path.join(root, 'manifest.json'), JSON.stringify({
  version: '1.0.1', sourceSHA256: digest, packaged: files.filter(entry => packaged.includes(entry.file)),
 }, null, 2) + '\n');
}
