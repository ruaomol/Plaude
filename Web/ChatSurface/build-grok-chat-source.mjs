import fs from 'node:fs';
import path from 'node:path';
import crypto from 'node:crypto';
import postcss from 'postcss';
import {closure,clearClosureCache} from '../../Scripts/inspect-renderer-closure.mjs';

// Actual Grok 1.1 message geometry. Only body slots and unavailable cloud
// channel/media services are ports; the pinned bubble/adjacency code executes.
export function prepareGrokChatSource(base){
 clearClosureCache();
 const root=path.resolve(base,'../../Resources/Reference/BotMode/GrokBot110'),file='index.eager-app-Cji2jV06.js';
 const manifest=JSON.parse(fs.readFileSync(path.join(root,'SOURCE.json'),'utf8'));
 for(const [name,digest]of Object.entries(manifest.files))if(crypto.createHash('sha256').update(fs.readFileSync(path.join(root,name))).digest('hex')!==digest)throw Error('Grok message input changed: '+name);
 const ports=['Q','Z','X','Y','hI','_yn','yp','Ga','rw','HY','Tn','Est','vB','rH','Tbn','xbn','pX','TU','SU','hbn','v6t','XMt','Vyn','r6t','LY','$8t'];
 const source=closure(file,['hX','mX','gX'],ports,root,true);
 if(Object.keys(source.imports).length||source.globals.some(name=>name!=='Symbol'))throw Error('Grok message acquired an app service: '+JSON.stringify({imports:source.imports,globals:source.globals}));
 const code=source.declarations.map(d=>d.code).join('\n'),classes=new Set([...code.matchAll(/\bsand-[\w-]+\b/g)].map(m=>m[0]));
 const css=postcss.parse(fs.readFileSync(path.join(root,'index-BkOHlEB9.css'),'utf8')),selected=[];
 css.walkRules(rule=>{if(rule.parent.type==='atrule'&&/keyframes$/.test(rule.parent.name))return;if([...rule.selector.matchAll(/\.([\w-]+)/g)].some(m=>classes.has(m[1])))selected.push(rule);});
 const rules=selected.map(rule=>{let copy=rule.clone();copy.selectors=copy.selectors.map(selector=>'.grok-chat-ui '+selector);for(let parent=rule.parent;parent&&parent.type!=='root';parent=parent.parent)if(parent.type==='atrule'&&parent.name!=='layer'){const wrapper=parent.clone({nodes:[]});wrapper.append(copy);copy=wrapper;}return copy.toString();}).join('\n');
 const variables=new Set([...rules.matchAll(/--[\w-]+/g)].map(m=>m[0])),tokens=new Map();
 css.walkDecls(decl=>{if(variables.has(decl.prop)&&/^(?:--sand-(?:font|line|letter|transcript-prose)|--cursor-(?:spacing|font-size))/.test(decl.prop)&&!tokens.has(decl.prop))tokens.set(decl.prop,decl.value);});
 const styles='.grok-chat-ui{'+[...tokens].map(([key,value])=>key+':'+value).join(';')+'}\n'+rules+'\n'+fs.readFileSync(path.join(base,'grok-chat.css'),'utf8');
 const cache=path.join(process.env.PLAUDE_REFERENCE_CACHE||path.resolve(base,'../../.build/ReferenceCache'),'grok-chat');fs.mkdirSync(cache,{recursive:true});
 const portsPath=JSON.stringify(path.join(base,'grok-chat-ports.jsx'));
 fs.writeFileSync(path.join(cache,'message.mjs'),`import * as Q from 'react/compiler-runtime';import * as Z from 'react/jsx-runtime';import * as X from 'react';import {grokProps as Ga} from '@grok/primitives';import {useMessageIntl as Y,useMessageName as hI,useMessageAuthor as _yn,NativeMessageAuthor as HY,NativeMessageText as Tn,NativeMessageBody as TU,NativeUserBody as LY} from ${portsPath};const rw=(...values)=>values.filter(Boolean).join(' '),yp=()=>false,pX=()=>null,hbn=()=>null,v6t=entry=>({content:entry.content||'',kind:'text'}),XMt=()=>false,r6t=()=>false,SU=({children})=>children,$8t=({children})=>children,Est=()=>null,vB=()=>null,rH=({children})=>children,Tbn=()=>null,xbn=()=>null,Vyn=()=>null;\n${code}\nexport {hX as GrokAssistantMessage,gX as GrokUserMessage};export const grokChatStyles=${JSON.stringify(styles)};\n`);
 const proof=path.resolve(base,'../../Artifacts/bot-renderer-ownership-20261115');fs.mkdirSync(proof,{recursive:true});
 fs.writeFileSync(path.join(proof,'source-closure.json'),JSON.stringify({version:manifest.version,files:manifest.files,file,roots:source.roots,spans:source.declarations.map(({name,start,end})=>({name,start,end})),bodyPorts:'Original mX prose geometry → existing safe Markdown/math/Intelligent UI React slot; native user body → existing HumanText; no cloud renderer or app store',cssVariables:[...variables]},null,2)+'\n');
 clearClosureCache();return {'@grok/chat':path.join(cache,'message.mjs')};
}
