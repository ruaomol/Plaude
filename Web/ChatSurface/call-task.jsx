import React,{useLayoutEffect,useRef,useState} from 'react';
import {AnimatePresence,motion} from 'motion/react';
import {cl as Button} from '@reference/sidebar-ui';
import {Icon} from './reference-compat.jsx';
import {Spark} from './spark.jsx';
import {Markdown} from './markdown.jsx';
import {ui} from './localization.mjs';

const active=task=>!['completed','cancelled','error'].includes(task.status);
function TaskMark({task,reduced}){
 return active(task)&&!['waiting','unknown'].includes(task.status)?<Spark size={16} mode={reduced?'settled':'thinking'} reduced={reduced}/>:<Icon name={task.status==='completed'?'Check':['waiting','unknown','error'].includes(task.status)?'WarningCircle':'StopFilled'} customSize={16}/>;
}
function TaskResultPreview({text}){
 const ref=useRef(null),[overflow,setOverflow]=useState(false);
 useLayoutEffect(()=>{
  const node=ref.current;if(!node)return;
  const measure=()=>setOverflow(node.scrollHeight>node.clientHeight+1);
  measure();const observer=new ResizeObserver(measure);observer.observe(node);
  return()=>observer.disconnect();
 },[text]);
 return <span ref={ref} data-overflow={overflow}>{text}</span>;
}
export function CallTaskCard({task,onAction,reduced=false}){
 return <section className="call-task-card" data-task-id={task.id} data-state={task.status} aria-label={task.title}>
  <Button variant="ghost" className="call-task-card-open" disabled={task.opening} aria-busy={Boolean(task.opening)} onClick={()=>onAction('openCallTask',task.id)} aria-label={ui('查看任务')+' · '+task.title+' · '+ui(task.statusLabel)}>
   <span className="call-task-card-layout">
    <span className="call-task-card-mark"><TaskMark task={task} reduced={reduced}/></span>
    <span className="call-task-card-copy">
     <span className="call-task-card-title">{task.title}</span>
     <span className="call-task-card-status" role="status">{ui(task.activity||task.statusLabel)}</span>
     <AnimatePresence initial={false}>{task.result&&<motion.span key="result" className="call-task-card-result" initial={reduced?false:{height:0,opacity:0}} animate={{height:'auto',opacity:1}} exit={{height:0,opacity:0}} transition={{duration:reduced?0:.18,ease:'easeOut'}}><TaskResultPreview text={task.summary||task.result}/></motion.span>}</AnimatePresence>
    </span>
    <span className="call-task-card-arrow">{task.opening?<Spark size={14} mode={reduced?'settled':'thinking'} reduced={reduced}/>:<Icon name="ArrowOutSquare" customSize={14}/>}</span>
   </span>
  </Button>
  {task.openError&&<p className="call-task-card-error" role="alert">{ui(task.openError)}</p>}
 </section>;
}
export function CallTaskContext({task,onAction,reduced=false}){
 return <header className="call-task-context" data-testid="call-task-context">
  <div className="call-task-context-title"><Icon name="AgentsSimple" customSize={20}/><h1>{task.title}</h1>
   {task.parentID&&<Button iconOnly variant="ghost" size="sm" icon="Voice" aria-label={ui('返回语音对话')} onClick={()=>onAction('openCallConversation',task.id)}/>}
  </div>
  <div className="call-task-context-status" role="status"><TaskMark task={task} reduced={reduced}/><span>{ui(task.activity||task.statusLabel)}</span></div>
 </header>;
}
export function CallTaskBrief({item,onAction,files}){
 return <details className="call-task-brief"><summary><Icon name="CaretRight" customSize={12}/>{ui('任务内容')}</summary><div><Markdown text={item.text} files={files} onAction={onAction}/></div></details>;
}
export function CompanionEvent({item}){
 return <div className="companion-event" data-event={item.eventKind}><Icon name={['call','call-ended'].includes(item.eventKind)?'Voice':item.eventKind==='background-result'?'AgentsSimple':'Chat'} customSize={14}/><span>{ui(item.text)}</span>{item.timeLabel&&<time>{item.timeLabel}</time>}</div>;
}
