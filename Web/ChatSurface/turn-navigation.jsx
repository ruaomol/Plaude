import React,{useEffect,useLayoutEffect,useMemo,useRef,useState} from 'react';
import {ui} from './localization.mjs';
import {turnNavigationItems,readingTurn,turnNavigationWindow,turnPreviewTitle,clampTurnPreviewCenter} from './turn-navigation.mjs';

export function TurnNavigation({turns,viewport}) {
 const items=useMemo(()=>turnNavigationItems(turns),[turns]);
 const [active,setActive]=useState(null),[hovered,setHovered]=useState(null),[center,setCenter]=useState(null),[previewTop,setPreviewTop]=useState(0);
 const track=useRef(null),frame=useRef(null),nodes=useRef([]),previewRef=useRef(null);
 const activeIndex=Math.max(0,items.findIndex(item=>item.id===active));
 const windowed=turnNavigationWindow(items,center??activeIndex);
 useLayoutEffect(()=>{
  const content=viewport.scroll.current?.firstElementChild;
  // Measure the outer virtual row, never descendants of a skipped subtree.
  // Reading all article rects would force every long reply to lay out at once.
  nodes.current=content?[...content.children].flatMap(row=>{const article=row.querySelector('[data-turn-id]');return article?[{id:article.dataset.turnId,element:row}]:[];}):[];
 },[turns]);
 useLayoutEffect(()=>{
  if(!hovered)return;
  const root=track.current?.parentElement,card=previewRef.current;
  const anchor=track.current?.querySelector(`[data-anchor-id="${CSS.escape(hovered)}"]`);
  if(!root||!card||!anchor)return;
  const rootRect=root.getBoundingClientRect(),anchorRect=anchor.getBoundingClientRect(),cardRect=card.getBoundingClientRect();
  const center=clampTurnPreviewCenter(anchorRect.top+anchorRect.height/2,rootRect.top,rootRect.height,cardRect.height);
  const next=center-rootRect.top;
  setPreviewTop(previous=>Math.abs(previous-next)<1?previous:next);
 },[hovered,center,items.length,windowed.start]);
 useEffect(()=>{
  const root=viewport.scroll.current;if(!root)return;let anchors=null;
  const read=()=>{frame.current=null;if(!root.clientHeight)return;
   const edge=root.getBoundingClientRect().top;
   anchors??=nodes.current.map(node=>({id:node.id,top:node.element.getBoundingClientRect().top-edge+root.scrollTop}));
   const id=root.scrollHeight-root.scrollTop-root.clientHeight<8?anchors[anchors.length-1]?.id:readingTurn(anchors,root.scrollTop);
   setActive(previous=>previous===id?previous:id);
  };
  const schedule=()=>{if(!frame.current)frame.current=requestAnimationFrame(read);};
  root.addEventListener('scroll',schedule,{passive:true});
  const observer=new ResizeObserver(()=>{anchors=null;schedule();});observer.observe(root);if(root.firstElementChild)observer.observe(root.firstElementChild);
  schedule();return()=>{root.removeEventListener('scroll',schedule);observer.disconnect();cancelAnimationFrame(frame.current);frame.current=null;};
 },[viewport.scroll,items.length]);
 useEffect(()=>{
  const node=track.current;if(!node)return;
  const wheel=event=>{event.preventDefault();event.stopPropagation();const delta=event.deltaY||event.deltaX;if(!delta)return;setCenter(value=>Math.max(0,Math.min(items.length-1,(value??activeIndex)+Math.sign(delta)*3)));setHovered(null);};
  node.addEventListener('wheel',wheel,{passive:false});return()=>node.removeEventListener('wheel',wheel);
 },[items.length,activeIndex]);
 if(items.length<2)return null;
 function focus(index){const next=Math.max(0,Math.min(items.length-1,index));if(next<windowed.start||next>=windowed.start+windowed.items.length)setCenter(next);requestAnimationFrame(()=>track.current?.querySelector(`[data-anchor-id="${CSS.escape(items[next].id)}"]`)?.focus({preventScroll:true}));}
 function showPreview(item){setHovered(item.id);}
 const emphasis=hovered?items.findIndex(item=>item.id===hovered):activeIndex;
 const preview=items.find(item=>item.id===hovered);
 const previewTitle=preview?turnPreviewTitle(preview.label):'';
 return <nav className="turn-navigation" aria-label={ui('当前对话定位')} onMouseLeave={()=>{if(!track.current?.contains(document.activeElement)||!document.activeElement.matches(':focus-visible')){setCenter(null);setHovered(null);}}}>
  <div className="turn-navigation-track" ref={track} onMouseEnter={()=>setCenter(value=>value??activeIndex)}>
   {windowed.items.map((item,localIndex)=>{
    const index=windowed.start+localIndex,distance=Math.abs(index-emphasis),width=hovered?(distance===0?20:distance===1?12:distance===2?8:4):4;
    return <button key={item.id} type="button" className="turn-navigation-item" data-anchor-id={item.id} aria-label={ui('第 {number} 轮：{title}',{number:item.index,title:item.label})} aria-current={active===item.id?'step':undefined} aria-keyshortcuts="ArrowUp ArrowDown Home End" aria-describedby={hovered===item.id?'turn-navigation-preview':undefined}
      tabIndex={hovered?hovered===item.id?0:-1:active===item.id||(!active&&localIndex===0)?0:-1}
      onMouseEnter={event=>showPreview(item,event)} onFocus={event=>{setCenter(value=>value??activeIndex);showPreview(item,event);}}
      onBlur={event=>{if(!track.current?.contains(event.relatedTarget)){setHovered(null);setCenter(null);}}}
      onClick={()=>{viewport.navigate(item.id);setActive(item.id);}}
      onKeyDown={event=>{if(event.key==='ArrowUp'||event.key==='ArrowDown'){event.preventDefault();focus(index+(event.key==='ArrowDown'?1:-1));}else if(event.key==='Home'||event.key==='End'){event.preventDefault();focus(event.key==='Home'?0:items.length-1);}else if(event.key==='Escape'){setHovered(null);setCenter(null);viewport.scroll.current?.focus({preventScroll:true});}}}>
      <span className="turn-navigation-tick" style={{width,opacity:active===item.id?1:hovered&&distance<3?.5:.24}}/>
     </button>;
   })}
  </div>
  {preview&&<div ref={previewRef} id="turn-navigation-preview" role="tooltip" className="turn-navigation-preview" style={{top:previewTop}}>
   <div className="turn-navigation-preview-heading"><span className="turn-navigation-preview-index">{ui('第 {number} 轮',{number:preview.index})}</span></div>
   <div className="turn-navigation-preview-title">{previewTitle}</div>
   {preview.summary&&<div className="turn-navigation-preview-summary">{preview.summary}</div>}
  </div>}
 </nav>;
}
