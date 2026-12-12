import React, {useEffect, useId, useLayoutEffect, useMemo, useRef, useState} from 'react';
import {AnimatePresence, motion} from 'motion/react';
import {AntigravitySymbol} from './antigravity-symbol.jsx';
import {AntigravityFile} from './antigravity-file.jsx';
import {registeredAntigravityFile} from './antigravity-file.mjs';
import {AntigravityChangedFiles} from './antigravity-changes.jsx';
import {ProviderThinkingMark} from './provider-mark.jsx';
import {
  antigravityBlocks, antigravityChanges, antigravityDurationLabel,
  antigravityTool, antigravityToolSummary, antigravityWorkDuration
} from './antigravity-flow.mjs';
import {Markdown} from './markdown.jsx';
import {ToolSections} from './tool-code.jsx';
import {ToolWidget} from './tool-widgets.jsx';
import {Question} from './question.jsx';
import {VideoLinkCards} from './video-link-card.jsx';
import {splitQuotedMessage} from './selection-model.mjs';
import {useSentRowMotion} from './send-motion.jsx';
import {ui, formatInterfaceMessage} from './localization.mjs';
import {codeWorkingLabel} from './model.mjs';
import {thoughtDurationSeconds, stepDetailSections, parseDiffPreview} from './provider-renderer-shared.mjs';

// Antigravity Hub 2.34.0: luc user bubble, l2 disclosures, Pwc terminal
// controls, kSc/mSc plan, and the default YUc segmented response.
function AntigravityUserMessage({item, files, sendMotion, reduced, bridge, Attachments}) {
  const prose=item.videoLinks?.prose??item.text;
  const quoted=useMemo(()=>splitQuotedMessage(prose),[prose]);
  const row=useRef(null), body=useRef(null);
  const [expanded,setExpanded]=useState(false);
  const [overflow,setOverflow]=useState(false);
  const canExpand=overflow&&!expanded;
  useSentRowMotion(row,(item.text||files?.length)&&sendMotion?.id===item.id?item.id:null,sendMotion?.source,reduced);
  useLayoutEffect(()=>{
    const viewport=body.current;
    if(!viewport||expanded)return;
    const measure=()=>setOverflow(viewport.scrollHeight>viewport.clientHeight+1);
    measure();
    const observer=new ResizeObserver(measure);
    observer.observe(viewport);
    if(viewport.firstElementChild)observer.observe(viewport.firstElementChild);
    return ()=>observer.disconnect();
  },[prose,expanded]);
  useEffect(()=>{
    if(!expanded)return;
    const collapse=event=>{
      if(row.current?.contains(event.target))return;
      if(body.current)body.current.scrollTop=0;
      setExpanded(false);
    };
    document.addEventListener('pointerdown',collapse);
    return ()=>document.removeEventListener('pointerdown',collapse);
  },[expanded]);

  return <div ref={row} className="user-message ag-user-message" data-cds="UserMessage" data-message="" data-message-id={item.id} tabIndex={-1} aria-label={ui('你的消息')}>
    <div className="ag-user-input">
      <Attachments files={files}/>
      <VideoLinkCards item={item} onAction={bridge}/>
      {prose&&<div className="ag-user-frame">
        <div className="ag-user-card" data-ag-user-bubble="">
          <div ref={body} className="ag-user-body" data-expanded={expanded} data-overflow={canExpand}
            tabIndex={overflow?0:undefined} aria-label={canExpand?ui('展开消息'):undefined}
            onClick={event=>{
              if(canExpand&&!event.target.closest('a, button, [role="button"]')&&window.getSelection()?.isCollapsed!==false)setExpanded(true);
            }}
            onKeyDown={event=>{
              if(event.target!==event.currentTarget)return;
              if(canExpand&&(event.key==='Enter'||event.key===' ')){
                event.preventDefault();
                setExpanded(true);
              }else if(expanded&&event.key==='Escape'){
                event.preventDefault();
                setExpanded(false);
                event.currentTarget.scrollTop=0;
              }
            }}>
            <div>
              {quoted.quotes.map((text,index)=><blockquote className="user-selection-quote ag-user-quote" key={index}><Markdown text={text} onAction={bridge} dialect="human"/></blockquote>)}
              <Markdown text={quoted.text} files={files} onAction={bridge} className="user-markdown" surface="chat" dialect="human"/>
            </div>
          </div>
        </div>
      </div>}
    </div>
    <div className="user-actions ag-user-actions">
      <span className="message-time">{item.timeLabel}</span>
      <AntigravityAction name="content_copy" label="复制消息" onClick={()=>bridge('copy',item.id)}/>
    </div>
  </div>;
}

function AntigravityAction({name,label,onClick}) {
  const [copied,setCopied]=useState(false);
  const timer=useRef(null);
  useEffect(()=>()=>clearTimeout(timer.current),[]);
  const title=ui(copied?'已复制':label);
  return <button type="button" className="ag-icon-action" aria-label={title} title={title} onClick={event=>{
    onClick(event);
    if(name==='content_copy'){
      clearTimeout(timer.current);
      setCopied(true);
      timer.current=setTimeout(()=>setCopied(false),1500);
    }
  }}><AntigravitySymbol name={copied?'check':name}/></button>;
}

function Chevron({expanded}) {
  return <AntigravitySymbol name="chevron_right" size={14} className={'ag-chevron'+(expanded?' is-open':'')}/>;
}

// l2 contains the disclosure, 12px inset and scroll-edge masks shared by
// the outer worked-for block, tool group and optional thought details.
function AntigravityDisclosure({label, leading=null, defaultExpanded=false, inline=false, active=false, marker, children, className=''}) {
  const [override,setOverride]=useState(null);
  const expanded=inline||(override??defaultExpanded);
  const viewport=useRef(null);
  const [edges,setEdges]=useState('');
  const id=useId();
  useLayoutEffect(()=>{
    const view=viewport.current;
    if(!view)return;
    const update=()=>{
      const top=view.scrollTop>1;
      const bottom=view.scrollHeight-view.clientHeight-view.scrollTop>1;
      setEdges(top&&bottom?'both':top?'top':bottom?'bottom':'');
    };
    const observer=new ResizeObserver(update);
    observer.observe(view);
    if(view.firstElementChild)observer.observe(view.firstElementChild);
    view.addEventListener('scroll',update,{passive:true});
    update();
    return ()=>{
      observer.disconnect();
      view.removeEventListener('scroll',update);
    };
  },[expanded,inline]);

  return <div {...{[marker]:''}} className={className}>
    {!inline&&<button type="button" className="ag-plain-trigger ag-disclosure-trigger" aria-expanded={expanded} aria-controls={id}
      onClick={()=>setOverride(!expanded)}>
      {leading}
      <span className={'ag-tool-label'+(active&&!expanded?' ag-shimmer-text':'')}>{label}</span><Chevron expanded={expanded}/>
    </button>}
    {expanded&&<div className={'ag-disclosure-body'+(inline?' is-inline':'')} data-fade={edges}
      ref={viewport} id={id} tabIndex={edges?0:undefined}>
      <div className="ag-disclosure-content">{children}</div>
    </div>}
  </div>;
}

function AntigravityThoughtRow({item, active, verbose, reduced, bridge}) {
  const seconds=thoughtDurationSeconds(item);
  const label=active?ui('正在思考…'):seconds?ui('已思考 {count} 秒',{count:seconds}):ui('思考过程');
  const mark=active?<ProviderThinkingMark provider="antigravity" size={18} state="thinking" reduced={Boolean(reduced)}/>:null;
  return <AntigravityDisclosure label={label} leading={mark} defaultExpanded={active&&verbose} active={active}
    marker="data-ag-thought" className="ag-thinking-disclosure">
    <div className="ag-thought-body">
      <Markdown text={item.text||''} streaming={active} dialect="thought" onAction={bridge} className="thought-markdown"/>
    </div>
  </AntigravityDisclosure>;
}

function DiffCounts({added=0, removed=0}) {
  if(!(added||removed))return null;
  return <span className="ag-diff-counts">
    {added>0&&<span className="is-add">+{added}</span>}
    {removed>0&&<span className="is-del">−{removed}</span>}
  </span>;
}

function AntigravityToolLine({item, info, files, awaitingApproval, showMark=false, reduced=false, bridge}) {
  const [open,setOpen]=useState(null);
  const id=useId();
  const sections=useMemo(()=>stepDetailSections(item,info),[item,info]);
  const diff=useMemo(()=>info.category==='edit'?parseDiffPreview(item.detail):null,[info.category,item.detail]);
  const terminal=info.category==='terminal';
  const waiting=awaitingApproval&&terminal;
  const busy=info.status==='busy';
  const liveMark=showMark&&busy&&!waiting?<ProviderThinkingMark provider="antigravity" size={16} state="working" reduced={Boolean(reduced)}/>:null;
  const location=info.locations[0];
  const path=location?.path;
  const read=Boolean(path)&&info.category==='read'&&!info.isSearch;
  const editable=Boolean(path)&&info.category==='edit';
  const nativeFile=registeredAntigravityFile(path,files);
  const file=path&&<AntigravityFile path={path} startLine={location.line} endLine={location.endLine}
    directory={item.toolName==='list_directory'||item.toolName==='list_files'}
    onOpen={nativeFile?()=>bridge('file',nativeFile.id):undefined}/>;
  const terminalVerb=waiting?'':busy?'正在运行':info.status==='failed'?'运行出错':info.status==='cancelled'?'已取消':'已运行';
  const fileVerb=read?(busy?'正在分析':'已分析'):editable?
    (info.nativeKind==='delete'?'已删除':info.nativeKind==='move'?'已移动':info.isCreate?'已创建':busy?'正在编辑':'已编辑'):'';
  const terminalText=info.description||info.command||ui('运行命令');
  const label=info.description||formatInterfaceMessage({defaultMessage:item.label||item.title||info.target||item.toolName||''});
  const [commandLead,commandEnd]=waiting?ui('运行 {command}？').split('{command}'):[];
  const hasDetail=!read&&Boolean(diff||sections.length||terminal&&(info.command||info.output));
  const expanded=hasDetail&&(open??waiting);
  const title=terminal?<span className="ag-tool-label" title={info.command||terminalText}>
    {waiting&&info.command?<>{commandLead}<code>{info.command}</code>{commandEnd}</>:
      <>{ui(terminalVerb)}{' '}{!info.description&&info.command?<code>{info.command}</code>:terminalText}</>}
  </span>:<span className="ag-tool-label" title={label}>{info.category==='skill'?ui('已读取技能')+' '+info.skillName:label}</span>;

  if(info.category==='web'&&info.webHref&&info.status==='done'){
    return <a className="ag-plain-trigger ag-plain-link" href={info.webHref} onClick={event=>{event.preventDefault();bridge('link',info.webHref);}}>
      {title}<AntigravitySymbol name="open_in_new" size={12}/>
    </a>;
  }

  return <div className={'ag-tool-line is-'+info.status} data-ag-step={info.category} data-ag-waiting={waiting||undefined}>
    {read||editable?<div className="ag-plain-trigger ag-file-tool-line">
      <span className="ag-tool-verb">{ui(info.status==='failed'?'失败':info.status==='cancelled'?'已取消':fileVerb)}</span>
      {file}
      {hasDetail?<button type="button" className="ag-file-detail-toggle" aria-label={path} aria-expanded={expanded}
        aria-controls={id} onClick={()=>setOpen(!expanded)}><DiffCounts {...info.diffStats}/><Chevron expanded={expanded}/></button>:<DiffCounts {...info.diffStats}/>}
    </div>:hasDetail?<button type="button" className={'ag-plain-trigger'+(busy&&!waiting?' is-busy':'')} aria-expanded={expanded}
      aria-controls={id} onClick={()=>setOpen(!expanded)}>{liveMark}{title}<Chevron expanded={expanded}/></button>:
      <div className="ag-plain-trigger ag-static-line">{liveMark}{title}</div>}
    {expanded&&<div id={id} className="ag-detail-panel">
      {terminal&&(info.command||info.output)?<div className="ag-terminal-card">
        {info.command&&<div className="ag-terminal-command">
          <code>{info.command}</code>
          <div className="ag-terminal-actions">
            <AntigravityAction name="content_copy" label="复制命令" onClick={()=>bridge('copyText',info.command)}/>
            {info.status==='failed'&&<AntigravitySymbol name="error" className="ag-terminal-error"/>}
          </div>
        </div>}
        {info.output&&<pre className="ag-terminal-pre" tabIndex={0}><code>{info.output}</code></pre>}
        {Number.isInteger(item.toolExitCode)&&<span className="ag-terminal-exit">{ui('退出码 {code}',{code:item.toolExitCode})}</span>}
      </div>:diff?<div className="ag-diff-block" role="region" aria-label={ui('代码变更')} tabIndex={0}>
        {diff.map(line=><div key={line.id} className={'ag-diff-line is-'+line.kind}><code>{line.text||' '}</code></div>)}
      </div>:<ToolSections sections={sections}/>}
    </div>}
  </div>;
}

function AntigravityWork({block,active,showThoughts,verbose,reduced,approvalToolIDs,files,bridge}) {
  const toolMap=useMemo(()=>new Map(block.items.filter(item=>item.kind==='tool'&&!item.widget).map(item=>[item,antigravityTool(item)])),[block]);
  const tools=[...toolMap].map(([item,info])=>({item,info}));
  const waiting=tools.some(({item})=>approvalToolIDs.has(item.id));
  const pending=tools.findLast(({item})=>item.pending);
  const working=active&&Boolean(pending);
  const duration=antigravityDurationLabel(antigravityWorkDuration(block.items));
  const last=block.items.at(-1);
  const workLabel=duration?ui('已工作 {duration}',{duration}):ui('已工作');
  const toolLabel=working?pending.info.description||pending.item.label||ui('正在工作'):antigravityToolSummary(tools.map(({info})=>info));
  const inlineTools=tools.length===1&&tools[0].info.category==='terminal';
  const leaves=block.items.map(item=>{
    if(item.kind==='thought')return showThoughts||active&&item===last?<AntigravityThoughtRow key={item.id} item={item}
      active={active&&item===last&&item.thoughtEndedAt==null} verbose={verbose} reduced={reduced} bridge={bridge}/>:null;
    if(item.widget)return <AntigravityPlan key={item.id} items={item.widget.items} active={active} verbose={verbose}/>;
    const info=toolMap.get(item);
    return info?<AntigravityToolLine key={item.id} item={item} info={info} files={files}
      awaitingApproval={approvalToolIDs.has(item.id)} showMark={inlineTools&&working} reduced={reduced} bridge={bridge}/>:null;
  });
  if(!leaves.some(Boolean))return null;
  const workMark=working&&!waiting&&!inlineTools?<ProviderThinkingMark provider="antigravity" size={16} state="working" reduced={Boolean(reduced)}/>:null;
  const content=tools.length?<AntigravityDisclosure label={toolLabel} leading={workMark} defaultExpanded={verbose||waiting}
    inline={inlineTools} active={working&&!waiting} marker="data-ag-tools" className="ag-work-group">{leaves}</AntigravityDisclosure>:leaves;
  return tools.length?<AntigravityDisclosure label={workLabel} defaultExpanded={verbose} inline={active}
    marker="data-ag-work" className="ag-work-segment">{content}</AntigravityDisclosure>:<div className="ag-work-segment">{content}</div>;
}

function AntigravityPlan({items, active, verbose}) {
  const [open,setOpen]=useState(null);
  const id=useId();
  if(!items?.length)return null;
  const done=items.filter(task=>task.status==='completed').length;
  const circumference=2*Math.PI*4.5;
  const expanded=open??verbose;
  return <div className="ag-plan">
    <button type="button" className="ag-plain-trigger ag-plan-trigger" aria-label={ui('计划')+` ${done}/${items.length}`} aria-expanded={expanded} aria-controls={id} onClick={()=>setOpen(!expanded)}>
      <svg width="12" height="12" viewBox="0 0 14 14" aria-hidden="true">
        <circle cx="7" cy="7" r="4.5" fill="none" stroke="currentColor" strokeOpacity=".25" strokeWidth="2"/>
        <circle cx="7" cy="7" r="4.5" fill="none" stroke="currentColor" strokeWidth="2" strokeLinecap="round" strokeDasharray={`${done/items.length*circumference} ${circumference}`} transform="rotate(-90 7 7)"/>
      </svg>
      <span>{done}/{items.length}</span>
    </button>
    {expanded&&<ol id={id} className="ag-checklist-card" aria-label={ui('计划')}>
      {items.map((task,index)=>{
        const done=task.status==='completed';
        const inProgress=task.status==='in_progress';
        const running=inProgress&&active;
        return <li key={task.id||index} className={'ag-checklist-row'+(done?' is-done':running?' is-active':'')}>
          <span className="ag-checklist-mark" aria-hidden="true">
            {running?<span className="ag-braille-dots" data-ag-symbol="status-loading-spinner"><i/><i/><i/><i/></span>:
              <AntigravitySymbol name={done?'check_circle':inProgress?'pause':'circle'} size={inProgress?14:16}/>}
          </span>
          <span className="sr-only">{ui(done?'已完成':running?'正在处理':inProgress?'暂停':'待处理')}</span>
          <span className="ag-checklist-text">{task.content}</span>
        </li>;
      })}
    </ol>}
  </div>;
}

const IMAGE_DELIVERY_EXTS=new Set(['png','jpg','jpeg','webp','gif','heic']);

function AntigravityStatusLabel({label, shimmer, reduced}) {
  const first=useRef(label), [changed,setChanged]=useState(false);
  if(!changed&&first.current!==label)setChanged(true);
  const text=<span className={shimmer?'ag-shimmer-text':''}>{label}</span>;
  return <span className="ag-status-stage">
    {reduced||!changed?<span>{text}</span>:<AnimatePresence mode="popLayout">
      <motion.span key={label} initial={{opacity:0,y:3}} animate={{opacity:1,y:0}} exit={{opacity:0,y:-3}} transition={{duration:.18,ease:[.2,0,0,1]}}>{text}</motion.span>
    </AnimatePresence>}
  </span>;
}

function AntigravityTurnStatus({turn, snapshot}) {
  const waiting=snapshot.awaitingApproval||snapshot.questions?.length>0||(snapshot.mobileTranscript&&snapshot.nativeQuestion);
  const tool=turn.tools.some(item=>item.pending);
  const last=turn.items.at(-1);
  const label=waiting?ui('正在等待用户输入…'):formatInterfaceMessage({defaultMessage:codeWorkingLabel({
    submitting:snapshot.submitting,cancelling:snapshot.cancelling,question:waiting,
    approval:snapshot.awaitingApproval,tool,thinking:last?.kind==='thought'||!last
  })});
  const markState=waiting||snapshot.awaitingApproval||snapshot.cancelling?'waiting':tool?'working':'thinking';
  const shimmer=!(waiting||snapshot.awaitingApproval||snapshot.cancelling);
  return <div className="ag-status-row" role="status" aria-live="polite">
    <ProviderThinkingMark provider="antigravity" size={20} state={markState} reduced={Boolean(snapshot.reducedMotion)}/>
    <AntigravityStatusLabel label={label} shimmer={shimmer} reduced={Boolean(snapshot.reducedMotion)}/>
  </div>;
}

export function AntigravityCodeTurn({turn, active, snapshot, sendMotion, arrivals, bridge, Attachments, ReplyProse, Delivery, controlRect}) {
  const turnFiles=snapshot.files?.[turn.id]||[];
  const files=snapshot.mobileTranscript?turnFiles:snapshot.linkFiles||turnFiles;
  const blocks=useMemo(()=>antigravityBlocks(turn.items),[turn.items]);
  const changes=useMemo(()=>active?[]:antigravityChanges(turn.items,files),[active,turn.items,files]);
  const last=turn.items.at(-1);
  const answer=turn.items.some(item=>item.kind==='assistant'&&item.text.trim());
  const deliveries=snapshot.mobileTranscript
    ? turnFiles.filter(file=>!file.isToolPreview&&!file.generatedBy)
    : turnFiles.filter(file=>!file.isToolPreview&&!file.generatedBy&&IMAGE_DELIVERY_EXTS.has((file.ext||'').toLowerCase()));
  const verbose=snapshot.transcriptMode==='verbose';
  const showThoughts=verbose||snapshot.transcriptMode==='thinking';
  const pendingStep=last?.kind==='thought'&&last.thoughtEndedAt==null||last?.kind==='tool'&&last.pending&&!last.question;
  const approvalToolIDs=useMemo(()=>new Set(snapshot.approvalToolIDs),[snapshot.approvalToolIDs]);
  const imageCardRunning=turn.items.some(item=>item.widget?.type==='image_generation'&&item.widget.status==='running');
  const showStatus=active&&!imageCardRunning&&(!pendingStep||snapshot.cancelling||snapshot.awaitingApproval||snapshot.questions?.length>0);

  return <article className="conversation-turn code-turn ag-turn" data-provider-turn="antigravity" data-turn-id={turn.id} tabIndex={-1}>
    {turn.user&&<AntigravityUserMessage item={turn.user} files={snapshot.attachments?.[turn.user.id]} sendMotion={sendMotion} reduced={snapshot.reducedMotion} bridge={bridge} Attachments={Attachments}/>}
    <div className="assistant-turn ag-assistant-turn" data-message="" tabIndex={-1} aria-label={ui('助手回复')}>
      <div className="ag-step-list">
        {blocks.map(block=>{
          if(block.kind==='work')return <AntigravityWork key={block.id} block={block} active={active&&block.items.at(-1)===last}
            showThoughts={showThoughts} verbose={verbose} reduced={snapshot.reducedMotion} approvalToolIDs={approvalToolIDs} files={files} bridge={bridge}/>;
          const item=block.item;
          if(item.widget)return <ToolWidget key={item.id} item={item} surface="code" provider="antigravity" onAction={bridge} reduced={snapshot.reducedMotion}/>;
          if(item.question)return <Question key={item.id} onAction={bridge} item={item} pending={snapshot.questions?.find(question=>question.itemID===item.id)} answers={snapshot.answers?.[item.id]}/>;
          if(item.kind==='assistant')return <div key={item.id} className="ag-reply-prose">
            <ReplyProse surface="code" fileLinks="antigravity" messageID={item.id} text={item.text} streaming={active&&item===last} files={files} onAction={bridge} mobile={snapshot.mobileTranscript} reduced={snapshot.reducedMotion} appear={arrivals?.has('reply:'+item.id)}/>
          </div>;
          return <div key={item.id} className="ag-turn-notice">{formatInterfaceMessage({defaultMessage:item.text})}</div>;
        })}
      </div>
      {!active&&deliveries.length>0&&<div className="deliverables">{deliveries.map(file=><Delivery key={file.id} file={file} previewOnly={snapshot.mobileTranscript===true} saveFileLabel={snapshot.saveFileLabel} reduced={snapshot.reducedMotion} arrive={arrivals?.has('file:'+file.id)} provider="antigravity"/>)}</div>}
      <AntigravityChangedFiles files={changes} onOpenFile={id=>bridge('file',id)}/>
      {!active&&answer&&<div className="response-actions ag-response-actions">
        <AntigravityAction name="content_copy" label="复制回复" onClick={()=>bridge('copyResponse',turn.id)}/>
        <AntigravityAction name="more_horiz" label="更多操作" onClick={event=>bridge('responseMenu',turn.id,controlRect(event))}/>
        {snapshot.completionLabels?.[turn.id]&&<span className="message-time">{snapshot.completionLabels[turn.id]}</span>}
      </div>}
      {showStatus&&<AntigravityTurnStatus turn={turn} snapshot={snapshot}/>}
    </div>
  </article>;
}
