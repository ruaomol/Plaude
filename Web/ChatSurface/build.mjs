import {buildPots,potsBrowser} from "./build-pots.mjs";
import fs from 'node:fs';
import path from 'node:path';
import {fileURLToPath} from 'node:url';
import os from 'node:os';
import crypto from 'node:crypto';
import {spawnSync} from 'node:child_process';
import { parse } from '@babel/parser';
import { build } from 'esbuild';
import {closure} from '../../Scripts/inspect-renderer-closure.mjs';
import {prepareRendererReference} from './build-renderer-reference.mjs';
import {prepareDecisionReference} from './build-decision-reference.mjs';
import {prepareCodeReference} from './build-code-reference.mjs';
import {prepareDesktopReference,copyDesktopReference,desktopVersion} from './build-desktop-reference.mjs';
import {verifyReferenceArchive} from '../../Scripts/verify-reference-assets.mjs';
import {intelligentPlugin,verifyIntelligentSource} from './intelligent-ui/build.mjs';
import {parseHTML} from 'linkedom';
import {verifyOrbSource} from './orb-source.mjs';
import {verifyCoopanionSource,coopanionPlugin,hoverStyles} from './coopanion-source.mjs';
import {botAliases,verifyBotSource} from './bot-source.mjs';
import {botClawdFiles,copyBotClawd} from './build-bot-clawd.mjs';
import {prepareBotOperationReference} from './build-bot-operation-reference.mjs';
import {prepareCodexTranscriptReference} from './build-codex-transcript-reference.mjs';
import {prepareBotVoiceReference} from './build-bot-voice-reference.mjs';
import {copyCreativeLibrary} from './build-creative-library.mjs';
import {copyPromptLibrary,verifyPromptWallSource} from './build-prompt-library.mjs';
import {verifyCreativeArt} from './build-creative-art.mjs';
import {copyAntigravityFileAssets} from './antigravity-file-assets.mjs';
import {isPublicEdition,omitInspirationSurfaces} from './public-edition.mjs';

const entry = fileURLToPath(import.meta.url);
const base = path.dirname(entry);
const publicEdition = isPublicEdition(path.resolve(base,'../../Resources'));
const duetSource=path.resolve(base,'../../Resources/Reference/DuetReact');
const duetManifest=JSON.parse(fs.readFileSync(path.join(duetSource,'SOURCE.json'),'utf8'));
if (crypto.createHash('sha256').update(fs.readFileSync(path.join(duetSource,'main-channel-mark.mjs'))).digest('hex')!==duetManifest.sha256)
  throw new Error('Duet sidebar source differs from its snapshot');
if(process.env.PLAUDE_RENDERER_BUILD_PARENT!==String(process.ppid)){
  const result=spawnSync('python3',[path.resolve(base,'../../Scripts/with-renderer-build-lock.py'),'--',process.execPath,...process.execArgv,entry],{stdio:'inherit'});
  if(result.error)throw result.error;
  process.exit(result.status??1);
}
fs.mkdirSync(path.resolve(base,'../../Artifacts/rea'),{recursive:true});
const intelligentSource=verifyIntelligentSource();
const orbSourceManifest=verifyOrbSource();
const coopanionManifest=verifyCoopanionSource();
const botClawd=botClawdFiles();
const referenceRoot=path.resolve(base,'../../Resources/Reference/ClaudeUI');
verifyReferenceArchive(referenceRoot);
const assets=path.join(referenceRoot,'assets/v1');
const referenceRuntime=path.join(referenceRoot,'runtime');
const cache = process.env.PLAUDE_REFERENCE_CACHE || path.resolve(base,'../../.build/ReferenceCache');
const output = path.resolve(base, '../../.build/ChatSurface');
fs.mkdirSync(cache, { recursive: true }); fs.mkdirSync(output, { recursive: true });
await buildPots({base});
if (publicEdition) {
  // Discard maps from earlier builds so they cannot enter the public bundle.
  for (const file of fs.readdirSync(output,{recursive:true})) {
    if (file.endsWith('.js.map') || file.endsWith('.css.map')) fs.rmSync(path.join(output,file),{force:true});
  }
  // The same directory can hold previous build results. Retire only the
  // known generated media paths before making the public graph.
  for(const name of ['creative','prompts'])fs.rmSync(path.join(output,name),{recursive:true,force:true});
} else {
  copyCreativeLibrary({output});
  copyPromptLibrary({output});
  verifyPromptWallSource();
  verifyCreativeArt();
}
const manifest = { referenceVersion: '2.42304.2', files: [] };
function retain(file, destination = 'assets/v1/' + file) {
  const original = path.join(assets, file), target = path.join(cache, destination);
  if (!fs.existsSync(original)) throw Error('Missing reference asset: ' + original);
  fs.mkdirSync(path.dirname(target), { recursive: true }); fs.copyFileSync(original, target);
  manifest.files.push({ file, destination, sha256: crypto.createHash('sha256').update(fs.readFileSync(target)).digest('hex') });
  return fs.readFileSync(target, 'utf8');
}
const css = retain('c6a992d55-sXiDGMFQ.css');
retain('c6a73f447-LaXKuzWp.css'); retain('cc1aae219-DtZTxCKj.css');
retain('shared-styles-Bl9zqrv-.css');
for (const match of css.matchAll(/url\((?:"|')?\/assets\/v1\/([^)'"\s]+)(?:"|')?\)/g)) {
  if (/\.(woff2?|ttf)$/.test(match[1])) retain(match[1]);
}
const typography=referenceRuntime;
for (const name of ['anthropicons-variable.woff2', 'anthropicons-glyphs.json']) {
  fs.copyFileSync(path.join(typography, name), path.join(cache, name));
}
const motion=referenceRuntime;
fs.cpSync(path.join(motion,'motion'), path.join(cache, 'motion'), { recursive: true });
fs.copyFileSync(path.join(motion, 'official-spark.svg'), path.join(cache, 'official-spark.svg'));
fs.copyFileSync(path.join(motion,'tickle.svg'), path.join(cache, 'tickle.svg'));
fs.copyFileSync(path.resolve(base,'../../Resources/Clawd/clawd-mini-idle.svg'),path.join(cache,'clawd-mini-idle.svg'));

// Rebind only external services. The actual shipped Sheet Card, type table,
// paper geometry and all per-type animation declarations are kept verbatim.
const source = retain('c495924da-BEb2r6AA.js', 'sources/sheet-original.mjs');
const tree = parse(source, { sourceType: 'module' });
const imports = tree.program.body.filter(n => n.type === 'ImportDeclaration');
const bindings = {
  e: 'Fragment', t: 'jsxs', n: 'jsx', r: 'cx', i: 'ArtifactType', a: 'Icon', o: 'glyphForExtension',
  s: 'mergeClasses', c: 'FileSubtitle', l: 'Separator', u: 'FileTitle', d: 'cardState', f: 'CardOpenButton', p: 'sheetMaterial', m: 'sheetRounding'
};
const declarations = imports.flatMap(n => n.specifiers).map(n => `${bindings[n.local.name] || (()=>{throw Error('Unknown reference binding '+n.local.name)})()} as ${n.local.name}`);
let body = source; for (const n of [...imports].reverse()) body = body.slice(0, n.start) + body.slice(n.end);
const generated = path.join(cache, 'sources/sheet-adapted.mjs');
fs.writeFileSync(generated, `import {${declarations.join(',')}} from ${JSON.stringify(path.join(base,'reference-compat.jsx'))};\n` + body);
// Use the actual installed CommonMark/micromark parser and desktop literal
// human parser. Only host services (navigation, context, telemetry) are rebound.
const markdownFile='vendor-markdown-g03xKyml.js';
let markdownSource=retain(markdownFile,'sources/'+markdownFile);
markdownSource=markdownSource.replace('from"./vendor-frame-DfPJ1QmD.js"','from'+JSON.stringify(path.join(base,'reference-parser-runtime.mjs')));
fs.writeFileSync(path.join(cache,'sources/markdown.mjs'),markdownSource);
retain('rolldown-runtime-C3OYiQ02.js','sources/rolldown-runtime-C3OYiQ02.js');
const evidence=[];
function extract(file,roots,hostBindings,header,footer,name){
  retain(file,'sources/'+file);
  const result=closure(file,roots,hostBindings,assets);
  if(roots.some(name=>!result.declarations.some(d=>d.name===name)))throw Error('Reference declaration not found: '+file+' '+roots.join(','));
  evidence.push({file,roots,sha256:crypto.createHash('sha256').update(result.source).digest('hex'),spans:result.declarations.map(({name,start,end})=>({name,start,end})),imports:result.imports,hostBindings});
  const target=path.join(cache,'sources/'+name+'.mjs');
  fs.writeFileSync(target,header+'\n'+result.declarations.map(x=>x.code).join('\n')+'\n'+footer);
  return target;
}
extract('c851b27a8-CVHvij9b.js',['h'],[], 'import {K as l} from "./markdown.mjs";','export {h as compactLists};','lists');
extract('ce8acc63b-CI79c6E0.js',['r'],[], 'import {a as e} from "./markdown.mjs";','export {r as breaks};','breaks');
const renderer=prepareRendererReference({assets,cache,base,retain,evidence});
const sidebarAliases=renderer.aliases;
// The original distribution has no Simplified Chinese catalogue. Keep this
// project's locale complete for every imported renderer message, including the
// separate CDS label context, instead of silently falling back to English.
const chinese=JSON.parse(fs.readFileSync(path.join(base,'zh-CN.json'),'utf8'));
const interfaceMessages=new Set();
for(const name of fs.readdirSync(path.join(cache,'sources')).filter(name=>/^(renderer-|sidebar-).*\.mjs$/.test(name))){
  const text=fs.readFileSync(path.join(cache,'sources',name),'utf8');
  for(const match of text.matchAll(/defaultMessage:"((?:\\.|[^"])*)"/g))interfaceMessages.add(JSON.parse('"'+match[1]+'"'));
}
const missing=[...interfaceMessages].filter(message=>!Object.hasOwn(chinese,message));
if(missing.length)throw Error('Untranslated reference UI: '+missing.join(', '));
fs.writeFileSync(path.resolve(base,'../../Artifacts/rea/localization-coverage.json'),JSON.stringify({locale:'zh-CN',messages:[...interfaceMessages].sort(),missing},null,2));
fs.writeFileSync(path.resolve(base,'../../Artifacts/rea/renderer-source-ranges.json'),JSON.stringify(evidence,null,2));

const alias={'framer-motion':fileURLToPath(import.meta.resolve('framer-motion')),'@reference/sheet':generated,'@reference/markdown':path.join(cache,'sources/markdown.mjs'),'@reference/lists':path.join(cache,'sources/lists.mjs'),'@reference/breaks':path.join(cache,'sources/breaks.mjs'),'@reference/glyphs':path.join(cache,'anthropicons-glyphs.json'),'@reference/motion':path.join(cache,'motion/manifest.json')};
Object.assign(alias,sidebarAliases);
Object.assign(alias,botAliases(base));
Object.assign(alias,prepareBotOperationReference({base,cache,output}));
Object.assign(alias,prepareCodexTranscriptReference({base,cache,output}));
Object.assign(alias,prepareBotVoiceReference({base,cache,output}));
Object.assign(alias,prepareCodeReference({base,cache,evidence}));
Object.assign(alias,prepareDecisionReference({base,output,cache,referenceRoot:path.join(cache,'code-controls-reference')}));
const desktopAliases=prepareDesktopReference({base,output,cache,referenceRoot:path.join(cache,'desktop-controls-reference')});
Object.assign(alias,desktopAliases);
manifest.files.push({file:'code-prose.css',destination:'assets/v1/code-prose.css',sha256:crypto.createHash('sha256').update(fs.readFileSync(path.join(cache,'assets/v1/code-prose.css'))).digest('hex')});
fs.writeFileSync(path.join(cache,'lazy-modules.json'),JSON.stringify(renderer.lazyFiles));
await build({entryPoints:[renderer.jsxEntry],outfile:path.join(cache,'assets/v1/renderer-jsx.mjs'),bundle:true,format:'esm',minify:true,nodePaths:[path.join(base,'node_modules')],define:{'process.env.NODE_ENV':'"production"'}});
manifest.files=manifest.files.map(entry=>({...entry,originalSha256:entry.sha256,sha256:crypto.createHash('sha256').update(fs.readFileSync(path.join(cache,entry.destination))).digest('hex')}));
fs.writeFileSync(path.join(cache,'manifest.json'),JSON.stringify(manifest,null,2));
const shared={external:['plaude-chat:*'],bundle:true,jsx:'automatic',plugins:[intelligentPlugin,potsBrowser],loader:{'.svg':'text'},define:{'process.env.NODE_ENV':'"production"'},alias,nodePaths:[path.join(base,'node_modules')]};
await build({...shared,entryPoints:[path.join(base,'bot-voice.jsx')],outfile:path.join(output,'bot-voice.js'),minify:true,target:'safari17'});
await build({...shared,entryPoints:[path.join(base,'bot-operation.jsx')],outfile:path.join(output,'bot-operation.js'),minify:true,target:'safari17'});
fs.copyFileSync(path.join(base,'bot-operation.css'),path.join(output,'bot-operation.css'));
await build({entryPoints:[path.join(base,'bot-character.mjs')],outfile:path.join(output,'bot-character.js'),bundle:true,format:'iife',globalName:'PlaudeBot',minify:true,target:'safari17'});
await build({...shared,entryPoints:[path.join(base,'bot-appearance.jsx')],outfile:path.join(output,'bot-appearance.js'),minify:true,target:'safari17'});
fs.copyFileSync(path.join(base,'bot-appearance.css'),path.join(output,'bot-appearance.css'));
await build({...shared,entryPoints:[path.join(base,'bot-inspector.jsx')],outfile:path.join(output,'bot-inspector.js'),minify:true,target:'safari17'});
{
 const fonts=path.resolve(base,'../../Resources/Reference/ClaudeUI/runtime');
 const face=(name,file)=>`@font-face{font-family:${name};src:url(data:font/woff2;base64,${fs.readFileSync(file).toString('base64')}) format('woff2');font-weight:100 900;font-display:swap}\n`;
 fs.writeFileSync(path.join(output,'bot-inspector.css'),face('Anthropic',path.join(fonts,'native/Typography/AnthropicSans-Roman-Variable-DDVos-BJ.woff2'))+face('Anthropicons',path.join(fonts,'anthropicons-variable.woff2'))+fs.readFileSync(path.join(base,'bot-inspector.css'),'utf8'));
 fs.copyFileSync(path.join(cache,'grok-inspector/source-closure.json'),path.join(output,'bot-inspector-source.json'));
}
await build({...shared,entryPoints:[path.join(base,'main.jsx')],outfile:path.join(output,'chat.js'),minify:true,sourcemap:!publicEdition,target:'safari17'});
await build({...shared,entryPoints:[path.join(base,'controls.jsx')],outfile:path.join(output,'controls.js'),minify:true,sourcemap:!publicEdition,target:'safari17'});
await build({...shared,entryPoints:[path.join(base,'companion-transcript.jsx')],outfile:path.join(output,'companion.js'),minify:true,sourcemap:!publicEdition,target:'safari17'});
await build({...shared,entryPoints:[path.join(base,'bot-room.jsx')],outfile:path.join(output,'bot-room.js'),minify:true,sourcemap:!publicEdition,target:'safari17'});
await build({...shared,entryPoints:[path.join(base,'bot-conversation.jsx')],outfile:path.join(output,'bot-chat.js'),minify:true,sourcemap:!publicEdition,target:'safari17'});
fs.writeFileSync(path.join(output,'bot-thread.css'),['bot-thread.css','bot-call-record.css'].map(file=>fs.readFileSync(path.join(base,file),'utf8')).join('\n'));
for(const retired of ['bot-working.svg','bot-avatar.svg','orb-computer.mjs','orb-computer.SOURCE.json'])fs.rmSync(path.join(output,retired),{force:true});
fs.writeFileSync(path.join(output,'bot-room.html'),fs.readFileSync(path.join(base,'index.html'),'utf8').replace('surface/chat.js','surface/bot-room.js').replace('</head>','<link rel="stylesheet" href="plaude-chat://surface/bot-thread.css"></head>'));
fs.writeFileSync(path.join(output,'bot-chat.html'),fs.readFileSync(path.join(base,'index.html'),'utf8').replace('surface/chat.js','surface/bot-chat.js').replace('</head>','<link rel="stylesheet" href="plaude-chat://surface/bot-thread.css"></head>'));
fs.rmSync(path.join(output,'bot-room.css'),{force:true});
fs.writeFileSync(path.join(output,'bot-source.json'),JSON.stringify(verifyBotSource(),null,2)+'\n');
fs.writeFileSync(path.join(output,'companion.html'),fs.readFileSync(path.join(base,'index.html'),'utf8').replace('surface/chat.js','surface/companion.js').replace('</head>','<link rel="stylesheet" href="plaude-chat://surface/companion.css"></head>'));
fs.copyFileSync(path.join(base,'companion.css'),path.join(output,'companion.css'));
fs.writeFileSync(path.join(output,'companion-source.json'),JSON.stringify(orbSourceManifest,null,2)+'\n');
const orbSource=path.resolve(base,'../../Resources/Companion/OrbCordis/Source');
await build({entryPoints:[path.join(orbSource,'lasso-geometry.ts')],outfile:path.join(output,'companion-lasso.js'),bundle:true,format:'iife',globalName:'ClawdLasso',target:'safari17'});
await build({entryPoints:[path.join(orbSource,'overlay-geometry.ts')],outfile:path.join(output,'companion-geometry.js'),bundle:true,format:'iife',globalName:'ClawdOverlay',target:'safari17'});
await build({entryPoints:[path.join(base,'orb-selection.mjs')],outfile:path.join(output,'companion-selection.js'),bundle:true,format:'iife',globalName:'ClawdSelection',target:'safari17',define:{'process.platform':'"darwin"'},plugins:[{name:'orb-native-selection-ports',setup(builder){
 builder.onResolve({filter:/^(?:@dsh-orb\/native-selection|node:child_process)$/},args=>({path:args.path,namespace:'orb-native-ports'}));
 builder.onLoad({filter:/.*/,namespace:'orb-native-ports'},()=>({contents:'export function startSelectionMonitor(){throw Error("Native selection starter required")};export const accessibilityTrusted=()=>false,promptAccessibility=()=>false;export function spawn(){throw Error("Native URL port required")}',loader:'js'}));
}}]});
await build({entryPoints:[path.join(base,'coopanion-motion.mjs')],outfile:path.join(output,'companion-motion.js'),bundle:true,format:'iife',globalName:'ClawdCoopanion',plugins:[coopanionPlugin()],target:'safari17'});
await build({entryPoints:[path.join(base,'coopanion-hover.mjs')],outfile:path.join(output,'pet-tools.js'),bundle:true,format:'iife',plugins:[coopanionPlugin()],target:'safari17'});
fs.writeFileSync(path.join(output,'pet-tools.css'),hoverStyles()+'\n'+fs.readFileSync(path.join(base,'coopanion-hover.css'),'utf8'));
fs.writeFileSync(path.join(output,'pet-tools.html'),`<!doctype html><html><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><meta http-equiv="Content-Security-Policy" content="default-src 'none'; script-src plaude-chat:; style-src plaude-chat: 'unsafe-inline'; font-src plaude-chat:; connect-src 'none'; frame-src 'none'; object-src 'none'; base-uri 'none'"><link rel="stylesheet" href="plaude-chat://surface/pet-tools.css"></head><body><div id="tools" class="tools" hidden></div><script src="plaude-chat://surface/pet-tools.js"></script></body></html>`);
fs.writeFileSync(path.join(output,'coopanion-source.json'),JSON.stringify(coopanionManifest,null,2)+'\n');
fs.writeFileSync(path.join(output,'controls.html'),fs.readFileSync(path.join(base,'index.html'),'utf8').replace('surface/chat.css','surface/sidebar.css').replace('surface/chat.js','surface/controls.js'));
await build({...shared,entryPoints:[path.join(base,'sidebar.jsx')],outfile:path.join(output,'sidebar.js'),minify:true,sourcemap:!publicEdition,target:'safari17'});
fs.writeFileSync(path.join(output,'sidebar.html'),fs.readFileSync(path.join(base,'index.html'),'utf8').replace('surface/chat.css','surface/sidebar.css').replace('surface/chat.js','surface/sidebar.js'));
fs.copyFileSync(path.join(base,'sidebar.css'),path.join(output,'sidebar.css'));
fs.appendFileSync(path.join(output,'sidebar.css'),'\n'+fs.readFileSync(path.join(base,'provider-mark.css'),'utf8'));
fs.appendFileSync(path.join(output,'sidebar.css'),'\n'+fs.readFileSync(path.join(base,'antigravity-permissions.css'),'utf8'));
fs.appendFileSync(path.join(output,'sidebar.css'),'\n'+fs.readFileSync(path.join(base,'codex-permissions.css'),'utf8'));
// Tests execute the same reference parser module used by the production view.
await build({...shared,alias:{...alias,'react-dom/server.browser':'react-dom/server.node'},entryPoints:[path.join(base,'tests/reference-entry.jsx')],outfile:path.resolve(base,'../../.build/ChatSurfaceTests/reference-markdown.mjs'),platform:'node',format:'esm',target:'node22',banner:{js:"import {createRequire} from 'node:module';const require=createRequire(import.meta.url);"}});
// The Pi guide is generated from the very same adapted library that ships
// in chat.js. It is loaded on demand by Pi, never a separate model backend.
const intelligentModule=path.resolve(base,'../../.build/ChatSurfaceTests/intelligent-library.mjs');
await build({...shared,entryPoints:[path.join(base,'intelligent-ui/library.jsx')],outfile:intelligentModule,platform:'node',format:'esm',target:'node22',banner:{js:"import {createRequire} from 'node:module';const require=createRequire(import.meta.url);"}});
process.env.OPENUI_TELEMETRY_DISABLED='1';
// The reference CommonMark decoder creates an inert element at module load.
const previousDocument=globalThis.document;
globalThis.document??=parseHTML('<!doctype html><html><body></body></html>').document;
const {library:intelligentLibrary,promptOptions}=await import(intelligentModule+'?build='+Date.now());
const guide=intelligentLibrary.prompt(promptOptions);
if(previousDocument===undefined)delete globalThis.document;
fs.writeFileSync(path.resolve(base,'../../Resources/RuntimeBridge/intelligent-ui-guide.txt'),guide+'\n');
fs.writeFileSync(path.join(output,'intelligent-ui-source.json'),JSON.stringify({repository:intelligentSource.repository,commit:intelligentSource.commit,components:Object.keys(intelligentLibrary.components),functions:Object.keys(intelligentLibrary.functions),guideSHA256:crypto.createHash('sha256').update(guide+'\n').digest('hex')},null,2)+'\n');
for (const file of ['index.html', 'chat.css', 'bot-collaboration.css']) fs.copyFileSync(path.join(base, file), path.join(output, file));
fs.appendFileSync(path.join(output,'chat.css'),'\n'+fs.readFileSync(path.join(base,'bot-call-record.css'),'utf8'));
fs.appendFileSync(path.join(output,'chat.css'),'\n'+fs.readFileSync(path.join(base,'provider-mark.css'),'utf8'));
fs.appendFileSync(path.join(output,'chat.css'),'\n'+fs.readFileSync(path.join(base,'image-generation.css'),'utf8'));
fs.appendFileSync(path.join(output,'chat.css'),'\n'+fs.readFileSync(path.join(base,'video-link-card.css'),'utf8'));
fs.appendFileSync(path.join(output,'chat.css'),'\n'+fs.readFileSync(path.join(base,'catalog-icon.css'),'utf8'));
fs.appendFileSync(path.join(output,'chat.css'),'\n'+fs.readFileSync(path.join(base,'provider-renderers.css'),'utf8'));
fs.appendFileSync(path.join(output,'chat.css'),'\n'+fs.readFileSync(path.join(base,'antigravity-file.css'),'utf8'));
fs.appendFileSync(path.join(output,'chat.css'),'\n'+fs.readFileSync(path.join(base,'antigravity-changes.css'),'utf8'));
console.log(JSON.stringify({ output, referenceCache: cache, exactReferenceAssets: manifest.files.length }));

// Bundle the audited runtime assets. Running Plaude never needs Claude.app or
// an Application Support cache; builds use the versioned in-project snapshots.
const packagedReference=path.resolve(base,'../../.build/ChatReference');
fs.rmSync(packagedReference,{recursive:true,force:true});fs.mkdirSync(packagedReference,{recursive:true});
for(const entry of manifest.files.filter(entry=>entry.destination.startsWith('assets/'))) {
  const target=path.join(packagedReference,entry.destination);fs.mkdirSync(path.dirname(target),{recursive:true});fs.copyFileSync(path.join(cache,entry.destination),target);
}
for(const name of ['anthropicons-variable.woff2','anthropicons-glyphs.json','official-spark.svg','tickle.svg','clawd-mini-idle.svg','manifest.json','lazy-modules.json','assets/v1/renderer-jsx.mjs'])fs.copyFileSync(path.join(cache,name),path.join(packagedReference,name));
fs.cpSync(path.join(cache,'motion'),path.join(packagedReference,'motion'),{recursive:true});
fs.cpSync(path.join(referenceRuntime,'native'),path.join(packagedReference,'native'),{recursive:true});
const antigravityFontFaces=copyAntigravityFileAssets(packagedReference);
for(const name of ['chat.css','sidebar.css'])fs.appendFileSync(path.join(output,name),'\n'+antigravityFontFaces);

// The current installed CDS is isolated from the transcript's pinned version.
// Its exact modal dimensions and interaction states ship as local resources.
const decisionAliases=prepareDecisionReference({base,output,cache,referenceRoot:packagedReference});
await build({...shared,alias:{...alias,...decisionAliases},entryPoints:[path.join(base,'decisions.jsx')],outfile:path.join(output,'decisions.js'),minify:true,sourcemap:!publicEdition,target:'safari17'});
fs.copyFileSync(path.join(base,'decisions.css'),path.join(output,'decisions.css'));
fs.appendFileSync(path.join(output,'decisions.css'),'\n'+fs.readFileSync(path.join(base,'codex-approval.css'),'utf8'));
fs.appendFileSync(path.join(output,'decisions.css'),'\n'+fs.readFileSync(path.join(base,'antigravity-approval.css'),'utf8'));
fs.writeFileSync(path.join(output,'decisions.html'),`<!doctype html><html lang="zh-Hans" class="cds-root" data-theme="claude" data-mode="light" data-platform="desktop" data-dframe data-density="comfortable"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><meta http-equiv="Content-Security-Policy" content="default-src 'none'; script-src plaude-chat:; style-src plaude-chat: 'unsafe-inline'; font-src plaude-chat:; img-src plaude-chat: data:; connect-src 'none'; base-uri 'none'"><link rel="stylesheet" href="plaude-chat://reference/decisions/c6a992d55-Bt_TAkxU.css"><link rel="stylesheet" href="plaude-chat://surface/decisions.css"></head><body><div id="root"></div><script src="plaude-chat://surface/decisions.js"></script></body></html>`);
for(const name of ['workspace','workspace.js','workspace.js.map'])fs.rmSync(path.join(output,name),{recursive:true,force:true});
await build({...shared,alias:{...alias,...decisionAliases},entryPoints:[path.join(base,'workspace.jsx')],outdir:path.join(output,'workspace'),entryNames:'main',chunkNames:'[name]-[hash]',format:'esm',splitting:true,minify:true,sourcemap:!publicEdition,target:'safari17'});
fs.copyFileSync(path.join(base,'workspace.css'),path.join(output,'workspace.css'));
fs.copyFileSync(path.join(output,'workspace/main.css'),path.join(output,'workspace-terminal.css'));
fs.writeFileSync(path.join(output,'workspace.html'),fs.readFileSync(path.join(output,'decisions.html'),'utf8').replaceAll('decisions.css','workspace.css').replace('</head>','<link rel="stylesheet" href="plaude-chat://surface/workspace-terminal.css"></head>').replaceAll('decisions.js','workspace/main.js').replace('<script src=', '<script type="module" src=').replace('script-src plaude-chat:;',"script-src plaude-chat: 'wasm-unsafe-eval';"));
copyDesktopReference({base,referenceRoot:packagedReference});
copyBotClawd(packagedReference,botClawd);
if(!publicEdition)fs.cpSync(path.resolve(base,'../../Resources/Reference/PromptLibrary'),path.join(packagedReference,'prompt-library'),{recursive:true});
const modWorker=await build({entryPoints:[path.join(base,'mods-worker.js')],bundle:true,write:false,format:'esm',target:'safari17'});
const modWorkerModule=path.join(cache,'desktop-mod-worker.mjs');
fs.writeFileSync(modWorkerModule,'export default '+JSON.stringify(modWorker.outputFiles[0].text)+';\n');
await build({...shared,alias:{...alias,...desktopAliases,'@desktop/mod-worker':modWorkerModule},entryPoints:[path.join(base,'mods.jsx')],outfile:path.join(output,'mods.js'),minify:true,sourcemap:!publicEdition,target:'safari17'});
fs.copyFileSync(path.join(base,'mods.css'),path.join(output,'mods.css'));
await build({...shared,plugins:[...shared.plugins,...(publicEdition?[omitInspirationSurfaces(base)]:[])],alias:{...alias,...desktopAliases},entryPoints:[path.join(base,'desktop.jsx')],outfile:path.join(output,'desktop.js'),minify:true,sourcemap:!publicEdition,target:'safari17'});
fs.mkdirSync(path.join(packagedReference,'customization'),{recursive:true});
for(const file of ['skills.svg','skills-dark.svg','plugins.svg','plugins-dark.svg'])fs.copyFileSync(path.resolve(base,'../../Resources/Illustrations',file),path.join(packagedReference,'customization',file));
fs.writeFileSync(path.join(output,'desktop.css'),['desktop.css','customization.css','catalog-icon.css',...(publicEdition?[]:['creative-player.css','creative-hero.css','../../Resources/Reference/PromptLibrary/folia-major/src/components/wall/wall.css','prompt-gallery.css'])].map(file=>fs.readFileSync(path.join(base,file),'utf8')).join('\n'));
fs.copyFileSync(path.join(base,'desktop-sidebar.css'),path.join(output,'desktop-sidebar.css'));
fs.writeFileSync(path.join(output,'desktop.html'),fs.readFileSync(path.join(output,'decisions.html'),'utf8').replace("font-src plaude-chat:;","font-src plaude-chat:; media-src plaude-chat:;").replaceAll('plaude-chat://reference/decisions/c6a992d55-Bt_TAkxU.css','plaude-chat://reference/desktop-'+desktopVersion+'/c6a992d55-k2XF_vDB.css').replaceAll('decisions.css','desktop.css').replaceAll('decisions.js','desktop.js').replace('</head>','<link rel="stylesheet" href="plaude-chat://reference/assets/v1/code-prose.css"></head>'));
fs.writeFileSync(path.join(output,'mods.html'),fs.readFileSync(path.join(output,'desktop.html'),'utf8').replaceAll('desktop.css','mods.css').replaceAll('desktop.js','mods.js').replace("script-src plaude-chat:;","script-src plaude-chat: blob:; worker-src blob:;").replace("img-src plaude-chat: data:;","img-src plaude-chat: data: blob:; frame-src 'none'; object-src 'none';"));

// Each native panel loads a top-level stylesheet, some directly as inline
// content. Use the same selection tint without modifying reference assets.
const textSelection = fs.readFileSync(path.join(base,'text-selection.css'),'utf8');
for (const sheet of ['chat','sidebar','decisions','workspace','desktop','mods','pet-tools',
                     'bot-operation','bot-appearance','bot-inspector','bot-voice']) {
  fs.appendFileSync(path.join(output,sheet+'.css'),'\n'+textSelection);
}
