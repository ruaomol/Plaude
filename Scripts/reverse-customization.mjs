// Static extraction only. Never import or execute reference application bundles.
import fs from 'node:fs';
import path from 'node:path';
import crypto from 'node:crypto';
import {parse} from '../Web/ChatSurface/node_modules/@babel/parser/lib/index.js';
const root=path.resolve('Resources/Reference/ClaudeUI/assets/v1');
const out=path.resolve('Artifacts/rea/customization-sources');
const images=path.resolve('Resources/Illustrations');
fs.mkdirSync(out,{recursive:true});fs.mkdirSync(images,{recursive:true});
const sha=value=>crypto.createHash('sha256').update(value).digest('hex');
const literal=n=>{
 if(n.type==='StringLiteral'||n.type==='NumericLiteral'||n.type==='BooleanLiteral')return n.value;
 if(n.type==='ArrayExpression')return n.elements.map(literal);
 if(n.type==='ObjectExpression')return Object.fromEntries(n.properties.map(p=>{
  if(p.type!=='ObjectProperty'||p.computed)throw Error('Nonliteral asset');
  return[p.key.name??p.key.value,literal(p.value)];
 }));
 throw Error('Nonliteral '+n.type);
};
const ledger=[];
for(const [name,file] of Object.entries({projects:'cbcaf521a-CrWJ5SHy.js',artifacts:'c93f35906-D5pGca3Z.js',connectors:'cefc1162d-UoHDGSX6.js',plugins:'cd51897f0-BU60mreW.js',skills:'cde885a6d-Cd0y2-0F.js'})){
 const source=fs.readFileSync(path.join(root,file),'utf8'),ast=parse(source,{sourceType:'module'});
 const declaration=ast.program.body.flatMap(n=>n.type==='VariableDeclaration'?n.declarations:[]).find(n=>n.init?.type==='ObjectExpression'&&n.init.properties.some(p=>p.key?.name==='name'));
 if(!declaration)throw Error('Missing original illustration '+file);
 const asset=literal(declaration.init);
 const escape=s=>String(s).replaceAll('&','&amp;').replaceAll('"','&quot;').replaceAll('<','&lt;');
 for(const dark of [false,true]){
  const color=dark?'#eeeeec':'#141413',highlight=dark?'#343432':'#e8e7e0';
  const draw=(part,fill)=>part.map(value=>{const obj=typeof value==='string'?{d:value}:value;return `<path d="${escape(obj.d)}" fill="${fill}"${obj.fillRule?` fill-rule="${escape(obj.fillRule)}"`:''}/>`}).join('');
  const body=draw(asset.highlight??[],highlight)+draw(asset.line??[],color);
  const svg=`<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 512 512">${asset.clip?`<defs><clipPath id="clip"><path d="${escape(asset.clip)}"/></clipPath></defs><g clip-path="url(#clip)">${body}</g>`:body}</svg>\n`;
  fs.writeFileSync(path.join(images,name+(dark?'-dark':'')+'.svg'),svg);
 }
 ledger.push({kind:'original-vector',name,asset:asset.name,file,sha256:sha(source),range:{start:declaration.start,end:declaration.end}});
}
for(const [file,names] of [
 ['cbef3b9e7-CIRc5rgJ.js',['s']],['c27f32a39-cHLCC1fR.js',['at']],
 ['cc4cd7497-BoaRtvao.js',['De']],['c17beaa76-Ht7-s8B_.js',[]],
 ['c40525e86-Dx8wuvIL.js',[]],['c6a2a31c4-D04l5eTs.js',[]],['c5e558aae-b8dO3TP4.js',[]]
]){
 const source=fs.readFileSync(path.join(root,file),'utf8'),ast=parse(source,{sourceType:'module'});
 fs.writeFileSync(path.join(out,file),source);
 const selected=ast.program.body.flatMap(n=>n.type==='VariableDeclaration'?n.declarations:[n]).filter(n=>names.includes(n.id?.name));
 ledger.push({kind:'original-component',file,sha256:sha(source),declarations:selected.map(n=>({name:n.id.name,start:n.start,end:n.end})),imports:ast.program.body.filter(n=>n.type==='ImportDeclaration').map(n=>n.source.value)});
}
const result={tool:'Babel AST + literal-only vector extraction',reaInvocationAvailable:true,reaEvidence:'Artifacts/rea/customization-evidence.json',reaEvidenceID:'ev_424d2e2f93081e1cbbcaee259ccb2c2b6db35f17274d9428d27ccf5d826e9fb1',existingReaEvidence:'Artifacts/rea/claude-renderer-full-evidence.json',sourceRoot:root,ledger,limitations:['Static source proves shipped declarations, not runtime invocation.','Illustration geometry is original; light/dark fills adapt to native surfaces.']};
fs.writeFileSync(path.resolve('Artifacts/rea/customization-source-ranges.json'),JSON.stringify(result,null,2)+'\n');
console.log(JSON.stringify({originalIllustrations:5,variants:10,componentFiles:7,vectorGeometry:'unchanged',evidence:'Artifacts/rea/customization-source-ranges.json'}));
