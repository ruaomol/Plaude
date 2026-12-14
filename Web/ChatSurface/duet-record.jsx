import React,{useId,useLayoutEffect,useRef,useState} from 'react';
import {cl as Button} from '@reference/sidebar-ui';
import {Icon} from './reference-compat.jsx';
import {DuetBubble} from './duet-bubble.jsx';
import {ui} from './localization.mjs';
import {botCallTime,botCallTranscript} from './bot-call-record-model.mjs';

// Native records own membership and timing. Each disclosure keeps its own
// reading position. A repeated snapshot must not replay the expand action.
const openedRequests=new Set();
export function DuetRecord({record,reduced=false,onDelete}){
 const cuet=record.source==='cuet',live=!Number.isFinite(record.endedAt);
 const [open,setOpen]=useState(false),[mounted,setMounted]=useState(false);
 const root=useRef(null),body=useRef(null),pinned=useRef(false),id=useId();
 const entries=botCallTranscript(record),tail=entries.at(-1);
 const previous=useRef(tail?.id);
 const title=cuet?'Cuet':ui('语音通话');
 const time=cuet?new Date(record.startedAt).toLocaleTimeString(document.documentElement.lang||undefined,{hour:'2-digit',minute:'2-digit'}):live?ui('通话中'):botCallTime(record);
 useLayoutEffect(()=>{
  const token=record.openRequest;
  if(!token||openedRequests.has(token))return;
  openedRequests.add(token);
  if(openedRequests.size>128)openedRequests.delete(openedRequests.values().next().value);
  pinned.current=true;
  setOpen(true);
  const frame=requestAnimationFrame(()=>{
    if(body.current)body.current.scrollTop=body.current.scrollHeight;
    root.current?.scrollIntoView({block:'nearest',behavior:reduced?'instant':'smooth'});
  });
  return ()=>cancelAnimationFrame(frame);
 },[record.openRequest]);
 useLayoutEffect(()=>{
  if(open){setMounted(true);return;}
  // Retain the content while its height collapses, including rapid reversals.
  const animations=body.current?.parentElement?.getAnimations()||[];
  if(!animations.length){setMounted(false);return;}
  let valid=true;
  Promise.allSettled(animations.map(animation=>animation.finished)).then(()=>{if(valid)setMounted(false);});
  return ()=>{valid=false;};
 },[open,reduced]);
 useLayoutEffect(()=>{
  const node=body.current;
  if(open&&node){
   if(pinned.current&&(live||cuet))node.scrollTop=node.scrollHeight;
   if(cuet&&node.scrollHeight-node.clientHeight<=4)pinned.current=true;
  }
  previous.current=tail?.id;
 },[open,live,cuet,tail?.id,tail?.text]);
 return <section ref={root} className="duet-record" data-call-record={record.id} data-call-lifetime={record.lifetime}
    data-source={record.source} data-open={open} data-live={live} data-reduced={reduced} aria-label={cuet?'Cuet · '+ui('对话记录'):title}>
   <div className="duet-record-head">
   <button type="button" className="duet-record-toggle" data-voice-call-toggle="" aria-expanded={open} aria-controls={id}
     onClick={()=>{
       if(!open){
        pinned.current=live;
        if(body.current&&!live)body.current.scrollTop=0;
       }
       setOpen(value=>!value);
     }}>
    {cuet?<span className="duet-record-icon" data-cuet="true" aria-hidden="true"><svg viewBox="0 0 24 24" width="18" height="18">
      <circle cx="12" cy="12" r="11" fill="#fbfbf9" stroke="rgb(20 20 19 / 10%)" strokeWidth="1"/><circle cx="12" cy="12" r="5.6" fill="#df7856"/><path d="M4.5 12.2Q8 9.2 12 12T19.5 11.8" stroke="#181817" strokeWidth="1.75" strokeLinecap="round" fill="none"/>
    </svg></span>:<span className="duet-record-icon" data-live={live} aria-hidden="true"><svg viewBox="0 0 20 20" width="15" height="15" fill="none" stroke="currentColor" strokeWidth="1.8" strokeLinecap="round">
      <path d="M2.5 9v2m3.75-5.5v9M10 3v14m3.75-11v8m3.75-4.5v1"/>
    </svg></span>}
    <span className="duet-record-title">{title}</span>
    <span className="duet-record-meta">
      {live?<span className="duet-record-live-dot" aria-hidden="true"/>:<span className="duet-record-sep" aria-hidden="true">·</span>}
      <span className="duet-record-time" data-live={live}>{time}</span>
    </span>
    <svg className="duet-record-arrow" width="12" height="12" viewBox="0 0 16 16" aria-hidden="true"><path d="m4 6 4 4 4-4" stroke="currentColor" strokeLinecap="round" strokeLinejoin="round" strokeWidth="1.6" fill="none"/></svg>
   </button>
   {cuet&&!live&&onDelete&&record.channel&&record.archiveRevision&&
    <Button type="button" variant="ghost" size="xs" iconOnly className="duet-record-delete"
      title={ui('删除通话记录')} aria-label={ui('删除通话记录')} icon={<Icon name="Trash" customSize={15}/>}
      onClick={()=>onDelete(record)}/>}
   </div>
   <div id={id} className="duet-record-fold" aria-hidden={!open}>
    <div className="duet-record-scroll" ref={body} onScroll={e=>{const n=e.currentTarget;if(open&&(live||cuet))pinned.current=n.scrollHeight-n.scrollTop-n.clientHeight<32;}}>
     {(open||mounted)&&entries.map(entry=><DuetBubble key={entry.id} className="duet-record-line" data-speaker={entry.role}
       messageID={record.id+':'+entry.id} text={entry.text} sent={entry.role==='user'} reduced={reduced}
       appear={live&&entry===tail&&entry.id!==previous.current}>{entry.text}</DuetBubble>)}
     {(open||mounted)&&!entries.length&&<span className="duet-record-empty">{ui(live?'正在聆听':'暂无对话')}</span>}
    </div>
   </div>
 </section>;
}
