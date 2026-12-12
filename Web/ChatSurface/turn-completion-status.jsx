import React,{createContext,useCallback,useContext,useLayoutEffect,useRef,useState} from 'react';
import {motion} from 'motion/react';
import {$i as ReferenceSpark} from '@reference/sidebar-ui';
import {n as OriginalTurnSprite} from '@reference/status-mark';
import {TurnStatus} from '@reference/status';
import {ui} from './localization.mjs';

const completionTransition={type:'tween',duration:.32,ease:[.22,1,.36,1]};
const TurnMarkContext=createContext(null);

// The conversation owns one actual mark. Turn rows only register its current
// slot, so completion and the next turn cannot replace/crossfade two icons.
export function TurnMarkProvider({container,reduced=false,holdWelcome=false,children}) {
  const current=useRef(null),measureCurrent=useRef(null),[anchor,setAnchor]=useState(null),[position,setPosition]=useState(null),[tickling,setTickling]=useState(false);
  const register=useCallback((node,active,phase)=>{
    const value={node,active,phase};current.current=value;setAnchor(value);
    return()=>{if(current.current===value){current.current=null;setAnchor(null);}};
  },[]);
  useLayoutEffect(()=>{
    const root=container.current,target=anchor?.node;if(!root||!target)return;
    const measure=()=>{
      if(!root.offsetWidth||!target.isConnected)return;
      const r=target.getBoundingClientRect(),p=root.getBoundingClientRect();
      const next={x:r.left-p.left,y:r.top-p.top,size:anchor.active?20:32,node:target,active:anchor.active};
      setPosition(old=>old&&Math.abs(old.x-next.x)<.1&&Math.abs(old.y-next.y)<.1&&old.size===next.size&&old.node===target?old:{...next,travel:Boolean(old&&(old.node!==target||old.active!==anchor.active))});
    };
    measureCurrent.current=measure;
    measure();const observer=new ResizeObserver(measure);
    // The main element has min-height:100%. Short streamed replies can move
    // the status slot without resizing that element or the 20px slot itself.
    // Observe the actual message layout, including earlier lazy message rows.
    for(let node=target;node&&root.contains(node);node=node.parentElement)observer.observe(node);
    for(const row of root.children)if(row.querySelector('[data-turn-id]'))observer.observe(row);
    return()=>{measureCurrent.current=null;observer.disconnect();};
  },[anchor,container]);
  // A React commit can move the slot while preserving every observed size
  // (e.g. adding/replacing sibling content). Measure after the commit too.
  useLayoutEffect(()=>{measureCurrent.current?.();});
  const active=Boolean(anchor?.active),travel=position?.travel&&!reduced;
  const welcomeHeld=holdWelcome&&active&&anchor.node.hasAttribute('data-welcome-spark-slot');
  const paused=['approval','question','stopping'].includes(anchor?.phase);
  const move=travel?completionTransition:{duration:0},resize=reduced?{duration:0}:completionTransition;
  return <TurnMarkContext.Provider value={register}>{children}{position&&<motion.span data-turn-mark={anchor?(active?'working':'settled'):undefined} data-welcome-spark-held={welcomeHeld?'':undefined} className="turn-mark-transition turn-mark-persistent" aria-hidden={!anchor||active?true:undefined} initial={false} animate={{left:position.x,top:position.y,'--turn-mark-size':position.size}} transition={{left:move,top:move,'--turn-mark-size':resize}} style={{visibility:anchor&&!welcomeHeld?'visible':'hidden'}}>
    <button type="button" className="spark-hit turn-mark-art" tabIndex={active?-1:0} aria-label={ui('和标记打个招呼')} onMouseDown={event=>event.preventDefault()} onClick={()=>{if(!active&&!reduced)setTickling(true);}} style={{pointerEvents:active?'none':undefined}}>{active&&!paused&&!reduced?<OriginalTurnSprite mode={anchor.phase==='tool'?'nodes':'spark'} size={32} box={32}/>:<ReferenceSpark size={32} state={!active&&!reduced&&tickling?'tickle':'idle'} onEnd={()=>setTickling(false)}/>}</button>
  </motion.span>}</TurnMarkContext.Provider>;
}

function MarkSlot({active,phase,welcome}) {
  const ref=useRef(null),register=useContext(TurnMarkContext);
  useLayoutEffect(()=>register?.(ref.current,active,phase),[register,active,phase]);
  return <span ref={ref} className="turn-mark-slot" data-welcome-spark-slot={welcome?'':undefined} aria-hidden="true" style={{width:active?20:32,height:active?20:32}}/>;
}

export function TurnCompletionStatus({active,settled,reduced=false,phase,welcomeSpark,...status}) {
  const wrapMark=useCallback(()=><MarkSlot active phase={phase} welcome={welcomeSpark}/>,[phase,welcomeSpark]);
  if(active)return <TurnStatus {...status} shown wrapMark={wrapMark}/>;
  if(!settled)return null;
  return <div className="turn-status"><MarkSlot active={false}/></div>;
}
