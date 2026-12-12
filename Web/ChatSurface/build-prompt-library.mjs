import fs from 'node:fs';
import path from 'node:path';
import crypto from 'node:crypto';
const sourceDefault=path.resolve(import.meta.dirname,'../../Resources/Reference/PromptLibrary');
const rootDefault=path.resolve(import.meta.dirname,'../../Resources/PromptLibrary');
const hash=bytes=>crypto.createHash('sha256').update(bytes).digest('hex');
const stable=value=>Array.isArray(value)?value.map(stable):value&&typeof value==='object'?Object.fromEntries(Object.keys(value).sort().map(key=>[key,stable(value[key])])):value;
const json=value=>JSON.stringify(stable(value));
const safe=value=>typeof value==='string'&&/^(posters|images)\/[a-f0-9-]+\.webp$/.test(value);
function read(root,relative){const file=fs.realpathSync(path.join(root,relative));if(!file.startsWith(fs.realpathSync(root)+path.sep))throw Error('Escaped prompt library boundary');return fs.readFileSync(file);}
export function validatePromptLibrary({root=rootDefault}={}){
 const catalog=JSON.parse(read(root,'catalog.json')),source=JSON.parse(read(root,'SOURCE.json'));
 if(catalog.version!==1||catalog.entries?.length!==120||source.imagePromptCount!==120||source.sourceCount!==8962||source.commit!=='629c03903adf600c261f05ba799f03bee316f5cb')throw Error('Incomplete prompt library snapshot');
 if(hash(json({entries:catalog.entries,files:catalog.files}))!==catalog.revision)throw Error('Prompt catalog revision mismatch');
 if(source.catalogSHA256!=='caade684783f11ae35e57d44c52807a97866b50edbd11681be029ce6f765c22c'||source.indexSHA256!=='2af90dcae072f21ae633c7e99d6ebd16de5d8bdf24ad5c7113367e733d3ced57'||source.rankingSHA256!=='1f0c86fea2462d0be91440019280f447745baaff93b58f731272482fde86f62b')throw Error('Unreviewed prompt source snapshot');
 if(hash(read(root,'index.json'))!==source.indexSHA256||hash(read(root,'ranking.json'))!==source.rankingSHA256)throw Error('Prompt provenance mismatch');
 const index=JSON.parse(read(root,'index.json')),ranking=JSON.parse(read(root,'ranking.json'));
 const likes=new Map(ranking.items.map(item=>[item.work_id,item.count]));
 const paths=new Set(),ids=new Set();let previous=Infinity;
 for(const [i,entry] of catalog.entries.entries()){
  if(ids.has(entry.id)||!/^gloria:[a-f0-9]{14}$/.test(entry.id)||!entry.prompt.trim()||entry.prompt!==index[i]?.prompt||entry.title!==index[i]?.title||entry.originalURL!==index[i]?.originalURL||entry.author!==index[i]?.author)throw Error('Prompt source pairing mismatch');
  ids.add(entry.id);
  if(entry.likes!==(likes.get(entry.id.slice(7))||0)||entry.likes>previous)throw Error('Prompt ranking mismatch');previous=entry.likes;
  if(!entry.images.length||entry.width<=0||entry.height<=0||Math.max(entry.width,entry.height)>960)throw Error('Invalid prompt image dimensions');
  for(const relative of [entry.poster,...entry.images]){if(!safe(relative)||!catalog.files[relative])throw Error('Invalid prompt image path');paths.add(relative);}
  for(const key of Object.keys(entry))if(key!=='width'&&key!=='height'&&json(entry[key])!==json(index[i]?.[key]))throw Error('Prompt source metadata mismatch');
 }
 if(paths.size!==Object.keys(catalog.files).length)throw Error('Unbound prompt image resource');
 for(const relative of paths){const bytes=read(root,relative);if(bytes.length>16*1024*1024||hash(bytes)!==catalog.files[relative])throw Error('Prompt source mismatch: '+relative);if(bytes.toString('ascii',0,4)!=='RIFF'||bytes.toString('ascii',8,12)!=='WEBP')throw Error('Invalid prompt WebP');}
 return catalog;
}
export function copyPromptLibrary({output}){
 const catalog=validatePromptLibrary(),destination=path.join(output,'prompts');fs.mkdirSync(destination,{recursive:true});
 const allowed=new Set(['catalog.json','SOURCE.json','index.json','ranking.json',...Object.keys(catalog.files)]);
 for(const relative of allowed){const target=path.join(destination,relative);fs.mkdirSync(path.dirname(target),{recursive:true});fs.copyFileSync(path.join(rootDefault,relative),target);}
 function clean(folder){for(const entry of fs.readdirSync(folder,{withFileTypes:true})){const file=path.join(folder,entry.name);if(entry.isDirectory())clean(file);else if(!allowed.has(path.relative(destination,file).split(path.sep).join('/')))fs.unlinkSync(file);}}
 clean(destination);return catalog;
}

export function verifyPromptWallSource({root=sourceDefault}={}){
 const bytes=read(root,'folia-source.json');
 if(hash(bytes)!=='44615e8be9316e4b127ea506a8e3b059c38242294ac042e70326f9d7d1ce8b99')throw Error('Unreviewed prompt wall manifest');
 const source=JSON.parse(bytes);
 if(source.commit!=='cb5430acf289cb120b9cb798fce479f03e42d756'||source.license!=='AGPL-3.0'||source.files.length!==23)throw Error('Unreviewed prompt wall source');
 for(const file of source.files){
  if(!/^folia-major\/(src\/components\/[a-zA-Z0-9/.-]+|LICENSE)$/.test(file.path))throw Error('Invalid prompt wall source path');
  const bytes=read(root,file.path);
  const blob=crypto.createHash('sha1').update(Buffer.from('blob '+bytes.length+'\0')).update(bytes).digest('hex');
  if(hash(bytes)!==file.sha256||blob!==file.gitBlobSHA||bytes.length!==file.bytes)throw Error('Prompt wall source mismatch: '+file.path);
 }
 return source;
}
