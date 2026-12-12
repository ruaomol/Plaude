import React,{useEffect,useRef,useState} from 'react';
import {AnimatePresence,motion} from 'motion/react';
import {BotAvatar,BotGroupAvatar} from './bot-avatar.jsx';
import {COLORS} from './bot-appearance-model.mjs';
import {ui} from './localization.mjs';
import {GrokRow,GrokLabel,GrokChip} from '@grok/primitives';
import {Menu} from '@desktop/ui';
import {Icon} from './reference-compat.jsx';
import {BOT_COLLAB_ARRIVAL,BOT_COLLAB_SPRING,BOT_STATE_TRANSITION} from './bot-motion.mjs';

export function BotMention({bot,onAction,reduced=false,inline=false}) {
 const[engaged,setEngaged]=useState(false);
 if(!bot)return null;
 if(!inline)return <span className="bot-recipient" style={{'--bot-tint':COLORS[bot.avatarColor]||COLORS.clay}}
  onPointerEnter={()=>setEngaged(true)} onPointerLeave={()=>setEngaged(false)}
  onFocus={()=>setEngaged(true)} onBlur={()=>setEngaged(false)}>
  <GrokChip className="bot-recipient-chip" data-bot-id={bot.id} aria-label={bot.name}
   leading={<BotAvatar className="bot-mention-avatar" shape={bot.avatarShape} hovered={engaged&&!reduced} paused={!engaged||reduced} reduced={reduced} enter={false}/>}
   onClick={()=>onAction?.('openBotConversation',bot.id)}>{bot.name}</GrokChip>
 </span>;
 return <button type="button" className={'bot-mention'+(inline?' bot-mention-inline':'')} data-bot-id={bot.id} style={{'--bot-tint':COLORS[bot.avatarColor]||COLORS.clay}} onClick={()=>onAction?.('openBotConversation',bot.id)}>
  {!inline&&<BotAvatar className="bot-mention-avatar" shape={bot.avatarShape} reduced={reduced} paused enter={false}/>}<span>{inline?'@':''}{bot.name}</span>
 </button>;
}

const deliveryLabels={
 pending:'正在给 {name} 发消息',queued:'给 {name} 的消息已排队',working:'{name} 正在处理消息',
 replied:'收到 {name} 的回复',settled:'给 {name} 发了消息',unverified:'给 {name} 的消息待确认'
};
const receivedLabels={working:'正在处理 {name} 的消息',replied:'给 {name} 回了消息',settled:'已处理 {name} 的消息'};
const interruptedLabels={failed:'与 {name} 的交接未完成',cancelled:'与 {name} 的交接已取消',needsReview:'与 {name} 的消息待核验'};

function BotExchange({data,eventID,onAction,reduced}) {
 const[engaged,setEngaged]=useState(false);
 const {sender,phase,deliveryID,incoming}=data;
 const peer=incoming?sender:data.members[0],peerID=data.exchangePeerID??peer.id;
 const canOpen=data.exchangeAvailable===true&&deliveryID&&eventID&&peerID===peer.id;
 const label=interruptedLabels[phase]??(incoming?receivedLabels[phase]??'收到 {name} 的消息':deliveryLabels[phase]??'给 {name} 的消息待确认');
 const slot='\ufffc',[before,after]=ui(label,{name:slot}).split(slot);
 const openLabel=ui('打开与 {name} 的交流',{name:peer.name});
 const portrait=<BotAvatar className="bot-exchange-avatar" shape={peer.avatarShape} framing="compact" hovered={canOpen&&engaged&&!reduced} paused={!(canOpen&&engaged)||reduced} reduced={reduced} enter={false}/>;
 return <div className={'bot-collaboration bot-exchange'+(phase==='pending'?' is-pending':'')} data-bot-action="message" data-bot-exchange-phase={phase} data-bot-exchange-event={eventID} data-bot-exchange-incoming={incoming?true:undefined}>
  <motion.div className={'bot-exchange-inner'+(canOpen?' is-interactive':'')}
   initial={reduced?false:BOT_COLLAB_ARRIVAL} animate={{opacity:1,y:0,scale:1}}
   transition={reduced?{duration:0}:BOT_COLLAB_SPRING}>
   {before&&<motion.span key={'before:'+phase} className="bot-collaboration-copy" aria-hidden="true"
    initial={reduced?false:{opacity:.35,y:2}} animate={{opacity:1,y:0}} transition={reduced?{duration:0}:BOT_STATE_TRANSITION}>{before}</motion.span>}
   {canOpen?<span className="bot-exchange-actor-wrap"
    onPointerEnter={()=>setEngaged(true)} onPointerLeave={()=>setEngaged(false)}
    onFocus={()=>setEngaged(true)} onBlur={()=>setEngaged(false)}>
    <GrokChip className="bot-exchange-actor" leading={portrait} leadingGap={4} data-bot-id={peer.id} data-bot-exchange-open aria-label={openLabel}
     onClick={()=>onAction?.('openBotPrivateExchange',deliveryID,{peerID,eventID})}><span className="bot-exchange-name">{peer.name}</span></GrokChip>
   </span>
    :<span className="bot-exchange-actor" aria-hidden="true">{portrait}<span className="bot-exchange-name">{peer.name}</span></span>}
   {after&&<motion.span key={'after:'+phase} className="bot-collaboration-copy" aria-hidden="true"
    initial={reduced?false:{opacity:.35,y:2}} animate={{opacity:1,y:0}} transition={reduced?{duration:0}:BOT_STATE_TRANSITION}>{after}</motion.span>}
  </motion.div>
  <span className="sr-only" role="status" aria-atomic="true">{ui(label,{name:peer.name})}</span>
 </div>;
}

function GroupMenuMember({bot,onAction,reduced}) {
 const[engaged,setEngaged]=useState(false);
 return <Menu.Item className="bot-collaboration-member-item"
  onPointerEnter={()=>setEngaged(true)} onPointerLeave={()=>setEngaged(false)}
  onFocus={()=>setEngaged(true)} onBlur={()=>setEngaged(false)}
  onClick={()=>onAction?.('openBotConversation',bot.id)}>
  <BotAvatar className="bot-exchange-avatar" shape={bot.avatarShape} hovered={engaged&&!reduced} paused={!engaged||reduced} reduced={reduced} enter={false} framing="compact"/>
  <span className="bot-collaboration-member-name">{bot.name}</span>
 </Menu.Item>;
}

function ReceiptPeers({members,onAction,reduced}) {
 const[open,setOpen]=useState(false),[hovered,setHovered]=useState(false);
 if(members.length<=2){
  return members.map((bot,index)=><motion.span key={bot.id} className="bot-recipient-slot"
   initial={reduced?false:{opacity:0,scale:.93,y:2}} animate={{opacity:1,scale:1,y:0}}
   transition={reduced?{duration:0}:{...BOT_COLLAB_SPRING,delay:index*.04}}>
   <BotMention bot={bot} onAction={onAction} reduced={reduced}/>
  </motion.span>);
 }
 const count=ui('{count} 位同事',{count:members.length});
 const active=open||hovered;
 return <Menu.Root open={open} onOpenChange={setOpen}>
  <Menu.Trigger render={<button type="button" className="bot-collaboration-menu" data-open={open?'true':undefined}
   onPointerEnter={()=>setHovered(true)} onPointerLeave={()=>setHovered(false)}
   onFocus={()=>setHovered(true)} onBlur={()=>setHovered(false)}/>}>
   <BotGroupAvatar className="bot-collaboration-group" members={members} maxMembers={3} expanded={active&&!reduced} paused={!active||reduced} reduced={reduced}/>
   <span className="bot-collaboration-count">{count}</span>
   <span className="bot-collaboration-caret" aria-hidden="true"><Icon name="CaretDown" customSize={12}/></span>
  </Menu.Trigger>
  <Menu.Popup align="center" sideOffset={6}>
   {members.map(bot=><GroupMenuMember key={bot.id} bot={bot} onAction={onAction} reduced={reduced}/>)}
  </Menu.Popup>
 </Menu.Root>;
}

export function BotCollaboration({data,eventID,onAction,reduced=false}) {
 const members=data.members||[];
 if(data.privateMessage===true&&data.sender?.id&&members.length===1&&members[0].id!==data.sender.id){
  return <BotExchange data={data} eventID={eventID} onAction={onAction} reduced={reduced}/>;
 }
 const statusKey=`${data.action||''}:${data.label||''}:${data.pending?'p':data.failed?'f':'s'}`;
 return <div className={'bot-collaboration grok-call-ui'+(data.pending?' is-pending':'')+(data.failed?' is-failed':'')} data-bot-action={data.action}>
  <motion.div className="bot-collaboration-pill"
   initial={reduced?false:BOT_COLLAB_ARRIVAL} animate={{opacity:1,y:0,scale:1}}
   transition={reduced?{duration:0}:BOT_COLLAB_SPRING}>
   <GrokRow className="bot-collaboration-row">
    <span className="bot-collaboration-label" role="status">
     <AnimatePresence mode="wait" initial={false}>
      <motion.span key={statusKey} className="bot-collaboration-label-text"
       initial={reduced?false:{opacity:0,y:3}} animate={{opacity:1,y:0}} exit={reduced?{opacity:0}:{opacity:0,y:-2}}
       transition={reduced?{duration:0}:BOT_STATE_TRANSITION}>
       <GrokLabel>{ui(data.label)}</GrokLabel>
      </motion.span>
     </AnimatePresence>
    </span>
    <span className="bot-collaboration-recipients">
     <ReceiptPeers members={members} onAction={onAction} reduced={reduced}/>
     {data.name&&<span className="bot-collaboration-name">{data.name}</span>}
    </span>
   </GrokRow>
  </motion.div>
 </div>;
}

// Only the identities in the current native work projection participate. The
// timer changes the visual focus; it never invents progress or delays a turn.
export function BotWorkingAvatar({participants=[],active=false,phase,reduced=false}) {
 const[index,setIndex]=useState(0),[visible,setVisible]=useState(true),host=useRef(),identity=participants.map(b=>b.id).join('|');
 useEffect(()=>{
  if(!host.current||typeof IntersectionObserver==='undefined')return;
  const observer=new IntersectionObserver(rows=>setVisible(rows[0]?.isIntersecting!==false));observer.observe(host.current);return()=>observer.disconnect();
 },[participants.length>0]);
 useEffect(()=>{
  if(!active||reduced||!visible||participants.length<2)return;
  let timer;const sync=()=>{clearInterval(timer);if(!document.hidden)timer=setInterval(()=>setIndex(i=>i+1),2200);};
  sync();document.addEventListener('visibilitychange',sync);return()=>{clearInterval(timer);document.removeEventListener('visibilitychange',sync);};
 },[identity,active,reduced,visible]);
 if(!participants.length)return null;
 const bot=participants[(active?index:0)%participants.length],paused=['approval','question','stopping'].includes(phase);
 const queued=phase==='queued';
 const state=!active||queued?(bot.state==='error'?'error':'idle'):paused?'approval':phase==='spawning'?'spawning':phase==='writing'&&bot.id===participants[0]?.id?'working':bot.state&&bot.state!=='idle'?bot.state:phase==='thinking'?'thinking':'working';
 return <span ref={host} className="bot-working-avatar" data-bot-id={bot.id} title={participants.map(b=>b.name).join(' · ')}>
  {reduced&&participants.length>1?<BotGroupAvatar className="bot-working-group" members={participants} reduced/>:<BotAvatar className="bot-working-figure" shape={bot.avatarShape} state={state} reduced={reduced} paused={queued} enter={false}/>}
 </span>;
}
