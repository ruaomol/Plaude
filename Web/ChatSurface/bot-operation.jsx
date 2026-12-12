import React,{useCallback,useEffect,useState} from 'react';
import {createRoot} from 'react-dom/client';
import {BrowserUsePreview} from '@codex/operation-preview';
import {BotAvatar} from './bot-avatar.jsx';
import {GrokSleep,grokStyles} from '@grok/primitives';
import {setInterfaceLocale,ui} from './localization.mjs';

function sameFrame(a,b) {
 return !!(a&&b.frameID&&a.botID===b.botID&&a.sessionID===b.sessionID&&a.executionID===b.executionID&&a.frameID===b.frameID);
}

function Operation() {
 const [state,setState]=useState(null);
 const [decodedOwner,setDecodedOwner]=useState(null);
 const live=!!state?.imageSrc;
 const execution=live?JSON.stringify([state.botID,state.sessionID,state.executionID]):null;
 const visible=live&&execution===decodedOwner;
 // The upstream callback runs only after the current image has decoded. Keep
 // this callback stable across frame updates so they don't replay the entrance.
 const decoded=useCallback(ratio=>setDecodedOwner(ratio>0?execution:null),[execution]);
 useEffect(()=>{if(!live)setDecodedOwner(null);},[live]);
 useEffect(()=>{
  window.plaudeBotOperationUpdate=value=>{
   setInterfaceLocale(value.locale);
   document.documentElement.dataset.mode=value.dark?'dark':'light';
   setState(previous=>({...value,imageSrc:value.imageSrc||(sameFrame(previous,value)?previous.imageSrc:null)}));
  };
  window.plaudeBotOperationReady=true;
  window.webkit?.messageHandlers.operationReady.postMessage({});
  return()=>{delete window.plaudeBotOperationUpdate;};
 },[]);
 if(!state)return <main className="is-sleeping" aria-hidden="true"/>;
 const working=state.isRunning||live;
 const scene=visible?'has-frame':working?'is-working':'is-sleeping';
 const paused=state.paused||state.reduced||visible;
 const message=working?(live?'正在加载画面':'当前没有可用画面'):state.phase==='unavailable'?'画面暂时不可用':'休眠中';
 return <main className={scene+(state.expanded?' expanded':'')+(state.reduced?' reduced':'')+(state.paused?' paused':'')} aria-label={ui('屏幕')}>
  <style>{grokStyles}</style>
  <div className="preview-layer" aria-hidden={!visible}>
   {live&&<BrowserUsePreview key={execution} pointer={state.frameID} imageSrc={state.imageSrc} onAspectRatioChange={decoded} metadata={{kind:state.kind}}/>}
  </div>
  <div className="sleep-layer" aria-hidden={visible}>
   <div className="sleep-scene grok-sleep" data-reduced={state.reduced} data-paused={paused}>
    <span className="sleep-actor" aria-hidden="true">
     <GrokSleep isAsleep={!working} isPaused={paused}>
      <BotAvatar shape={state.shape} state={working?'working':'sleeping'} enter={false} reduced={state.reduced||!working} paused={paused||!working}/>
     </GrokSleep>
    </span>
    {state.expanded&&<p>{ui(message)}</p>}
   </div>
  </div>
 </main>;
}
createRoot(document.getElementById('root')).render(<Operation/>);
