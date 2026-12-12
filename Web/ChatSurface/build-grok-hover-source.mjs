import fs from 'node:fs';
import path from 'node:path';
import crypto from 'node:crypto';
import postcss from 'postcss';
import {parse} from '@babel/parser';
import {closure,clearClosureCache} from '../../Scripts/inspect-renderer-closure.mjs';

// Inert fixed UI declarations only; importing the original application, its
// providers/stores, profile data or initializers is deliberately impossible.
export function prepareGrokHoverSource(base,{sourceRoot=path.resolve(base,'../../Resources/Reference/BotMode/GrokBot110'),ports=path.join(base,'grok-hover-ports.jsx')}={}){
 clearClosureCache();
 const files={app:'index.eager-app-Cji2jV06.js',platform:'index.eager-platform-B-dP4sqR.js',vendor:'index.eager-vendor-4K645d8W.js',css:'index-BkOHlEB9.css'};
 const manifest=JSON.parse(fs.readFileSync(path.join(sourceRoot,'SOURCE.json'),'utf8'));
 const hash=data=>crypto.createHash('sha256').update(data).digest('hex');
 if(manifest.version!=='1.1.0')throw Error('Grok hover requires fixed 1.1.0 inputs');
 for(const file of Object.values(files))if(!manifest.files?.[file]||hash(fs.readFileSync(path.join(sourceRoot,file)))!==manifest.files[file])throw Error('Unpinned Grok hover input: '+file);
 const cache=path.join(process.env.PLAUDE_REFERENCE_CACHE||path.resolve(base,'../../.build/ReferenceCache'),'grok-hover');fs.mkdirSync(cache,{recursive:true});
 const trigger=closure(files.platform,['Lf'],['H','W','Me','Be','Ge','If','Ud'],sourceRoot,true);
 const primitives=closure(files.vendor,['Zh','ng','tg','Xs'],['s','J','li','i','o'],sourceRoot,true);
 // Base UI's React 19 store wrapper installs its before/after hook table in
 // one top-level registration. Declaration-only dependency traversal cannot
 // discover this required initializer. Retain that exact pinned expression,
 // without importing unrelated vendor/application startup side effects.
 const vendorSource=fs.readFileSync(path.join(sourceRoot,files.vendor),'utf8');
 const registrations=parse(vendorSource,{sourceType:'module'}).program.body.filter(node=>node.type==='ExpressionStatement'&&node.expression.type==='CallExpression'&&node.expression.callee.type==='Identifier'&&node.expression.callee.name==='Xs');
 if(registrations.length!==1||!vendorSource.slice(registrations[0].start,registrations[0].end).includes('syncHooks'))throw Error('Missing original PreviewCard store hook registration');
 const hookRegistration=registrations[0],hookSource=vendorSource.slice(hookRegistration.start,hookRegistration.end);
 const shell=closure(files.platform,['Al','Ml','wf','Tf','zl'],[],sourceRoot,true);
 const content=closure(files.app,['Evt'],['Q','Z','Y','vvt','cd','H_t','Ga','rw','mA','QC','No','vE','aT'],sourceRoot,true);
 for(const result of [trigger,primitives,shell,content])if(Object.keys(result.imports).length)throw Error('Grok hover acquired an app service: '+JSON.stringify(result.imports));
 const code=result=>result.declarations.map(d=>d.code).join('\n');
 // These exact CommonJS adapter semantics are the three-argument helper in
 // rolldown's static runtime. o supplies the one host React instance.
 const commonJS='const i=(e,t)=>()=>(t||(e((t={exports:{}}).exports,t,t.exports),e=null),t.exports);const o=()=>s;';
 fs.writeFileSync(path.join(cache,'preview-primitives.mjs'),`import * as s from 'react';import * as J from 'react/jsx-runtime';import * as li from 'react-dom';\n${commonJS}\n${code(primitives)}\n${hookSource}\nexport {Zh as PreviewRoot,ng as PreviewTrigger,tg as PreviewPortal};\n`);
 const classNames=new Set([...(code(content)+'\n'+code(shell)).matchAll(/\b(?:sand|ui)-[\w-]+/g)].map(m=>m[0]));
 const css=postcss.parse(fs.readFileSync(path.join(sourceRoot,files.css),'utf8')),rules=[];
 css.walkRules(rule=>{if(rule.parent.type==='atrule'&&/keyframes$/.test(rule.parent.name))return;if([...rule.selector.matchAll(/\.([\w-]+)/g)].some(m=>classNames.has(m[1])))rules.push(rule);});
 const cssText=rules.map(rule=>{let copy=rule.clone();copy.selectors=copy.selectors.map(selector=>':where(.grok-contact-hover) '+selector);for(let parent=rule.parent;parent&&parent.type!=='root';parent=parent.parent)if(parent.type==='atrule'&&parent.name!=='layer'){const wrapper=parent.clone({nodes:[]});wrapper.append(copy);copy=wrapper;}return copy.toString();}).join('\n');
 const variables=[...new Set([...cssText.matchAll(/--[\w-]+/g)].map(m=>m[0]))],tokens=new Map();css.walkDecls(d=>{if(variables.includes(d.prop)&&/^(?:--sand-(?:font|line|letter)|--cursor-)/.test(d.prop)&&!tokens.has(d.prop))tokens.set(d.prop,d.value);});
 const styles=':where(.grok-contact-hover){'+[...tokens].map(([k,v])=>k+':'+v).join(';')+'}\n'+cssText+'\n'+fs.readFileSync(path.join(base,'grok-hover.css'),'utf8');
 fs.writeFileSync(path.join(cache,'hover.mjs'),`import * as H from 'react';import * as W from 'react/jsx-runtime';import * as Q from 'react/compiler-runtime';import * as Z from 'react/jsx-runtime';import {PreviewRoot as Me,PreviewTrigger as Be,PreviewPortal as Ge} from './preview-primitives.mjs';import {grokProps as Ga} from '@grok/primitives';import {useGrokHoverIntl as Y,GrokHoverMessage as No,NativeRailPreviewAvatar as mA,nativeHoverStatus as vvt,nativeHoverMode as cd,nativeAwaitingReason as H_t,NativePreviewContent as If} from ${JSON.stringify(ports)};import {NativeIcon as aT} from ${JSON.stringify(path.join(base,'grok-bot-ui-ports.jsx'))};const Ud=()=>null,rw=(...values)=>values.filter(Boolean).join(' '),vE=()=>null,QC={'--sand-bg-elevated':'var(--sand-bg-elevated)'};\n${code(trigger)}\n${code(shell)}\n${code(content)}\nexport {Lf as GrokPreviewCard,Evt as GrokRailPreviewContent};export const grokHoverStyles=${JSON.stringify(styles)};export const scopedCSS=grokHoverStyles;export const grokHoverSurfaceProps=Ga(Al.popupShadow,Al.popupRadius,Ml,wf.base,wf.width(260),eM.surface);export const grokHoverContentProps=Ga(zl,Tf.base,eM.content);\n`);
 const proof={...manifest,scope:'Pure PreviewCard Root/Trigger/Portal and original contact content; native pointer hold and surface are ports, no app stores, cloud bootstrap or second message renderer',roots:[trigger,primitives,shell,content].map(r=>({file:r.file,roots:r.roots,spans:r.declarations.map(({name,start,end})=>({name,start,end}))})),reactStoreHookRegistration:{file:files.vendor,start:hookRegistration.start,end:hookRegistration.end,sha256:hash(hookSource)},ports:path.basename(ports),cssVariables:variables,defaults:{openDelay:250,closeDelay:100,offset:8,placement:'right',width:260,maxHeight:300},nativeContentPort:'If renders no DOM popup; controlled onOpenChange drives an existing native child surface. Cross-window hover retention is the native host’s responsibility.'};
 const dir=path.resolve(base,'../../Artifacts/grok-contact-hover-20261115');fs.mkdirSync(dir,{recursive:true});fs.writeFileSync(path.join(dir,'source-closure.json'),JSON.stringify(proof,null,2)+'\n');
 clearClosureCache();return {'@grok/hover':path.join(cache,'hover.mjs')};
}
