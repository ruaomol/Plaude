// Static provenance extraction from the user's installed original. Never imports
// or executes its bootstrap. REA's separate shipped-artifact evidence is retained
// in Artifacts/rea/prose-renderer-evidence.json and prose-rea-summary.json.
import fs from 'node:fs';
import path from 'node:path';
import crypto from 'node:crypto';
import {parse} from '../Web/ChatSurface/node_modules/@babel/parser/lib/index.js';
import {transformSync} from '../Web/ChatSurface/node_modules/esbuild/lib/main.js';
const base=path.resolve('Resources/Reference/ClaudeUI/assets/v1');
const output=path.resolve('Artifacts/rea/focused-sources');fs.mkdirSync(output,{recursive:true});
const selections=[
  ['shared-frame-BfjMqbuN.js',['Aj','dj','pj','Dj','Oj','Tj','gj']],
  ['shared-10-BduvWhe8.js',['Gu','Ju','Tf','um','Ep','Yu']],
  ['c19e90103-VYuLVu9R.js',['Jp','Rp','zp','Bp','Vp','Hp','Up','Wp','Gp','Kp','om','nm']],
  ['cb6930dae-cMUr1OjZ.js',['ja','_a','va','ba','xa','Sa','ya']],
  ['cf6694dd5-DSEXWXNf.js',['Z','He','Ue']],
  ['c58f16118-DsD0sI-R.js',['a']],['c40a790d4-C2gvng5A.js',['l']],
  ['shared-18-Bgwqmar_.js',['fD']],['shared-21-Cbc3qlan.js',['ZG','iU','aU']]
];
const ledger=[];
for(const [file,names] of selections){
  const source=fs.readFileSync(path.join(base,file),'utf8'),tree=parse(source,{sourceType:'module'}),spans=[];
  for(const node of tree.program.body)for(const declaration of node.type==='VariableDeclaration'?node.declarations:[node]){
    const name=declaration.id?.name;if(!names.includes(name))continue;
    const destination=`prose-proof-${file.split('-')[0]}-${name}.js`;
    fs.writeFileSync(path.join(output,destination),transformSync((node.type==='VariableDeclaration'?node.kind+' ':'')+source.slice(declaration.start,declaration.end),{minify:false}).code);
    spans.push({name,start:declaration.start,end:declaration.end,destination});
  }
  const missing=names.filter(name=>!spans.some(span=>span.name===name));if(missing.length)throw Error(`${file}: missing ${missing}`);
  ledger.push({file,sha256:crypto.createHash('sha256').update(source).digest('hex'),spans});
}
fs.writeFileSync(path.resolve('Artifacts/rea/prose-source-ranges.json'),JSON.stringify(ledger,null,2));
console.log(JSON.stringify({modules:ledger.length,declarations:ledger.reduce((n,x)=>n+x.spans.length,0)}));
