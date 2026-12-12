import React,{createContext,useContext,useLayoutEffect,useRef,useState} from 'react';
import {grokProps} from '@grok/primitives';
import {GrokTextButton} from '@grok/button';
import {GrokCallFailure} from '@grok/failure';
import {BotAvatar,BotGroupAvatar} from './bot-avatar.jsx';
import {COLORS} from './bot-appearance-model.mjs';
import glyphs from '@reference/glyphs';
import {ui} from './localization.mjs';

export const NativeVoiceContext=createContext({});
const messages={MAnFFY:'语音聊天',H86f9p:'关闭','1QfxQT':'关闭',rn6SBY:'打开麦克风',R7SsBE:'静音麦克风','9uXmKJ':'收起字幕',iko5Ih:'展开字幕','9Bxub0':'通话设置','5amG4X':'通话设置',WC0jnW:'结束通话',wU3sjW:'通话记录',MbH6ZB:'暂无发言',bZ3mrM:'暂无发言'};
export const useGrokIntl=()=>({_ : descriptor=>ui(messages[descriptor.id]||descriptor.id)});
export const GrokMessage=({id})=>ui(messages[id]||id);
const icons={'waveform':'Voice','x':'X','settings-gear':'Settings','chat-bubble-ellipsis':'Chat','mic':'Microphone','mic-slash':'MicrophoneSlash','phone-disconnect':'Phone','user':'User','file-text':'File','brain':'Memory','folder':'Folder','chevron-right':'CaretRight','copy':'Copy','pencil':'Edit','rotate-ccw':'ArrowCounterClockwise','arrow-counter-clockwise':'ArrowCounterClockwise','exclamation-triangle':'Warning'};
export function NativeIcon({name,size='sm',style,...props}){const symbol=icons[name]||name,code=glyphs[symbol]||glyphs.Chat;return <span {...props} {...grokProps(style)} className={'grok-port-icon '+(grokProps(style).className||'')}><span className="grok-glyph" aria-hidden="true" style={{fontSize:size==='xs'?12:size==='xl'?20:16}}>{String.fromCodePoint(code)}</span></span>;}
export const NativeTooltip=({children,content})=>React.isValidElement(children)?React.cloneElement(children,{title:typeof content==='string'?content:children.props.title}):children;
export function NativeButtonPrimitive({focusableWhenDisabled,nativeButton,render,...props}){return <button {...props}/>;}
export function NativeButtonGlyph({icon,size,...props}){return <NativeIcon {...props} name={typeof icon==='string'?icon:icon?.name} size={size}/>;}
export const NativeFailureMessage=failure=>({title:failure?.title||ui('通话状态同步失败'),detail:failure?.detail||''});
export function NativeFailureActions({onClick,rootStyle,...props}){
 const context=useContext(NativeVoiceContext);
 return <span className="grok-call-failure-actions"><GrokTextButton {...props} rootStyle={rootStyle} onClick={onClick} data-voice-call-retry>{ui('重试')}</GrokTextButton><GrokTextButton {...props} rootStyle={rootStyle} onClick={context.onEnd} data-voice-call-failure-close>{ui('关闭')}</GrokTextButton></span>;
}
export function NativeFailure({call,onDismiss}){return <GrokCallFailure call={call} onDismiss={onDismiss}/>;}

// This port feeds the original head geometry from the actual native duplex
// graph. A quiet line has quiet dots; it never runs a simulated waveform.
export function NativeVoiceHead(){
 const s=useContext(NativeVoiceContext),members=s.members||[],group=s.groupCall===true;
 const active=group&&members.find(m=>m.id===s.avatarSpeakerID),last=useRef(),portrait=useRef(),previousSpeaker=useRef('');
 const speakerID=active?.id||'';
 if(active)last.current=active;
 const bot=group?(active||last.current||members[0]):members[0],individual=!group||!!active;
 const level=s.reduced||s.paused||s.muted&&!s.speaking?0:Math.min(1,Math.max(0,s.speaking?s.outputLevel:s.inputLevel));
 useLayoutEffect(()=>{
  const outgoing=previousSpeaker.current;
  previousSpeaker.current=speakerID;
  if(!outgoing||!speakerID||outgoing===speakerID||s.reduced||s.paused)return;
  const figure=portrait.current?.querySelector('.grok-voice-member svg');
  const transition=figure?.animate?.([
   {transform:'translateX(3px) scale(.93)',opacity:.55},
   {transform:'translateX(0) scale(1)',opacity:1}
  ],{duration:160,easing:'cubic-bezier(.2,.75,.3,1)'});
  return()=>transition?.cancel();
 },[speakerID,s.reduced,s.paused]);
 return <div className="grok-voice-head" data-voice-call-activity={s.avatarState}>
  <button className="grok-voice-avatar" onClick={s.onAvatar} aria-label={ui(s.speaking?'停止播报':'打开通话对话')} title={individual?bot?.name||s.name:s.name}>
   <span ref={portrait} className="grok-voice-portrait" data-voice-avatar-kind={individual?'member':'group'} data-voice-avatar-speaker={speakerID} data-group-call={group}>
    {group&&<BotGroupAvatar className="grok-voice-group" members={members} reduced={s.reduced} paused={s.paused||individual} inactive={s.paused||individual}/>}
    <BotAvatar className="grok-voice-member" shape={bot?.shape} state={individual?s.avatarState:'idle'} reduced={s.reduced} paused={s.paused||!individual} inactive={s.paused||!individual} level={individual?level:0} framing="compact" enter={false}/>
   </span>
  </button>
  <div className="grok-voice-wave" aria-hidden="true" style={{'--call-color':individual?COLORS[bot?.color]||COLORS.clay:'var(--sand-text-secondary)'}}>{Array.from({length:15},(_,i)=><i key={i} style={{height:3+level*(8+Math.sin(i*1.83)*5+Math.sin(i*.47)*3)}}/>)}</div>
 </div>;
}

// Scrollbars, resize and real scroll state are native browser primitives.
// The original receipt owns its grid tray, top/bottom fades and reveal curve.
export function NativeScrollArea({children,rootStyle,contentStyle,maxHeight=210,width='100%',autoScrollToBottom=false,onScrollStateChange,scrollTrigger,role,...props}){
 const box=useRef(),config=useRef(),pinned=useRef(true),wasAuto=useRef(false),intent=useRef({at:0,down:false}),[edges,setEdges]=useState({top:true,bottom:true});config.current={autoScrollToBottom,onScrollStateChange};
 const measure=()=>{const element=box.current;if(!element)return;const state={isAtTop:element.scrollTop<=1,isAtBottom:element.scrollHeight-element.clientHeight-element.scrollTop<=2};setEdges(old=>old.top===state.isAtTop&&old.bottom===state.isAtBottom?old:{top:state.isAtTop,bottom:state.isAtBottom});config.current.onScrollStateChange?.(state);return state;};
 const follow=()=>{const element=box.current;if(element&&config.current.autoScrollToBottom&&pinned.current)element.scrollTop=element.scrollHeight;measure();};
 useLayoutEffect(()=>{const element=box.current,observer=new ResizeObserver(follow);observer.observe(element);if(element.firstElementChild)observer.observe(element.firstElementChild);return()=>observer.disconnect();},[]);
 useLayoutEffect(()=>{if(autoScrollToBottom&&!wasAuto.current)pinned.current=true;wasAuto.current=autoScrollToBottom;follow();},[scrollTrigger,autoScrollToBottom]);
 const gesture=down=>{intent.current={at:performance.now(),down};if(!down)pinned.current=false;};
 const scrolled=()=>{const state=measure();if(state&&performance.now()-intent.current.at<1600&&intent.current.down)pinned.current=state.isAtBottom;};
 const {'scrollbarVisibility':_scrollbars,...rest}=props;
 return <div {...rest} {...grokProps(rootStyle)} ref={box} role={role||'list'} tabIndex={0} onScroll={scrolled} onWheel={event=>gesture(event.deltaY>0)} onPointerDown={event=>{if(event.target===box.current){pinned.current=false;gesture(true);}}} onKeyDown={event=>{if(['Home','PageUp','ArrowUp'].includes(event.key))gesture(false);else if(['End','PageDown','ArrowDown',' '].includes(event.key))gesture(true);}} className={'grok-scroll '+(grokProps(rootStyle).className||'')} data-at-top={edges.top} data-at-bottom={edges.bottom} style={{...grokProps(rootStyle).style,maxHeight,width,overflow:'auto',overflowAnchor:'none'}}><div {...grokProps(contentStyle)}>{children}</div></div>;
}
