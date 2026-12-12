import {useLayoutEffect,useRef,useState} from 'react';
import {fitSelectionRect,resizeSelectionRect,selectionBounds} from './selection-layout.mjs';

// Ephemeral presentation geometry. Requests, cancellation and transcript state
// continue to belong to SelectionAssistant and its native controller.
export function useSelectionWindow(id,expanded,panel,bottomInset) {
  const [placement,setPlacement]=useState(null),[interacting,setInteracting]=useState(false);
  const [viewport,setViewport]=useState(()=>({width:innerWidth,height:innerHeight}));
  const gesture=useRef(null),current=useRef(null),boundsRef=useRef(null);
  const bounds=selectionBounds(viewport.width,viewport.height,bottomInset);
  const rect=placement&&placement.id===id?placement.rect:null;
  current.current={id,rect};boundsRef.current=bounds;
  const commit=value=>{current.current={id,rect:value};setPlacement({id,rect:value});};
  const measured=()=>{const r=panel.current?.getBoundingClientRect();return r?.width>0&&r.height>0?{x:r.x,y:r.y,width:r.width,height:r.height}:null;};
  const finish=()=>{
    const active=gesture.current;gesture.current=null;setInteracting(false);
    delete document.documentElement.dataset.selectionGesture;
    if(active?.target.hasPointerCapture?.(active.pointer))active.target.releasePointerCapture(active.pointer);
  };
  useLayoutEffect(()=>{
    const resize=()=>setViewport({width:innerWidth,height:innerHeight});
    window.addEventListener('resize',resize);return()=>window.removeEventListener('resize',resize);
  },[]);
  useLayoutEffect(()=>{
    if(!id||!expanded)return;
    const move=event=>{
      const g=gesture.current;if(!g||event.pointerId!==g.pointer)return;
      event.preventDefault();
      const dx=event.clientX-g.x,dy=event.clientY-g.y,b=boundsRef.current;
      commit(g.edge==='move'?fitSelectionRect({...g.rect,x:g.rect.x+dx,y:g.rect.y+dy,...g.autoHeight?{height:undefined,measuredHeight:g.rect.height}:{}},b):resizeSelectionRect(g.rect,g.edge,dx,dy,b));
    };
    const up=event=>{if(event.pointerId===gesture.current?.pointer)finish();};
    document.addEventListener('pointermove',move,{passive:false});document.addEventListener('pointerup',up);document.addEventListener('pointercancel',up);
    return()=>{finish();document.removeEventListener('pointermove',move);document.removeEventListener('pointerup',up);document.removeEventListener('pointercancel',up);};
  },[id,expanded]);
  useLayoutEffect(()=>{
    if(!expanded||!panel.current)return;
    const fit=()=>{
      const value=current.current?.rect,r=measured();if(!value||!r)return;
      const next=fitSelectionRect({...value,measuredHeight:r.height},boundsRef.current);
      if(['x','y','width','height'].some(key=>next[key]!==value[key]&&Math.abs((next[key]??0)-(value[key]??0))>.5))commit(next);
    };
    fit();const observer=new ResizeObserver(fit);observer.observe(panel.current);
    return()=>observer.disconnect();
  },[id,expanded,viewport.width,viewport.height,bottomInset]);
  const start=(event,edge='move')=>{
    if(event.button!==0||event.target.closest('button,textarea,input,a'))return;
    const r=measured();if(!r)return;
    event.preventDefault();
    gesture.current={pointer:event.pointerId,target:event.currentTarget,x:event.clientX,y:event.clientY,rect:r,edge,autoHeight:edge==='move'&&current.current.rect?.height==null};
    setInteracting(true);document.documentElement.dataset.selectionGesture=edge;
    commit(fitSelectionRect({...r,...gesture.current.autoHeight?{height:undefined,measuredHeight:r.height}:{}},boundsRef.current));
    try{event.currentTarget.setPointerCapture(event.pointerId);}catch{} // Synthetic WK fixtures have no active OS pointer.
  };
  const reset=()=>{const r=measured();if(r)commit(fitSelectionRect({...r,width:384,height:undefined,measuredHeight:r.height},boundsRef.current));};
  const key=(event,resize=false)=>{
    if(event.key==='Home'){event.preventDefault();reset();return;}
    const step=event.shiftKey?40:16,delta={ArrowLeft:[-step,0],ArrowRight:[step,0],ArrowUp:[0,-step],ArrowDown:[0,step]}[event.key];
    const r=measured();if(!delta||!r)return;
    event.preventDefault();
    commit(resize?resizeSelectionRect(r,'se',...delta,boundsRef.current):fitSelectionRect({...r,x:r.x+delta[0],y:r.y+delta[1],...current.current.rect?.height==null?{height:undefined,measuredHeight:r.height}:{}},boundsRef.current));
  };
  return {rect,bounds,interacting,start,reset,key};
}
