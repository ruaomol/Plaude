import fs from 'node:fs';
import path from 'node:path';
import crypto from 'node:crypto';
import {parse} from '@babel/parser';

// The desktop's dedicated tool cell. Keep its rendering and ANSI parser intact;
// bind React and the already retained syntax engine to the same application root.
export function prepareToolCodeReference({base,cache,evidence}){
  const root=path.resolve(base,'../../Resources/Reference/ClaudeToolRenderer/3.1623.1');
  const lock=JSON.parse(fs.readFileSync(path.join(root,'source-lock.json'),'utf8'));
  const hash=bytes=>crypto.createHash('sha256').update(bytes).digest('hex');
  for(const entry of [...lock.sources,lock.compiler])if(hash(fs.readFileSync(path.join(root,entry.file)))!==entry.sha256)throw Error('Tool renderer source hash mismatch: '+entry.file);
  const sources=path.join(cache,'sources');
  const bind=(file,header,destination,footer='')=>{
    const original=fs.readFileSync(path.join(root,file),'utf8'),ast=parse(original,{sourceType:'module'});
    let body=original;
    for(const node of ast.program.body.filter(node=>node.type==='ImportDeclaration').reverse())body=body.slice(0,node.start)+body.slice(node.end);
    fs.writeFileSync(path.join(sources,destination),header+'\n'+body+'\n'+footer);
    evidence.push({file,version:lock.version,sha256:hash(original),adaptation:'Only import bindings; original component declarations retained verbatim'});
  };
  fs.copyFileSync(path.join(root,'compiler-cache.mjs'),path.join(sources,'renderer-tool-cache.mjs'));
  fs.copyFileSync(path.join(root,'c966e2bd9-DuJ2TLm_.js'),path.join(sources,'renderer-tool-ansi.mjs'));
  bind('c16c0d5d1-DnbJQrwE.js',"import {useContext as e,createContext as t} from 'react';",'renderer-tool-context.mjs');
  bind('c57108ec0-B85yLWIX.js',"import {useContext as e,createContext as t} from 'react';\nimport {r as n} from './renderer-tool-context.mjs';",'renderer-tool-size.mjs');
  bind('c62cd56ac-guzng1Ub.js',
    "import {jsx as t,jsxs as n} from 'react/jsx-runtime';\nimport {memo as r} from 'react';\n"+
    `import {cx as e} from ${JSON.stringify(path.join(base,'reference-compat.jsx'))};\n`+
    "import {J9,J1,J2,J3,J4,J5,K1,K2,K3,K4,K5} from './renderer-tool-cache.mjs';\n"+
    "import {OversizedToolCode as i,ToolSyntaxHighlighter as a,useToolCodeSize as o} from './renderer-core.mjs';\n"+
    "import {r as s} from './renderer-tool-context.mjs';\nimport {n as c} from './renderer-tool-size.mjs';\n"+
    "import {n as l,r as u,t as d} from './renderer-tool-ansi.mjs';",
    'renderer-tool-code.mjs','export {g as ToolCodeCell};');
  return path.join(sources,'renderer-tool-code.mjs');
}
