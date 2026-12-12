import React,{useLayoutEffect,useMemo,useRef} from 'react';
import {curve,duetRuns,unitDelay} from './duet-motion.mjs';

const admitted=new Set();
export function DuetBubble({sent=false,appear,reduced,messageID,text,children,...props}) {
  const node=useRef(null),seen=useRef(0),motion=useRef(null),started=useRef(false);
  const key=(sent?'send:':'reply:')+messageID;
  const fresh=useRef(Boolean(appear&&!reduced&&!admitted.has(key)));
  const runs=useMemo(()=>fresh.current&&!reduced?duetRuns(text,sent):null,[text,sent,reduced]);
  useLayoutEffect(()=>{
    if(!fresh.current||reduced||started.current)return;
    started.current=true;
    const el=node.current, media=matchMedia('(prefers-reduced-motion: reduce)');
    if(media.matches||document.hidden||el.closest('[inert],[hidden]'))return;
    admitted.add(key);
    if(admitted.size>128)admitted.delete(admitted.values().next().value);
    const active=new Set();
    function play(target,frames,duration,id,delay=0){
      const a=target.animate(frames,{duration,id,delay,fill:'backwards',easing:curve});
      active.add(a);
      a.onfinish=a.oncancel=()=>active.delete(a);
    }
    motion.current=play;
    play(el,{opacity:[0,1]},300,'duet-fade');
    play(el,{transform:['translateY(10px) scale(.97)','none']},500,'duet-lift');
    if(!sent){
      // The typing cell is three 7px dots, two gaps and two 16px insets.
      const right=Math.max(0,el.offsetWidth-63),bottom=Math.max(0,el.offsetHeight-46);
      play(el,{clipPath:['inset(0 '+right+'px '+bottom+'px 0 round 20px)','inset(0 0 0 0 round 20px)']},450,'duet-open');
    }
    function cancel(){
      motion.current=null;
      for(const a of active)a.cancel();
      active.clear();
    }
    media.addEventListener('change',cancel,{once:true});
    document.addEventListener('visibilitychange',cancel,{once:true});
    return ()=>{
      media.removeEventListener('change',cancel);
      document.removeEventListener('visibilitychange',cancel);
      cancel();
    };
  },[key,reduced,sent]);

  useLayoutEffect(()=>{
    const play=motion.current;
    if(!play||!runs)return;
    const units=node.current.querySelectorAll('[data-duet-unit]');
    let count=0;
    for(let i=seen.current;i<units.length;i++){
      play(units[i],{opacity:[0,1],filter:['blur(2px)','none'],transform:['translateY(3px)','none']},
        320,sent?'duet-character':'duet-word',unitDelay(sent?Number(units[i].dataset.duetUnit):count++,sent));
    }
    seen.current=Math.max(seen.current,units.length);
  },[runs,sent]);

  let position=0;
  return <div ref={node} {...props}>{runs?<span className="duet-line">{runs.map((group,i)=>
    typeof group==='string'?(position++,group):<span className="duet-word" key={i}>{group.map((unit,j)=>
      <span data-duet-unit={position++} key={j}>{unit}</span>)}</span>)}</span>:children}</div>;
}

