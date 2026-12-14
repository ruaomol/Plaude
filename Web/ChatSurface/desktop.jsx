import React,{useCallback,useLayoutEffect,useMemo,useRef,useState} from 'react';
import {createRoot} from 'react-dom/client';
import {Provider,Button,Icon,TextArea,TextInput,SegmentedControl,Menu} from '@desktop/ui';
import {Rail} from './code-session-rail.jsx';
import {Artifacts} from './desktop-artifacts.jsx';
import {Customization} from './customization.jsx';
import {ScheduledEditor} from './scheduled-editor.jsx';
import {NativeDesktop,DesktopCopyContext} from './desktop-host.jsx';
import {CodeSectionCopy} from '@desktop/section-copy';
import {CodeMarkdown} from './code-markdown.jsx';
import {setInterfaceLocale,formatInterfaceMessage} from './localization.mjs';
const ui=(text,values)=>formatInterfaceMessage({defaultMessage:text},values);

let receive;
window.plaudeDesktopErrors=[];
window.addEventListener('error',event=>window.plaudeDesktopErrors.push(event.error?.stack||event.message));
window.addEventListener('unhandledrejection',event=>window.plaudeDesktopErrors.push(String(event.reason)));
window.plaudeWorkspaceUpdate=snapshot=>{setInterfaceLocale(snapshot.locale);receive?.(snapshot);};
const post=body=>window.webkit?.messageHandlers?.workspace?.postMessage(body);
function SideChat({snapshot,action}) {
 const state=snapshot.sideChat||{},[draft,setDraft]=useState(state.draft||''),input=useRef(null),tail=useRef(null),composing=useRef(false);
 useLayoutEffect(()=>{if(!composing.current)setDraft(state.draft||'');},[state.draft]);
 useLayoutEffect(()=>{if(state.presented!==false)input.current?.focus();else if(document.activeElement===input.current)input.current.blur();},[snapshot.sessionID,state.presented]);
 useLayoutEffect(()=>{tail.current?.scrollIntoView({block:'end'});},[state.entries?.length,state.pending]);
 const send=()=>{if(draft.trim()&&!state.pending)action('sideChatSend');};
 return <section className="desktop-side-chat" inert={state.presented===false?true:undefined} aria-hidden={state.presented===false?true:undefined} aria-label={ui('Side chat')}><header className="desktop-side-chat-header"><span>{ui('Side chat')}</span><Button iconOnly variant="ghost" size="sm" icon={<Icon name="X" size="sm"/>} aria-label={ui('Close side chat')} onClick={()=>action('sideChatClose')}/></header><div className="desktop-side-chat-messages" role="log" aria-live="polite">{!state.entries?.length&&<p className="text-muted-as-secondary">{ui('Ask a side question about this session.')}</p>}{state.entries?.map(entry=><article key={entry.id}><p className="desktop-side-question">{entry.question}</p>{entry.answer!==undefined&&<CodeMarkdown text={entry.answer} onAction={(kind,value)=>['link','copyText'].includes(kind)&&action(kind,value)}/>} {entry.failure&&<p role="alert" className="text-danger">{entry.failure}</p>}{state.pending===entry.id&&<span className="desktop-side-chat-pending" role="progressbar" aria-label={ui('Working')}/>}</article>)}<div ref={tail}/></div><form className="desktop-side-chat-composer" onSubmit={event=>{event.preventDefault();send();}}><TextArea ref={input} bare autosize rows={2} maxLength={32000} placeholder={ui('Ask a side question…')} aria-label={ui('Side chat prompt')} value={draft} onCompositionStart={()=>{composing.current=true;}} onCompositionEnd={event=>{composing.current=false;setDraft(event.currentTarget.value);action('sideChatDraft',event.currentTarget.value);}} onChange={event=>{setDraft(event.target.value);action('sideChatDraft',event.target.value);}} onKeyDown={event=>{if(event.key==='Enter'&&!event.shiftKey&&!composing.current&&!event.nativeEvent.isComposing&&event.keyCode!==229){event.preventDefault();send();}}}/><div className="desktop-side-chat-footer"><span className="text-footnote text-muted-as-secondary">{ui('Saved separately from the main conversation')}</span><Button type="submit" iconOnly size="sm" variant="primary" disabled={!draft.trim()||!!state.pending||!snapshot.connected} icon={<Icon name="ArrowUp" size="sm"/>} aria-label={ui('Send')}/></div></form></section>;
}
class DesktopSceneBoundary extends React.Component {
 constructor(props){super(props);this.state={failed:false};}
 static getDerivedStateFromError(){return {failed:true};}
 componentDidCatch(error){window.plaudeDesktopErrors.push(String(error?.stack||error));this.props.onFailure?.(String(error?.message||error));}
 render(){return this.state.failed?<div className="desktop-scene-failure" role="alert"><span>{ui('页面暂时无法显示')}</span><Button variant="secondary" onClick={()=>{this.props.onReset?.();this.setState({failed:false});}}>{ui('重新加载')}</Button></div>:this.props.children;}
}
function App() {
 const[snapshot,setSnapshot]=useState(null);
 useLayoutEffect(()=>{receive=setSnapshot;post({action:'ready'});return()=>{receive=undefined;};},[]);
 useLayoutEffect(()=>{if(!snapshot)return;document.documentElement.dataset.mode=snapshot.dark?'dark':'light';document.documentElement.dataset.reduceMotion=String(!!snapshot.reducedMotion);document.documentElement.style.colorScheme=snapshot.dark?'dark':'light';},[snapshot?.dark,snapshot?.reducedMotion]);
 const action=useCallback((action,value='')=>{if(snapshot)post({action,value:typeof value==='string'?value:JSON.stringify(value),sessionID:snapshot.sessionID,scene:snapshot.scene,bridgeIdentity:snapshot.bridgeIdentity});},[snapshot]);
 const host=useMemo(()=>({snapshot:snapshot||{},action}),[snapshot,action]);
 if(!snapshot)return null;
 return <DesktopCopyContext.Provider value={CodeSectionCopy}><Provider mode={snapshot.dark?'dark':'light'} platform="desktop" density="comfortable" font="anthropic" locale={snapshot.locale} experimental={snapshot.scene==='customization'?{fizzyLake:{parts:['color']}}:undefined} className="desktop-root"><NativeDesktop.Provider value={host}>{snapshot.scene==='scheduledEditor'?<ScheduledEditor snapshot={snapshot} action={action}/>:snapshot.scene==='customization'?<Customization snapshot={snapshot} action={action}/>:snapshot.scene==='artifacts'?<DesktopSceneBoundary key={snapshot.sessionID} onFailure={error=>action('error',error)} onReset={()=>action('artifactReload')}><Artifacts snapshot={snapshot} action={action}/></DesktopSceneBoundary>:snapshot.scene==='sideChat'?<SideChat snapshot={snapshot} action={action}/>:<Rail snapshot={snapshot} action={action}/>}</NativeDesktop.Provider></Provider></DesktopCopyContext.Provider>;
}
createRoot(document.getElementById('root')).render(<App/>);
