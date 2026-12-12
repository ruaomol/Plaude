// Portable UI portion of Claude's register(on)/Mods API. Execution stays in a
// dedicated worker; Pi owns prompts, tools, permissions and model calls.
const events=new Set(['session.start','session.end','session.measure','turn.start','turn.complete','command.run','ui.render','ui.press','ui.input','ui.select','ui.close']);
const elements=new Set(['Box','Text','Button','Input','Select','Svg']);
const plain=value=>value===undefined?null:JSON.parse(JSON.stringify(value));
const freeze=value=>{if(value&&typeof value==='object'){Object.values(value).forEach(freeze);Object.freeze(value);}return value;};
export function createModRuntime({request,changed}) {
 let snapshot={},plugin={},generation=0,callbacks=new Map(),commands=[],panes=[],handlers=[];
 const unsupported=name=>{throw Error(name+' is unavailable in the Pi UI Mods adapter. Use Pi plugins for execution hooks.');};
 const on=(event,matcher,hook)=>{
  if(typeof matcher==='function'){hook=matcher;matcher={};}
  if(!events.has(event)||typeof hook!=='function')throw Error('Unsupported UI Mod event: '+event);
  const row={event,matcher:matcher||{},hook};handlers.push(row);return{catch:fn=>{row.failure=fn;}};
 };
 const api={
  plugin:{get name(){return plugin.name;},get root(){return plugin.root||'';}},
  ui:{
   resolve:()=>Object.fromEntries([...elements].map(type=>[type,props=>{
    const {children,...rest}=props||{},out={...rest};
    for(const [key,event]of[['onPress','press'],['onChange','change'],['onSubmit','submit'],['onSelect','select']])if(typeof out[key]==='function'){
     if(!out.key)throw Error(type+' requires a stable key for callbacks');
     callbacks.set(generation+':'+out.key+':'+event,out[key]);delete out[key];
    }
    return{type,held:generation,props:plain(out),children:(Array.isArray(children)?children:[children]).flat(Infinity).filter(v=>v!==undefined&&v!==null&&v!==false)};
   }])),
   invalidate:async site=>{if(site!=='ui.render')unsupported('ui.invalidate('+site+')');changed();},
   open:async pane=>{if(!pane||!pane.id||!pane.title||panes.length>=4)throw Error('A UI Mod can open at most four named panes');panes=[...panes.filter(p=>p.id!==pane.id),plain(pane)];changed();return{};},
   close:async id=>{panes=panes.filter(p=>p.id!==(typeof id==='string'?id:id.id));changed();return{};},
   panes:async()=>plain(panes),
  },
  command:{register:async command=>{if(!/^[a-z][a-z0-9-]{0,39}$/.test(command.name))throw Error('Invalid mod command');commands=[...commands.filter(c=>c.name!==command.name),plain(command)];changed();return{};},list:async()=>plain(commands)},
  store:{get:async key=>plain(snapshot.store?.[key]),keys:async()=>Object.keys(snapshot.store||{}),set:async(key,value)=>request('store',{key,value:plain(value)}),delete:async key=>request('store',{key,remove:true})},
  session:{id:async()=>snapshot.sessionID||'',cwd:async()=>snapshot.workspace||'',model:async()=>snapshot.model||'',usage:async()=>plain(snapshot.usage||{}),turns:async()=>snapshot.turns||0,version:async()=>({application:'Plaude',adapter:'pi-ui-mods/1'})},
  agent:{list:async()=>plain(snapshot.agents||[])},
  clock:{now:async()=>Date.now()},
 };
 for(const name of ['tool','model','prompt','turn','config','settings','env','fs','http','process','mcp','audio','theme','state'])api[name]=new Proxy({}, {get:(_,method)=>()=>unsupported('$.'+name+'.'+String(method))});
 async function dispatch(event,input={}) {
  const matched=handlers.filter(h=>h.event===event&&Object.entries(h.matcher).every(([key,value])=>input[key]===value));
  const invoke=async(index,e)=>{
   const row=matched[index];if(!row)return event==='ui.render'?null:{};
   const next=Object.assign(e=>invoke(index+1,e),{signal:new AbortController().signal,origin:{plugin:'engine',tier:'core'},budget:{ms:1500,remainingMs:1500}});
   try{return await row.hook(api,freeze(plain(e)),next);}catch(error){if(!row.failure)throw error;next.error={kind:'throw',message:String(error)};return row.failure(api,e,next);}
  };
  return invoke(0,input);
 }
 return{
  async load(register,info,initial){plugin=info;snapshot=initial;await register(on,info.options||{});await dispatch('session.start',{sessionId:snapshot.sessionID});},
  async update(next){const previous=snapshot;snapshot=next;if(previous.running!==next.running)await dispatch(next.running?'turn.start':'turn.complete',{});await dispatch('session.measure',{});},
  async draw(){generation++;callbacks=new Map();const band=await dispatch('ui.render',{surface:'desktop',component:'AbovePrompt',props:{}}),drawn=[];for(const pane of panes)drawn.push({...pane,tree:await dispatch('ui.render',{surface:'desktop',component:'Pane',requestId:pane.id,props:{title:pane.title,isFocused:true}})});return{band,panes:drawn,commands};},
  async command(command,args=''){return dispatch('command.run',{command,args});},
  async interact({held,element,event}){if(held!==generation)throw Error('This mod control has expired');const kind=event.type==='press'?'press':event.type==='select'?'select':event.kind;const fn=callbacks.get(held+':'+element+':'+kind);if(fn)await fn(event.value);else await dispatch(event.type==='press'?'ui.press':event.type==='select'?'ui.select':'ui.input',{key:element,...event});},
  async close(id){await dispatch('ui.close',{id,origin:{kind:'person'}});panes=panes.filter(p=>p.id!==id);},
 };
}
