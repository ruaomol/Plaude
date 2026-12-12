import React,{useLayoutEffect,useState} from 'react';
import {createRoot} from 'react-dom/client';
import {flushSync} from 'react-dom';
import {BotThread} from './bot-thread.jsx';
import {setInterfaceLocale} from './localization.mjs';
import {applyTranscriptDocument} from './transcript-document.mjs';
import {BotThreadHistoryCache,botThreadScope} from './bot-thread-ownership.mjs';
let deliver,current='',currentScope='',projectionVersion=-1,cache=new BotThreadHistoryCache();
const bridge=(action,value='',extra={})=>window.webkit?.messageHandlers?.chat?.postMessage({action,value,sessionID:current,...extra});
window.plaudeUpdate=snapshot=>{
 if(Number.isFinite(snapshot.projectionVersion)){if(snapshot.projectionVersion<projectionVersion)return;projectionVersion=snapshot.projectionVersion;}
 setInterfaceLocale(snapshot.locale||'zh-CN');const nextScope=botThreadScope(snapshot),switched=currentScope!==nextScope;currentScope=nextScope;current=snapshot.sessionID;
 const next=cache.update(snapshot).snapshots.find(s=>s.sessionID===current);
 switched?flushSync(()=>deliver?.(next)):deliver?.(next);
};
function App(){
 const[s,set]=useState(null);useLayoutEffect(()=>{deliver=set;bridge('ready');return()=>{deliver=undefined;};},[]);
 useLayoutEffect(()=>{if(!s)return;applyTranscriptDocument(s);document.documentElement.dataset.botMode='true';},[s]);
 // The native gate releases on the first committed, usable snapshot, never on
 // script navigation or an arbitrary timer. Streaming keeps the same token.
 const usable=!!s&&(!s.loading||!!s.items?.length);
 useLayoutEffect(()=>{if(usable&&s.renderToken)bridge('rendered',s.renderToken);},[s?.renderToken,usable]);
 return s?<BotThread snapshot={s} onAction={bridge}/>:null;
}
window.addEventListener('error',e=>bridge('rendererError',String(e.message).slice(0,1000)));
createRoot(document.getElementById('root')).render(<App/>);
