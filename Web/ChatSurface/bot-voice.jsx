import React,{useLayoutEffect,useRef,useState} from 'react';
import {createRoot} from 'react-dom/client';
import {GrokLiveCall} from '@grok/live';
import {grokStyles} from '@grok/primitives';
import {NativeVoiceContext,NativeVoiceHead} from './grok-bot-ui-ports.jsx';
import {setInterfaceLocale,ui} from './localization.mjs';
const post=(action,state,extra={})=>window.webkit?.messageHandlers?.botVoice?.postMessage({action,documentID:window.plaudeBotVoiceDocument,profile:state?.profile,lifetime:state?.lifetime,target:state?.target,...extra});
function App(){
 const [s,set]=useState(null),root=useRef(),current=useRef();current.current=s;
 useLayoutEffect(()=>{
  window.plaudeBotVoiceUpdate=value=>{setInterfaceLocale(value.locale);document.documentElement.dataset.mode=value.dark?'dark':'light';document.documentElement.dataset.reduced=String(!!value.reduced);set(value);};
  window.plaudeBotVoiceOutputLevel=value=>set(current=>current?.portraitOnly&&current.outputLevel!==value?{...current,outputLevel:value}:current);
  if(window.plaudeBotVoiceInitial)window.plaudeBotVoiceUpdate(window.plaudeBotVoiceInitial);
  post('ready');
  return()=>{delete window.plaudeBotVoiceUpdate;delete window.plaudeBotVoiceOutputLevel;};
 },[]);
 useLayoutEffect(()=>{const observer=new ResizeObserver(()=>{const height=Math.ceil(root.current?.getBoundingClientRect().height||0);if(height)post('height',current.current,{height});});observer.observe(root.current);return()=>observer.disconnect();},[]);
 useLayoutEffect(()=>{if(s&&(s.caption||s.userCaption))post('display',s,{revision:s.inputRevision});},[s?.caption,s?.userCaption,s?.inputRevision]);
 if(!s)return <main ref={root}/>;
 if(s.portraitOnly)return <main ref={root} className="bot-call grok-call-ui" data-mobile-portrait aria-hidden="true">
  <style>{grokStyles}</style><NativeVoiceContext.Provider value={s}><NativeVoiceHead key={s.lifetime}/></NativeVoiceContext.Provider>
 </main>;
 const action=name=>()=>post(name,s);
 const turns=s.turns||[];
 const call={phase:s.error?'failed':s.status==='active'?'live':s.status,error:s.error,failure:s.error?{kind:'native',title:s.error,detail:''}:null,isMuted:s.muted,activity:s.receiving?'caller-speaking':s.speaking?'agent-speaking':s.working?'agent-thinking':'quiet',turns,fault:null,isMicrophoneMissing:false};
 const context={...s,onAvatar:action(s.speaking?'stopPlayback':'open'),onEnd:action('end')};
 const settings=event=>{const r=event.currentTarget.getBoundingClientRect();post('settings',s,{anchor:{x:r.x,y:r.y,width:r.width,height:r.height}});};
 return <main ref={root} className="bot-call grok-call-ui" data-activity={s.avatarState}>
  <style>{grokStyles}</style>
  <NativeVoiceContext.Provider value={context}><GrokLiveCall key={s.lifetime} agent={{id:s.target,name:s.name}} call={call} placement="companion" onToggleMute={action('mic')} onHangUp={action('end')} onDismissFailure={action('retry')} onSettings={settings}/></NativeVoiceContext.Provider>
  {s.pending.length>0&&<div className="call-pending">{s.pending.map(input=><div key={input.id}><p>{input.text}</p><button onClick={()=>post('discard',s,{inputID:input.id})} aria-label={ui('丢弃这段语音')}>×</button></div>)}</div>}
 </main>;
}
createRoot(document.getElementById('root')).render(<App/>);
