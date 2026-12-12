import React,{useEffect,useLayoutEffect,useRef,useState}from'react';
import{createRoot}from'react-dom/client';
import{Provider,Button,Icon}from'@desktop/ui';
import{renderModElement,withinModBudget}from'@desktop/mod-elements';
import workerSource from'@desktop/mod-worker';
import{modStoreRequest}from'./mods-store-request.mjs';
import{setInterfaceLocale,formatInterfaceMessage}from'./localization.mjs';
const ui=text=>formatInterfaceMessage({defaultMessage:text});
let receive;window.plaudeWorkspaceUpdate=snapshot=>{setInterfaceLocale(snapshot.locale);receive?.(snapshot);};
const post=body=>window.webkit?.messageHandlers?.workspace?.postMessage(body);
function validTree(tree){if(tree==null)return true;if(!withinModBudget(tree)||JSON.stringify(tree).length>200000)return false;const stack=[tree],allowed=new Set(['Box','Text','Button','Input','Select','Svg']);while(stack.length){const node=stack.pop();if(typeof node==='string')continue;if(!node||!allowed.has(node.type)||typeof node.props!=='object')return false;stack.push(...(node.children||[]));}return true;}
function Element({tree,interact}){
 const host=useRef(null);
 useLayoutEffect(()=>{const node=tree&&validTree(tree)?renderModElement(tree,interact):null;host.current?.replaceChildren(...(node?[node]:[]));},[tree,interact]);
 return <div ref={host} className="desktop-mod-elements"/>;
}
function Mod({mod,snapshot,action}){
 const[output,setOutput]=useState(null),[error,setError]=useState(''),client=useRef(null),latest=useRef(snapshot);latest.current=snapshot;
 useEffect(()=>{
  const url=URL.createObjectURL(new Blob([workerSource],{type:'text/javascript'})),worker=new Worker(url,{type:'module'});URL.revokeObjectURL(url);
  let sequence=0,dead=false,tail=Promise.resolve();const jobs=new Map(),storeRequests=new Map(),nonce=crypto.randomUUID();
  const fail=message=>{if(dead)return;dead=true;setError(message);worker.terminate();for(const job of jobs.values()){clearTimeout(job.timer);job.reject(Error(message));}jobs.clear();};
  const send=(operation,value)=>{tail=tail.catch(()=>{}).then(()=>new Promise((resolve,reject)=>{if(dead){reject(Error('Mod stopped'));return;}const id=String(++sequence),timer=setTimeout(()=>fail(ui('UI Mod timed out. Disable or reload it.')),2000);jobs.set(id,{resolve,reject,timer});worker.postMessage({id,operation,value});}));return tail;};
  const projected=()=>({sessionID:latest.current.sessionID,workspace:latest.current.workspace,model:latest.current.model,usage:latest.current.usage,agents:latest.current.agents,turns:latest.current.turns,running:latest.current.running,store:latest.current.stores?.[mod.id]||{}});
  worker.onmessage=({data})=>{
   if(data.operation==='store'){
    const requestID=nonce+':'+data.id;
    try{const value=JSON.stringify(modStoreRequest(mod,requestID,data.value));if(new TextEncoder().encode(value).length>90000)throw Error(ui('UI Mod store value is too large.'));storeRequests.set(requestID,data.id);action('modStore',value);}
    catch(error){worker.postMessage({operation:'ack',id:data.id,error:String(error.message)});}return;
   }
   const job=jobs.get(data.id);if(!job)return;clearTimeout(job.timer);jobs.delete(data.id);
   if(data.error){setError(data.error);job.reject(Error(data.error));return;}
   const next=data.output;if(!validTree(next?.band)||(next?.panes||[]).some(p=>!validTree(p.tree))){fail(ui('UI Mod returned an invalid element tree.'));return;}
   setOutput(next);setError('');job.resolve(next);
  };
  worker.onerror=event=>fail(event.message||ui('UI Mod failed to load.'));
  const api={send,projected,ack:acks=>{for(const ack of acks||[]){const id=storeRequests.get(ack.requestID);if(!id)continue;storeRequests.delete(ack.requestID);worker.postMessage({operation:'ack',id,error:ack.error,value:ack.value});}},update:()=>send('update',projected()).catch(()=>{})};
  client.current=api;send('load',{source:mod.source,plugin:{name:mod.id,options:{locale:latest.current.locale}},snapshot:projected()}).catch(()=>{});
  return()=>{dead=true;client.current=null;worker.terminate();for(const job of jobs.values()){clearTimeout(job.timer);job.reject(Error('Mod unloaded'));}};
 },[mod.id,mod.revision]);
 useEffect(()=>{client.current?.ack(snapshot.acks);},[snapshot.acks]);
 useEffect(()=>{const timer=setTimeout(()=>client.current?.update(),100);return()=>clearTimeout(timer);},[snapshot.sessionID,snapshot.running,snapshot.model,JSON.stringify(snapshot.usage),JSON.stringify(snapshot.agents),JSON.stringify(snapshot.stores)]);
 const interact=React.useCallback(value=>{client.current?.send('interact',value).catch(()=>{});},[]);
 return <section data-ui-mod={mod.id} className="desktop-ui-mod">{error?<p role="alert" className="text-danger">{mod.name}: {error}</p>:<><Element tree={output?.band} interact={interact}/>{output?.panes?.map(pane=><section key={pane.id} className="desktop-mod-pane"><header><span>{pane.title}</span><Button icon="X" iconOnly variant="ghost" size="sm" aria-label={ui('Close')} onClick={()=>client.current?.send('close',pane.id).catch(()=>{})}/></header><Element tree={pane.tree} interact={interact}/></section>)}{(output?.commands||[]).length>0&&<div className="desktop-mod-commands">{output.commands.map(command=><Button key={command.name} variant="ghost" size="sm" onClick={()=>client.current?.send('command',{command:command.name,args:''}).catch(()=>{})}>/{command.name}</Button>)}</div>}</>}</section>;
}
function App(){
 const[snapshot,setSnapshot]=useState(null),root=useRef(null);
 useLayoutEffect(()=>{receive=setSnapshot;post({action:'ready'});return()=>{receive=undefined;};},[]);
 const action=React.useCallback((action,value='')=>{if(snapshot)post({action,value,sessionID:snapshot.sessionID,scene:snapshot.scene,bridgeIdentity:snapshot.bridgeIdentity});},[snapshot]);
 const current=useRef(action);current.current=action;const act=React.useCallback((...args)=>current.current(...args),[]);
 useEffect(()=>{if(!snapshot?.manager||!root.current)return;root.current.scrollTop=0;},[snapshot?.manager]);
 useLayoutEffect(()=>{if(!snapshot)return;document.documentElement.dataset.mode=snapshot.dark?'dark':'light';document.documentElement.style.colorScheme=snapshot.dark?'dark':'light';const measured=root.current;if(!measured||snapshot.manager)return;let last=0;const observer=new ResizeObserver(()=>{const height=Math.ceil(measured.getBoundingClientRect().height);if(height!==last){last=height;act('modHeight',String(height));}});observer.observe(measured);return()=>observer.disconnect();},[snapshot?.dark,snapshot?.manager,act]);
 if(!snapshot)return null;
 return <Provider mode={snapshot.dark?'dark':'light'} platform="desktop" density="comfortable" font="anthropic" locale={snapshot.locale}><div ref={root} className={snapshot.manager?'desktop-mod-manager':'desktop-mod-band'}>{snapshot.manager?<><header><h1>{ui('UI Mods')}</h1><div><Button variant="secondary" size="sm" onClick={()=>act('modCreate')}>{ui('Create with Pi')}</Button><Button variant="secondary" size="sm" onClick={()=>act('modImport')}>{ui('Import…')}</Button><Button icon="ArrowClockwise" iconOnly variant="ghost" size="sm" aria-label={ui('Reload')} onClick={()=>act('modReload')}/></div></header><p className="text-muted-as-secondary">{ui('Local interface extensions using Pi session data.')}</p>{snapshot.mods.map(mod=><article key={mod.id}><Icon name="Plugin" size="md"/><div><strong>{mod.name}</strong><p className="text-muted-as-secondary">{mod.description}</p></div><Button variant={mod.enabled?'secondary':'primary'} size="sm" onClick={()=>act('modToggle',mod.id)}>{ui(mod.enabled?'Disable':'Enable')}</Button></article>)}{snapshot.error&&<p role="alert" className="text-danger">{snapshot.error}</p>}</>:snapshot.mods.filter(mod=>mod.enabled).map(mod=><Mod key={snapshot.profile+':'+snapshot.sessionID+':'+snapshot.locale+':'+mod.id+':'+mod.revision} mod={mod} snapshot={snapshot} action={act}/>)}</div></Provider>;
}
createRoot(document.getElementById('root')).render(<App/>);
