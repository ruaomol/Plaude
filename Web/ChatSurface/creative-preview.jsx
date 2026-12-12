import React,{useEffect,useRef,useState} from 'react';
import {creativeMedia} from './creative-model.mjs';
// Only the card under the pointer/keyboard plays. The original card owns focus.
let active;
export function CreativePreview({entry,reduced=false,suspended=false}){
 const video=useRef(null),[playing,setPlaying]=useState(false);
 useEffect(()=>{
  const media=video.current,card=media?.closest('[data-gallery-card]');if(!media||!card)return;
  let visible=true,disposed=false;
  const stop=()=>{media.pause();setPlaying(false);if(active===media)active=undefined;};
  const start=()=>{if(disposed||reduced||suspended||!visible||document.hidden)return;if(active&&active!==media)active.pause();active=media;if(!media.src)media.src=creativeMedia(entry.video)||'';media.play()?.catch(()=>{});};
  const focusOut=event=>{if(!card.contains(event.relatedTarget))stop();};
  const visibility=()=>{if(document.hidden)stop();};
  card.addEventListener('pointerenter',start);card.addEventListener('pointerleave',stop);card.addEventListener('focusin',start);card.addEventListener('focusout',focusOut);document.addEventListener('visibilitychange',visibility);
  const observer=new IntersectionObserver(records=>{visible=records[0]?.isIntersecting;if(!visible)stop();});observer.observe(card);
  if(reduced||suspended)stop();
  return()=>{disposed=true;stop();observer.disconnect();card.removeEventListener('pointerenter',start);card.removeEventListener('pointerleave',stop);card.removeEventListener('focusin',start);card.removeEventListener('focusout',focusOut);document.removeEventListener('visibilitychange',visibility);};
 },[entry.video,reduced,suspended]);
 return <div className="creative-preview" data-playing={playing||undefined}><img src={creativeMedia(entry.poster)} alt="" loading="lazy" decoding="async"/><video ref={video} onPlaying={()=>setPlaying(!video.current?.paused)} onPause={()=>setPlaying(false)} onError={()=>setPlaying(false)} muted loop playsInline preload="none" aria-hidden="true"/>{entry.family==='mg'&&<span className="creative-duration">{Math.floor(entry.duration/60)+':'+String(Math.round(entry.duration)%60).padStart(2,'0')}</span>}</div>;
}
