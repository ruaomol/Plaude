import React,{useState,useLayoutEffect,useRef,useCallback,useSyncExternalStore} from 'react';
import {createRoot} from 'react-dom/client';
import {ConfirmationDialog,TextInput,Field,LabelsContext,Icon,Provider} from '@decision/ui';
import {ApprovalCard} from '@decision/card';
import {ApprovalDecisions} from '@decision/actions';
import {ui,setInterfaceLocale,resolveCDSLabel,subscribeLocale,getInterfaceLocale} from './localization.mjs';
import {BotAvatar} from './bot-avatar.jsx';
import {BotDisclosure} from './bot-disclosure.jsx';
import {CodexApprovalCard} from './codex-approval.jsx';
import {AntigravityApprovalCard} from './antigravity-approval.jsx';
import {ApprovalTransaction} from './approval-transaction.jsx';

const bridge=(action,value='',extra={})=>window.webkit?.messageHandlers?.sidebar?.postMessage({action,value,...extra});
const pending=new Map();let update;
window.plaudeSidebarUpdate=snapshot=>{setInterfaceLocale(snapshot.locale||'zh-CN');update?.(snapshot);};
window.plaudeControlResult=result=>{const request=pending.get(result.token);if(!request)return;pending.delete(result.token);result.success?request.resolve():request.reject(new Error(result.error));};
function commit(action,value='',extra={}){return new Promise((resolve,reject)=>{const token=crypto.randomUUID();pending.set(token,{resolve,reject});bridge(action,value,{...extra,token});});}
function Locale({children}){const locale=useSyncExternalStore(subscribeLocale,getInterfaceLocale,getInterfaceLocale);const labels=useCallback((key,fallback,values)=>resolveCDSLabel(key,fallback,values,locale),[locale]);return <LabelsContext.Provider value={labels}>{children}</LabelsContext.Provider>;}

// This adapter supplies data and callbacks only. Size, paper, backdrop, motion,
// button feedback and focus trap come directly from installed Claude's Gy.
function Confirmation({request,open,reduced=false}){
  const [text,setText]=useState(request.field?.value||''),[error,setError]=useState(''),[sending,setSending]=useState(false);
  const input=useRef(null),inFlight=useRef(false);
  const invalid=Boolean(request.field&&(!text.trim()||text.trim().length>request.field.maximum));
  const confirm=async()=>{
    if(inFlight.current||invalid)return;
    inFlight.current=true;setSending(true);setError('');
    try{await commit(request.deletion?'deleteConfirm':'confirmationConfirm',request.id,{text});}
    catch(error){setError(error.message||ui('操作未完成，请重试。'));}
    finally{inFlight.current=false;setSending(false);}
  };
  useLayoutEffect(()=>{
    if(!open)return;
    bridge('decisionFocus',request.id);
    if(!request.field)return;
    const frame=requestAnimationFrame(()=>{input.current?.focus();input.current?.select();});
    return()=>cancelAnimationFrame(frame);
  },[open,request.id]);
  const title=request.bot?<span className="bot-confirmation-title"><BotAvatar shape={request.bot.avatarShape} state={sending?'retiring':error||request.error?'error':'approval'} reduced={reduced} enter={false}/><span>{ui(request.title)}</span></span>:ui(request.title);
  return <ConfirmationDialog open={open} title={title} description={request.message?ui(request.message):undefined}
    confirmLabel={ui(request.confirmLabel)} cancelLabel={ui('取消')} confirmVariant={request.destructive?'danger':'primary'}
    initialFocus={request.destructive?'cancel':'confirm'} disabled={invalid}
    onOpenChange={next=>{if(!next)bridge(request.deletion?'deleteCancel':'confirmationCancel',request.id);}} onConfirm={confirm}>
    {request.detail&&<p className="mt-pad-md text-body text-secondary break-words">{request.detail}</p>}
    {request.field&&<Field className="mt-pad-md">
      <label htmlFor="decision-field" className="text-body-medium text-primary">{ui(request.field.label)}</label>
      <TextInput ref={input} id="decision-field" value={text} maxLength={request.field.maximum} disabled={sending} autoFocus
        onChange={event=>{setText(event.target.value);setError('');}}
        onKeyDown={event=>{
          if(event.key==='Enter'&&!event.nativeEvent.isComposing){event.preventDefault();if(!invalid&&!sending){const buttons=input.current?.closest('[data-cds=ConfirmationDialog]')?.querySelectorAll('button');buttons?.[buttons.length-1]?.click();}}
        }}/>
    </Field>}
    {(error||request.error)&&<p role="alert" className="mt-pad-md text-footnote text-danger whitespace-pre-wrap">{error||request.error}</p>}
  </ConfirmationDialog>;
}
function Permission({prompt,call=false,bot=false,reduced=false}){
  const [expanded,setExpanded]=useState(false),[chosen,setChosen]=useState(null),[error,setError]=useState('');
  const [menuOpen,setMenuOpen]=useState(false);
  const root=useRef(null),inFlight=useRef(false);
  useLayoutEffect(()=>{
    const node=root.current;if(!node)return;let previous=0;
    const measure=()=>{const height=Math.ceil(node.scrollHeight);if(height!==previous){previous=height;bridge('height',String(height));}};
    const observer=new ResizeObserver(measure);observer.observe(node);if(node.firstElementChild)observer.observe(node.firstElementChild);
    measure();return()=>observer.disconnect();
  },[error]);
  useLayoutEffect(()=>{if(!call)return;const trigger=root.current?.querySelector('button[aria-haspopup=menu]');trigger?.setAttribute('aria-expanded',String(menuOpen));},[call,menuOpen,prompt.id]);
  const choose=async id=>{if(inFlight.current)return;inFlight.current=true;setChosen(id);setError('');try{await commit('permission',id,{id:prompt.id});}catch(error){setError(error.message);setChosen(null);inFlight.current=false;}};
  const action=option=>({key:option.id,label:ui(option.label),onClick:()=>choose(option.id),disabled:chosen!==null,busy:chosen===option.id,variant:option.kind==='allow_once'?'primary':'secondary',enterFocusTarget:option.kind==='allow_once',persistent:option.kind==='allow_always',shortcut:option.kind==='allow_once'?'cmd+enter':undefined,wrapLabel:true,testId:'permission-'+option.id});
  const rejection=prompt.options.find(option=>option.kind.startsWith('reject'));
  const deny=rejection?{...action(rejection),shortcut:'escape'}:{key:'cancel',label:ui('取消'),disabled:chosen!==null||menuOpen,variant:'secondary',shortcut:'escape',onClick:()=>choose('')};
  const allows=prompt.options.filter(option=>option.id!==rejection?.id).sort((a,b)=>Number(a.kind==='allow_once')-Number(b.kind==='allow_once')).map(action);
  const summary=<div className="flex min-w-0 flex-col gap-sm">{prompt.command&&<pre className="m-0 max-h-40 overflow-auto whitespace-pre-wrap break-words font-mono text-body text-primary">{prompt.command}</pre>}{prompt.path&&<p className="m-0 break-words text-footnote text-secondary">{prompt.path}</p>}</div>;
  const details=prompt.context?<pre className="m-0 max-h-48 overflow-auto whitespace-pre-wrap break-words font-mono text-footnote text-secondary">{prompt.context}</pre>:undefined;
  if(bot)return <div ref={root} className="decision-permission decision-permission-bot"><div className="bot-approval-line"><BotDisclosure reduced={reduced} className="bot-approval-details" summary={<><Icon name="Shield" size="sm"/><span>{ui(prompt.title)}</span><Icon name="CaretDown" size="xs"/></>}>{summary}{details}</BotDisclosure><ApprovalDecisions armKey={prompt.id} deny={deny} allows={allows} compact chordHints={false}/></div>{error&&<p role="alert">{error}</p>}</div>;
  if(call){
    const primary=prompt.options.find(option=>option.kind==='allow_once')||prompt.options.find(option=>option.kind.startsWith('allow'));
    const policies=prompt.options.filter(option=>option.id!==primary?.id&&option.id!==rejection?.id);
    const openPolicies=async()=>{
      const button=root.current?.querySelector('button[aria-haspopup=menu]');
      if(inFlight.current||!button)return;const box=button.getBoundingClientRect();inFlight.current=true;setMenuOpen(true);setError('');
      try{await commit('permissionMenu','',{id:prompt.id,anchor:{x:box.x,y:box.y,width:box.width,height:box.height}});}catch(error){setError(error.message);}finally{inFlight.current=false;setMenuOpen(false);}
    };
    const once=primary?{...action(primary),variant:'primary',dropdown:policies.length?policies.map(option=>({key:option.id,label:ui(option.label),onSelect:()=>choose(option.id)})):undefined,dropdownOpen:false,onDropdownOpenChange:value=>{if(value)openPolicies();},menuLabel:ui('更多权限选项')}:null;
    return <div ref={root} className="decision-permission decision-permission-call"><ApprovalCard className="call-approval-shell" title={prompt.callLabel} titleClassName="call-approval-title" footer={<ApprovalDecisions className="call-approval-decisions" armKey={prompt.id} deny={deny} allows={once?[once]:[]} compact chordHints={false}/>}/>{error&&<p role="alert" className="mt-pad-sm text-footnote text-danger whitespace-pre-wrap">{error}</p>}</div>;
  }
  return <div ref={root} className="decision-permission"><ApprovalCard title={ui(prompt.title)} titleIcon={<Icon name={prompt.symbol} size="sm"/>} summary={prompt.command||prompt.path?summary:undefined} details={details} detailsOpen={expanded} onDetailsOpenChange={setExpanded} footer={<><ApprovalDecisions armKey={prompt.id} deny={deny} allows={allows} chordHints/>{error&&<p role="alert" className="mt-pad-sm text-footnote text-danger whitespace-pre-wrap">{error}</p>}</>}/></div>;
}
function ProviderPermission({provider,prompt,reduced}) {
  const root=useRef(null);
  useLayoutEffect(()=>{
    const card=root.current;
    if(!card)return;
    const measure=()=>bridge('height',String(Math.ceil(card.scrollHeight)));
    const observer=new ResizeObserver(measure);
    observer.observe(card);
    measure();
    return ()=>observer.disconnect();
  },[]);
  useLayoutEffect(()=>{
    if(provider==='antigravity')bridge('providerPermissionFocus',prompt.id);
  },[provider,prompt.id]);
  const Card=provider==='antigravity'?AntigravityApprovalCard:CodexApprovalCard;
  return <div ref={root} className={'decision-permission '+provider+'-permission-dock'}>
    <ApprovalTransaction Card={Card} prompt={prompt} reduced={reduced}
      commit={(id,value)=>commit('providerPermission',value,{id})}/>
  </div>;
}
function App(){
  const [snapshot,setSnapshot]=useState(null),last=useRef(null);
  useLayoutEffect(()=>{update=setSnapshot;bridge('ready');return()=>{update=undefined;};},[]);
  useLayoutEffect(()=>{if(!snapshot)return;const doc=document.documentElement;doc.dataset.mode=snapshot.dark?'dark':'light';doc.dataset.reduceMotion=String(Boolean(snapshot.reducedMotion));doc.style.colorScheme=snapshot.dark?'dark':'light';},[snapshot?.dark,snapshot?.reducedMotion]);
  if(!snapshot)return null;
  if(snapshot.confirmation)last.current=snapshot.confirmation;
  const permission=snapshot.permission;
  const reduced=Boolean(snapshot.reducedMotion);
  return <Provider mode={snapshot.dark?'dark':'light'} platform="desktop" density="comfortable" font="anthropic" locale={snapshot.locale} className="decision-root">
    {snapshot.scene==='providerPermission'
      ? permission&&<ProviderPermission key={permission.id} provider={snapshot.provider} prompt={permission} reduced={reduced}/>
      : snapshot.scene==='permission'
        ? permission&&<Permission key={permission.id} prompt={permission} call={snapshot.presentation==='call'} bot={snapshot.presentation==='bot'} reduced={reduced}/>
        : last.current&&<Confirmation key={last.current.id} request={last.current} open={Boolean(snapshot.confirmation)} reduced={reduced}/>}
  </Provider>;
}
window.addEventListener('error',event=>bridge('rendererError',event.message));
createRoot(document.getElementById('root')).render(<Locale><App/></Locale>);
