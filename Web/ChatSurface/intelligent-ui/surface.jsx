import React,{createContext,useCallback,useContext,useLayoutEffect,useMemo,useRef,useState} from 'react';
import {createPortal} from 'react-dom';
import {Renderer} from '@openuidev/react-lang';
import {$l as ReferencePortalContainer,tu as ReferenceProvider,cl as ReferenceButton} from '@reference/sidebar-ui';
import {RendererEnvironment} from '../renderer-host.jsx';
import {ReferenceContent} from '../reference-markdown.jsx';
import {ui} from '../localization.mjs';
import {library} from './library.jsx';
import {IntelligentHost} from './host.jsx';
import {MAX_PROGRAM_BYTES,safeUIState} from './protocol.mjs';
import tokens from './vendor/components/theme.css?raw';
import components from './vendor/components/components.css?raw';
import claude from './surface.css?raw';

export const IntelligentTranscript=createContext({sessionID:'',surfaceID:'',programs:{},states:{},provider:'pi',mobile:false,onAction:()=>{}});
const pending=new Map(),pageID=globalThis.crypto?.randomUUID?.()||String(Date.now());let sequence=0;
if(typeof window!=='undefined')window.plaudeIntelligentResult=result=>{
  const request=pending.get(result.requestID);
  if(request&&request.sessionID===result.sessionID&&request.programID===result.programID&&request.surfaceID===result.surfaceID){clearTimeout(request.timer);pending.delete(result.requestID);request.resolve(Boolean(result.success));}
};
class BlockBoundary extends React.Component{
  state={failed:false};static getDerivedStateFromError(){return {failed:true};}
  render(){return this.state.failed?this.props.fallback:this.props.children;}
}
function Failure({program}){
  return <div className="claude-ui-error" role="status"><p>{ui('交互内容未能显示')}</p><details><summary>{ui('查看内容源码')}</summary><ReferenceContent text={'``````openui\n'+program+'\n``````'}/></details></div>;
}
export function IntelligentBlock(props){
  const completed=useRef(null),generation=useRef(0);
  if(props.part.closed){if(completed.current!==null&&completed.current!==props.part.program)generation.current++;completed.current=props.part.program;}
  return <InteractiveRuntime key={generation.current} {...props}/>;
}
function InteractiveRuntime({part,messageID,files=[],surface='chat',streaming=false}){
  const transcript=useContext(IntelligentTranscript),environment=useContext(RendererEnvironment);
  const arrives=useRef(streaming&&!environment.reduced&&!transcript.mobile);
  const hostRef=useRef(null),[shadow,setShadow]=useState(null),[portal,setPortal]=useState(null),[invalid,setInvalid]=useState(false),[failedAction,setFailedAction]=useState(false);
  const identity=transcript.programs[messageID]?.[part.index],programID=identity?.programID||'',key=messageID+':'+part.index;
  const initial=useRef(transcript.states[key]?.programID===programID?transcript.states[key].state:undefined);
  const previous=useRef(JSON.stringify(initial.current||{})),alive=useRef(true),hydrating=useRef(true),unsaved=useRef(null);
  useLayoutEffect(()=>{alive.current=true;const root=hostRef.current.shadowRoot||hostRef.current.attachShadow({mode:'open'});setShadow(root);return()=>{alive.current=false;};},[]);
  const send=useCallback((operation,value,state)=>{
    if(!programID||streaming||!part.closed)return Promise.resolve(false);
    const requestID='iui-'+pageID+'-'+(++sequence);
    return new Promise(resolve=>{
      const timer=setTimeout(()=>{pending.delete(requestID);resolve(false);if(alive.current)setFailedAction(true);},10000);
      pending.set(requestID,{sessionID:transcript.sessionID,surfaceID:transcript.surfaceID,programID,timer,resolve});
      transcript.onAction('intelligentUI',messageID,{sessionID:transcript.sessionID,surfaceID:transcript.surfaceID,requestID,programID,blockIndex:part.index,operation,text:value||'',...(state?{state}:{})});
    }).then(success=>{if(alive.current)setFailedAction(!success);return success;});
  },[programID,streaming,part.closed,part.index,messageID,transcript.sessionID,transcript.surfaceID,transcript.onAction]);
  const stateChanged=useCallback(value=>{
    const state=safeUIState(value);if(!state){setFailedAction(true);return;}
    const encoded=JSON.stringify(state);if(encoded===previous.current)return;previous.current=encoded;
    // Default initialization belongs to the program, not a user edit.
    if(hydrating.current||streaming||!part.closed)return;
    unsaved.current=state;void send('state','',state);
  },[send,streaming,part.closed]);
  useLayoutEffect(()=>{hydrating.current=false;},[]);
  const action=useCallback(event=>{
    if(event.type==='CopyToClipboard'&&typeof event.params?.text==='string')void send('copy',event.params.text);
    else if(event.type==='open_url'&&typeof event.params?.url==='string')void send('link',event.params.url);
    else if(event.type==='continue_conversation'){
      const text=String(event.humanFriendlyMessage||'').trim(),state=safeUIState(event.formState||{});
      if(text&&state)void send('compose',text,state);
    }
  },[send]);
  const tooLarge=new TextEncoder().encode(part.program).length>MAX_PROGRAM_BYTES;
  const fallback=<Failure program={part.program}/>;
  const host=useMemo(()=>({send,files,surface,portal:shadow}),[send,files,surface,shadow]);
  const onErrors=useCallback(errors=>setInvalid(errors.some(x=>x.severity!=='warning')),[]);
  const sourceReady=useCallback(result=>{if(!streaming&&((!result?.root&&!result?.rootExpression)||result.meta.incomplete||result.meta.unresolved.length))setInvalid(true);},[streaming]);
  return <div className="intelligent-block" data-intelligent-block={part.index} data-intelligent-surface={transcript.surfaceID} ref={hostRef}>{shadow&&createPortal(<>
    {/* Reference CSS is loaded only inside this shadow tree; upstream resets,
        tokens, classes and focus rules cannot affect the surrounding answer. */}
    {['c6a992d55-sXiDGMFQ.css','c6a73f447-LaXKuzWp.css','cc1aae219-DtZTxCKj.css','shared-styles-Bl9zqrv-.css','cf1a02a1a-Bzv8x2Cs.css','code-prose.css'].map(file=><link key={file} rel="stylesheet" href={'plaude-chat://reference/assets/v1/'+file}/>)}
    <style>{tokens.replace(':root,','.claude-intelligent,')+'\n'+components+'\n'+claude}</style>
    <ReferenceProvider mode={environment.dark?'dark':'light'} platform={transcript.mobile?'mobile':'desktop'} className="claude-intelligent" render={<div data-theme={environment.dark?'dark':'light'} data-mode={environment.dark?'dark':'light'} data-provider={transcript.provider||'pi'} data-surface={surface} data-arrival={arrives.current?"true":"false"} data-platform={transcript.mobile?'android':'desktop'} data-reduced={environment.reduced?'true':'false'} onClickCapture={event=>{
      const anchor=event.target.closest?.('a');if(anchor&&!anchor.dataset.linkSource){event.preventDefault();event.stopPropagation();void send('link',anchor.getAttribute('href'));}
    }}/> }>
      <ReferencePortalContainer.Provider value={portal}>
      <RendererEnvironment.Provider value={{...environment,onAction:(kind,value)=>{if(kind==='copyText')void send('copy',value);else if(['link','file'].includes(kind))void send(kind,value);}}}><IntelligentHost.Provider value={host}><BlockBoundary fallback={fallback}>
        {tooLarge||(!streaming&&!part.closed)?fallback:<>
          <Renderer response={part.program} library={library} isStreaming={streaming||!part.closed} initialState={initial.current} onAction={action} onStateUpdate={stateChanged} onError={onErrors} onParseResult={sourceReady} publishObservability={false}/>
          {!streaming&&invalid&&fallback}
        </>}
      </BlockBoundary></IntelligentHost.Provider></RendererEnvironment.Provider>
      {failedAction&&<div role="alert" className="claude-ui-action-error">{ui('操作未完成，请重试')}{unsaved.current&&<ReferenceButton variant="ghost" size="xs" onClick={()=>void send('state','',unsaved.current)}>{ui('重试保存')}</ReferenceButton>}</div>}
      <div ref={setPortal} className="claude-ui-portals"/>
      </ReferencePortalContainer.Provider>
    </ReferenceProvider>
  </>,shadow)}</div>;
}
