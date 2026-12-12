import React,{useState,useRef,useMemo,useLayoutEffect} from 'react';
import {AnimatePresence,LayoutGroup,MotionConfig,motion,useIsPresent} from 'motion/react';
import {GrokRailItem,onRailKeyDown,railTabStop} from '@bot/rail';
import {ui} from './localization.mjs';
import {BotAvatar,BotGroupAvatar} from './bot-avatar.jsx';
import {BOT_LAYOUT_SPRING,BOT_STATE_TRANSITION} from './bot-motion.mjs';
import {GrokPreviewCard} from '@grok/hover';

const previewPorts=new Map();
const previewHoverDelay=250;
window.plaudeBotRailPreviewOpen=(request,open)=>previewPorts.get(request)?.(open);

export function BotNavigation({snapshot:s,bridge,Icon,Button,MenuButton,onSettingsMenu}) {
 const bots=(s.botCoworkers||[]).filter(b=>!b.archived),rooms=s.botRooms||[];
 const pinned=bots.filter(b=>b.pinned),regular=bots.filter(b=>!b.pinned);
 const [roving,setRoving]=useState(null),selectedRoom=s.page==='conversation'?s.botRoomID:null;
 const active=selectedRoom?'room:'+selectedRoom:s.page==='conversation'?bots.find(b=>b.sessionID===s.selectedID)?.id:null;
 const ids=[...pinned.map(b=>b.id),...regular.map(b=>b.id),...rooms.map(r=>'room:'+r.id)],tabStop=railTabStop({focusableRowIds:ids,rovingAgentId:roving,currentAgentId:active});
 const menu=(kind,event)=>{const r=event.currentTarget.getBoundingClientRect();bridge('botRailMenu',kind,{anchor:{x:r.x,y:r.y,width:r.width,height:r.height}});};
 // Keep one keyed parent for all colleagues. Pin/unpin reorders the actual
 // avatar node instead of mounting a second character in a separate tray.
 const entries=[...pinned.map(bot=>({key:bot.id,bot})),...(pinned.length?[{key:'pinned-divider',divider:true}]:[]),{key:'tools',tools:true},{key:'roster-divider',divider:true},...regular.map(bot=>({key:bot.id,bot})),...(regular.length&&rooms.length?[{key:'rooms-divider',divider:true}]:[]),...rooms.map(room=>({key:'room:'+room.id,room}))];
 // Native preferences already include the system setting. Motion captures
 // its reducedMotion config on mount, so gate layout/durations below instead
 // of freezing a retained character when the preference changes at runtime.
 return <MotionConfig reducedMotion="never"><aside className="bot-nav bot-rail" aria-label="Bot" onContextMenu={event=>event.preventDefault()}>
  <LayoutGroup id="bot-rail"><motion.nav layoutScroll className="bot-nav-roster bot-rail-roster" aria-label={ui('同事')} onKeyDown={onRailKeyDown} onFocusCapture={event=>{const id=event.target.closest('[data-agent-id]')?.dataset.agentId;if(id)setRoving(id);}}>
   <AnimatePresence initial={false}>{entries.map(entry=>entry.tools?<motion.div key={entry.key} layout={s.reducedMotion?false:'position'} className="bot-rail-tools" transition={{layout:BOT_LAYOUT_SPRING}}>
   <Button className="bot-rail-action" variant="ghost" size="sm" iconOnly icon={<Icon name="Add" animated size="md"/>} aria-label={ui('创建同事')} title={ui('创建同事')} tooltip={false} aria-haspopup="menu" aria-expanded={s.menuID==='bot-rail:create'} disabled={s.disabled} onClick={event=>menu('create',event)}/>
   <Button className="bot-rail-action" variant="ghost" size="sm" iconOnly icon={<Icon name="Grid" animated size="md"/>} aria-label={ui('我的团队')} title={ui('我的团队')} tooltip={false} aria-haspopup="menu" aria-expanded={s.menuID==='bot-rail:browse'} disabled={s.disabled} onClick={event=>menu('browse',event)}/>
  </motion.div>:entry.divider?<motion.div key={entry.key} layout={s.reducedMotion?false:'position'} className="bot-rail-divider is-roster" data-rail-divider={entry.key} role="separator" initial={{opacity:0}} animate={{opacity:1}} exit={{opacity:0}} transition={{layout:BOT_LAYOUT_SPRING,opacity:s.reducedMotion?{duration:0}:BOT_STATE_TRANSITION}}/>:entry.bot?<RailContact key={entry.key} id={entry.bot.id} name={entry.bot.name} description={entry.bot.role} selected={active===entry.bot.id} tabStop={tabStop===entry.bot.id} unread={entry.bot.unread} pinned={entry.bot.pinned} bot={entry.bot} snapshot={s} bridge={bridge} MenuButton={MenuButton}/>:<RailContact key={entry.key} id={entry.room.id} kind="room" name={entry.room.name} description={ui('群聊')+' · '+entry.room.count} selected={active==='room:'+entry.room.id} tabStop={tabStop==='room:'+entry.room.id} room={entry.room} snapshot={s} bridge={bridge} MenuButton={MenuButton}/>)}</AnimatePresence>
  </motion.nav></LayoutGroup>
  <footer className="bot-rail-footer">
   <Button className="bot-rail-action bot-rail-settings" variant="ghost" size="sm" iconOnly icon={<Icon name="Settings" animated size="md"/>} aria-label={ui('设置')} title={ui('设置')} tooltip={false} aria-haspopup="menu" aria-expanded={s.menuID==='account'} onClick={onSettingsMenu}/>
  </footer>
 </aside></MotionConfig>;
}

function RailContact({id,kind='coworker',name,description,selected,tabStop,unread,pinned,bot,room,snapshot:s,bridge,MenuButton}){
 const [hovered,setHovered]=useState(false),[focused,setFocused]=useState(false),[previewOpen,setPreviewOpen]=useState(false),[visit,setVisit]=useState(0),row=useRef();
 const pointerEntry=useRef(null),opening=useRef(null),reentry=useRef(null);
 const expanded=(hovered||focused)&&!s.disabled,revision=(bot||room)?.revision||'';
 const requestID=useMemo(()=>crypto.randomUUID(),[id,kind,revision,s.profile,s.botPreviewDocument,visit]);
 const presentPreview=open=>{
  if(open&&opening.current?.requestID===requestID)return;
  const r=row.current?.getBoundingClientRect();if(!r)return;
  if(open)opening.current={requestID,time:performance.now()};
  setPreviewOpen(open);
  bridge('botRailPreview',id,{kind,revision,requestID,document:s.botPreviewDocument,ownerProfile:s.profile,open,anchor:{x:r.x,y:r.y,width:r.width,height:r.height}});
 };
 useLayoutEffect(()=>{
  previewPorts.set(requestID,open=>{
   setPreviewOpen(open);
   if(!open){
    const entered=pointerEntry.current,last=opening.current;
    // Native dismissal crosses a second window. A fast reentry can precede
    // the reflection, while the original trigger still believes it is open.
    if(entered!=null&&last?.requestID===requestID&&entered>last.time)reentry.current=entered;
    setVisit(value=>value+1);
   }
  });
  return()=>previewPorts.delete(requestID);
 },[requestID]);
 useLayoutEffect(()=>{setPreviewOpen(false);},[requestID,s.menuID,s.disabled]);
 useLayoutEffect(()=>{
  const entered=reentry.current;
  reentry.current=null;
  if(entered==null||s.disabled||s.menuID)return;
  const timeout=setTimeout(()=>{
   if(pointerEntry.current===entered&&row.current?.matches(':hover'))presentPreview(true);
  },Math.max(0,previewHoverDelay-(performance.now()-entered)));
  return()=>clearTimeout(timeout);
 },[requestID,s.disabled,s.menuID]);
 return <BotContext id={id} kind={kind} pinned={pinned} reduced={s.reducedMotion} disabled={s.disabled} bridge={bridge}><GrokPreviewCard placement="right" width={260} openDelay={previewHoverDelay} open={previewOpen} disabled={s.disabled||!!s.menuID} onOpenChange={presentPreview} content={()=>null}><div ref={row} className="bot-rail-row"
  data-bot-interaction aria-disabled={s.disabled||undefined}
  onPointerEnter={event=>{if(event.pointerType!=='touch')pointerEntry.current=performance.now();setHovered(true);}} onPointerLeave={()=>{pointerEntry.current=null;setHovered(false);}} onFocusCapture={()=>setFocused(true)} onBlurCapture={event=>{if(!event.currentTarget.contains(event.relatedTarget))setFocused(false);}}>
  <GrokRailItem layout="collapsed" name={name} aria-label={name} aria-description={[pinned?ui('置顶'):'',description].filter(Boolean).join(' · ')||undefined} aria-current={selected?'page':undefined}
   data-agent-id={kind==='room'?'room:'+id:id} data-rail-hovered={expanded||undefined} tabIndex={tabStop?0:-1} disabled={s.disabled} isSelected={selected||pinned} marker={unread?'unread':null} isWorking={!!bot?.working||!!room?.working} isPreviewActivity={false} workingDot="hidden"
   avatar={<span className="bot-rail-avatar-seat">{room?<BotGroupAvatar className="bot-rail-group" members={room.members} state={room.working?'working':'idle'} reduced={s.reducedMotion}/>:<BotAvatar className="bot-rail-figure" shape={bot.avatarShape} state={bot.state} reduced={s.reducedMotion} framing="compact" enter={false}/>}</span>}
   onClick={()=>bridge(kind==='room'?'botRoom':'botOpen',id)}/>
  <MenuButton className="bot-rail-more" aria-label={name+' '+ui('更多选项')} aria-haspopup="menu" aria-expanded={s.menuID===id} disabled={s.disabled} onClick={event=>openMenu(bridge,id,kind,event)}/>
 </div></GrokPreviewCard></BotContext>;
}

function openMenu(bridge,id,kind,event){const r=event.currentTarget.getBoundingClientRect();bridge('botContextMenu',id,{kind,anchor:{x:r.x,y:r.y,width:r.width,height:r.height}});}
function BotContext({id,kind,pinned,reduced,disabled,bridge,children}){
 const present=useIsPresent();
 const open=(x,y)=>{if(!disabled)bridge('botContextMenu',id,{kind,anchor:{x,y,width:1,height:1}});};
 return <motion.div layout={reduced?false:'position'} initial={false} animate={{opacity:1}} exit={{opacity:0,transition:{duration:reduced?0:.12}}} transition={{layout:BOT_LAYOUT_SPRING}} data-bot-row-id={id} data-pinned={pinned||undefined} data-rail-section={pinned?'pinned':kind} inert={!present?true:undefined} aria-hidden={!present?true:undefined} onContextMenuCapture={event=>{event.preventDefault();event.stopPropagation();open(event.clientX,event.clientY);}} onKeyDownCapture={event=>{
  if(event.key==='ContextMenu'||event.shiftKey&&event.key==='F10'){event.preventDefault();event.stopPropagation();const r=event.currentTarget.getBoundingClientRect();open(r.left+12,r.bottom-1);}
 }}>{children}</motion.div>;
}
