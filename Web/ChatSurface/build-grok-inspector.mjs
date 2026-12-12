import fs from 'node:fs';
import path from 'node:path';
import crypto from 'node:crypto';
import postcss from 'postcss';
import {closure,clearClosureCache} from '../../Scripts/inspect-renderer-closure.mjs';

export function prepareGrokInspector(base){
 clearClosureCache();
 const root=path.resolve(base,'../../Resources/Reference/BotMode/GrokBot110'),manifest=JSON.parse(fs.readFileSync(path.join(root,'SOURCE.json'),'utf8'));
 for(const [file,digest]of Object.entries(manifest.files))if(crypto.createHash('sha256').update(fs.readFileSync(path.join(root,file))).digest('hex')!==digest)throw Error('Grok inspector input changed: '+file);
 const cache=path.join(process.env.PLAUDE_REFERENCE_CACHE||path.resolve(base,'../../.build/ReferenceCache'),'grok-inspector');fs.mkdirSync(cache,{recursive:true});
 const host=['Q','Z','X','Ga','aT','dT','cT','bCt','jn','vCt','Zr'];
 const result=closure('index.eager-app-Cji2jV06.js',['fN','pN','mN','xN'],host,root);
 if(Object.keys(result.imports).length)throw Error('Grok inspector acquired an application store: '+JSON.stringify(result.imports));
 const source=result.declarations.map(d=>d.code).join('\n'),classes=new Set([...source.matchAll(/\bsand-[\w-]+\b/g)].map(m=>m[0]));
 const originalCSS=fs.readFileSync(path.join(root,'index-BkOHlEB9.css'),'utf8'),css=postcss.parse(originalCSS),rules=[];
 css.walkRules(rule=>{if(rule.parent.type==='atrule'&&/keyframes$/.test(rule.parent.name))return;if(![...rule.selector.matchAll(/\.([\w-]+)/g)].some(m=>classes.has(m[1])))return;let copy=rule.clone();copy.selectors=copy.selectors.map(s=>'.grok-inspector '+s);for(let p=rule.parent;p&&p.type!=='root';p=p.parent)if(p.type==='atrule'&&p.name!=='layer'){const wrapper=p.clone({nodes:[]});wrapper.append(copy);copy=wrapper;}rules.push(copy.toString());});
 const styles=rules.join('\n');
 fs.writeFileSync(path.join(cache,'inspector.mjs'),`import * as Q from 'react/compiler-runtime';import * as Z from 'react/jsx-runtime';import * as X from 'react';import {grokProps as Ga} from '@grok/primitives';import {GrokIconButton as dT} from '@grok/button';import {NativeIcon as aT} from ${JSON.stringify(path.join(base,'grok-bot-ui-ports.jsx'))};const cT={keyboardFocus:{}},vCt=X.createContext(false),bCt=()=>null,jn=({children})=>children,Zr=({children})=>children;\n${source}\nexport {fN as GrokInspectorSection,pN as GrokInspectorCard,mN as GrokInspectorHeadingAction,xN as GrokInspectorRow};export const inspectorStyles=${JSON.stringify(styles)};\n`);
 fs.writeFileSync(path.join(cache,'source-closure.json'),JSON.stringify({...manifest,roots:result.roots,hostBindings:host,spans:result.declarations.map(({name,start,end})=>({name,start,end})),accountStores:false,originalAvatarAssets:false},null,2)+'\n');
 clearClosureCache();return {'@grok/inspector':path.join(cache,'inspector.mjs')};
}
