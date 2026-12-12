import fs from 'node:fs';
import path from 'node:path';
import crypto from 'node:crypto';
import {parse} from '@babel/parser';

const root=path.resolve(import.meta.dirname,'../../Resources/Reference/CreativeArt');
const sha=bytes=>crypto.createHash('sha256').update(bytes).digest('hex');
function literal(node){
 if(['StringLiteral','NumericLiteral','BooleanLiteral'].includes(node?.type))return node.value;
 if(node?.type==='NullLiteral')return null;
 if(node?.type==='ArrayExpression')return node.elements.map(literal);
 if(node?.type==='ObjectExpression')return Object.fromEntries(node.properties.map(property=>{
  if(property.type!=='ObjectProperty'||property.computed)throw Error('Nonliteral source artwork');
  return [property.key.name??property.key.value,literal(property.value)];
 }));
 throw Error('Nonliteral source artwork: '+node?.type);
}
export function sourceArtwork(animated,still){
 const a=parse(animated,{sourceType:'module'}),s=parse(still,{sourceType:'module'});
 const call=a.program.body.flatMap(node=>node.declarations||[]).find(node=>node.init?.type==='CallExpression')?.init;
 const value=s.program.body.flatMap(node=>node.declarations||[]).find(node=>node.init?.type==='ObjectExpression')?.init;
 if(!call||call.arguments.length!==2||call.arguments[0].type!=='StringLiteral'||call.arguments[1].type!=='StringLiteral')throw Error('Unknown source flipbook wrapper');
 const name=call.arguments[0].value,data=JSON.parse(call.arguments[1].value),definition=literal(value);
 if(definition.name!==name||data.width!==1200||data.height!==1200||data.frameRate!==12||!data.frames.length)throw Error('Unknown source flipbook data');
 return {name,data,still:definition};
}
export function verifyCreativeArt(){
 const manifest=JSON.parse(fs.readFileSync(path.join(root,'SOURCE.json'),'utf8'));
 if(manifest.version!=='5.11492.5'||manifest.archiveSHA256!=='1d55d633d14aede748af3cb22c244f4ddc2f795d9b1153b175b993ae5d46aa1b')throw Error('Unreviewed creative artwork source');
 if(manifest.artworks.length<3||new Set(manifest.artworks.map(entry=>entry.key)).size!==manifest.artworks.length||['mg','shotcraft','remocn'].some(key=>!manifest.artworks.some(entry=>entry.key===key)))throw Error('Missing creative family artwork');
 const names=new Set();
 for(const file of manifest.files){
  if(!/^(?:source\/)?[a-zA-Z0-9_.-]+\.(?:js|json)$/.test(file.path))throw Error('Invalid creative artwork source path');
  if(sha(fs.readFileSync(path.join(root,file.path)))!==file.sha256)throw Error('Creative artwork hash mismatch: '+file.path);
 }
 for(const entry of manifest.artworks){
  const original=sourceArtwork(fs.readFileSync(path.join(root,entry.animation),'utf8'),fs.readFileSync(path.join(root,entry.still),'utf8'));
  const derived=JSON.parse(fs.readFileSync(path.join(root,entry.data),'utf8'));
  if(JSON.stringify(original)!==JSON.stringify(derived))throw Error('Creative artwork differs from original frames: '+entry.key);
  if(names.has(original.name))throw Error('Creative families share the same artwork: '+entry.key);
  names.add(original.name);
 }
 return manifest;
}
