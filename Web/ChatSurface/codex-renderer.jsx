import React,{useEffect,useMemo,useRef,useState} from 'react';
import {AnimatePresence,motion} from 'motion/react';
import {CodexReferenceBubble} from '@codex/transcript-bubble';
import {CodexGlyph} from './codex-glyph.jsx';
import {ProviderThinkingMark} from './provider-mark.jsx';
import {Markdown} from './markdown.jsx';
import {ToolSections} from './tool-code.jsx';
import {ToolWidget} from './tool-widgets.jsx';
import {Question} from './question.jsx';
import {MessageEditor} from './message-editor.jsx';
import {VideoLinkCards} from './video-link-card.jsx';
import {splitQuotedMessage} from './selection-model.mjs';
import {useSentRowMotion} from './send-motion.jsx';
import {ui,formatInterfaceMessage} from './localization.mjs';
import {codeWorkingLabel,linkedFile} from './model.mjs';
import {providerCodeBlocks,thoughtDurationSeconds,classifyStep,stepDetailSections,summarizeProviderSteps,parseDiffPreview} from './provider-renderer-shared.mjs';

const actionGlyphs={Copy:'copy',Check:'copied',DotsHorizontal:'more'};
const renderCodexActionIcon=icon=><CodexGlyph name={actionGlyphs[icon]}/>;
const actionToolNames={read:'read_file',search:'search_files',list:'list_files',execute:'terminal'};
const isImageView=item=>item.providerToolKind==='imageView'||['image_view','view_image'].includes(item.toolName);

function CodexUserMessage({item,files,disabled,editingID,editText,error,sendMotion,reduced,bridge,Attachments,Action}) {
  const prose=item.videoLinks?.prose??item.text;
  const quoted=useMemo(()=>splitQuotedMessage(prose),[prose]);
  const editing=editingID===item.id,row=useRef(null);
  useSentRowMotion(row,!editing&&(item.text||files?.length)&&sendMotion?.id===item.id?item.id:null,sendMotion?.source,reduced);

  return <div ref={row} className="user-message codex-user-message" data-message="" data-message-id={item.id} tabIndex={-1} aria-label={ui('你的消息')}>
    <Attachments files={files}/>
    {editing
      ? <MessageEditor item={item} initialText={editText} disabled={disabled} error={error} onAction={bridge}/>
      : <>
          <VideoLinkCards item={item} onAction={bridge}/>
          {prose&&<CodexReferenceBubble>
            {quoted.quotes.map((text,index)=><blockquote className="user-selection-quote codex-user-quote" key={index}><Markdown text={text} onAction={bridge} dialect="human"/></blockquote>)}
            <Markdown text={quoted.text} files={files} onAction={bridge} className="user-markdown" surface="chat" dialect="human"/>
          </CodexReferenceBubble>}
          <div className="user-actions codex-user-actions">
            {item.timeLabel&&<span className="message-time">{item.timeLabel}</span>}
            <Action icon="Copy" label="复制消息" renderIcon={renderCodexActionIcon} onClick={()=>bridge('copy',item.id)}/>
          </div>
        </>}
  </div>;
}

function Chevron({open}) {
  return <span className={'codex-chevron'+(open?' is-open':'')} aria-hidden="true"><CodexGlyph name="chevron" size={12}/></span>;
}

function CodexThoughtTrace({item,active,verbose,bridge}) {
  const [open,setOpen]=useState(null);
  const expanded=open??verbose;
  const seconds=thoughtDurationSeconds(item);
  const heading=active?ui('正在思考…'):seconds?ui('思考了 {count} 秒',{count:seconds}):ui('思考过程');
  const hasText=Boolean(item.text?.trim());
  // When an active thought has no inspectable text yet, CodexTurnStatus below
  // already shows the animated Codex emblem + "正在思考…" so avoid duplicating it.
  if(active&&!hasText)return null;

  return <div className="codex-thought" data-codex-thought="">
    {hasText?<button type="button" className="codex-disclosure" aria-expanded={expanded} onClick={()=>setOpen(!expanded)}>
      {active&&<span className="codex-live-dot" aria-hidden="true"/>}
      <span className={active?'codex-shimmer-text':''}>{heading}</span><Chevron open={expanded}/>
    </button>:<span className="codex-disclosure">{heading}</span>}
    {hasText&&expanded&&<div className="codex-thought-body" tabIndex={0}>
      <Markdown text={item.text} streaming={Boolean(active)} dialect="thought" onAction={bridge} className="thought-markdown"/>
    </div>}
  </div>;
}

function CodexDiffCounts({added,removed}) {
  if(!added&&!removed)return null;
  return <span className="codex-diff-counts">
    {added>0&&<span className="is-add">+{added}</span>}
    {removed>0&&<span className="is-del">-{removed}</span>}
  </span>;
}

function CodexDiffView({lines}) {
  return <div className="codex-diff-block" role="region" aria-label={ui('代码变更')} tabIndex={0}>
    {lines.map(line=><div key={line.id} className={'codex-diff-line is-'+line.kind}><code>{line.text||' '}</code></div>)}
  </div>;
}

function CodexTerminal({command,output,status,bridge,Action}) {
  return <div className="codex-shell">
    {command&&<div className="codex-shell-command">
      <code><span aria-hidden="true">$</span> {command}</code>
      <Action icon="Copy" label="复制命令" renderIcon={renderCodexActionIcon} onClick={()=>bridge('copyText',command)}/>
    </div>}
    {output&&<div className="codex-shell-output">
      <pre className={'codex-terminal-pre'+(status==='failed'?' is-error':'')} tabIndex={0}><code>{output}</code></pre>
      <Action icon="Copy" label="复制输出" renderIcon={renderCodexActionIcon} onClick={()=>bridge('copyText',output)}/>
    </div>}
  </div>;
}

function codexStepPresentation(item,info) {
  const {category,status}=info;
  const busy=status==='busy';
  const generation=item.providerToolKind==='imageGeneration'||['codex_image_generation','image_generate'].includes(item.toolName);
  if(generation)return {icon:'images',label:busy?ui('正在生成图片'):ui('生成了图片'),detail:info.fileName||item.subject};
  if(item.providerToolKind==='list'||item.toolName==='list_files')return {icon:'list',label:busy?ui('正在列出文件'):ui('列出了文件'),detail:item.toolPath?info.fileName:''};
  switch(category){
    case 'terminal':return {icon:status==='cancelled'?'stop':'terminal',label:status==='cancelled'?ui('已停止'):busy?ui('正在运行'):ui('运行了'),detail:info.command||item.label,monospace:true};
    case 'skill':return {icon:'skill',label:busy?ui('正在读取'):ui('读取了'),detail:info.skillName};
    case 'edit':return {icon:'edit',label:info.isCreate?(busy?ui('正在创建'):ui('已创建')):(busy?ui('正在编辑'):ui('已编辑')),detail:info.fileName||item.subject||item.label};
    case 'read':return {icon:info.isSearch?'search':'read',label:info.isSearch?(busy?ui('正在检索'):ui('检索了')):(busy?ui('正在读取'):ui('读取了')),detail:info.fileName||item.subject};
    case 'web':return {icon:info.isSearch?'search':item.toolName?.startsWith('browser')?'browser':'web',label:info.isSearch?(busy?ui('正在搜索网页'):ui('搜索了网页')):(busy?ui('正在读取网页'):ui('读取了网页')),detail:info.webHost||info.webHref};
    case 'subagent':return {icon:'subagent',label:ui('子代理'),detail:info.target};
    default:return {icon:item.toolName==='computer_use'?'computer':'mcp',label:formatInterfaceMessage({defaultMessage:item.label||item.toolName||'Tool'}),detail:info.target!==item.label?info.target:''};
  }
}

function CodexImageViews({items,files,bridge}) {
  const [open,setOpen]=useState(null);
  const views=items.flatMap(item=>{
    const path=item.toolPath||item.subject;
    return path?[{id:item.id,path,file:linkedFile(path,files)}]:[];
  });
  const expanded=open??views.some(({file})=>Boolean(file?.thumbnail));
  const heading=<><CodexGlyph name="images"/><span>{ui('已查看 {count} 张图像',{count:items.length})}</span></>;
  return <div className="codex-image-views" data-codex-image-count={items.length}>
    {views.length>0?<button type="button" className="codex-step-line" aria-expanded={expanded} onClick={()=>setOpen(!expanded)}>
      {heading}<Chevron open={expanded}/>
    </button>:<div className="codex-step-line">{heading}</div>}
    {expanded&&<div className="codex-image-gallery">
      {views.map(({id,path,file})=>file
        ? <button key={id} type="button" className="codex-image-preview" onClick={()=>bridge('file',file.id)} title={path}>
          {file.thumbnail&&<img src={file.thumbnail} alt=""/>}<span>{file.name}</span>
        </button>
        : <span key={id} className="codex-image-path" title={path}>{path}</span>)}
    </div>}
  </div>;
}

function CodexStepRow({item,files,verbose,bridge,Action,review=false}) {
  const [open,setOpen]=useState(null);
  const info=useMemo(()=>classifyStep(item),[item]);
  const sections=useMemo(()=>stepDetailSections(item,info),[item,info]);
  const diff=useMemo(()=>info.category==='edit'?parseDiffPreview(item.detail||''):null,[info.category,item.detail]);
  const terminal=info.category==='terminal';
  const hasDetail=Boolean(diff||sections.length||terminal&&(info.command||info.output));
  const expanded=(open??verbose)&&hasDetail;
  const {icon,label,detail,monospace}=codexStepPresentation(item,info);
  const file=['read','edit','images'].includes(icon)?linkedFile(item.toolPath,files):null;
  const fileLabel=file&&detail?<button type="button" className="codex-step-file" onClick={()=>bridge('file',file.id)}
    title={item.toolPath}>{detail}</button>:null;
  const content=<>
    <CodexGlyph name={icon}/>
    {!review&&<span className="codex-step-verb">{label}</span>}
    {fileLabel||(detail&&(monospace?<code className="codex-step-primary">{detail}</code>:<span className="codex-step-primary">{detail}</span>))}
    {review&&info.dirPath&&<span className="codex-file-dir">{info.dirPath}</span>}
    {info.diffStats&&<CodexDiffCounts {...info.diffStats}/>}
    {info.status==='failed'&&<span className="codex-status-tag">{ui('失败')}</span>}
  </>;

  if(info.webHref&&info.category==='web'&&info.status!=='busy')return <div className="codex-step"><a className="codex-step-line" href={info.webHref} onClick={event=>{event.preventDefault();bridge('link',info.webHref);}}>{content}</a></div>;
  return <div className={'codex-step is-'+info.status}>
    {hasDetail&&!fileLabel
      ?<button type="button" className="codex-step-line" aria-expanded={expanded} onClick={()=>setOpen(!expanded)}>{content}<Chevron open={expanded}/></button>
      :<div className="codex-step-line">{content}{hasDetail&&<button type="button" className="codex-step-toggle" aria-label={ui('查看详情')} aria-expanded={expanded} onClick={()=>setOpen(!expanded)}><Chevron open={expanded}/></button>}</div>}
    {expanded&&<div className="codex-step-drawer">
      {terminal&&(info.command||info.output)?<CodexTerminal command={info.command} output={info.output} status={info.status} bridge={bridge} Action={Action}/>:diff?<CodexDiffView lines={diff}/>:<ToolSections sections={sections}/>}
    </div>}
  </div>;
}

function CodexToolCluster({items,files,active,verbose,bridge,Action}) {
  const busy=items.some(item=>item.pending);
  const [open,setOpen]=useState(null);
  const rows=useMemo(()=>items.flatMap(item=>{
    const actions=item.providerToolActions;
    if(!actions||actions.length<2)return [item];
    return actions.map((action,index)=>({...item,id:`${item.id}:${index}`,providerToolKind:action.kind,
      toolName:actionToolNames[action.kind]??item.toolName,subject:action.name||action.query||action.path||'',
      toolPath:action.path||'',command:action.command||item.command,
      skill:action.kind==='read'&&action.path?.split('/').at(-1)==='SKILL.md'}));
  }),[items]);
  const groups=useMemo(()=>{
    const grouped=[];
    for(const row of rows){
      const image=isImageView(row),previous=grouped.at(-1);
      if(image&&previous?.image)previous.items.push(row);
      else grouped.push({id:row.id,image,items:[row]});
    }
    return grouped;
  },[rows]);
  const {summary}=useMemo(()=>summarizeProviderSteps(rows,ui),[rows]);
  const grouped=groups.length>1;
  const expanded=open??(verbose||active||busy);

  return <section className="codex-worked-section" data-codex-tools="">
    {grouped&&<button type="button" className="codex-disclosure" aria-expanded={expanded} onClick={()=>setOpen(!expanded)}>
      <span className={'codex-worked-label'+(busy?' codex-shimmer-text':'')}>{summary}</span><Chevron open={expanded}/>
    </button>}
    {(!grouped||expanded)&&<div className="codex-worked-list" data-grouped={grouped||undefined}>
      {groups.map(group=>group.image
        ? <CodexImageViews key={group.id} items={group.items} files={files} bridge={bridge}/>
        : <CodexStepRow key={group.id} item={group.items[0]} files={files} verbose={verbose} bridge={bridge} Action={Action}/>)}
    </div>}
  </section>;
}

function CodexPlan({items}) {
  const [open,setOpen]=useState(false);
  if(!items?.length)return null;
  const completed=items.filter(step=>step.status==='completed').length;
  const active=items.findIndex(step=>step.status==='in_progress');
  const current=active<0?Math.min(completed+1,items.length):active+1;
  return <section className="codex-plan">
    <button type="button" className="codex-disclosure" aria-expanded={open} onClick={()=>setOpen(!open)}>
      <span className="codex-plan-progress" style={{'--codex-progress':`${completed/items.length*100}%`}} aria-hidden="true"/>
      <span>{ui('第 {current} / {total} 步',{current,total:items.length})}</span>
      <Chevron open={open}/>
    </button>
    {open&&<ol className="codex-plan-list" aria-label={ui('计划')}>
      {items.map((step,index)=><li key={`${step.content}:${index}`} data-state={step.status}>
        <CodexGlyph name={step.status==='completed'?'planDone':step.status==='in_progress'?'planActive':'planWaiting'}/>
        <span>{step.content}</span>
      </li>)}
    </ol>}
  </section>;
}

function CodexChangedFiles({edits,files,bridge,Action}) {
  const [open,setOpen]=useState(false);
  const stats=useMemo(()=>{
    const files=new Set();
    let added=0,removed=0;
    for(const item of edits){
      const counts=classifyStep(item).diffStats;
      files.add(item.toolPath||item.subject||item.id);
      added+=counts?.added??0;
      removed+=counts?.removed??0;
    }
    return {fileCount:files.size,added,removed};
  },[edits]);
  if(!stats.fileCount)return null;
  return <section className="codex-changes-bar" data-codex-changes="">
    <button type="button" className="codex-changes-trigger" aria-expanded={open} onClick={()=>setOpen(!open)}>
      <CodexGlyph name="edit"/><span className="codex-changes-title">{ui('修改了 {count} 个文件',{count:stats.fileCount})}</span>
      <CodexDiffCounts added={stats.added} removed={stats.removed}/><Chevron open={open}/>
    </button>
    {open&&<div className="codex-changes-files">
      {edits.map(item=><CodexStepRow key={item.id} item={item} files={files} bridge={bridge} Action={Action} review/>)}
    </div>}
  </section>;
}

const IMAGE_DELIVERY_EXTS=new Set(['png','jpg','jpeg','webp','gif','heic']);

function CodexStatusLabel({label,shimmer,reduced}) {
  const first=useRef(label),[changed,setChanged]=useState(false);
  if(!changed&&first.current!==label)setChanged(true);
  const text=<span className={shimmer?'codex-shimmer-text':''}>{label}</span>;
  return <span className="codex-status-stage">
    {reduced||!changed?<span>{text}</span>:<AnimatePresence mode="popLayout">
      <motion.span key={label} initial={{opacity:0,y:3}} animate={{opacity:1,y:0}} exit={{opacity:0,y:-3}} transition={{duration:.18,ease:[.2,0,0,1]}}>{text}</motion.span>
    </AnimatePresence>}
  </span>;
}

function CodexTurnStatus({turn,snapshot}) {
  const [now,setNow]=useState(Date.now);
  useEffect(()=>{const timer=setInterval(()=>setNow(Date.now()),1000);return()=>clearInterval(timer);},[]);
  const elapsed=Math.max(0,Math.floor((now-(snapshot.startedAt||now))/1000));
  const waiting=snapshot.questions?.length>0||(snapshot.mobileTranscript&&snapshot.nativeQuestion);
  const pendingTool=turn.tools.some(item=>item.pending);
  const last=turn.items.at(-1);
  const label=formatInterfaceMessage({defaultMessage:codeWorkingLabel({
    elapsed,submitting:snapshot.submitting,cancelling:snapshot.cancelling,question:waiting,
    approval:snapshot.awaitingApproval,tool:pendingTool,thinking:last?.kind==='thought'||!last
  })});
  const markState=waiting||snapshot.awaitingApproval||snapshot.cancelling?'waiting':pendingTool?'working':'thinking';
  const shimmer=!(waiting||snapshot.awaitingApproval||snapshot.cancelling);
  return <div className="codex-status-row" role="status" aria-live="polite">
    <ProviderThinkingMark provider="codex" size={20} state={markState} reduced={Boolean(snapshot.reducedMotion)}/>
    <CodexStatusLabel label={label} shimmer={shimmer} reduced={Boolean(snapshot.reducedMotion)}/>
    {elapsed>0&&<span className="codex-status-clock" aria-hidden="true">{elapsed}s</span>}
  </div>;
}

export function CodexCodeTurn({turn,active,snapshot,sendMotion,arrivals,bridge,Attachments,Action,ReplyProse,Delivery,controlRect}) {
  const turnFiles=snapshot.files?.[turn.id]||[];
  const files=snapshot.mobileTranscript?turnFiles:snapshot.linkFiles||turnFiles;
  const blocks=useMemo(()=>providerCodeBlocks(turn.items),[turn.items]);
  const edits=useMemo(()=>turn.items.filter(item=>item.kind==='tool'&&!item.widget&&!item.question&&!item.pending&&item.status!=='failed'&&classifyStep(item).category==='edit'),[turn.items]);
  const answer=turn.items.some(item=>item.kind==='assistant'&&item.text?.trim());
  const deliveries=snapshot.mobileTranscript
    ? turnFiles.filter(file=>!file.isToolPreview&&!file.generatedBy)
    : turnFiles.filter(file=>!file.isToolPreview&&!file.generatedBy&&IMAGE_DELIVERY_EXTS.has((file.ext||'').toLowerCase()));
  const verbose=snapshot.transcriptMode==='verbose';
  const last=turn.items.at(-1);
  const imageCardRunning=active&&last?.widget?.type==='image_generation'&&last.widget.status==='running'&&!snapshot.cancelling&&!snapshot.awaitingApproval&&!(snapshot.questions?.length>0);

  const renderBlock=(block,index)=>{
    if(block.kind==='thought')return <CodexThoughtTrace key={block.id} item={block.item} active={active&&index===blocks.length-1} verbose={verbose} bridge={bridge}/>;
    if(block.kind==='tools')return <CodexToolCluster key={block.id} items={block.items} files={files} active={active} verbose={verbose} bridge={bridge} Action={Action}/>;
    const item=block.item;
    if(item.widget?.type==='plan')return <CodexPlan key={item.id} items={item.widget.items}/>;
    if(item.widget)return <ToolWidget key={item.id} item={item} surface="code" provider="codex" onAction={bridge} reduced={snapshot.reducedMotion}/>;
    if(item.question)return <Question key={item.id} item={item} onAction={bridge} pending={snapshot.questions?.find(question=>question.itemID===item.id)} answers={snapshot.answers?.[item.id]}/>;
    if(item.kind==='assistant')return <div key={item.id} className="codex-reply-prose">
      <ReplyProse surface="code" messageID={item.id} text={item.text} streaming={active&&item.id===turn.items.at(-1)?.id} files={files} onAction={bridge} mobile={snapshot.mobileTranscript} reduced={snapshot.reducedMotion} appear={arrivals?.has('reply:'+item.id)}/>
    </div>;
    return <div key={item.id} className="codex-turn-notice">{formatInterfaceMessage({defaultMessage:item.text})}</div>;
  };

  return <article className="conversation-turn code-turn codex-turn" data-provider-turn="codex" data-turn-id={turn.id} tabIndex={-1}>
    {turn.user&&<CodexUserMessage item={turn.user} files={snapshot.attachments?.[turn.user.id]} disabled={snapshot.controlsDisabled||snapshot.busy} editingID={snapshot.editingID} editText={snapshot.editText} error={snapshot.editError} sendMotion={sendMotion} reduced={snapshot.reducedMotion} bridge={bridge} Attachments={Attachments} Action={Action}/>}
    <div className="assistant-turn codex-assistant-turn" data-message="" tabIndex={-1} aria-label={ui('助手回复')}>
      {blocks.map(renderBlock)}
      {!active&&edits.length>0&&<CodexChangedFiles edits={edits} files={files} bridge={bridge} Action={Action}/>}
      {!active&&deliveries.length>0&&<div className="deliverables">{deliveries.map(file=><Delivery key={file.id} file={file} previewOnly={snapshot.mobileTranscript===true} saveFileLabel={snapshot.saveFileLabel} reduced={snapshot.reducedMotion} arrive={arrivals?.has('file:'+file.id)} provider="codex"/>)}</div>}
      {!active&&answer&&<div className="response-actions codex-response-actions">
        <Action icon="Copy" label="复制回复" renderIcon={renderCodexActionIcon} onClick={()=>bridge('copyResponse',turn.id)}/>
        <Action icon="DotsHorizontal" label="更多操作" renderIcon={renderCodexActionIcon} onClick={event=>bridge('responseMenu',turn.id,controlRect(event))}/>
        {snapshot.completionLabels?.[turn.id]&&<span className="message-time">{snapshot.completionLabels[turn.id]}</span>}
      </div>}
      {active&&!imageCardRunning&&<CodexTurnStatus turn={turn} snapshot={snapshot}/>}
    </div>
  </article>;
}
