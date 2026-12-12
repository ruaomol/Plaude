// Read the installed renderer as inert syntax, with reproducible source ranges.
import fs from 'node:fs';
import path from 'node:path';
import crypto from 'node:crypto';
import {parse} from '../Web/ChatSurface/node_modules/@babel/parser/lib/index.js';
import {transformSync} from '../Web/ChatSurface/node_modules/esbuild/lib/main.js';
const base=path.resolve('Resources/Reference/ClaudeUI/assets/v1');
const output=path.resolve('Artifacts/rea/focused-sources');fs.mkdirSync(output,{recursive:true});
const selections=[['ccd3f68fe-D8M6RjbR.js',['zc','Bc','Vc','Hc','Uc','Wc','Gc','Kc','qc','Jc','Xc','el']],['cdbc75b4b-myOFWE4T.js',['Zi']]];
const ledger=[];
for(const [file,names] of selections){
  const source=fs.readFileSync(path.join(base,file),'utf8'),tree=parse(source,{sourceType:'module'}),spans=[];
  for(const node of tree.program.body)for(const declaration of node.type==='VariableDeclaration'?node.declarations:[node]){
    const name=declaration.id?.name;if(!names.includes(name))continue;
    const destination=`schedule-preview-${names.indexOf(name)}-${file.split('-')[0]}-${name}.js`;
    fs.writeFileSync(path.join(output,destination),transformSync((node.type==='VariableDeclaration'?node.kind+' ':'')+source.slice(declaration.start,declaration.end),{minify:false}).code);
    spans.push({name,start:declaration.start,end:declaration.end,destination});
  }
  if(names.some(name=>!spans.some(span=>span.name===name)))throw Error(`Missing declaration: ${file}`);
  ledger.push({file,sha256:crypto.createHash('sha256').update(source).digest('hex'),spans});
}
fs.writeFileSync(path.resolve('Artifacts/rea/schedule-preview-source-ranges.json'),JSON.stringify(ledger,null,2));
console.log(JSON.stringify({modules:ledger.length,declarations:ledger.reduce((n,x)=>n+x.spans.length,0)}));
