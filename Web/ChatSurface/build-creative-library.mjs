import fs from 'node:fs';
import path from 'node:path';
import crypto from 'node:crypto';

const sourceRoot=path.resolve(import.meta.dirname,'../../Resources/CreativeLibrary');
const vendorRoot=path.resolve(import.meta.dirname,'../../Resources/RuntimeBridge/Vendor/Creative');
const commits={shotcraft:'6700db2ba80572ebc777b99d72049679fed9840c',mg:'269f6ed788cf60aaf9c276b110c548d6e7d353e1',remocn:'1d15141a76d06ad469faf31d7b12f8c21f772489'};
const pinnedIndexes={
 'indexes/shotcraft-library.json':'1adcdf77a3681eac6f94a3c180dcd52f7483e84f4ac33b8aef013b48a12ed590',
 'indexes/shotcraft-translations.js':'69eb2a9c36a070115419f9950f7618a15eb0dc40db454a4d7c09fa11143407f9',
 'indexes/mg-data.js':'0b0f190f2aaa21172fe0d8491d33a8d0afaabc0cc71bd28d8eb83341a5760957',
 'indexes/remocn-market.json':'66b81b36e8f23e294830e0570ba32a88a9054c75530f8bc0e48a116746d831c7',
};
const remocnRegistryHashes={
 remocn:'de10973ebe247bf22d548eab6a4ccbe32d239c68ed9bd57b0bcc4ea6c5ba03cb',
 'remocn-icons':'7da76f3a6f0110d825573372d2155d9a7767e096d3673ed325cdaf3c1eba7384',
 'remocn-templates':'1706d40a29f74ee4fcec3cfb27eb24d60dbca98b016367285fa942e4aa5ce287',
 'remocn-ui':'8a2cfaca7ad8b2d52366ae21f4d597e93acb71a679eb787e375061ccb4758ffd',
};
const remocnNames=new Set(['soft-blur-in','blur-out-up','centered-word-build','anagram-shuffle','bauhaus-build','chord-ring','dot-field-morph','flow-field','phyllotaxis','trim-burst','abacus-count','activity-rings','beat-count','compact-stat','card-fan','check-list','keycap-press','pill-morph','cursor-gravity','ink-arrow','radial-burst','simulated-cursor','bento-build','chaos-to-order']);
const hash=bytes=>crypto.createHash('sha256').update(bytes).digest('hex');
const stable=value=>Array.isArray(value)?value.map(stable):value&&typeof value==='object'?Object.fromEntries(Object.keys(value).sort().map(key=>[key,stable(value[key])])):value;
const safe=value=>typeof value==='string'&&value.length<300&&!value.startsWith('/')&&!value.split('/').some(part=>!part||part==='.'||part==='..')&&!/[\\%?#\u0000-\u001f]/.test(value);
function contained(root,relative){
 if(!safe(relative))throw Error('Unsafe creative library path: '+relative);
 const real=fs.realpathSync(path.join(root,relative)),boundary=fs.realpathSync(root)+path.sep;
 if(!real.startsWith(boundary))throw Error('Escaped creative library boundary: '+relative);
 return real;
}

export function validateCreativeLibrary({root=sourceRoot,vendor=vendorRoot}={}){
 const catalog=JSON.parse(fs.readFileSync(path.join(root,'catalog.json'),'utf8'));
 if(catalog.version!==1||catalog.entries?.length!==189||!catalog.files)throw Error('Incomplete creative library snapshot');
 const expectedRevision=hash(JSON.stringify(stable({entries:catalog.entries,files:catalog.files})));
 if(catalog.revision!==expectedRevision)throw Error('Creative catalog revision mismatch');
 for(const [relative,expected] of Object.entries(catalog.files)){
  const file=contained(root,relative),stat=fs.statSync(file);
  if(!stat.isFile()||stat.size>32*1024*1024||hash(fs.readFileSync(file))!==expected)throw Error('Creative source mismatch: '+relative);
 }
 for(const [relative,expected] of Object.entries(pinnedIndexes))if(catalog.files[relative]!==expected)throw Error('Unreviewed creative index: '+relative);
 const provenance=JSON.parse(fs.readFileSync(path.join(root,'SOURCE.json'),'utf8'));
 for(const [family,commit] of Object.entries(commits))if(provenance.repositories?.[family]?.commit!==commit)throw Error('Unreviewed creative source revision: '+family);
 const shotcraft=JSON.parse(fs.readFileSync(path.join(root,'indexes/shotcraft-library.json'),'utf8'));
 const mgFile=fs.readFileSync(path.join(root,'indexes/mg-data.js'),'utf8');
 const mg=JSON.parse(mgFile.slice(mgFile.indexOf('window.FILMS = ')+15).trim().replace(/;$/,''));
 const remocn=JSON.parse(fs.readFileSync(path.join(root,'indexes/remocn-market.json'),'utf8'));
 if(remocn.repository!=='https://github.com/Remocn/remocn'||remocn.commit!==commits.remocn||remocn.selectedPreviews?.length!==24||new Set(remocn.selectedPreviews.map(entry=>entry.styleKey)).size!==24||remocn.selectedPreviews.some(entry=>!remocnNames.has(entry.styleKey)))throw Error('Unreviewed Remocn preview selection');
 const remocnRoot=path.join(vendor,'remocn'),registry=new Map();let registryCount=0,libraries=0;
 for(const [tier,expected] of Object.entries(remocnRegistryHashes)){
  const bytes=fs.readFileSync(contained(remocnRoot,`registry/${tier}/registry.json`));
  if(hash(bytes)!==expected)throw Error('Remocn registry source mismatch: '+tier);
  for(const item of JSON.parse(bytes).items){
   registryCount++;if(item.type==='registry:lib')libraries++;
   registry.set(tier+'/'+item.name,{...item,sourceFiles:(item.files||[]).map(file=>`registry/${tier}/${file.path}`)});
  }
 }
 if(registryCount!==937||libraries!==8||remocn.registryEntries!==937||remocn.registryComponents!==929||remocn.sharedLibraries!==8||remocn.previewConfigurations!==919)throw Error('Remocn registry count mismatch');
 const sourceManifest=JSON.parse(fs.readFileSync(path.join(vendor,'SOURCE.json'),'utf8')).libraries?.find(library=>library.name==='remocn');
 if(sourceManifest?.commit!==commits.remocn)throw Error('Unreviewed Remocn source manifest');
 const verifyRemocnSource=relative=>{
  const file=contained(remocnRoot,relative),expected=sourceManifest.files?.[relative]?.sha256;
  if(!expected||!fs.statSync(file).isFile()||hash(fs.readFileSync(file))!==expected)throw Error('Remocn referenced source mismatch: '+relative);
  return file;
 };
 const ids=new Set(),families={shotcraft:0,mg:0,remocn:0};
 for(const entry of catalog.entries){
  const {family,styleKey,recipe,demos,video,detailVideo,poster}=entry;
  if(!Object.hasOwn(families,family)||!/^[a-z0-9-]{1,120}$/.test(styleKey)||entry.id!==family+':'+styleKey||ids.has(entry.id))throw Error('Invalid or duplicated creative entry');
  ids.add(entry.id);families[family]++;
  const original=family==='shotcraft'?shotcraft.cards.find(card=>card.name===entry.cardName&&card.styles.some(style=>style.key===styleKey)):family==='mg'?mg.find(film=>film.slug===styleKey):remocn.selectedPreviews.find(preview=>preview.styleKey===styleKey);
  if(!original||recipe!==(family==='shotcraft'?original.source:family==='mg'?original.promptFile:original.recipe))throw Error('Creative recipe mapping mismatch: '+entry.id);
  if(video!==`media/${family}/${styleKey}.mp4`||poster!==`posters/${family}/${styleKey}.jpg`||!catalog.files[video]||!catalog.files[poster])throw Error('Missing local creative media: '+entry.id);
  if(detailVideo!==`media/${family}/${styleKey}-hd.mp4`||!catalog.files[detailVideo])throw Error('Missing local HD creative media: '+entry.id);
  const originalRoot=path.join(vendor,family==='shotcraft'?'video-shotcraft':family==='mg'?'mg-styles-15':'remocn');
  const recipeFile=contained(originalRoot,recipe);
  if(!fs.statSync(recipeFile).isFile()||!Array.isArray(demos)||!demos.length)throw Error('Missing creative recipe: '+entry.id);
  for(const demo of demos){
   if(!demo.startsWith(family==='remocn'?'registry/':'demos/'))throw Error('Unexpected creative demo path');
   contained(originalRoot,demo);
  }
  if(family==='remocn'){
   for(const [key,value] of Object.entries(entry))if(JSON.stringify(stable(value))!==JSON.stringify(stable(original[key])))throw Error('Remocn preview metadata differs from fixed source selection: '+entry.id+'/'+key);
   const tier=demos[0]?.split('/')[1],component=registry.get(tier+'/'+styleKey);
   if(!component||entry.cardName!==styleKey||demos.some(demo=>!component.sourceFiles.includes(demo)))throw Error('Remocn implementation differs from original registry: '+entry.id);
   const header=fs.readFileSync(verifyRemocnSource(recipe),'utf8').match(/^---\r?\n([\s\S]*?)\r?\n---/)?.[1]||'';
   if(!recipe.startsWith('content/docs/')||!recipe.endsWith('.mdx')||!new RegExp('^component:\\s*'+styleKey+'\\s*$','m').test(header))throw Error('Remocn recipe component mismatch: '+entry.id);
   const sourceCategory=recipe.split('/')[2],sourceTitle=header.match(/^title:\s*(.+)$/m)?.[1]?.replace(/^["']|["']$/g,'');
   if(original.sourceCategory!==sourceCategory||entry.category!=='remocn-'+sourceCategory||entry.title?.en!==sourceTitle)throw Error('Remocn category/title differs from original documentation: '+entry.id);
   for(const relative of [...demos,...(original.previewSources||[]),...(original.demoAssets||[])])verifyRemocnSource(relative);
   if(entry.sourceWidth!==1280||entry.sourceHeight!==720||entry.detailWidth!==1280||entry.detailHeight!==720||entry.width>720||entry.height>720||entry.duration!==original.durationInFrames/original.fps)throw Error('Invalid Remocn render metadata: '+entry.id);
  }
  if(!Number.isFinite(entry.duration)||entry.duration<=0||entry.duration>600||entry.width<=0||entry.height<=0)throw Error('Invalid creative preview metadata: '+entry.id);
  if(![entry.detailWidth,entry.detailHeight,entry.sourceWidth,entry.sourceHeight].every(value=>Number.isFinite(value)&&value>0)||Math.max(entry.detailWidth,entry.detailHeight)>1920||entry.detailWidth>entry.sourceWidth||entry.detailHeight>entry.sourceHeight)throw Error('Invalid creative HD dimensions: '+entry.id);
 }
 if(families.shotcraft!==150||families.mg!==15||families.remocn!==24)throw Error('Creative family count mismatch');
 return catalog;
}

export function copyCreativeLibrary({output}){
 const catalog=validateCreativeLibrary(),destination=path.join(output,'creative');
 fs.mkdirSync(destination,{recursive:true});
 const allowed=new Set(['catalog.json',...Object.keys(catalog.files)]);
 for(const relative of allowed){
  const target=path.join(destination,relative);fs.mkdirSync(path.dirname(target),{recursive:true});
  fs.copyFileSync(path.join(sourceRoot,relative),target);
 }
 // A removed upstream sample must not remain accessible from a previous build.
 function clean(folder){for(const entry of fs.readdirSync(folder,{withFileTypes:true})){
  const file=path.join(folder,entry.name);if(entry.isDirectory())clean(file);
  else if(!allowed.has(path.relative(destination,file).split(path.sep).join('/')))fs.unlinkSync(file);
 }}
 clean(destination);
 return catalog;
}
