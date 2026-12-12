// Reproducible, inert AST/CSS extraction from the installed reference. This
// never executes Claude's bootstrap or imports its app/network services.
import fs from 'node:fs';
import path from 'node:path';
import os from 'node:os';
import crypto from 'node:crypto';
import {parse} from '../Web/ChatSurface/node_modules/@babel/parser/lib/index.js';
import {transformSync} from '../Web/ChatSurface/node_modules/esbuild/lib/main.js';
const root=path.resolve('Resources/Reference/ClaudeUI/assets/v1');
const output=path.resolve('Artifacts/rea/viewport-motion');fs.mkdirSync(output,{recursive:true});
const selections=[
  ['shared-1-uQOK2_pS.js',['mj','hj','ju','Mz']],
  ['ca2ef848d-CKbIdz6g.js',['oP','y8']],
  ['shared-4-DZQ4lVmS.js',null],
  ['c96d752d0-lrmpAk66.js',['Bit']],
  ['shared-10-BduvWhe8.js',['Tf','Gu','um','cm','lm']],
  ['c19e90103-VYuLVu9R.js',['Jp']]
];
const ledger=[];
for(const [file,names] of selections){
  const source=fs.readFileSync(path.join(root,file),'utf8'),ast=parse(source,{sourceType:'module'}),spans=[];
  for(const statement of ast.program.body)for(const declaration of statement.type==='VariableDeclaration'?statement.declarations:[statement]){
    const name=declaration.id?.name,code=source.slice(declaration.start,declaration.end);
    if(!(names?.includes(name)||names===null&&code.includes('showBottomFade:')))continue;
    const destination=file.split('-')[0]+'-'+name+'.js';
    fs.writeFileSync(path.join(output,destination),transformSync((statement.type==='VariableDeclaration'?statement.kind+' ':'')+code,{minify:false}).code);
    spans.push({name,start:declaration.start,end:declaration.end,destination});
  }
  if(names?.some(name=>!spans.some(span=>span.name===name)))throw Error('Reference declaration changed: '+file);
  ledger.push({file,sha256:crypto.createHash('sha256').update(source).digest('hex'),spans});
}
const cssFile='c6a992d55-sXiDGMFQ.css',css=fs.readFileSync(path.join(root,cssFile),'utf8');
const rules=['page-fade-b','page-fade-b-soft','scroll-fade-strip-bottom'].map(name=>{
  const start=css.indexOf('.'+name+'{');if(start<0)throw Error('Missing CSS '+name);
  const end=css.indexOf('}',start)+1;return {name,start,end,code:css.slice(start,end)};
});
fs.writeFileSync(path.join(output,'fade-rules.css'),rules.map(rule=>rule.code).join('\n'));
ledger.push({file:cssFile,sha256:crypto.createHash('sha256').update(css).digest('hex'),spans:rules.map(({code,...span})=>span)});
fs.writeFileSync(path.join(output,'source-ranges.json'),JSON.stringify({root,ledger},null,2));
console.log(JSON.stringify({modules:ledger.length,declarations:ledger.reduce((sum,row)=>sum+row.spans.length,0),output}));
