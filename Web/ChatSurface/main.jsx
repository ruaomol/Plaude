import {DuetBubble} from './duet-bubble.jsx';
import {DotThread} from './dot-thread.jsx';
import {DotFind} from './dot-find.jsx';
import {LoadingMark} from './loading.jsx';
import {ProviderThinkingMark} from './provider-mark.jsx';
import {Spark} from './spark.jsx';
import {TurnCompletionStatus,TurnMarkProvider} from './turn-completion-status.jsx';
import {Question} from './question.jsx';
import {setInterfaceLocale,ui,getIntl} from './localization.mjs';
import {formatInterfaceMessage} from './localization.mjs';
import {ReferenceLocale} from './reference-locale.jsx';
import React,{useEffect,useLayoutEffect,useMemo,useRef,useState} from 'react';
import {createRoot} from 'react-dom/client';
import {flushSync} from 'react-dom';
import {AnimatePresence,motion,MotionConfig} from 'motion/react';
import {t as Sheet} from '@reference/sheet';
import {Dn as ArtifactType} from '@reference/artifact-types';
import {cl as Button} from '@reference/sidebar-ui';
import {initializePresence} from '@reference/presence';
import {RendererEnvironment,TranscriptRowContext} from './renderer-host.jsx';
import {Ga as RetainedView} from '@reference/vendor';
import {MessageList} from '@reference/message-list';
import {BotCallRecord} from './bot-call-record.jsx';
import {DuetRecord} from './duet-record.jsx';
import {workspaceCallTurns} from './bot-call-record-model.mjs';
import {grokStyles} from '@grok/primitives';
import {HistoryCache} from './history-cache.mjs';
import {Icon} from './reference-compat.jsx';
import {Markdown,TranscriptMotionContext} from './markdown.jsx';
import {IntelligentTranscript} from './intelligent-ui/surface.jsx';
import {CodeToolGroup} from './code-tools.jsx';
import {Activity} from './activity-timeline.jsx';
import {LinkPreview} from './link-preview.jsx';
import {SelectionAssistant} from './selection-assistant.jsx';
import {splitQuotedMessage} from './selection-model.mjs';
import {ToolWidget} from './tool-widgets.jsx';
import {ImageGeneration} from './image-generation.jsx';
import {CallTaskContext,CallTaskBrief,CompanionEvent} from './call-task.jsx';
import {OperationalMessage} from './operational-message.jsx';
import {operationalMessageOrigin} from './operational-message.mjs';
import {MessageEditor} from './message-editor.jsx';
import {VideoLinkCards} from './video-link-card.jsx';
import {applyTranscriptDocument} from './transcript-document.mjs';
import {useTranscriptViewport} from './viewport.jsx';
import {TurnNavigation} from './turn-navigation.jsx';
import {useSentRowMotion,useWelcomeSparkHandoff} from './send-motion.jsx';
import {BotThreadArrival} from './bot-thread-arrival.mjs';
import {BOT_REPLY_ARRIVAL,BOT_MESSAGE_SPRING} from './bot-motion.mjs';
import {voiceTurnSegments,projectTurn,codeBlocks,codeWorkingLabel,streamingTokenEstimate,turnStatusState,toolStatusMessage} from './model.mjs';

let currentSession='';
let mobileSendID;
const historyCache=new HistoryCache(3);
const bridge=(action,value,extra={})=>window.webkit?.messageHandlers?.chat?.postMessage({action,value,sessionID:currentSession,...extra});
let deliverSnapshot;
window.plaudeUpdate=snapshot=>{
  setInterfaceLocale(snapshot.locale||'zh-CN');
  const switched=currentSession!==snapshot.sessionID;
  const nextMobileSendID=false?snapshot.sendMotion?.id:undefined;
  const localSend=Boolean(nextMobileSendID&&nextMobileSendID!==mobileSendID);
  mobileSendID=nextMobileSendID;
  currentSession=snapshot.sessionID;
  const state=historyCache.update(snapshot);
  // The native selection crossed a process boundary and lost React's discrete
  // click priority. Commit navigation now; keep token updates coalesced normally.
  if(switched||localSend)flushSync(()=>deliverSnapshot?.(state));else deliverSnapshot?.(state);
};
const ease=[.19,1,.22,1];
function Action({icon,label,onClick,disabled=false,buttonRef,renderIcon}) {
  const [copied,setCopied]=useState(false),timer=useRef(null);
  useEffect(()=>()=>clearTimeout(timer.current),[]);
  const symbol=copied?'Check':icon;
  return <Button ref={buttonRef} variant="ghost" size="xs" iconOnly className="icon-action" aria-label={ui(copied?'已复制':label)} icon={renderIcon?.(symbol)??<Icon name={symbol} customSize={16}/>} onClick={event=>{onClick(event);if(icon==='Copy'){setCopied(true);clearTimeout(timer.current);timer.current=setTimeout(()=>setCopied(false),1500);}}} disabled={disabled}/>;
}
function controlRect(event) {
  const r=event.currentTarget.getBoundingClientRect();
  return {x:r.left,y:r.top,width:r.width,height:r.height,viewportWidth:window.innerWidth,viewportHeight:window.innerHeight};
}
function Attachments({files=[]}) {
  if(!files.length)return null;
  return <div className="message-attachments" data-cds="MessageAttachments">{files.map(file=><button key={file.id} className={'attachment-tile '+(file.image?'attachment-image':'')} data-cds={file.image?'MessageAttachmentsImage':'MessageAttachmentsFile'} title={file.name} onClick={()=>bridge('attachment',file.id)}>
    {file.image?<img src={file.image} alt={file.name}/>:<><span className="attachment-info"><bdi>{file.name}</bdi><small>{file.description}</small></span><span className="attachment-badge">{file.ext?.toUpperCase()||'FILE'}</span></>}
  </button>)}</div>;
}
function UserMessage({item,files,disabled,editingID,editText,error,sendMotion,reduced,duet=false}) {
  const prose=item.videoLinks?.prose??item.text;
  const quoted=useMemo(()=>splitQuotedMessage(prose),[prose]);
  const editing=editingID===item.id,wasEditing=useRef(false),editButton=useRef(null),row=useRef(null);
  const Bubble=duet?DuetBubble:'div';
  const bubbleProps=duet?{sent:true,messageID:item.id,appear:sendMotion?.id===item.id&&!editing,reduced,text:quoted.quotes.length?null:quoted.text}:{};
  useSentRowMotion(row,(!duet||!prose)&&!editing&&(item.text||files?.length)&&sendMotion?.id===item.id?item.id:null,sendMotion?.source,reduced);
  useLayoutEffect(()=>{if(wasEditing.current&&!editing&&!editingID)editButton.current?.focus({preventScroll:true});wasEditing.current=editing;},[editing,editingID]);
  return <div ref={row} className="user-message" data-cds="UserMessage" data-message="" data-message-id={item.id} tabIndex={-1} aria-label={ui("你的消息")}><Attachments files={files}/>{editing?<MessageEditor item={item} initialText={editText} disabled={disabled} error={error} onAction={bridge}/>:<><VideoLinkCards item={item} onAction={bridge}/>{prose&&<Bubble className="user-bubble" {...bubbleProps}>{quoted.quotes.map((text,index)=><blockquote className="user-selection-quote" key={index}><Markdown text={text} onAction={bridge} dialect="human"/></blockquote>)}<Markdown text={quoted.text} files={files} onAction={bridge} className="user-markdown" surface="chat" dialect="human"/></Bubble>}<div className="user-actions">
    <span className="message-time">{item.timeLabel}</span>
    <Action icon="ArrowCounterClockwise" label="重新生成回复" disabled={disabled} onClick={()=>bridge('retry',item.id)}/>
    <Action buttonRef={editButton} icon="Edit" label="编辑消息" disabled={disabled} onClick={()=>bridge('edit',item.id)}/>
    <Action icon="Copy" label="复制消息" onClick={()=>bridge('copy',item.id)}/>
  </div></>}</div>;
}
function ChatTurnInput({item,snapshot,sendMotion}) {
  const files=snapshot.attachments?.[item.id];
  const brief=snapshot.backgroundTask&&snapshot.items.find(candidate=>candidate.kind==='user')?.id===item.id;
  const origin=operationalMessageOrigin(item);
  const taskBrief=brief?<CallTaskBrief item={item} files={snapshot.linkFiles} onAction={bridge}/>:null;
  if(origin){
    const prose=item.videoLinks?.prose??item.text;
    return <OperationalMessage id={item.id} origin={origin}>
      <Attachments files={files}/>
      {taskBrief??<><VideoLinkCards item={item} onAction={bridge}/>{prose&&<Markdown text={prose} files={files} onAction={bridge} surface="chat" dialect="human"/>}</>}
    </OperationalMessage>;
  }
  return taskBrief??<UserMessage duet={!!snapshot.dotColor} item={item} files={files} disabled={snapshot.controlsDisabled||snapshot.busy} editingID={snapshot.editingID} editText={snapshot.editText} error={snapshot.editError} sendMotion={sendMotion} reduced={snapshot.reducedMotion}/>;
}
function FileActions({file}) {
  return <div className="delivery-actions relative z-10 flex items-center gap-1" data-size="sm"><Button variant="secondary" size="sm" onClick={()=>bridge('openExternal',file.id)} icon={file.appIcon?<img width="16" height="16" src={file.appIcon} alt=""/>:undefined}>{ui('在 {app} 中打开',{app:file.appName||'默认应用'})}</Button><Button variant="secondary" size="sm" iconOnly icon={<Icon name="CaretDown" customSize={14}/>} aria-label={ui("更多打开方式")} onClick={event=>bridge('fileMenu',file.id,controlRect(event))}/></div>;
}
function Delivery({file,expanded,previewOnly=false,saveFileLabel,reduced,arrive,provider}) {
  if(!previewOnly&&['png','jpg','jpeg','webp','gif','heic'].includes((file.ext||'').toLowerCase())) {
    const src=file.generatedImage||file.image||file.thumbnail||'';
    return <ImageGeneration data={{status:src?'completed':'loading',fileID:file.id,image:src,title:file.title||file.name,provider}} onAction={bridge} reduced={reduced} provider={provider}/>;
  }
  const type=['html','htm'].includes(file.ext)?ArtifactType.Html:['md','markdown'].includes(file.ext)?ArtifactType.Markdown:file.ext==='txt'?ArtifactType.Text:['js','jsx','ts','tsx','py','swift','json','css','sh','rs','go','java','c','cpp'].includes(file.ext)?ArtifactType.Code:undefined;
  const glyph=({pdf:'File',docx:'File',csv:'Spreadsheet',xlsx:'Spreadsheet',pptx:'Slides',zip:'Archive',png:'Image',jpg:'Image',jpeg:'Image',svg:'Image'})[file.ext]||'File';
  const card=<Sheet.Card properties={{id:file.id,title:file.title,type}} glyph={type?undefined:glyph} fileExt={file.ext} thumbnail={file.thumbnail?{src:file.thumbnail}:undefined} displayType={file.displayType} isExpanded={expanded} onOpenArtifact={id=>bridge('file',id)} actions={previewOnly?undefined:<FileActions file={file}/>}/>;
  return card;
}
function ReplyProse({mobile,appear,reduced,...props}) {
  const prose=<Markdown {...props}/>;
  return mobile?<motion.div className="mobile-reply-arrival" initial={appear&&!reduced?BOT_REPLY_ARRIVAL:false}
    animate={{opacity:1,y:0}} transition={reduced?{duration:0}:BOT_MESSAGE_SPRING}>{prose}</motion.div>:prose;
}
function ProviderCodeMark({provider,active,reduced,tool,waiting}) {
  if(provider==='codex'||provider==='antigravity'){
    const state=!active?'settled':waiting?'waiting':tool?'working':'thinking';
    return <ProviderThinkingMark provider={provider} size={18} state={state} reduced={reduced}/>;
  }
  return <Spark size={18} interactive={!active} reduced={reduced} mode={!active||reduced?'settled':tool&&!waiting?'nodes':'spark'}/>;
}
function CodeStatus({turn,active,snapshot,holdSpark}) {
  const [now,setNow]=useState(Date.now());
  useEffect(()=>{if(!active)return;setNow(Date.now());const timer=setInterval(()=>setNow(Date.now()),1000);return()=>clearInterval(timer);},[active,snapshot.startedAt,false]);
  const elapsed=Math.max(0,Math.floor((now-(snapshot.startedAt||now))/1000));
  const waiting=snapshot.questions?.length>0||(false&&snapshot.nativeQuestion),tool=turn.tools.some(x=>x.pending),last=turn.items.at(-1);
  const label=formatInterfaceMessage({defaultMessage:codeWorkingLabel({
    elapsed,submitting:snapshot.submitting,cancelling:snapshot.cancelling,question:waiting,
    approval:snapshot.awaitingApproval,tool,thinking:last?.kind==='thought'||!last
  })});
  const estimate=streamingTokenEstimate(turn.items);
  const tokens=active?estimate:snapshot.outputTokens;
  return <div className={'turn-status code-status '+(!active?'code-status-settled':'')} role="group" aria-label={ui("工作状态")}>
    <span className="sr-only" role="status" aria-live="polite">{active?label:'完成'}</span>
    <span className="code-status-mark" data-welcome-spark-slot={holdSpark?'':undefined} data-welcome-spark-held={holdSpark?'':undefined}>
      <ProviderCodeMark provider="pi" active={active} reduced={snapshot.reducedMotion} tool={tool} waiting={waiting}/>
    </span>
    {active&&<div className="code-status-text" aria-hidden="true">{elapsed>=2&&<><span className="code-status-clock">{elapsed}s</span>{tokens>0&&<><span className="status-separator">·</span><span title={ui("根据已收到的流式文本估算，服务端完成用量另行记录。")}>~{tokens.toLocaleString()} tokens</span></>}<span className="status-separator">·</span></>}<CodeStage label={label} reduced={snapshot.reducedMotion}/></div>}
  </div>;
}
// cb6930dae ja/ba/xa/Sa/ya: first label is static; subsequent changes
// crossfade with a 3px lift over 180ms, using the original easing.
function CodeStage({label,reduced}) {
  const first=useRef(label),[changed,setChanged]=useState(false);
  if(!changed&&first.current!==label)setChanged(true);
  const text=<span className="pending-text">{label}</span>;
  return <span className="code-stage">{reduced||!changed?<span>{text}</span>:<AnimatePresence mode="popLayout"><motion.span key={label} initial={{opacity:0,y:3}} animate={{opacity:1,y:0}} exit={{opacity:0,y:-3}} transition={{duration:.18,ease:[.2,0,0,1]}}>{text}</motion.span></AnimatePresence>}</span>;
}
function CodeTurn({turn,active,latest,snapshot,sendMotion,welcomeSpark,arrivals}) {
  // Code is a single Pi surface. The provider-specific modules remain bundled
  // as renderer source material, but no live snapshot can route into them.
  const turnFiles=snapshot.files?.[turn.id]||[];
  const files=false?turnFiles:snapshot.linkFiles||turnFiles,blocks=codeBlocks(turn.items,snapshot.transcriptMode),answer=turn.items.filter(x=>x.kind==='assistant').map(x=>x.text).join('\n\n');
  const deliveries=false?turnFiles.filter(file=>!file.isToolPreview&&!file.generatedBy):turnFiles.filter(file=>!file.isToolPreview&&!file.generatedBy&&['png','jpg','jpeg','webp','gif','heic'].includes((file.ext||'').toLowerCase()));
  const renderItem=item=>item.widget?<ToolWidget key={item.id} item={item} surface="code" provider="pi" onAction={bridge} reduced={snapshot.reducedMotion}/>:item.question?<Question onAction={bridge} key={item.id} item={item} pending={snapshot.questions?.find(q=>q.itemID===item.id)} answers={snapshot.answers?.[item.id]}/>:item.kind==='thought'&&snapshot.transcriptMode!=='verbose'?<Activity key={item.id} items={[item]} active={active&&item===turn.items.at(-1)} locale={snapshot.locale} mobile={false}/>:item.kind==='thought'?<CodeToolGroup key={item.id} items={[item]} verbose locale={snapshot.locale}/>:item.kind==='assistant'?<ReplyProse surface="code" key={item.id} messageID={item.id} text={item.text} streaming={active&&item.id===turn.items.at(-1)?.id} files={files} onAction={bridge} mobile={false} reduced={snapshot.reducedMotion} appear={arrivals?.has('reply:'+item.id)}/>:<div key={item.id} className="turn-notice">{formatInterfaceMessage({defaultMessage:item.text})}</div>;
  return <article className="conversation-turn code-turn" data-turn-id={turn.id} tabIndex={-1}>
    {turn.user&&<UserMessage item={turn.user} files={snapshot.attachments?.[turn.user.id]} disabled={snapshot.controlsDisabled||snapshot.busy} editingID={snapshot.editingID} editText={snapshot.editText} error={snapshot.editError} sendMotion={sendMotion} reduced={snapshot.reducedMotion}/>}
    <div className="assistant-turn" data-message="" tabIndex={-1} aria-label={ui("助手回复")}>
      {blocks.map(block=>block.kind==='tools'?<CodeToolGroup key={block.id} items={block.items} verbose={snapshot.transcriptMode==='verbose'} locale={snapshot.locale}/>:renderItem(block.items[0]))}
      {!active&&deliveries.length>0&&<div className="deliverables">{deliveries.map(file=><Delivery key={file.id} file={file} previewOnly={false===true} saveFileLabel={snapshot.saveFileLabel} reduced={snapshot.reducedMotion} arrive={arrivals?.has('file:'+file.id)} provider="pi"/>)}</div>}
      {!active&&answer&&<div className="response-actions"><Action icon="Copy" label="复制回复" onClick={()=>bridge('copyResponse',turn.id)}/><Action icon="DotsHorizontal" label="更多操作" onClick={event=>bridge('responseMenu',turn.id,controlRect(event))}/>{snapshot.completionLabels?.[turn.id]&&<span className="message-time">{snapshot.completionLabels[turn.id]}</span>}</div>}
      {(active||latest&&answer)&&<CodeStatus turn={turn} active={active} snapshot={snapshot} holdSpark={active&&welcomeSpark===turn.user?.id}/>}
    </div>
  </article>;
}
function Turn({turn,active,latest,snapshot,sendMotion,welcomeSpark,arrivals}) {
  const files=snapshot.files?.[turn.id]||[],response=turn.response.filter(x=>x.kind==='assistant'),text=response.map(x=>x.text).join('\n\n');
  const status=turnStatusState(turn,snapshot),runningTool=status.tool;
  const footer=<>
      {!active&&files.some(file=>!file.isToolPreview&&!file.generatedBy)&&<div className="deliverables">{files.filter(file=>!file.isToolPreview&&!file.generatedBy).map(file=><Delivery key={file.id} file={file} expanded={snapshot.previewID===file.id} previewOnly={false===true} saveFileLabel={snapshot.saveFileLabel} reduced={snapshot.reducedMotion} arrive={arrivals?.has('file:'+file.id)}/>)}</div>}
      {!active&&text&&<div className="response-actions"><Action icon="Copy" label="复制回复" onClick={()=>bridge('copyResponse',turn.id)}/><Action icon="DotsHorizontal" label="更多操作" onClick={event=>bridge('responseMenu',turn.id,controlRect(event))}/>{snapshot.completionLabels?.[turn.id]&&<span className="message-time">{snapshot.completionLabels[turn.id]}</span>}</div>}
  </>;
  if(snapshot.dotColor)return <article className="conversation-turn dot-turn" data-turn-id={turn.id} tabIndex={-1}>
    {turn.user?.timeLabel&&<div className="dot-time">{turn.user.timeLabel}</div>}
    {turn.user&&<ChatTurnInput item={turn.user} snapshot={snapshot} sendMotion={sendMotion}/>}
    <DotThread segments={turn.segments} snapshot={snapshot} turnID={turn.id} active={active} phase={status.phase}
      arrivals={arrivals} files={files} onAction={bridge}>{footer}</DotThread>
  </article>;
  const segments=voiceTurnSegments(turn.segments),tail=segments.findLastIndex(segment=>segment.items[0]?.widget?.type!=='background_tasks');
  const message=runningTool?toolStatusMessage(runningTool):{defaultMessage:status.label};
  const statusLabel=getIntl(snapshot.locale).formatMessage(message,message.values);
  return <article className="conversation-turn" data-turn-id={turn.id} tabIndex={-1}>
    {turn.user&&<ChatTurnInput item={turn.user} snapshot={snapshot} sendMotion={sendMotion}/>}
    <div className="assistant-turn">
      {segments.map((segment,index)=>segment.kind==='question'?<Question onAction={bridge} key={segment.id} item={segment.items[0]} pending={snapshot.questions?.find(q=>q.itemID===segment.id)} answers={snapshot.answers?.[segment.id]}/>:segment.kind==='widget'?<ToolWidget key={segment.id} item={segment.items[0]} onAction={bridge} reduced={snapshot.reducedMotion}/>:segment.kind==='activity'?<Activity key={segment.id} locale={snapshot.locale} mobile={false} items={segment.items} active={active&&index===tail} files={index===tail?files:[]}/>:<React.Fragment key={segment.id}>{segment.items.map((item,i)=>item.kind==='assistant'?<ReplyProse key={item.id} messageID={item.id} text={item.text} streaming={active&&index===tail&&i===segment.items.length-1} files={false?files:snapshot.linkFiles||files} onAction={bridge} mobile={false} reduced={snapshot.reducedMotion} appear={arrivals?.has('reply:'+item.id)}/>:item.kind==='notice'?item.eventKind?<CompanionEvent item={item} key={item.id}/>:<div className="turn-notice" key={item.id}>{formatInterfaceMessage({defaultMessage:item.text})}</div>:null)}</React.Fragment>)}
      {footer}
      {!snapshot.backgroundTask&&runningTool?.toolName!=='image_generate'&&<TurnCompletionStatus active={active} settled={latest&&turn.items.some(item=>item.kind==='assistant'&&item.text?.trim())} phase={status.phase} reduced={snapshot.reducedMotion} label={statusLabel} activityStartTime={status.startedAt??null} isWaitingState={status.phase==='thinking'} contentLength={runningTool?.writeCharacters} sessionId={snapshot.sessionID} belowReply={Boolean(text)} welcomeSpark={active&&welcomeSpark===turn.user?.id}/>}
    </div>
  </article>;
}
function App() {
  const [state,setSnapshot]=useState({selected:'pending',snapshots:[]});
  useLayoutEffect(()=>{deliverSnapshot=setSnapshot;bridge('ready','');return()=>{deliverSnapshot=undefined;};},[]);
  const snapshot=state.snapshots.find(s=>s.sessionID===state.selected)||{};
  useLayoutEffect(()=>{
    applyTranscriptDocument(snapshot);
  },[snapshot]);
  return <>{state.snapshots.map(scene=><RetainedView key={scene.sessionID} mode={scene.sessionID===state.selected?'visible':'hidden'}><TranscriptSceneBoundary><Conversation snapshot={scene} visible={scene.sessionID===state.selected}/></TranscriptSceneBoundary></RetainedView>)}<LinkPreview key={snapshot.sessionID} sessionID={snapshot.sessionID} onAction={bridge}/><RendererEnvironment.Provider value={{dark:Boolean(snapshot.dark),reduced:Boolean(snapshot.reducedMotion),onAction:bridge}}><SelectionAssistant key={'selection-'+snapshot.sessionID} sessionID={snapshot.sessionID} onAction={bridge} bottomInset={snapshot.bottomInset||0} reduced={Boolean(snapshot.reducedMotion)}/></RendererEnvironment.Provider></>;
}
class TranscriptSceneBoundary extends React.Component {
  constructor(props){super(props);this.state={error:null};}
  static getDerivedStateFromError(error){return {error};}
  componentDidCatch(error){bridge('rendererError',String(error?.stack||error?.message||error).slice(0,2000));}
  render(){
    if(!this.state.error)return this.props.children;
    return <div className="transcript-renderer-failure" role="alert"><span>{ui('页面暂时无法显示')}</span><button type="button" onClick={()=>window.location.reload()}>{ui('重新加载')}</button></div>;
  }
}
function deleteCuetRecord(record){
  bridge('deleteCuetRecord',record.id,{channel:record.channel,archiveRevision:record.archiveRevision});
}
const renderTranscriptRow=message=>{
  if(message.duetRecords){
    return <div className="duet-record-rail">{message.duetRecords.map(record=>
      <DuetRecord key={record.id} record={record} onDelete={deleteCuetRecord} reduced={message.snapshot.reducedMotion}/>)}</div>;
  }
  if(message.turn.callRecord){
    const record=message.turn.callRecord;
    const Receipt=message.snapshot.dotColor&&(record.source==='cuet'||record.source==='duet')?DuetRecord:BotCallRecord;
    return <Receipt record={record} onDelete={Receipt===DuetRecord?deleteCuetRecord:undefined} reduced={message.snapshot.reducedMotion}/>;
  }
  const Component=message.snapshot.mode==='code'&&!message.snapshot.backgroundTask?CodeTurn:Turn;return <Component turn={message.turn} active={message.active} latest={message.latest} snapshot={message.snapshot} sendMotion={message.sendMotion} welcomeSpark={message.welcomeSpark} arrivals={message.arrivals}/>;};
const Conversation=React.memo(function Conversation({snapshot,visible}) {
  const projected=useRef(new Map()),markContainer=useRef(null),arrival=useRef(new BotThreadArrival());
  const {turns,latest}=useMemo(()=>{
    const next=new Map(),{groups,latest}=workspaceCallTurns(snapshot);
    const turns=groups.map(raw=>{
      const old=projected.current.get(raw.id);
      const turn=old&&old.raw.callRecord===raw.callRecord&&old.raw.user===raw.user&&old.raw.items.length===raw.items.length&&old.raw.items.every((item,i)=>item===raw.items[i])?old.turn:projectTurn(raw);
      next.set(raw.id,{raw,turn});
      return turn;
    });
    projected.current=next;
    return {turns,latest};
  },[snapshot.items,snapshot.callRecords,snapshot.suppressedItemIDs]);
  const viewport=useTranscriptViewport(snapshot);
  const sendMotion=visible&&!snapshot.backgroundTask&&['chat','code'].includes(snapshot.mode)?snapshot.sendMotion:null,last=turns.at(-1);
  const arrivals=useMemo(()=>{
    if(!false&&!snapshot.dotColor)return;
    const replies=(snapshot.items||[]).filter(item=>item.kind==='assistant'&&(!snapshot.dotColor||item.text?.trim())).map(item=>'reply:'+item.id);
    const files=turns.flatMap(turn=>snapshot.busy&&turn===last?[]:(snapshot.files?.[turn.id]||[]).map(file=>'file:'+file.id));
    return arrival.current.update(snapshot.sessionID,[...replies,...files],snapshot.loading&&!snapshot.submitting);
  },[snapshot,turns,last]);
  const firstReply=last?.items.some(item=>item.kind==='assistant'&&item.text?.trim());
  const replacesStatus=snapshot.mode==='chat'&&last?.tools.findLast(tool=>tool.pending)?.toolName==='image_generate';
  const eligible=last?.user?.id===sendMotion?.id&&snapshot.busy&&!snapshot.cancelling&&!snapshot.awaitingApproval&&!snapshot.questions?.length&&!firstReply&&!replacesStatus;
  const welcomeSpark=useWelcomeSparkHandoff(sendMotion?.welcome?sendMotion.id:null,eligible,Boolean(snapshot.reducedMotion),markContainer,viewport.scroll,bridge);
  const messageChainData=useMemo(()=>{
    const rows=[];
    for(const turn of turns){
      const record=turn.callRecord;
      const duetRecord=snapshot.dotColor&&record&&['cuet','duet'].includes(record.source);
      const previous=rows.at(-1);
      if(duetRecord&&previous?.duetRecords){previous.duetRecords.push(record);continue;}
      rows.push({turn,...(duetRecord?{duetRecords:[record]}:{})});
    }
    return rows.map(({turn,duetRecords},i)=>({
      chain:{firstMessageUuid:turn.id,displayUuid:turn.id,rowKey:turn.id,isChain:false},
      displayMessage:{sender:'assistant',turn,duetRecords,active:turn.id===latest&&snapshot.busy,latest:turn.id===latest,snapshot,sendMotion:sendMotion?.id===turn.user?.id?sendMotion:null,welcomeSpark,arrivals},
      lastMessage:{sender:'assistant'},isLastMsg:i===rows.length-1,isLastHuman:false,isLastAssistantMsg:i===rows.length-1
    }));
  },[turns,latest,snapshot,sendMotion,welcomeSpark,arrivals]);
  return <IntelligentTranscript.Provider value={{sessionID:snapshot.sessionID,surfaceID:snapshot.intelligentSurfaceID||'',programs:snapshot.intelligentPrograms||{},states:snapshot.intelligentStates||{},provider:'pi',mobile:Boolean(false),onAction:bridge}}><RendererEnvironment.Provider value={{dark:Boolean(snapshot.dark),reduced:Boolean(snapshot.reducedMotion),onAction:bridge}}><TranscriptMotionContext.Provider value={Boolean(snapshot.reducedMotion)}><MotionConfig reducedMotion={snapshot.reducedMotion?'always':'user'}><div ref={viewport.scroll} tabIndex={-1} className="transcript-scroll" data-session={snapshot.sessionID} onWheel={viewport.onWheel} onScroll={viewport.onScroll} onPointerDown={viewport.onPointerDown} onKeyDown={viewport.onKeyDown}><main ref={markContainer} className="transcript-content" aria-label={ui("对话消息")} onKeyDown={event=>{if(!['ArrowUp','ArrowDown'].includes(event.key)||!event.target.matches('[data-message]'))return;const messages=[...event.currentTarget.querySelectorAll('[data-message]')],index=messages.indexOf(event.target),next=messages[index+(event.key==='ArrowDown'?1:-1)];if(next){next.focus({preventScroll:true});next.scrollIntoView({block:'nearest',behavior:snapshot.reducedMotion?'instant':'smooth'});event.preventDefault();}}}>
    {!snapshot.dotColor&&snapshot.callRecords?.length>0&&<style>{grokStyles}</style>}
    {snapshot.backgroundTask&&<CallTaskContext task={snapshot.backgroundTask} onAction={bridge} reduced={snapshot.reducedMotion}/>}
    <TurnMarkProvider container={markContainer} reduced={Boolean(snapshot.reducedMotion)} holdWelcome={Boolean(welcomeSpark)}><TranscriptRowContext.Provider value={renderTranscriptRow}><MessageList messageChainData={messageChainData} conversationUuid={snapshot.sessionID} isStreaming={Boolean(snapshot.busy)}/></TranscriptRowContext.Provider></TurnMarkProvider>

  </main></div>{visible&&snapshot.dotFind&&<DotFind container={markContainer} items={snapshot.items.filter(item=>!snapshot.suppressedItemIDs?.includes(item.id))} reduced={snapshot.reducedMotion} close={()=>bridge('dotFindClose','')}/>}
  {!snapshot.dotColor&&<TurnNavigation turns={turns} viewport={viewport} bottomInset={snapshot.bottomInset||0}/>}<LoadingMark active={Boolean((snapshot.loading||snapshot.busy)&&!turns.length&&!snapshot.suppressedItemIDs?.length)} label={snapshot.mode==='code'?'正在开启…':'正在思考…'} variant="region" reduced={snapshot.reducedMotion} provider="pi"/><div aria-hidden="true" className={'transcript-top-fade '+(viewport.edges.top?'is-visible':'')}/><div aria-hidden="true" data-testid="transcript-bottom-fade" className={'transcript-bottom-fade '+(viewport.edges.fade?'is-visible':'')}/><AnimatePresence>{viewport.edges.jump&&<motion.button className="scroll-bottom" title={ui("回到底部")} aria-label={ui("回到底部")} initial={{opacity:0,y:6}} animate={{opacity:1,y:0}} exit={{opacity:0,y:6}} transition={{duration:.15}} onClick={viewport.jump}><Icon name="ArrowDown" customSize={20}/></motion.button>}</AnimatePresence></MotionConfig></TranscriptMotionContext.Provider></RendererEnvironment.Provider></IntelligentTranscript.Provider>;
});
initializePresence();
createRoot(document.getElementById('root')).render(<ReferenceLocale><App/></ReferenceLocale>);
// Prewarm local typefaces while the native home composer is visible, so entering
// the first conversation does not introduce a font swap or a new web process.
Promise.all(['anthropic-sans','anthropic-serif','PlaudeReferenceGlyphs'].map(name=>document.fonts.load(`16px "${name}"`))).catch(()=>{});
