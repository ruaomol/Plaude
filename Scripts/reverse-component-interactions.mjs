// Read and format installed renderer declarations. Never import or execute them.
import fs from 'node:fs';
import path from 'node:path';
import crypto from 'node:crypto';
import {parse} from '../Web/ChatSurface/node_modules/@babel/parser/lib/index.js';
import {transformSync} from '../Web/ChatSurface/node_modules/esbuild/lib/main.js';
const root=path.resolve('Resources/Reference/ClaudeUI/assets/v1');
const out=path.resolve('Artifacts/rea/focused-sources');fs.mkdirSync(out,{recursive:true});
const selections=[
 ['shared-frame-BfjMqbuN.js',['$l','wA','ms','hs','Bl','Il','Hl','pc','mc','hc','gc','yc','Sc','wc','CA','Ob','Ll','Rl','zl','hO','$D','aO','oO','sO','cO']],
 ['cc43287c9-DJ31ir0Z.js',['V6','z6','L0']],
 ['c227f4d5e-BtCczSFM.js',['bZ','yZ']],
 ['c96d752d0-lrmpAk66.js',['iB','kLe','M2e']],
 ['c44d00c7f-BvqLukuQ.js',['Al','ml']],
 ['shared-8-PHXy9B6B.js',['KV','WV','GV']],
 ['c2d611398-BshZeIPR.js',['Se','ke','H','le','Ne']],
];
const ledger=[];
for(const [file,names]of selections){const src=fs.readFileSync(path.join(root,file),'utf8'),ast=parse(src,{sourceType:'module'}),spans=[];for(const node of ast.program.body)for(const n of node.type==='VariableDeclaration'?node.declarations:[node])if(names.includes(n.id?.name)){const dest=`interaction-${file.split('-')[0]}-${n.id.name.replace('$','dollar')}.js`;fs.writeFileSync(path.join(out,dest),transformSync((node.type==='VariableDeclaration'?node.kind+' ':'')+src.slice(n.start,n.end),{minify:false}).code);spans.push({name:n.id.name,start:n.start,end:n.end,destination:dest});}const missing=names.filter(n=>!spans.some(s=>s.name===n));if(missing.length)throw Error(`${file}: ${missing}`);ledger.push({file,sha256:crypto.createHash('sha256').update(src).digest('hex'),spans});}
const css='c6a992d55-sXiDGMFQ.css',text=fs.readFileSync(path.join(root,css),'utf8'),needles=['.cds-root .cds-btn-squish{','.cds-root .group\\/btn:not([disabled]):active','--cds-dur-fast:','--cds-dur-slow:','.shadow-field{'];
const states=needles.map(term=>{let start=text.indexOf(term);if(start<0)throw Error(`Missing CSS state: ${term}`);return{term,start,excerpt:text.slice(start,start+900)}});fs.writeFileSync(path.join(out,'interaction-css-states.json'),JSON.stringify({file:css,sha256:crypto.createHash('sha256').update(text).digest('hex'),states},null,2));
fs.writeFileSync(path.join(out,'interaction-source-ranges.json'),JSON.stringify(ledger,null,2));
console.log(JSON.stringify(ledger.map(r=>({file:r.file,declarations:r.spans.length}))));
