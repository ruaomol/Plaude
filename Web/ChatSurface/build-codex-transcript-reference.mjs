import fs from 'node:fs';
import path from 'node:path';
import {createHash} from 'node:crypto';
import {parse} from '@babel/parser';

function readChunk(root,manifestName) {
  const manifest=JSON.parse(fs.readFileSync(path.join(root,manifestName),'utf8'));
  const source=fs.readFileSync(path.join(root,manifest.file),'utf8');
  if(createHash('sha256').update(source).digest('hex')!==manifest.sha256)throw Error('Codex transcript source changed: '+manifest.file);
  const tree=parse(source,{sourceType:'module'});
  const modules=tree.program.body.flatMap(node=>node.declaration?.declarations??[])
    .find(node=>node.id.name==='__webpack_modules__')?.init.properties;
  const body=name=>{
    const module=modules?.find(property=>property.key.name===name);
    return (module?.value??module)?.body.body??[];
  };
  return {manifest,source,body};
}

function prepareApproval({root,cache,output}) {
  const {manifest,source,body}=readChunk(root,'APPROVAL-SOURCE.json');
  const frame=body('WNfT').find(node=>node.type==='FunctionDeclaration'&&node.id.name==='c');
  const heading=body('Y5qM').find(node=>node.type==='ExpressionStatement')?.expression.arguments
    .flatMap(argument=>argument.properties??[]).find(node=>node.key.name==='Q')?.value;
  if(!frame||!heading||!source.slice(frame.start,frame.end).includes('bg-surface-elevated-secondary')||!source.slice(heading.start,heading.end).includes('headerContent'))throw Error('Missing original Codex approval frame or heading');
  const target=path.join(cache,'sources/codex-approval-reference.mjs');
  fs.writeFileSync(target,`import * as l from 'react/jsx-runtime';
import * as i from 'react/compiler-runtime';
const s={A:(...classes)=>classes.flat().filter(Boolean).join(' ')};
${source.slice(frame.start,frame.end)}
export const CodexApprovalHeading=${source.slice(heading.start,heading.end)};
export {c as CodexApprovalFrame};
`);
  const spans=[{module:'WNfT',name:'c',start:frame.start,end:frame.end},{module:'Y5qM',name:'Q',start:heading.start,end:heading.end}];
  fs.writeFileSync(path.join(output,'codex-approval-source.json'),JSON.stringify({...manifest,spans},null,2)+'\n');
  return target;
}

export function prepareCodexTranscriptReference({base,cache,output}) {
  const root=path.resolve(base,'../../Resources/Reference/CodexTranscript');
  const {manifest,source,body}=readChunk(root,'SOURCE.json');
  const bubble=body('vHM0').find(node=>node.type==='FunctionDeclaration'&&node.id.name==='o');
  if(!bubble||!source.slice(bubble.start,bubble.end).includes('data-user-message-bubble'))throw Error('Missing original Codex user bubble');
  const target=path.join(cache,'sources/codex-transcript-reference.mjs');
  fs.writeFileSync(target,`import * as r from 'react/jsx-runtime';
import * as a from 'react/compiler-runtime';
const l={A:(...classes)=>classes.filter(Boolean).join(' ')};
const i={A:{bubble:'codex-user-bubble'}};
${source.slice(bubble.start,bubble.end)}
export {o as CodexReferenceBubble};
`);
  fs.writeFileSync(path.join(output,'codex-transcript-source.json'),JSON.stringify({...manifest,span:{module:'vHM0',name:'o',start:bubble.start,end:bubble.end}},null,2)+'\n');
  return {'@codex/transcript-bubble':target,'@codex/approval-reference':prepareApproval({root,cache,output})};
}
