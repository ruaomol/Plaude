import fs from 'node:fs';
import path from 'node:path';
import crypto from 'node:crypto';
import {parse} from '@babel/parser';

// Retain the actual decoded-frame swap, rather than approximate a screenshot
// component. The only rebound dependencies are React, labels and class joining.
export function prepareBotOperationReference({base,cache,output}) {
 const root=path.resolve(base,'../../Resources/Reference/CodexActivity');
 const manifest=JSON.parse(fs.readFileSync(path.join(root,'SOURCE.json'),'utf8'));
 const source=fs.readFileSync(path.join(root,manifest.file),'utf8');
 if(crypto.createHash('sha256').update(source).digest('hex')!==manifest.sha256)throw Error('Codex operation source changed');
 const tree=parse(source,{sourceType:'module'});
 const declaration=tree.program.body.find(n=>n.type==='ExportNamedDeclaration'&&n.declaration?.declarations?.some(d=>d.id.name==='__webpack_modules__'));
 const module=declaration?.declaration.declarations[0].init.properties.find(p=>p.key.name==='Mseq');
 const fn=module?.body.body.find(n=>n.type==='FunctionDeclaration'&&n.id.name==='y');
 if(!fn||!source.slice(fn.start,fn.end).includes('t.decode().then'))throw Error('Missing original BrowserUsePreview');
 const target=path.join(cache,'sources/bot-operation-reference.mjs');
 fs.writeFileSync(target,`import * as n from 'react/jsx-runtime';
import {c} from 'react/compiler-runtime';
import * as d from 'react';
import {getIntl,getInterfaceLocale,ui} from ${JSON.stringify(path.join(base,'localization.mjs'))};
const s={c},a={A:(...args)=>args.filter(Boolean).join(' ')},h={A:()=>({formatMessage:()=>ui('操作画面')})},u={A:()=>n.jsx('span',{children:ui('画面暂时不可用')})},v={y:()=>n.jsx('span',{className:'frame-loader','aria-label':ui('正在加载画面')})};
${source.slice(fn.start,fn.end)}
export {y as BrowserUsePreview};\n`);
 fs.writeFileSync(path.join(output,'bot-operation-source.json'),JSON.stringify({...manifest,spans:[{name:'y',start:fn.start,end:fn.end}]},null,2)+'\n');
 return {'@codex/operation-preview':target};
}
