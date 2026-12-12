import fs from 'node:fs';
import path from 'node:path';
import crypto from 'node:crypto';
import {fileURLToPath} from 'node:url';
import {parse} from '@babel/parser';

export const coopRoot=path.resolve(fileURLToPath(new URL('../../Resources/Companion/Coopanion/',import.meta.url)));
export const coopWeb=path.join(coopRoot,'Source/packages/cortico-world-desktop-pet/web');
export function verifyCoopanionSource(){
  const manifest=JSON.parse(fs.readFileSync(path.join(coopRoot,'UPSTREAM.json'),'utf8'));
  if(manifest.commit!=='8829fd4fd0916f2c65f824daa63e503eff042b8a')throw Error('Unreviewed Coopanion input');
  for(const f of manifest.files){const p=path.resolve(coopRoot,f.file);if(!p.startsWith(coopRoot+'/')||crypto.createHash('sha256').update(fs.readFileSync(p)).digest('hex')!==f.sha256)throw Error('Coopanion input changed: '+f.file);}
  return manifest;
}

// The original app combines its UI and Cortico transport in one module. Select
// complete AST declarations, byte-for-byte, so the actual component can run
// against our limited native host without importing that backend or Electron.
export function originalDeclarations(names){
  verifyCoopanionSource();
  const source=fs.readFileSync(path.join(coopWeb,'pet-app.js'),'utf8');
  const wanted=new Set(names),found=new Set(),parts=[];
  for(const node of parse(source,{sourceType:'module'}).program.body){
    const ids=node.type==='FunctionDeclaration'?[node.id.name]:node.type==='VariableDeclaration'?node.declarations.flatMap(d=>d.id.type==='Identifier'?[d.id.name]:[]):[];
    if(ids.some(n=>wanted.has(n))){parts.push(source.slice(node.start,node.end));ids.forEach(n=>found.add(n));}
  }
  for(const name of names)if(!found.has(name))throw Error('Missing upstream declaration: '+name);
  return parts.join('\n');
}
export function coopanionPlugin(){return {name:'reviewed-coopanion-components',setup(build){
  build.onResolve({filter:/^coopanion:parts$/},()=>({path:'parts',namespace:'coopanion'}));
  build.onLoad({filter:/.*/,namespace:'coopanion'},()=>({loader:'js',contents:`
    export function createHoverComponent(host){
      const globalThis=host.environment??{};
      const {tools,menu,body,at,sfx,ACTIONS,drawAction,available,refreshButtons,wireVoiceTool,overWheel,overSizer,sizer,clicksPass,placeTools}=host;
      let {prefs}=host;let T=0,item=null;const listen={phase:null};
      ${originalDeclarations(['MAX_HOVER','MENU_ROWS','TOOLS_LINGER','toolsUntil','toolsMuted','toolIds','renderTools','hold','endHold','cursor','TOOLS_MARGIN','overTools','toolsAnim','showTools','POP_OUT_MS','POP_IN_MS','reducedMotion','leaving','stagger','popIn','popOut','hideNow','stepTools','RETURN_MS','heldGroups','returning','follow'])}
      return {update(s){T=s.time;cursor.at=s.cursor;prefs=s.prefs;item=s.confirming?{kind:'ask',confirm:true,answered:false}:null;listen.phase=s.listening?'hearing':null;renderTools();stepTools();},
        follow(pointed,place){follow([tools],pointed,place);},over:overTools,
        mute(){toolsMuted=true;toolsUntil=0;showTools(false);},
        hide(){toolsUntil=0;hideNow(tools,toolsAnim);},dispose(){hideNow(tools,toolsAnim);for(const el of tools.children)clearTimeout(returning.get(el));}};
    }
    export function createBubbleHold(){
      let rect={left:0,right:0,top:0,bottom:0};const cursor={at:null},bubble={hidden:false,getBoundingClientRect:()=>rect};const clicksPass=()=>false;
      ${originalDeclarations(['inRect','heldByCursor'])}
      let item={cursorAt:null,cursorHolding:false};
      return {open(point){item={cursorAt:point,cursorHolding:false};},step(point,box){cursor.at=point;rect=box;return heldByCursor(item);}};
    }` }));
}};}
export function hoverStyles(){
  const css=fs.readFileSync(path.join(coopWeb,'pet.css'),'utf8');
  const sections=[['.menu.entering :is(','.menu [hidden]'],['.tools{position:fixed','/* pointed at:'],['.tool{transition:background','/* hover hints']];
  const parts=sections.map(([a,b])=>{const start=css.indexOf(a),end=css.indexOf(b,start+1);if(start<0||end<0)throw Error('Coopanion CSS section missing: '+a);return css.slice(start,end);});
  // Only the hover component is compiled. Menu/figure/other page CSS is not.
  parts.push(':is(.tools, .wheel, .sizer, .m-grid, .m-rail).returning{transition:left .26s cubic-bezier(.2,.7,.3,1), top .26s cubic-bezier(.2,.7,.3,1), right .26s cubic-bezier(.2,.7,.3,1)}');
  return parts.join('\n');
}
