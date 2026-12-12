// Static source extraction only. Never imports or executes the installed app.
import fs from 'node:fs';
import path from 'node:path';
import crypto from 'node:crypto';
import {parse} from '../Web/ChatSurface/node_modules/@babel/parser/lib/index.js';
import {transformSync} from '../Web/ChatSurface/node_modules/esbuild/lib/main.js';
const root=path.resolve('Resources/Reference/ClaudeUI/assets/v1');
const out=path.resolve('Artifacts/rea/focused-sources');
const selections=[
  ['shared-21-Cbc3qlan.js','code-empty',['aV','oV','sV','cV','uV','dV','TV']],
  ['c96d752d0-lrmpAk66.js','code-working',['c8','l8','u8','d8','f8','Net','h8','y8','x8','w8','jet','Aet']],
  ['c227f4d5e-BtCczSFM.js','code-activity',['tH','mH','_H','vH','EH','JV','YV']],
];
fs.mkdirSync(out,{recursive:true});
const ledger=[];
for(const [file,feature,names] of selections){
  const source=fs.readFileSync(path.join(root,file),'utf8'),ast=parse(source,{sourceType:'module'}),spans=[];
  for(const node of ast.program.body){
    if(node.type==='FunctionDeclaration'&&names.includes(node.id?.name))spans.push({name:node.id.name,start:node.start,end:node.end,code:source.slice(node.start,node.end)});
    if(node.type==='VariableDeclaration')for(const declaration of node.declarations)if(names.includes(declaration.id.name))spans.push({name:declaration.id.name,start:declaration.start,end:declaration.end,code:node.kind+' '+source.slice(declaration.start,declaration.end)+';'});
  }
  const missing=names.filter(name=>!spans.some(span=>span.name===name));
  if(missing.length)throw Error(file+': missing '+missing.join(','));
  const destination=feature+'-contract.js';
  fs.writeFileSync(path.join(out,destination),transformSync(spans.map(span=>span.code).join('\n'),{minify:false}).code);
  ledger.push({source:path.join(root,file),sha256:crypto.createHash('sha256').update(source).digest('hex'),destination,spans:spans.map(({code,...span})=>span),limitation:'Static declarations with unresolved imports; formatting is inert, not an executable reconstruction.'});
}
fs.writeFileSync(path.join(out,'code-source-ranges.json'),JSON.stringify(ledger,null,2)+'\n');
console.log(JSON.stringify(ledger.map(row=>({file:row.destination,declarations:row.spans.length}))));
