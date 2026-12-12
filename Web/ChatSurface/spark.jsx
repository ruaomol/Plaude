import {ui} from './localization.mjs';
import React,{useRef,useState,useEffect} from 'react';
import {TurnMarkPlayback} from './motion.mjs';
import {tickleSprite,tickleFrames,tickleSpeed} from './tickle-sprite.mjs';
import timings from '@reference/motion';
export function Spark({mode='settled',size=32,interactive=false,reduced=false}) {
  const frame=useRef(null),playback=useRef(null),strip=useRef(null);
  const [playing,setPlaying]=useState(false);
  if(!playback.current)playback.current=new TurnMarkPlayback(timings,performance.now()/1000);
  useEffect(()=>{
    playback.current.setMode(mode,performance.now()/1000);
    if(mode==='settled'||!frame.current)return;
    let timer,previous='';
    const paint=()=>{
      const value=playback.current.frame(performance.now()/1000);if(!value)return;
      const {sheet,index}=value,key=sheet+':'+index;
      const node=frame.current;if(!node)return;
      if(previous!==key){previous=key;node.style.backgroundImage=`url("plaude-chat://reference/motion/${sheet}.png")`;node.style.backgroundSize=`${size}px ${timings[sheet].frameCount*size}px`;node.style.backgroundPosition=`0 ${-index*size}px`;}
      timer=requestAnimationFrame(paint);
    };timer=requestAnimationFrame(paint);return()=>cancelAnimationFrame(timer);
  },[mode,size]);
  useEffect(()=>{
    const node=strip.current;
    if(!playing||!node||reduced||typeof node.animate!=='function'){
      if(!playing)return;
      const timer=setTimeout(()=>setPlaying(false),tickleSpeed*tickleFrames);
      return()=>clearTimeout(timer);
    }
    // Original Spark tickle: 7 frames, 40ms, steps. The strip is the chrysanthemum contracting and opening. No tooltip.
    const animation=node.animate(Array.from({length:tickleFrames},(_,index)=>({transform:`translateY(-${100/tickleFrames*index}%)`})),{duration:tickleSpeed*tickleFrames,iterations:1,easing:`steps(${tickleFrames}, jump-none)`,fill:'forwards'});
    const finish=()=>setPlaying(false);
    animation.addEventListener('finish',finish);
    animation.addEventListener('cancel',finish);
    return()=>animation.cancel();
  },[playing,reduced]);
  function poke(event) {
    event.preventDefault();
    if(playing||mode!=='settled')return;
    setPlaying(true);
  }
  if(mode!=='settled')return <span ref={frame} className="turn-spark animated-spark" style={{width:size,height:size}} aria-hidden="true"/>;
  const mark=<img src="plaude-chat://reference/official-spark.svg" className="turn-spark" style={{width:size,height:size}} alt=""/>;
  if(!interactive)return mark;
  return <button type="button" className="spark-hit" style={{width:size,height:size}} aria-label={ui("和标记打个招呼")} onMouseDown={poke}>
    {playing&&!reduced?<span className="spark-clip" style={{width:size,height:size}}><span ref={strip} className="spark-strip" style={{height:size*tickleFrames}} dangerouslySetInnerHTML={{__html:tickleSprite}}/></span>:mark}
  </button>;
}
