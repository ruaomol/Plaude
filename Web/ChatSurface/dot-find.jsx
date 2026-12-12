import React,{useLayoutEffect,useRef,useState} from 'react';
import {Icon} from './reference-compat.jsx';
import {ui} from './localization.mjs';

// CSS highlights leave React's streamed Markdown, selections and copy actions intact.
export function DotFind({container,items,close,reduced}) {
  const [query,setQuery]=useState(''),[index,setIndex]=useState(0),[count,setCount]=useState(0);
  const input=useRef(null),lastJump=useRef('');
  useLayoutEffect(()=>{input.current?.focus();},[]);
  useLayoutEffect(()=>{
    const hits=[],root=container.current,term=query.toLowerCase();
    if(term&&root)for(const bubble of root.querySelectorAll('.user-bubble,.dot-reply')){
      const walk=document.createTreeWalker(bubble,NodeFilter.SHOW_TEXT);
      // A short animated line is split across glyphs/words. Build a range
      // over the original nodes rather than rewriting the live selection.
      const segmented=!!bubble.querySelector('.duet-line');
      const nodes=[];
      let combined='';
      for(let node=walk.nextNode();node;node=walk.nextNode()){
        if(!node.length)continue;
        if(segmented){
          nodes.push({node,start:combined.length});
          combined+=node.data;
        }else find(node.data,[{node,start:0}]);
      }
      if(segmented)find(combined,nodes);
      function find(value,parts){
        const text=value.toLowerCase();
        for(let pos=0;(pos=text.indexOf(term,pos))!==-1;pos+=term.length){
          const from=parts.findLast(p=>p.start<=pos),to=parts.findLast(p=>p.start<pos+term.length);
          const range=new Range();
          range.setStart(from.node,Math.min(pos-from.start,from.node.length));
          range.setEnd(to.node,Math.min(pos+term.length-to.start,to.node.length));
          hits.push(range);
        }
      }
    }
    setCount(hits.length);
    const active=Math.min(index,Math.max(0,hits.length-1));
    if(active!==index)setIndex(active);
    const current=hits[active];
    if(current){
      if(CSS.highlights){
        CSS.highlights.set('dot-matches',new Highlight(...hits));
        CSS.highlights.set('dot-current',new Highlight(current));
      }
      const key=query+'/'+active;
      if(key!==lastJump.current){
        lastJump.current=key;
        const scroll=root.parentElement;
        scroll.scrollBy({top:current.getBoundingClientRect().top-scroll.getBoundingClientRect().top-scroll.clientHeight/2,behavior:reduced?'instant':'smooth'});
      }
    }else lastJump.current='';
    return ()=>{CSS.highlights?.delete('dot-matches');CSS.highlights?.delete('dot-current');};
  },[query,index,items,container,reduced]);
  const move=by=>count&&setIndex(i=>(i+by+count)%count);
  return <div className="dot-find" role="search">
    {query&&<span aria-live="polite">{count?index+1:0} / {count}</span>}
    <label><Icon name="Search" customSize={14}/><input type="search" ref={input} value={query} placeholder={ui('在频道中查找')}
      onChange={e=>{setQuery(e.target.value);setIndex(0);}}
      onKeyDown={e=>{if(e.nativeEvent.isComposing)return;if(e.key==='Enter'){e.preventDefault();move(e.shiftKey?-1:1);}if(e.key==='Escape'){e.preventDefault();close();}}}/></label>
    <div><button disabled={!count} aria-label={ui('上一个')} onClick={()=>move(-1)}><Icon name="CaretUp" customSize={14}/></button>
    <button disabled={!count} aria-label={ui('下一个')} onClick={()=>move(1)}><Icon name="CaretDown" customSize={14}/></button></div>
    <button onClick={close}>{ui('完成')}</button>
  </div>;
}
