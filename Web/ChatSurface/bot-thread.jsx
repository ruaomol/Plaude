import React,{useCallback,useContext,useLayoutEffect,useMemo,useRef,useState} from 'react';
import {AnimatePresence,motion,MotionConfig,useAnimationControls,useIsPresent} from 'motion/react';
import {Activity} from './activity-timeline.jsx';
import {Markdown} from './markdown.jsx';
import {RendererEnvironment} from './renderer-host.jsx';
import {ReferenceLocale} from './reference-locale.jsx';
import {IntelligentTranscript} from './intelligent-ui/surface.jsx';
import {BotAvatar,BotGroupAvatar} from './bot-avatar.jsx';
import {BotCollaboration,BotWorkingAvatar} from './bot-collaboration.jsx';
import {Shimmer} from './shimmer.jsx';
import {ToolWidget} from './tool-widgets.jsx';
import {Question} from './question.jsx';
import {MessageEditor} from './message-editor.jsx';
import {VideoLinkCards} from './video-link-card.jsx';
import {Icon} from './reference-compat.jsx';
import {ui} from './localization.mjs';
import {botLanes,botPhase,botReplyPresentation,botRoomNoticePresentation} from './bot-thread-model.mjs';
import {resolveBotMentionText} from '@bot/mentions';
import {friendlyRoomMentions} from './bot-mentions.mjs';
import {BotDisclosure,useBotMorph} from './bot-disclosure.jsx';
import {BOT_LAYOUT_SPRING,BOT_STATE_TRANSITION,BOT_MESSAGE_SPRING,BOT_USER_ARRIVAL,BOT_REPLY_ARRIVAL} from './bot-motion.mjs';
import {BotThreadArrival} from './bot-thread-arrival.mjs';
import {botAvatarLanes,botAvatarPoint,BotAvatarHandoff} from './bot-avatar-position.mjs';
import {botUserAccent} from './bot-thread-theme.mjs';
import {BotCallRecord} from './bot-call-record.jsx';
import {OperationalMessage} from './operational-message.jsx';
import {grokStyles,GrokRow,GrokLabel} from '@grok/primitives';
import {GrokIconButton,GrokTextButton} from '@grok/button';
import {GrokAssistantMessage,GrokUserMessage,grokChatStyles} from '@grok/chat';
import {GrokMessageSlot} from './grok-chat-ports.jsx';
import {BotThreadActionScope,botThreadScope} from './bot-thread-ownership.mjs';
import {botCallProjection} from './bot-call-record-model.mjs';

function humanText(text='',bots=[]){
 try{
  const mentions=resolveBotMentionText(text,bots.map(b=>({botSlug:b.id,displayName:b.id,eligible:true})));
  for(const id of mentions.botSlugs){const bot=bots.find(b=>b.id===id);if(bot)text=text.replaceAll('@'+id,'@'+bot.name);}
 }catch{}return text;
}
function useMessageAction(onAction,room,eventID){
 return useCallback((action,value,extra)=>onAction(action,value,action==='link'&&room?{...extra,eventID}:extra),[onAction,room,eventID]);
}
function UserProse({item,bots,onAction,room}){
 const action=useMessageAction(onAction,room,item.id);
 const original=item.videoLinks?.prose??item.text??'';
 const text=room?friendlyRoomMentions(original,bots):humanText(original,bots);
 if(!text)return null;
 return <GrokMessageSlot.Provider value={{body:<Markdown text={text} dialect="human" surface="popover" onAction={action}/>}}>
  <GrokUserMessage className="bot-human-message" entry={{content:text}} adjacency={{isContinuedFromPrev:false,isContinuedToNext:false,isGroupStart:false}}/>
 </GrokMessageSlot.Provider>;
}
function SystemEvent({item,onAction}){
 const status=botRoomNoticePresentation(item);
 if(!status)return <GrokRow className="bot-system-event"><GrokLabel>{item.text}</GrokLabel></GrokRow>;
 return <div className="bot-system-event" data-native-event-id={item.id} data-native-turn-state={status.state}>
  <GrokRow role={status.state==='failed'?'alert':'status'} aria-live="polite">
   {item.name&&<strong className="bot-status-member">{item.name}{' '}</strong>}
   <GrokLabel>{ui(status.label)}</GrokLabel>
   {status.retry&&<GrokTextButton onClick={()=>onAction('botRoomRetry',item.id,status.retry)} aria-label={ui('重试')}>{ui('重试')}</GrokTextButton>}
  </GrokRow>
  {status.detail&&<details><summary>{ui('处理记录')}</summary><pre>{status.detail}</pre></details>}
 </div>;
}
function OperationalLane({item,origin,snapshot:s,onAction}){
 const action=useMessageAction(onAction,s.room,item.id);
 const original=item.videoLinks?.prose??item.text??'';
 const text=s.room?friendlyRoomMentions(original,s.bots):humanText(original,s.bots);
 return <OperationalMessage id={item.id} origin={origin}>
  <Attachments files={s.room?item.attachments:s.attachments?.[item.id]} onAction={onAction} room={s.room} eventID={item.id} saveFileLabel={s.saveFileLabel}/>
  <VideoLinkCards item={item} onAction={action}/>
  {text&&<Markdown text={text} dialect="human" surface="popover" onAction={action}/>}
 </OperationalMessage>;
}
function Attachments({files=[],onAction,room,eventID,saveFileLabel}){
 const {reduced}=useContext(RendererEnvironment);
 if(!files.length)return null;
 return <div className="bot-message-files">{files.map(file=>{
  const preview=<button key={file.id} onClick={()=>onAction(room?'botAttachment':'attachment',file.id,{eventID})} title={file.name}>
   {file.image?<img src={file.image} alt={file.name}/>:<><Icon name="File" customSize={17}/><span>{file.name}</span></>}
  </button>;
  return preview;
 })}</div>;
}
function OutputFiles({files,onAction,saveFileLabel,arrivals}){
 const {reduced}=useContext(RendererEnvironment);
 const visible=files.filter(file=>!file.isToolPreview&&!file.generatedBy);
 if(!visible.length)return null;
 return <div className="bot-outputs">{visible.map(file=>{
  const preview=<button key={file.id} className="bot-output" onClick={()=>onAction('file',file.id)}>{<Icon name={['html','htm'].includes(file.ext)?'Globe':'File'} customSize={19}/>}<span className="bot-output-label">{file.title||file.name}<small>{file.displayType||file.ext?.toUpperCase()}</small></span>{!saveFileLabel&&<Icon name="ArrowUpRight" customSize={14}/>}</button>;
  return preview;
 })}</div>;
}
function ToolRecord({item,onAction,reduced,snapshot}){
 const pending=snapshot.questions?.find(q=>q.itemID===item.id),answers=snapshot.answers?.[item.id]||item.input?.answers;
 if(item.question&&!pending&&!item.pending&&Object.keys(answers||{}).length)return <Question item={item} onAction={onAction} answers={answers}/>;
 const disposition=item.widget?.type==='bot_collaboration'?item.widget:null;
 const failed=disposition?disposition.failed:item.status==='failed';
 const unconfirmed=disposition&&!failed&&!disposition.acknowledged;
 const label=disposition?.pending?'未收到同事操作回执':disposition?.label||item.label||item.title||'工具';
 const className='bot-tool-step '+(item.pending?'is-pending':'');
 const heading=<>
  <Icon name={failed?'Warning':item.pending||unconfirmed?'CircleDashed':'Check'} customSize={13}/>
  <span>{ui(label)}</span>
  {item.subject&&<small>{item.subject}</small>}
 </>;
 const hasDetails=[item.request,item.detail].some(value=>typeof value==='string'&&value.trim());
 if(false&&!hasDetails){
  return <div className={className}><div className="bot-tool-summary">{heading}</div></div>;
 }
 return <BotDisclosure reduced={reduced} className={className} summary={<>{heading}<Icon name="CaretDown" customSize={12}/></>}>
  <div className="bot-tool-details">{item.request&&<pre>{item.request}</pre>}{item.detail&&<pre>{item.detail}</pre>}</div>
 </BotDisclosure>;
}
function WorkEvents({children}){
 const scroll=useRef(),body=useRef(),[edges,setEdges]=useState({top:false,bottom:false});
 useLayoutEffect(()=>{
  const node=scroll.current;if(!node)return;
  // Match the transcript's top/content-end thresholds. Observe the inner
  // flow too: a tool disclosure can change overflow without resizing its box.
  const measure=()=>{if(!node.clientHeight)return;const top=node.scrollTop>0,bottom=node.scrollHeight-node.clientHeight-node.scrollTop>8;
   setEdges(old=>old.top===top&&old.bottom===bottom?old:{top,bottom});};
  const observer=new ResizeObserver(measure);observer.observe(node);observer.observe(body.current);
  node.addEventListener('scroll',measure,{passive:true});measure();
  return()=>{observer.disconnect();node.removeEventListener('scroll',measure);};
 },[]);
 return <div className="bot-work-viewport"><div className="bot-work-events" ref={scroll}><div className="bot-work-event-list" ref={body}>{children}</div></div>
  <div aria-hidden="true" className={'transcript-top-fade bot-work-fade'+(edges.top?' is-visible':'')}/>
  <div aria-hidden="true" className={'transcript-bottom-fade bot-work-fade'+(edges.bottom?' is-visible':'')}/>
 </div>;
}
function WorkRecord({presentation,snapshot,onAction,reduced}){
 if(!presentation.records.length)return null;
 return <BotDisclosure reduced={reduced} lazy className={'bot-work-record'+(presentation.hasFailures?' has-failures':'')}
  summary={<><Icon name="CaretRight" customSize={11}/><span>{ui('处理记录')}</span>{presentation.hasFailures&&<span className="bot-record-warning" title={ui('包含失败的操作')}><Icon name="Warning" customSize={11}/><span className="sr-only">{ui('包含失败的操作')}</span></span>}</>}>
  <WorkEvents>{presentation.records.map(item=><div key={item.id} className="bot-work-event" data-work-kind={item.kind} data-work-id={item.id}>
   {item.kind==='tool'?<ToolRecord item={item} onAction={onAction} reduced={reduced} snapshot={snapshot}/>:<Markdown text={item.text} surface="popover" dialect="thought" onAction={onAction}/>}
  </div>)}</WorkEvents>
 </BotDisclosure>;
}
function phaseLabel(phase,room){return ui(({thinking:'正在思考',tool:'正在处理',writing:'正在回复',collaborating:room?'正在处理':'同事正在处理',queued:'已排队',running:'正在处理',approval:'等待你的批准',question:'等待你的回答',stopping:'正在停止'})[phase]||'正在处理');}
function ReplyMessage({item,actor,room,bots,streaming,adjacency,files,onAction,saveFileLabel}){
 const action=useMessageAction(onAction,room,item.id);
 const author=room&&actor?.name&&(bots.some(bot=>bot.id===actor.id)
  ?<button className="bot-author" type="button" onClick={()=>onAction('openBotConversation',actor.id)}>{actor.name}</button>
  :<span className="bot-author">{actor.name}</span>);
 return <div className="bot-message-body" data-message-id={item.id}><GrokMessageSlot.Provider value={{name:actor?.name,author,
  body:<Markdown text={item.text} messageID={item.id} streaming={streaming} surface="chat" onAction={action} files={files} dialect="response"/>}}>
  <GrokAssistantMessage content={item.text||''} isStreaming={streaming} isSourceTrusted={false} adjacency={adjacency}/>
 </GrokMessageSlot.Provider><Attachments files={room||!saveFileLabel?item.attachments:undefined} onAction={onAction} room={room} eventID={item.id} saveFileLabel={saveFileLabel}/></div>;
}
function ReplyRecord({enter,reduced,children}){
 const present=useIsPresent();
 return <motion.div className="bot-record-arrival" inert={!present} aria-hidden={!present}
  initial={enter&&!reduced?{height:0,opacity:0,y:-3}:false} animate={{height:'auto',opacity:1,y:0}}
  exit={{height:0,opacity:0,y:reduced?0:-3}}
  transition={reduced?{duration:0}:{...BOT_LAYOUT_SPRING,opacity:BOT_STATE_TRANSITION}}>{children}</motion.div>;
}
function UserLane({item,snapshot:s,onAction,enter,reduced}){
 const exchange=item.widget;
 if(!s.room&&item.botIncoming===true){
  const verified=exchange?.incoming===true&&exchange.privateMessage===true&&exchange.exchangeAvailable===true;
  return <section className="bot-incoming-lane" data-message="" data-message-id={item.id} tabIndex={-1}>
   {verified?<BotCollaboration data={exchange} eventID={item.id} onAction={onAction} reduced={reduced}/>:<div className="bot-incoming-fallback">
    <GrokLabel>{ui('同事私信')}</GrokLabel>
    <Markdown text={item.text} surface="popover" dialect="response" onAction={onAction}/>
    <Attachments files={s.attachments?.[item.id]} onAction={onAction} eventID={item.id}/>
   </div>}
  </section>;
 }
 const editing=!s.room&&!s.readOnly&&s.editingID===item.id;
 return <motion.section initial={!reduced&&enter?BOT_USER_ARRIVAL:false} animate={{opacity:1,y:0,scale:1}} transition={reduced?{duration:0}:BOT_MESSAGE_SPRING}
  style={{transformOrigin:'bottom right'}} className="bot-human-lane user-message" data-cds="UserMessage" data-message="" data-message-id={item.id} tabIndex={-1} aria-label={ui('你的消息')}>
  <Attachments files={s.room?item.attachments:s.attachments?.[item.id]} onAction={onAction} room={s.room} eventID={item.id} saveFileLabel={s.saveFileLabel}/>
  {editing?<MessageEditor item={item} initialText={s.editText} disabled={s.controlsDisabled} error={s.editError} onAction={onAction}/>:<>
   <VideoLinkCards item={item} onAction={onAction}/>
   <UserProse item={item} bots={s.bots} onAction={onAction} room={s.room}/>
   {!s.room&&<div className="bot-message-actions">
    <GrokIconButton size="sm" icon="copy" onClick={()=>onAction('copy',item.id)} aria-label={ui('复制消息')}/>
    {!s.readOnly&&<>
     <GrokIconButton size="sm" icon="pencil" disabled={s.controlsDisabled} onClick={()=>onAction('edit',item.id)} aria-label={ui('编辑消息')}/>
     <GrokIconButton size="sm" icon="rotate-ccw" disabled={s.controlsDisabled} onClick={()=>onAction('retry',item.id)} aria-label={ui('重新生成回复')}/>
    </>}
   </div>}
  </>}
 </motion.section>;
}
function ReplyLane({lane,presentation,enterRecord,snapshot,onAction,liveSlot,live,portrait,arrivals,fileArrivals,finalForTurn}){
 const environment=useContext(RendererEnvironment);
 const reduced=!!snapshot.reducedMotion,actor=lane.actor,phase=botPhase(snapshot,lane),last=lane.items.at(-1);
 const actorEnvironment=useMemo(()=>({...environment,botActorID:actor?.id}),[environment,actor?.id]);
 const nativeTurnID=lane.turnID||lane.id.replace(/^reply:/,'');
 const files=finalForTurn?snapshot.files?.[nativeTurnID]||[]:[];
 const flow=useRef();
 useBotMorph(flow,presentation.signature,reduced);
 // Only the transcript owns reasoning. Keep collaboration, tool receipts
 // and answers in their existing lanes, without duplicating thought text.
 const thoughts=presentation.records.filter(item=>item.kind==='thought'&&item.text?.trim());
 const records=presentation.records.filter(item=>item.kind!=='thought');
 const canCopy=finalForTurn&&!lane.active&&!snapshot.room&&presentation.answer.some(i=>i.kind==='assistant'&&i.text);
 const copy=<div className={'bot-message-actions'+(records.length?' is-record-footer':'')}><GrokIconButton size="sm" icon="copy" onClick={()=>onAction('copyResponse',nativeTurnID)} aria-label={ui('复制回复')}/></div>;
 // Recede the whole finished reply together, including receipts and controls.
 // Translation leaves its text wrapping and the stream's vertical layout alone.
 const history=!live&&!lane.active;
 return <motion.section className={'bot-reply-lane '+(lane.active?'is-live':'')} data-bot-lane={lane.id} data-history={history}
  initial={false} animate={{x:history?-12:0}} transition={reduced?{duration:0}:BOT_LAYOUT_SPRING}>
  <span className="bot-actor-slot" ref={live?liveSlot:undefined} aria-hidden="true">{portrait&&actor&&<BotAvatar shape={actor.avatarShape} reduced={reduced} paused enter={false}/>}</span>
  <RendererEnvironment.Provider value={actorEnvironment}><div className="bot-reply-flow" ref={flow}>
   {thoughts.length>0&&<Activity items={thoughts} active={!!lane.active&&last?.kind==='thought'} locale={snapshot.locale} mobile={false}/>}
   <AnimatePresence mode="popLayout">{presentation.visible.map((item,index)=><motion.div key={item.id} className="bot-conversation-item" data-conversation-id={item.id} initial={!reduced&&arrivals.has(item.id)?BOT_REPLY_ARRIVAL:false} animate={{opacity:1,y:0}} exit={reduced?{opacity:0}:{opacity:0,y:-2}} transition={reduced?{duration:0}:BOT_MESSAGE_SPRING}>
    {item.kind==='tool'?<ToolWidget item={item} onAction={onAction} surface="bot" reduced={reduced}/>:item.kind==='assistant'?<ReplyMessage item={item} actor={actor} room={snapshot.room} bots={snapshot.bots} streaming={!!lane.active&&item===last} files={false?(snapshot.room?item.attachments:snapshot.files?.[nativeTurnID]):snapshot.linkFiles} onAction={onAction} saveFileLabel={snapshot.saveFileLabel} adjacency={{isContinuedFromPrev:presentation.visible[index-1]?.kind==='assistant',isContinuedToNext:presentation.visible[index+1]?.kind==='assistant',isGroupStart:false}}/>:<GrokRow className="bot-system-event"><GrokLabel>{item.text}</GrokLabel></GrokRow>}
   </motion.div>)}</AnimatePresence>
   {lane.active&&<div className={lane.work||['approval','question','stopping'].includes(phase)?'bot-live-caption':'sr-only'} role="status" aria-live="polite" aria-atomic="true" data-room-work-state={lane.work?phase:undefined} data-room-task-id={lane.taskID||undefined}>
    {lane.work&&actor?.name&&<strong className="bot-status-member">{actor.name}{' '}</strong>}
    {['thinking','tool','writing','collaborating','running','stopping'].includes(phase)
     ?<Shimmer active={!reduced}>{phaseLabel(phase,lane.work)}</Shimmer>
     :phaseLabel(phase,lane.work)}
   </div>}
   {!lane.active&&files.length>0&&<OutputFiles files={files} onAction={onAction} saveFileLabel={snapshot.saveFileLabel} arrivals={fileArrivals}/>}
   {canCopy&&!records.length&&copy}
  </div><AnimatePresence initial={false}>{presentation.recordReady&&records.length>0&&<ReplyRecord key="record" enter={enterRecord} reduced={reduced}><div className="bot-reply-footer"><WorkRecord presentation={{...presentation,records}} snapshot={snapshot} onAction={onAction} reduced={reduced}/>{canCopy&&copy}</div></ReplyRecord>}</AnimatePresence></RendererEnvironment.Provider>
 </motion.section>;
}

// One live actor stays mounted while its slot moves between thinking, tools
// and reply. Layout follows streamed text immediately; discrete handoffs use
// a short spring. Historic avatars are static and do not run background RAFs.
export function BotThread({snapshot:s,onAction}){
 const actionOwner=useRef(new BotThreadActionScope()),actionToken=actionOwner.current.update(botThreadScope(s));
 const dispatch=useMemo(()=>actionOwner.current.bind(actionToken,onAction,s.sessionID,{profile:s.profile,renderToken:s.renderToken}),[actionToken,onAction]);
 const scroll=useRef(),content=useRef(),slot=useRef(),pinned=useRef(true),thread=useRef(),saveTimer=useRef();
 const reading=useRef(),intent=useRef({at:0,direction:0}),measureLayout=useRef();
 const [position,setPosition]=useState(null),[jump,setJump]=useState(false);
 const lanes=botLanes(botCallProjection(s)),arrival=useRef(new BotThreadArrival()),recordArrival=useRef(new BotThreadArrival()),fileArrival=useRef(new BotThreadArrival());
 const seenReceipts=new Set();
 const presentations=new Map(lanes.filter(l=>!l.human&&!l.system).map(l=>[l.id,botReplyPresentation(l,seenReceipts)]));
 const recordArrivals=recordArrival.current.update(actionToken,lanes.filter(l=>presentations.get(l.id)?.recordReady).map(l=>l.id),s.loading);
 const arrivals=arrival.current.update(actionToken,lanes.flatMap(l=>l.items.map(i=>i.id)),s.loading);
 const fileArrivals=s.mobileTranscript?fileArrival.current.update(actionToken,lanes.flatMap(lane=>lane.active?[]:(s.files?.[lane.turnID||lane.id.replace(/^reply:/,'')]||[]).map(file=>file.id)),s.loading):undefined;
 const lastReply=lanes.findLast(l=>!l.human&&!l.system),phase=botPhase(s,lastReply);
 const laneSignature=lanes.map(lane=>lane.id).join('\0');
 const handoff=useRef(new BotAvatarHandoff()),liveAvatar=useAnimationControls(),reduced=!!s.reducedMotion;
 const environment=useMemo(()=>({dark:s.dark,reduced,bots:s.bots,botDialogue:true,botRoom:s.room,onAction:dispatch}),[s.dark,reduced,s.bots,s.room,dispatch]);
 const intelligent=useMemo(()=>({sessionID:s.sessionID,surfaceID:s.intelligentSurfaceID||'',programs:s.intelligentPrograms||{},states:s.intelligentStates||{},provider:'pi',mobile:Boolean(s.mobileTranscript),onAction:dispatch}),[s.sessionID,s.intelligentSurfaceID,s.intelligentPrograms,s.intelligentStates,s.mobileTranscript,dispatch]);
 const avatarPosition=lastReply&&position?.session===actionToken.key?position:null;
 const focus=lastReply?.active?lastReply.participants:lastReply?.actor?[{...lastReply.actor,state:'idle'}]:[];
 const liveIdentity=s.room?(focus?.[0]?.id||''):undefined;
 const finalTurns=new Map(lanes.filter(l=>l.turnID).map(l=>[l.turnID,l.id]));
 const seats=botAvatarLanes(lanes),floatingIDs=new Set((focus||[]).map(actor=>actor.id));
 const captureReading=target=>{
  const el=scroll.current,body=content.current;if(!el?.clientHeight||!body)return;
  const bounds=el.getBoundingClientRect();
  target??=document.elementFromPoint(Math.min(bounds.right-18,bounds.left+60),bounds.top+20);
  let anchor=target&&body.contains(target)?target.closest('summary,p,.bot-call-lane,.sand-message,.bot-human-lane,.bot-incoming-lane,.bot-reply-lane'):null;
  anchor??=[...body.children].find(row=>row.matches('section,[data-native-event-id]')&&row.getBoundingClientRect().bottom>bounds.top+1);
  if(anchor)reading.current={element:anchor,top:anchor.getBoundingClientRect().top,scrollTop:el.scrollTop};
 };
 const restoreReading=()=>{
  const el=scroll.current,saved=reading.current;if(!el?.clientHeight||!saved?.element.isConnected)return;
  const expected=saved.top-(el.scrollTop-saved.scrollTop),delta=saved.element.getBoundingClientRect().top-expected;
  if(Math.abs(delta)>.5)el.scrollTop+=delta;
 };
 const release=direction=>{intent.current={at:performance.now(),direction};if(direction<0)pinned.current=false;captureReading();};
 useLayoutEffect(()=>{
  const el=scroll.current;if(!el||s.room&&s.loading)return;
  if(thread.current!==actionToken){thread.current=actionToken;reading.current=null;intent.current={at:0,direction:0};pinned.current=s.viewport?.pinned??true;el.scrollTop=s.viewport?.top||0;setJump(false);}
  measureLayout.current=()=>{
   const point=botAvatarPoint(slot.current,content.current);
   if(point){
    const next=handoff.current.update(actionToken.key,lastReply?.id,point,reduced,liveIdentity);
    setPosition(old=>old&&old.session===next.session&&old.lane===next.lane&&Math.abs(old.x-next.x)<.2&&Math.abs(old.y-next.y)<.2&&old.travel===next.travel&&old.generation===next.generation?old:next);
   }
   if(pinned.current){const bottom=el.scrollHeight-el.clientHeight;if(Math.abs(el.scrollTop-bottom)>1)el.scrollTop=bottom;}else restoreReading();
   captureReading();
   setJump(!pinned.current&&el.scrollHeight-el.clientHeight-el.scrollTop>180);
  };
  measureLayout.current();
 },[s,actionToken,lastReply?.id,liveIdentity,reduced]);
 useLayoutEffect(()=>{
  const observer=new ResizeObserver(()=>measureLayout.current?.());
  observer.observe(scroll.current);
  observer.observe(content.current);
  for(const lane of content.current.children)if(!lane.classList.contains('bot-live-actor'))observer.observe(lane);
  return()=>observer.disconnect();
 },[actionToken,laneSignature]);
 useLayoutEffect(()=>{
  if(!avatarPosition){liveAvatar.stop();liveAvatar.set({opacity:0});return;}
  const {x,y,travel,generation}=avatarPosition;
  const pose={x,y,opacity:1};
  if(!travel||reduced){liveAvatar.stop();liveAvatar.set(pose);return;}
  let current=true;
  void liveAvatar.start({...pose,transition:BOT_LAYOUT_SPRING}).then(()=>{
   if(current)handoff.current.settle(generation);
  });
  return()=>{current=false;};
 },[avatarPosition,liveAvatar,reduced]);
 useLayoutEffect(()=>{clearTimeout(saveTimer.current);return()=>clearTimeout(saveTimer.current);},[actionToken]);
 useLayoutEffect(()=>()=>actionOwner.current.retire(),[]);
 const onScroll=()=>{const el=scroll.current;if(!el||s.room&&s.loading)return;const distance=el.scrollHeight-el.scrollTop-el.clientHeight;
  // As in the main transcript, layout/accordion scroll events are not user
  // intent to follow the bottom. Only an actual downward gesture re-pins it.
  if(intent.current.direction>0&&performance.now()-intent.current.at<2000&&distance<=8)pinned.current=true;
  captureReading();setJump(!pinned.current&&distance>180);clearTimeout(saveTimer.current);
  const position={top:el.scrollTop,pinned:pinned.current};saveTimer.current=setTimeout(()=>dispatch('viewportPosition','',position),160);
 };
 return <ReferenceLocale><RendererEnvironment.Provider value={environment}><IntelligentTranscript.Provider value={intelligent}><MotionConfig reducedMotion={reduced?'always':'user'}>
  <style>{grokStyles}{grokChatStyles}</style><div className="bot-thread grok-call-ui grok-chat-ui" tabIndex={0} ref={scroll} onScroll={onScroll} data-bot-thread={s.sessionID} style={{'--bot-human-accent':botUserAccent(s)}}
   onClickCapture={event=>{const summary=event.target.closest('summary,[data-voice-call-toggle],[data-voice-call-close]');if(summary&&!summary.closest('.bot-work-events')){pinned.current=false;intent.current={at:0,direction:0};captureReading(summary);}}}
   onWheelCapture={event=>{if(!event.target.closest('.bot-work-events,.bot-code-full,.bot-tool-details,.bot-call-transcript,.grok-scroll'))release(Math.sign(event.deltaY));}}
   onPointerDown={event=>{if(event.target===scroll.current){pinned.current=false;release(1);}}}
   onKeyDown={event=>{if(event.target.closest('summary,textarea,input,[contenteditable=true],.bot-work-events,.bot-call-transcript,.grok-scroll')||event.key===' '&&event.target.closest('button'))return;if(['PageUp','Home','ArrowUp'].includes(event.key))release(-1);else if(['PageDown','End','ArrowDown',' '].includes(event.key))release(1);}}><main className="bot-thread-content" ref={content}>
   {!lanes.length&&!s.loading&&s.room&&<div className="bot-thread-empty"><BotGroupAvatar members={s.bots} maxMembers={6} reduced={reduced}/><h2>{s.name}</h2></div>}
   {lanes.map(lane=>lane.call?<BotCallRecord key={lane.id} record={lane.record} bots={s.bots} reduced={reduced}/>:lane.operationalOrigin?<OperationalLane key={lane.id} item={lane.items[0]} origin={lane.operationalOrigin} snapshot={s} onAction={dispatch}/>:lane.system?<SystemEvent key={lane.id} item={lane.items[0]} onAction={dispatch}/>:lane.human?<UserLane key={lane.id} item={lane.items[0]} snapshot={s} onAction={dispatch} enter={arrivals.has(lane.items[0].id)} reduced={reduced}/>:<ReplyLane key={lane.id} lane={lane} presentation={presentations.get(lane.id)} enterRecord={recordArrivals.has(lane.id)} live={lane===lastReply} arrivals={arrivals} fileArrivals={fileArrivals} finalForTurn={!lane.turnID||finalTurns.get(lane.turnID)===lane.id} portrait={lane!==lastReply&&seats.get(lane.actor?.id)===lane.id&&!floatingIDs.has(lane.actor?.id)} liveSlot={slot} snapshot={s} onAction={dispatch}/>)}
   <motion.div className="bot-live-actor" data-live-actor={lastReply?.active?'working':'resting'} data-live-lane={lastReply?.id} initial={{opacity:0}} animate={liveAvatar}>{focus?.length?<BotWorkingAvatar key={liveIdentity} participants={focus} active={!!lastReply?.active} phase={phase} reduced={reduced}/>:lastReply?.work?<BotGroupAvatar className="bot-working-group" members={s.bots} state={phase==='running'?'working':'idle'} reduced={reduced}/>:null}</motion.div>
  </main></div>
  {jump&&<button className="bot-thread-latest" onClick={()=>{reading.current=null;intent.current={at:0,direction:0};pinned.current=true;scroll.current.focus({preventScroll:true});scroll.current.scrollTo({top:scroll.current.scrollHeight,behavior:reduced?'instant':'smooth'});}}><Icon name="ArrowDown" customSize={14}/>{ui('回到最新')}</button>}
 </MotionConfig></IntelligentTranscript.Provider></RendererEnvironment.Provider></ReferenceLocale>;
}
