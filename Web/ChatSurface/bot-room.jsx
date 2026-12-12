import React,{useLayoutEffect,useMemo,useState} from 'react';
import {createRoot} from 'react-dom/client';
import {flushSync} from 'react-dom';
import {BotThread} from './bot-thread.jsx';
import {botRoomItems} from './bot-thread-model.mjs';
import {setInterfaceLocale} from './localization.mjs';
import {applyTranscriptDocument} from './transcript-document.mjs';
import {BotThreadActionScope,botThreadScope} from './bot-thread-ownership.mjs';
let deliver,current,latest;
const actions=new BotThreadActionScope(),tokens=new WeakMap();
window.plaudeSidebarUpdate=s=>{
 latest=s;
 setInterfaceLocale(s.locale||'zh-CN');
 const token=actions.update(botThreadScope({...s,room:true,sessionID:s.roomID}));
 tokens.set(s,token);
 const switched=current!==token;current=token;
 if(switched)flushSync(()=>deliver?.(s));else deliver?.(s);
};
function App(){
 const[source,set]=useState(null);useLayoutEffect(()=>{deliver=set;window.webkit?.messageHandlers?.sidebar?.postMessage({action:'ready'});return()=>{deliver=undefined;};},[]);
 useLayoutEffect(()=>{if(!source)return;applyTranscriptDocument(source);document.documentElement.dataset.botMode='true';},[source]);
 const usable=!!source?.roomID&&source.loading!==true;
 useLayoutEffect(()=>{if(usable&&source.renderToken)window.webkit?.messageHandlers?.sidebar?.postMessage({action:'rendered',value:source.renderToken,roomID:source.roomID,profile:source.profile});},[usable,source?.roomID,source?.renderToken]);
 const token=source?tokens.get(source):null;
 const action=useMemo(()=>(action,value='',extra={})=>{
  if(!actions.valid(token)||!source)return;
  window.webkit?.messageHandlers?.sidebar?.postMessage({action,value,...extra,profile:source.profile,roomID:source.roomID,roomRevision:source.roomRevision,renderToken:source.renderToken});
 },[token]);
 const roster=JSON.stringify((source?.coworkers||[]).map(({id,name,avatarShape,avatarColor})=>({id,name,avatarShape,avatarColor})));
 const bots=useMemo(()=>JSON.parse(roster),[roster]);
 if(!source)return null;
 const snapshot={...source,room:true,sessionID:source.roomID,bots,busy:source.working,items:botRoomItems(source.items)};
 return <BotThread key={token.key} snapshot={snapshot} onAction={action}/>;
}
function reportRendererError(error){
 if(!latest)return;
 const {profile,roomID,renderToken}=latest;
 window.webkit?.messageHandlers?.sidebar?.postMessage({action:'rendererError',value:String(error).slice(0,1000),profile,roomID,renderToken});
}
window.addEventListener('error',event=>reportRendererError(event.message));
window.addEventListener('unhandledrejection',event=>reportRendererError(event.reason));
createRoot(document.getElementById('root')).render(<App/>);
