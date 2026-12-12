import fs from 'node:fs';
import path from 'node:path';
import crypto from 'node:crypto';
import postcss from 'postcss';
import {closure,clearClosureCache} from '../../Scripts/inspect-renderer-closure.mjs';

// Only fixed presentation declarations execute. The original app module's
// account, voice transport, stores, feature experiments and telemetry do not.
export function prepareGrokBotUI(base){
 clearClosureCache();
 const root=path.resolve(base,'../../Resources/Reference/BotMode/GrokBot110');
 const manifest=JSON.parse(fs.readFileSync(path.join(root,'SOURCE.json'),'utf8'));
 const hash=value=>crypto.createHash('sha256').update(value).digest('hex');
 for(const [file,digest]of Object.entries(manifest.files))if(hash(fs.readFileSync(path.join(root,file)))!==digest)throw Error('Grok UI input changed: '+file);
 const cache=path.join(process.env.PLAUDE_REFERENCE_CACHE||path.resolve(base,'../../.build/ReferenceCache'),'grok-bot-ui');fs.mkdirSync(cache,{recursive:true});
 const primitive=closure('index.eager-app-Cji2jV06.js',['eA','t1','dk','uk','fk','ow','sw'],['Q','Z','Ga','azn','rw'],root,true);
 const button=closure('index.eager-app-Cji2jV06.js',['dT','rT'],['Q','Z','Ga','aT','b','rw','Vo','_e','Pet'],root,true);
 const failure=closure('index.eager-app-Cji2jV06.js',['Qzn'],['Q','Z','Ga','aT','rT','No','Y','wzn'],root,true);
 const liveHosts=['Q','Z','X','Ga','Y','JC','qC','yp','wp','$e','p9t','Zzn','dT','jn','Qzn','$zn','eBn','tBn','Ozn','i','No','t1'];
 const live=closure('index.eager-app-Cji2jV06.js',['Kzn','nBn','i1'],liveHosts,root,true);
 const receipt=closure('chunk-view-CFxM1i_V.js',['fe'],['A','k','M','E','te','t','ne','O','f','p','l','S','b','g','ue','de','D','o','T','y'],root);
 const shell=closure('chunk-receipt-shell-DcjWiAZW.js',['s','c'],['r','i'],root);
 for(const result of [primitive,button,failure,live,receipt,shell])if(Object.keys(result.imports).length)throw Error('Grok UI acquired an app service: '+JSON.stringify(result.imports));
 const code=result=>result.declarations.map(d=>d.code).join('\n');
 const classes=new Set([primitive,button,failure,live,receipt,shell].flatMap(result=>[...code(result).matchAll(/\bsand-[\w-]+\b/g)].map(m=>m[0])));
 const css=postcss.parse(fs.readFileSync(path.join(root,'index-BkOHlEB9.css'),'utf8'));
 const selected=[];css.walkRules(rule=>{if(rule.parent.type==='atrule'&&/keyframes$/.test(rule.parent.name))return;if([...rule.selector.matchAll(/\.([\w-]+)/g)].some(m=>classes.has(m[1])))selected.push(rule);});
 const usedAnimation=new Set();for(const rule of selected)rule.walkDecls(decl=>{if(/^animation/.test(decl.prop))for(const value of decl.value.matchAll(/\b(?:sand|k)[\w-]+\b/g))usedAnimation.add(value[0]);});
 const rules=selected.map(rule=>{let copy=rule.clone();copy.selectors=copy.selectors.map(selector=>':where(.grok-call-ui,.grok-sleep) '+selector);for(let parent=rule.parent;parent&&parent.type!=='root';parent=parent.parent)if(parent.type==='atrule'&&parent.name!=='layer'){const wrapper=parent.clone({nodes:[]});wrapper.append(copy);copy=wrapper;}return copy.toString();});
 css.walkAtRules(rule=>{if(/keyframes$/.test(rule.name)&&usedAnimation.has(rule.params))rules.push(rule.toString());});
 const selectedCSS=rules.join('\n'),variables=[...new Set([...selectedCSS.matchAll(/--[\w-]+/g)].map(m=>m[0]))];
 const typeTokens=new Map();css.walkDecls(decl=>{if(variables.includes(decl.prop)&&/^(?:--sand-(?:font|line|letter)|--cursor-)/.test(decl.prop)&&!typeTokens.has(decl.prop))typeTokens.set(decl.prop,decl.value);});
 const styles=':where(.grok-call-ui,.grok-sleep){'+[...typeTokens].map(([key,value])=>key+':'+value).join(';')+'}\n'+selectedCSS+'\n'+fs.readFileSync(path.join(base,'grok-bot-ui.css'),'utf8');
 fs.writeFileSync(path.join(cache,'primitives.mjs'),`import * as Q from 'react/compiler-runtime';import * as Z from 'react/jsx-runtime';import {props as Ga} from '../bot-rail/stylex.mjs';const rw=(...values)=>values.filter(Boolean).join(' ');const azn=({text})=>text;\n${code(primitive)}\nexport {Ga as grokProps,eA as GrokSleep,t1 as GrokTranscriptTurn,dk as GrokLabel,uk as GrokRow,fk as GrokChip,ow as grokTypography,sw as grokWeight};export const grokStyles=${JSON.stringify(styles)};\n`);
 fs.writeFileSync(path.join(cache,'button.mjs'),`import * as Q from 'react/compiler-runtime';import * as Z from 'react/jsx-runtime';import {grokProps as Ga} from './primitives.mjs';import {NativeIcon as aT,NativeButtonPrimitive as Vo,NativeButtonGlyph as b} from ${JSON.stringify(path.join(base,'grok-bot-ui-ports.jsx'))};const rw=(...values)=>values.filter(Boolean).join(' '),_e=({children})=>children,Pet=()=>({});\n${code(button)}\nexport {dT as GrokIconButton,rT as GrokTextButton};\n`);
 fs.writeFileSync(path.join(cache,'failure.mjs'),`import * as Q from 'react/compiler-runtime';import * as Z from 'react/jsx-runtime';import {grokProps as Ga} from './primitives.mjs';import {NativeIcon as aT,NativeFailureActions as rT,NativeFailureMessage as wzn,useGrokIntl as Y,GrokMessage as No} from ${JSON.stringify(path.join(base,'grok-bot-ui-ports.jsx'))};\n${code(failure)}\nexport {Qzn as GrokCallFailure};\n`);
 let liveSource=code(live);
 const settings='onClick:()=>ee(`settings`)';if(!liveSource.includes(settings))throw Error('Missing native settings port');liveSource=liveSource.replace(settings,'onClick:e.onSettings');
 fs.writeFileSync(path.join(cache,'live.mjs'),`import * as Q from 'react/compiler-runtime';import * as Z from 'react/jsx-runtime';import * as X from 'react';import {grokProps as Ga,GrokTranscriptTurn as t1} from './primitives.mjs';import {GrokIconButton as dT} from './button.mjs';import {useGrokIntl as Y,GrokMessage as No,NativeVoiceHead as Zzn,NativeTooltip as jn,NativeScrollArea as i,NativeFailure as Qzn} from ${JSON.stringify(path.join(base,'grok-bot-ui-ports.jsx'))};const JC=()=>({stop(){}}),qC=()=>({noteUiOpened(){}}),yp=()=>false,wp=()=>()=>{},$e=X.useEffect,p9t=()=>true,$zn=Qzn,eBn=()=>null,tBn=()=>null,Ozn=()=>null;\n${liveSource}\nexport {Kzn as GrokLiveCall};\n`);
 fs.writeFileSync(path.join(cache,'shell.mjs'),`import * as r from 'react/compiler-runtime';import * as i from 'react';\n${code(shell)}\nexport {s as receiptStyle,c as useReceiptSize};\n`);
 fs.writeFileSync(path.join(cache,'receipt.mjs'),`import * as A from 'react/compiler-runtime';import * as k from 'react';import * as M from 'react/jsx-runtime';import {receiptStyle as O,useReceiptSize as ne} from './shell.mjs';import {grokProps as E,GrokLabel as f,GrokRow as p,GrokChip as l,GrokTranscriptTurn as g,grokTypography as T,grokWeight as o} from './primitives.mjs';import {GrokIconButton as S} from './button.mjs';import {useGrokIntl as te,GrokMessage as D,NativeScrollArea as t,NativeIcon as b} from ${JSON.stringify(path.join(base,'grok-bot-ui-ports.jsx'))};const y=(text,count)=>[...text].slice(0,count).join(''),ue=()=>null,de=()=>null;\n${code(receipt)}\nexport {fe as GrokCallReceipt};\n`);
 const proof=path.resolve(base,'../../Artifacts/bot-ui-20261115');fs.mkdirSync(proof,{recursive:true});fs.writeFileSync(path.join(proof,'source-closure.json'),JSON.stringify({...manifest,roots:[primitive,button,failure,live,receipt,shell].map(r=>({file:r.file,roots:r.roots,spans:r.declarations.map(({name,start,end})=>({name,start,end}))})),cssVariables:variables,nativePorts:'grok-bot-ui-ports.jsx',settingsPort:'Original settings button opens the existing native verified menu',failurePort:'Original Qzn/a1 uses native error text; its action slot contains actual rT retry/close buttons routed through the verified call lifetime'},null,2)+'\n');
 clearClosureCache();
 return {'@grok/primitives':path.join(cache,'primitives.mjs'),'@grok/button':path.join(cache,'button.mjs'),'@grok/failure':path.join(cache,'failure.mjs'),'@grok/live':path.join(cache,'live.mjs'),'@grok/receipt':path.join(cache,'receipt.mjs')};
}
