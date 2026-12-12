// Resolve the production renderer's local asset graph without an installed app,
// the network, or an Application Support cache.
import fs from 'node:fs';
import path from 'node:path';
import crypto from 'node:crypto';

const root=path.resolve(process.argv[2]||'.build');
const surface=path.join(root,'ChatSurface'),reference=path.join(root,'ChatReference');
const failures=[],files=[],edges=[];
// This native JavaScriptCore entry is loaded by URL, outside the HTML graph.
if(!fs.existsSync(path.join(surface,'companion-selection.js')))failures.push({missingNativeEntry:'companion-selection.js'});
for(const name of ['bot-operation.js','bot-operation.css','bot-operation-source.json'])if(!fs.existsSync(path.join(surface,name)))failures.push({missingNativeEntry:name});
for(const name of ['bot-voice.js','bot-voice.css','bot-voice-source.json'])if(!fs.existsSync(path.join(surface,name)))failures.push({missingNativeEntry:name});
for(const name of ['bot-inspector.js','bot-inspector.css','bot-inspector-source.json'])if(!fs.existsSync(path.join(surface,name)))failures.push({missingNativeEntry:name});
for(const name of ['bot-character.js','bot-appearance.js','bot-appearance.css'])if(!fs.existsSync(path.join(surface,name)))failures.push({missingNativeEntry:name});
const clawdRoot=path.join(reference,'bot-clawd');
const clawd=JSON.parse(fs.readFileSync(path.join(clawdRoot,'manifest.json'),'utf8'));
if(clawd.version!=='1.0.1'||clawd.packaged.length!==275)throw Error('Unexpected Bot Clawd resource closure');
for(const {file,sha256} of clawd.packaged){
  const target=path.resolve(clawdRoot,file);
  if(!target.startsWith(clawdRoot+'/')||!fs.existsSync(target)||crypto.createHash('sha256').update(fs.readFileSync(target)).digest('hex')!==sha256)failures.push({invalidBotClawdAsset:file});
}
// The discovery promo chooses its light/dark illustration at runtime, so
// the concatenated URL cannot be recovered by the static JS string scan.
for(const name of ['skills.svg','skills-dark.svg'])if(!fs.existsSync(path.join(reference,'customization',name)))failures.push({missingCustomizationArt:name});
function walk(directory){
  for(const entry of fs.readdirSync(directory,{withFileTypes:true})){
    const file=path.join(directory,entry.name);
    if(entry.isSymbolicLink())throw Error('Bundled renderer contains an external link: '+file);
    if(entry.isDirectory())walk(file);else files.push(file);
  }
}
walk(surface);walk(reference);
function resolve(url,file){
  if(!url||/^(?:https?:|data:|blob:|#)/.test(url)||url.includes('${'))return;
  url=url.split(/[?#]/)[0];
  let target;
  if(url.startsWith('plaude-chat://reference/'))target=path.join(reference,url.slice('plaude-chat://reference/'.length));
  else if(url.startsWith('plaude-chat://surface/'))target=path.join(surface,url.slice('plaude-chat://surface/'.length));
  else if(url.startsWith('/assets/'))target=path.join(reference,url.slice(1));
  else if(url.startsWith('./')||url.startsWith('../'))target=path.resolve(path.dirname(file),url);
  else return;
  edges.push({from:path.relative(root,file),to:path.relative(root,target)});
  if(!target.startsWith(root+'/')||!fs.existsSync(target)||!fs.statSync(target).isFile())failures.push(edges.at(-1));
}
for(const file of files){
  if(!/\.(?:html|css|m?js)$/.test(file))continue;
  const text=fs.readFileSync(file,'utf8');
  if(/(?:\/Applications\/Claude\.app|CLAUDE_REFERENCE_ASSETS|CLAUDE_REFERENCE_APP)/.test(text))throw Error('Renderer retains an external application reference: '+file);
  for(const match of text.matchAll(/(?:src|href)=["']([^"']+)["']|url\(["']?([^)'"\s]+)["']?\)|(?:import|export)[^;{}]*?from["']([^"']+)["']|import\(["']([^"']+)["']\)/g))resolve(match[1]||match[2]||match[3]||match[4],file);
  // Original empty-state illustrations are also referenced as JS string props.
  for(const match of text.matchAll(/["'](plaude-chat:\/\/(?:reference|surface)\/[^"'()\s]+\.svg)["']/g))resolve(match[1],file);
}
const lazy=JSON.parse(fs.readFileSync(path.join(reference,'lazy-modules.json'),'utf8'));
for(const name of lazy)if(!fs.existsSync(path.join(reference,'assets/v1',name)))failures.push({missingLazyModule:name});
const motion=JSON.parse(fs.readFileSync(path.join(reference,'motion/manifest.json'),'utf8'));
for(const name of Object.keys(motion.sheets||motion))if(!fs.existsSync(path.join(reference,'motion',name+'.png')))failures.push({missingMotionSheet:name});
if(failures.length)throw Error('Missing bundled renderer assets: '+JSON.stringify(failures));
const digest=crypto.createHash('sha256');
for(const file of files.sort())digest.update(path.relative(root,file)).update(fs.readFileSync(file));
console.log(JSON.stringify({passed:true,files:files.length,localAssetEdges:edges.length,lazyModules:lazy.length,
  symlinks:false,externalClaudeDependency:false,assetGraphSHA256:digest.digest('hex')}));
