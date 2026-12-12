import fs from 'node:fs';
import path from 'node:path';
import crypto from 'node:crypto';
import postcss from 'postcss';
import {closure} from '../../Scripts/inspect-renderer-closure.mjs';

// Extract inert, unchanged presentation declarations from the pinned app.
// The whole app module, its stores and its import initializers never execute.
export function prepareBotRailReference(base) {
 const sourceRoot=path.resolve(base,'../../Resources/Reference/BotMode/GrokBot/assets');
 const cache=path.join(process.env.PLAUDE_REFERENCE_CACHE||path.resolve(base,'../../.build/ReferenceCache'),'bot-rail');
 const output=path.resolve(base,'../../.build/ChatSurface');
 fs.mkdirSync(cache,{recursive:true});fs.mkdirSync(output,{recursive:true});
 const vendor=closure('index.eager-vendor-BwKbmZU5.js',['le'],[],sourceRoot);
 const hosts=['Q','Z','Y','so','K','Sx','nt','Wx'];
 const item=closure('index.eager-app-D1juOWZp.js',['cS','c5e','A8e'],hosts,sourceRoot);
 for(const result of [vendor,item])if(Object.keys(result.imports).length)throw Error('Grok rail acquired an app dependency: '+JSON.stringify(result.imports));
 const declarations=result=>result.declarations.map(d=>d.code).join('\n');
 fs.writeFileSync(path.join(cache,'stylex.mjs'),declarations(vendor)+'\nexport {le as props};\n');
 fs.writeFileSync(path.join(cache,'item.mjs'),`import * as Q from 'react/compiler-runtime';import * as Z from 'react/jsx-runtime';
import {props as so} from './stylex.mjs';
import {useRailIntl as Y,RailIcon as K,RailStatus as Sx,RailProgress as nt,RailActivity as Wx} from ${JSON.stringify(path.join(base,'bot-rail-host.jsx'))};
${declarations(item)}\nexport {cS as GrokRailItem,c5e as onRailKeyDown,A8e as railTabStop};\n`);
 const classes=new Set([...declarations(item).matchAll(/\bsand-[a-zA-Z0-9_-]+\b/g)].map(m=>m[0]));
 classes.delete('sand--default-marker');
 const cssFile=path.join(sourceRoot,'index-Dh7EWA8t.css'),cssSource=fs.readFileSync(cssFile,'utf8');
 const css=postcss.parse(cssSource),spans=[];
 css.walkRules(rule=>{
  if(![...rule.selector.matchAll(/\.([a-zA-Z0-9_-]+)/g)].some(m=>classes.has(m[1]))){rule.remove();return;}
  spans.push({start:rule.source.start.offset,end:rule.source.end.offset});
  // A sibling context button belongs to the same hover surface. Extend only
  // the trigger selector; keep every original paint declaration and curve.
  rule.selectors=rule.selectors.map(selector=>':where(.bot-rail) '+selector.replaceAll(':hover',':is(:hover,[data-rail-hovered])'));
 });
 const variables=new Set([...css.toString().matchAll(/--[a-zA-Z0-9_-]+/g)].map(m=>m[0]));
 function prune(container){for(const node of [...container.nodes||[]])if(node.type==='atrule'){
  if(node.name==='property'){if(!variables.has(node.params))node.remove();}
  else if(!['layer','media','supports','container'].includes(node.name)){node.remove();}
  else{prune(node);if(!node.nodes?.length)node.remove();}
 }}
 prune(css);
 fs.writeFileSync(path.join(output,'grok-rail.css'),css.toString());
 const proof=path.resolve(base,'../../Artifacts/bot-rail-20261115');fs.mkdirSync(proof,{recursive:true});
 const digest=text=>crypto.createHash('sha256').update(text).digest('hex');
 fs.writeFileSync(path.join(proof,'source-closure.json'),JSON.stringify({application:'Grok Bot',version:'0.78.1',
  sources:[vendor,item].map(r=>({file:r.file,sha256:digest(r.source),roots:r.roots,spans:r.declarations.map(({name,start,end})=>({name,start,end})),hostBindings:r===item?hosts:[]})),
  css:{file:path.basename(cssFile),sha256:digest(cssSource),spans,scopedTo:'.bot-rail',variables:[...variables].filter(v=>!v.startsWith('--x-'))},
  shippedAppStores:false,shippedOriginalAvatarAssets:false},null,2)+'\n');
 return path.join(cache,'item.mjs');
}
