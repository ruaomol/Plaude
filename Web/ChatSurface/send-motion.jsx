import {useLayoutEffect,useReducer} from 'react';

// The pending document can acquire a canonical session ID mid-send. A row ID
// owns the motion across both documents, including retained-scene reconnects.
const sentRows=new Set(), liveRows=new Map(), finishedSparks=new Set();
let activeSpark=null;
function remember(ids,id) {
  if(ids.has(id))return false;
  ids.add(id);
  if(ids.size>64)ids.delete(ids.values().next().value);
  return true;
}

const reducedQuery='(prefers-reduced-motion: reduce)';
const clamp=(v,max)=>Math.max(-max,Math.min(max,v));
function bubbleOffset(rect,source) {
  if(!source||![source.x,source.y,source.width,source.height,source.viewportWidth,source.viewportHeight].every(Number.isFinite)||
    source.width<=0||source.height<=0||source.viewportWidth<=0||source.viewportHeight<=0)return {x:0,y:20};
  const right=(source.x+source.width-12)*window.innerWidth/source.viewportWidth;
  const writingLine=(source.y+Math.min(30,source.height*.4))*window.innerHeight/source.viewportHeight;
  return {x:clamp(right-rect.right,36),y:clamp(writingLine-rect.top,132)};
}

function animateSentRow(view,id,source,reduced) {
  if(!view?.getClientRects().length)return;
  const media=matchMedia(reducedQuery),previous=liveRows.get(id);
  if((!remember(sentRows,id)&&!previous)||reduced||media.matches)return;
  const parts=[...view.children].filter(node=>node.matches('.user-bubble,[data-user-message-bubble],.ag-user-card,.message-attachments'));
  if(!parts.length)return;
  const viewport=view.closest('.transcript-scroll')?.getBoundingClientRect(),rect=view.getBoundingClientRect();
  if(!viewport||rect.bottom<=viewport.top||rect.top>=viewport.bottom)return;
  const {x,y}=bubbleOffset(parts.at(-1).getBoundingClientRect(),source);
  const now=performance.now(),plan=previous||{x,y,duration:Math.abs(y)>40?340:250,began:now};
  const elapsed=now-plan.began;
  if(elapsed>=plan.duration)return;
  const lease={...plan,view};
  liveRows.set(id,lease);
  const animations=parts.map(node=>{
    const animation=node.animate([
      {transform:`translate3d(${lease.x}px,${lease.y}px,0) scale(.965)`,opacity:.32,transformOrigin:'bottom right'},
      {transform:'translate3d(0,0,0) scale(1)',opacity:1,transformOrigin:'bottom right'}
    ],{duration:lease.duration,easing:'cubic-bezier(.16,1,.3,1)'});
    animation.currentTime=elapsed;
    return animation;
  });
  view.dataset.sendArrival='';
  const finish=()=>{
    const current=liveRows.get(id);
    if(current===lease)liveRows.delete(id);
    if(current===lease||current?.view!==view)delete view.dataset.sendArrival;
  };
  Promise.allSettled(animations.map(animation=>animation.finished)).then(finish);
  const cancel=()=>animations.forEach(animation=>animation.cancel());
  media.addEventListener('change',cancel,{once:true});
  return()=>{
    media.removeEventListener('change',cancel);
    cancel();
    delete view.dataset.sendArrival;
    // The canonical row can inherit progress only in this same commit.
    queueMicrotask(finish);
  };
}

export function useSentRowMotion(row,id,source,reduced) {
  useLayoutEffect(()=>{
    if(!id)return;
    let cancelled=false,cleanup;
    const begin=()=>{if(!cancelled)cleanup=animateSentRow(row.current,id,source,reduced);};
    if(liveRows.has(id))begin();
    // Parent layout restores the bottom anchor after mounting the row.
    else queueMicrotask(begin);
    return()=>{cancelled=true;cleanup?.();};
  },[row,id,reduced]);
}

function finishSpark(id,notify) {
  if(!id||!remember(finishedSparks,id))return;
  if(activeSpark?.id===id){
    const owner=activeSpark;
    activeSpark=null;
    owner.stop();
    owner.reveal();
  }
  if(notify)notify('welcomeSparkTarget',id,{finished:true});
}
window.plaudeFinishWelcomeSpark=id=>finishSpark(id);

// Native holds the greeting image. Only measure the live status mark's real
// slot after the initial scroll and layout have committed.
export function useWelcomeSparkHandoff(id,eligible,reduced,container,scroll,bridge) {
  const [,refresh]=useReducer(value=>value+1,0);
  const hold=Boolean(id&&eligible&&!reduced&&!finishedSparks.has(id));
  useLayoutEffect(()=>{
    if(!id||finishedSparks.has(id))return;
    const media=matchMedia(reducedQuery);
    if(!hold||media.matches){finishSpark(id,bridge);refresh();return;}
    const root=container.current,viewport=scroll.current;
    if(!root||!viewport){finishSpark(id,bridge);refresh();return;}
    let frame,last,owner;
    const finish=()=>finishSpark(id,bridge);
    const measure=()=>{
      frame=undefined;
      if(activeSpark!==owner)return;
      const node=root.querySelector('[data-welcome-spark-slot]');
      if(!node?.getClientRects().length){if(last)finish();return;}
      const rect=node.getBoundingClientRect(),clip=viewport.getBoundingClientRect();
      if(rect.width<=0||rect.height<=0||rect.right<=clip.left||rect.left>=clip.right||
         rect.bottom<=clip.top||rect.top>=clip.bottom){if(last)finish();return;}
      const geometry={x:rect.left,y:rect.top,width:rect.width,height:rect.height,
        viewportWidth:window.innerWidth,viewportHeight:window.innerHeight};
      if(last&&Object.keys(geometry).every(key=>Math.abs(geometry[key]-last[key])<.35))return;
      last=geometry;
      bridge('welcomeSparkTarget',id,geometry);
    };
    const schedule=()=>{if(frame===undefined)frame=requestAnimationFrame(measure);};
    const mutations=new MutationObserver(schedule),sizes=new ResizeObserver(schedule);
    const timeout=setTimeout(finish,750);
    owner={id,reveal:refresh,stop:()=>{
      cancelAnimationFrame(frame);
      clearTimeout(timeout);
      sizes.disconnect();
      mutations.disconnect();
      viewport.removeEventListener('scroll',schedule);
      media.removeEventListener('change',finish);
    }};
    if(activeSpark&&activeSpark.id!==id)finishSpark(activeSpark.id,bridge);
    activeSpark=owner;
    mutations.observe(root,{subtree:true,childList:true});
    sizes.observe(root);sizes.observe(viewport);
    viewport.addEventListener('scroll',schedule,{passive:true});
    media.addEventListener('change',finish,{once:true});
    schedule();
    return()=>{
      owner.stop();
      // A retained pending document can be replaced in this same commit.
      queueMicrotask(()=>{if(activeSpark===owner)finish();});
    };
  },[id,hold,reduced,container,scroll,bridge]);
  return hold?id:null;
}
