// Reproduce the pinned Coopanion phonemizer and audio-bank conversion locally.
// Normal app builds use the checked-in output and never download a runtime.
import { mkdir, readFile, writeFile, copyFile, readdir } from 'node:fs/promises';
import { gunzipSync } from 'node:zlib';
import { createHash } from 'node:crypto';
import { execFileSync } from 'node:child_process';
import { build } from '../Web/ChatSurface/node_modules/esbuild/lib/main.js';
const root = new URL('../', import.meta.url).pathname;
const upstream = root + 'References/coopanion-upstream/';
const pkg = upstream + 'packages/cortico-world-desktop-pet/';
const output = root + 'Resources/Companion/';
await mkdir(output + 'data', { recursive: true });
await mkdir(output + 'Source', { recursive: true });
const sources = [];
for (const name of await readdir(pkg + 'src/speech')) {
  if (!name.endsWith('.ts')) continue;
  await copyFile(pkg + 'src/speech/' + name, output + 'Source/' + name);
  sources.push('src/speech/' + name);
}
for (const name of ['zh.json', 'en.tsv.gz', 'ja-ipadic.tsv.gz', 'ja-unihan.tsv.gz']) {
  const bytes = await readFile(pkg + 'src/speech/data/' + name);
  await writeFile(output + 'data/' + name.replace(/\.gz$/, ''), name.endsWith('.gz') ? gunzipSync(bytes) : bytes);
  sources.push('src/speech/data/' + name);
}
for (const name of ['CMUDICT-LICENSE', 'IPADIC-COPYING', 'UNICODE-LICENSE']) await copyFile(pkg + 'src/speech/data/' + name, output + name);
await copyFile(pkg + 'web/speech/zh.json', output + 'bank.json');
await copyFile(upstream + 'LICENSE', output + 'UPSTREAM-LICENSE');
await copyFile(pkg + 'THIRD_PARTY_NOTICES.md', output + 'THIRD_PARTY_NOTICES.md');
await copyFile(pkg + 'web/speech.js', output + 'Source/speech.js');
await copyFile(pkg + 'web/sound.js', output + 'Source/sound.js');
await build({
  stdin: { contents: `import {SpeechText} from '${pkg}src/speech/index.ts'; let speech; export function units(text, language) { speech ??= new SpeechText('data','bank.json'); return speech.units(text, language); }`, resolveDir: root },
  bundle: true, format: 'iife', globalName: 'ClawdPhonemes', platform: 'neutral', target: 'es2020',
  outfile: output + 'phonemes.js', banner: { js: '/* Coopanion 04ce022 / AGPL-3.0-or-later. See UPSTREAM-LICENSE and Source/. Native JavaScriptCore adapter. */' },
  plugins: [{ name: 'native-data', setup(builder) {
    builder.onResolve({ filter: /^node:(fs|zlib|path)$/ }, a => ({ path: a.path, namespace: 'native-data' }));
    builder.onLoad({ filter: /.*/, namespace: 'native-data' }, a => ({ contents: a.path === 'node:fs'
      ? 'export function readFileSync(path) { return globalThis.clawdReadSpeechData(path); }'
      : a.path === 'node:zlib' ? 'export function gunzipSync(value) { return value; }'
      : 'export function join(...parts) { return parts.join("/"); }' }));
  } }],
});
execFileSync('/opt/homebrew/bin/ffmpeg', ['-hide_banner','-loglevel','error','-y','-i',pkg+'web/speech/zh.ogg','-ac','1','-ar','22050','-c:a','pcm_s16le',output+'voice.caf']);
sources.push('web/speech/zh.ogg', 'web/speech/zh.json', 'web/speech.js', 'web/sound.js');
const records = await Promise.all(sources.map(async path => ({ path, sha256: createHash('sha256').update(await readFile(pkg + path)).digest('hex') })));
async function inventory(dir, prefix = '') {
  const files = {};
  for (const item of await readdir(dir, { withFileTypes: true })) {
    const name = prefix+item.name;
    if (item.isDirectory()) Object.assign(files, await inventory(dir+item.name+'/', name+'/'));
    else if (name !== 'UPSTREAM.json') files[name] = createHash('sha256').update(await readFile(dir+item.name)).digest('hex');
  }
  return files;
}
await writeFile(output + 'UPSTREAM.json', JSON.stringify({ repository: 'https://github.com/Pal-AI-Lab/Coopanion', revision: '04ce022a8c1e96e6053d9cbbe8f6dc555aa93f33', license: 'AGPL-3.0-or-later', conversion: 'Original Ogg bank decoded to mono 22050 Hz PCM16 CAF; original syllable offsets retained. Dictionaries decompressed, phonemizer bundled without algorithm changes.', sources: records, files: await inventory(output) }, null, 2) + '\n');
console.log('Vendored pinned phonemizer, 407-unit bank, pronunciation dictionaries and notices.');
