import {useEffect,useLayoutEffect,useRef,useState} from 'react';

// Claude shared-4's content-end observer uses 8px for the fade and 200px for
// the jump control. Pinning is user intent, not a side effect of new tokens.
export function useTranscriptViewport(snapshot) {
  const scroll=useRef(null),session=useRef(null),pinned=useRef(true),editing=useRef(false),intent=useRef({at:0,direction:0});
  const [edges,setEdges]=useState({top:false,fade:false,jump:false});
  const painted=useRef(null),position=useRef(0),readingAnchor=useRef(null),navigation=useRef(null),navigationFrame=useRef(null),navigationReading=useRef(null);
  const mobileSend=useRef(null);
  const restore=useRef(snapshot.viewport||null);
  editing.current=Boolean(snapshot.editingID);
  function captureAnchor() {
    const node=scroll.current,content=node?.firstElementChild;if(!node||!content||!node.clientHeight)return;
    const bounds=node.getBoundingClientRect(),body=content.getBoundingClientRect();
    if(navigationReading.current?.element.isConnected){const {element,offset}=navigationReading.current;readingAnchor.current={element,top:bounds.top+offset,row:element,rowTop:bounds.top+offset,scrollTop:node.scrollTop};return;}
    let target=document.elementFromPoint(Math.min(bounds.right-18,Math.max(bounds.left+18,body.left+40)),bounds.top+Math.min(72,node.clientHeight/4));
    if(!target||!content.contains(target))target=null;
    let row=target;while(row&&row.parentElement!==content)row=row.parentElement;
    if(!row||!row.querySelector('[data-turn-id]'))row=[...content.children].find(n=>n.querySelector('[data-turn-id]')&&n.getBoundingClientRect().bottom>bounds.top+1);
    if(!row)return;
    const element=target?.closest('p,pre,li,.user-message,.conversation-turn')||row;
    readingAnchor.current={element,top:element.getBoundingClientRect().top,row,rowTop:row.getBoundingClientRect().top,scrollTop:node.scrollTop};
  }
  function restoreAnchor() {
    const node=scroll.current,saved=readingAnchor.current;if(!node||!node.clientHeight||!saved||pinned.current||navigation.current)return;
    const target=saved.element.isConnected?saved.element:saved.row.isConnected?saved.row:null;if(!target)return;
    const before=target===saved.element?saved.top:saved.rowTop;
    // Subtract the user's actual scroll delta; only layout shifts are corrected.
    const rect=target.getBoundingClientRect(),bounds=node.getBoundingClientRect();
    const expected=before-(node.scrollTop-saved.scrollTop);
    // A large user scroll can land before its scroll event is delivered (for
    // example when switching retained conversations). Rebase on the new visible
    // text instead of preserving a former anchor far outside the viewport.
    if(expected>bounds.bottom||expected+rect.height<bounds.top){captureAnchor();return;}
    const delta=rect.top-expected;
    if(Math.abs(delta)>.5)node.scrollTop+=delta;
  }
  function refresh() {
    const node=scroll.current;if(!node||node.clientHeight===0)return;
    position.current=node.scrollTop;
    const distance=Math.max(0,node.scrollHeight-node.clientHeight-node.scrollTop);
    const top=node.scrollTop>0,fade=!pinned.current&&distance>8,jump=!pinned.current&&distance>200;
    setEdges(old=>old.top===top&&old.fade===fade&&old.jump===jump?old:{top,fade,jump});
    captureAnchor();
  }
  useLayoutEffect(()=>{
    // Activity reconnects layout effects on reveal. An unchanged history already
    // has its exact scroll position; re-reading scrollHeight forces a full layout.
    if(painted.current===snapshot){if(scroll.current)scroll.current.scrollTop=position.current;captureAnchor();return;}
    painted.current=snapshot;
    if(session.current!==snapshot.sessionID){
      session.current=snapshot.sessionID;pinned.current=restore.current?.pinned??true;readingAnchor.current=null;intent.current={at:0,direction:0};
      const node=scroll.current,saved=restore.current;
      if(saved&&!pinned.current&&node){
        const article=[...node.querySelectorAll('[data-turn-id]')].find(row=>row.dataset.turnId===saved.anchorID);
        if(article){let row=article;while(row.parentElement&&row.parentElement!==node.firstElementChild)row=row.parentElement;row.style.contentVisibility='visible';const offset=Number(saved.offset)||0;navigationReading.current={element:article,offset};node.scrollTop+=article.getBoundingClientRect().top-node.getBoundingClientRect().top-offset;captureAnchor();}
        else node.scrollTop=saved.top||0;
      }
    }
    // Sending on Android is an explicit move to the new turn, even if the
    // previous viewport was reading history. ACK and token updates keep intent.
    const sent=snapshot.mobileTranscript?snapshot.sendMotion?.id:null;
    if(sent&&sent!==mobileSend.current){
      mobileSend.current=sent;pinned.current=true;
      readingAnchor.current=null;navigation.current=null;navigationReading.current=null;
      intent.current={at:0,direction:0};cancelAnimationFrame(navigationFrame.current);
    }
    if(editing.current)pinned.current=false;
    if(pinned.current&&scroll.current)scroll.current.scrollTop=scroll.current.scrollHeight;
    else restoreAnchor();
    refresh();
  },[snapshot]);
  useEffect(()=>{
    const node=scroll.current,content=node?.firstElementChild;if(!node||!content)return;
    const observer=new ResizeObserver(()=>{
      if(pinned.current&&!editing.current&&!navigation.current)node.scrollTop=node.scrollHeight;
      else restoreAnchor();
      refresh();
    });
    observer.observe(node);observer.observe(content);
    // WebKit can repeatedly skip/unskip a tall row around the estimated 400px
    // boundary. Warm ahead of the viewport once and retain its real layout.
    const rows=new Set(),pending=new Set();let frame;
    const warm=new IntersectionObserver(entries=>{
      for(const entry of entries)if(entry.isIntersecting)pending.add(entry.target);
      if(frame||!pending.size)return;
      frame=requestAnimationFrame(()=>{
        frame=undefined;restoreAnchor();captureAnchor();
        for(const row of pending){row.style.contentVisibility='visible';row.dataset.transcriptWarmed='';warm.unobserve(row);}
        pending.clear();
        if(pinned.current&&!editing.current&&!navigation.current)node.scrollTop=node.scrollHeight;else restoreAnchor();
        refresh();
      });
    },{root:node,rootMargin:`${Math.max(800,node.clientHeight*2)}px 0px`});
    const registerRows=()=>{
      for(const row of rows)if(!content.contains(row)){observer.unobserve(row);warm.unobserve(row);rows.delete(row);pending.delete(row);}
      for(const row of content.children)if(!rows.has(row)&&row.querySelector('[data-turn-id]')){
        rows.add(row);observer.observe(row);
        if(row.style.contentVisibility!=='visible')warm.observe(row);
      }
    };
    registerRows();const mutations=new MutationObserver(registerRows);mutations.observe(content,{childList:true});
    return()=>{observer.disconnect();warm.disconnect();mutations.disconnect();cancelAnimationFrame(frame);};
  },[]);
  useEffect(()=>{
    const node=scroll.current;if(!node)return;let timer;
    const save=()=>{if(!node.clientHeight)return;const anchor=readingAnchor.current?.element;const article=anchor?.closest('[data-turn-id]')||anchor?.querySelector('[data-turn-id]');window.webkit?.messageHandlers?.chat?.postMessage({action:'viewportPosition',value:'',sessionID:snapshot.sessionID,top:node.scrollTop,pinned:pinned.current,anchorID:article?.dataset.turnId||'',offset:article?article.getBoundingClientRect().top-node.getBoundingClientRect().top:0});};
    const schedule=()=>{clearTimeout(timer);timer=setTimeout(save,160);};
    node.addEventListener('scroll',schedule,{passive:true});
    return()=>{clearTimeout(timer);save();node.removeEventListener('scroll',schedule);cancelAnimationFrame(navigationFrame.current);};
  },[snapshot.sessionID]);
  function navigate(id) {
    const node=scroll.current,article=[...node?.querySelectorAll('[data-turn-id]')||[]].find(row=>row.dataset.turnId===id);if(!node||!article)return;
    cancelAnimationFrame(navigationFrame.current);navigation.current=id;navigationReading.current={element:article,offset:24};pinned.current=false;readingAnchor.current=null;
    let row=article;while(row.parentElement&&row.parentElement!==node.firstElementChild)row=row.parentElement;
    // Warm the destination before measuring it; targeting estimated virtual row
    // heights is the source of overshoot and bouncing in long transcripts.
    row.style.contentVisibility='visible';row.dataset.transcriptWarmed='';
    const start=node.scrollTop,at=performance.now(),duration=snapshot.reducedMotion?0:240;
    function step(now){if(navigation.current!==id)return;
      const end=node.scrollTop+article.getBoundingClientRect().top-node.getBoundingClientRect().top-24;
      const t=duration?Math.min(1,(now-at)/duration):1;
      node.scrollTop=start+(Math.max(0,end)-start)*(1-Math.pow(1-t,3));
      if(t<1)navigationFrame.current=requestAnimationFrame(step);
      else{navigation.current=null;captureAnchor();refresh();}
    }
    navigationFrame.current=requestAnimationFrame(step);
  }
  function release(direction) {
    navigation.current=null;navigationReading.current=null;cancelAnimationFrame(navigationFrame.current);intent.current={at:performance.now(),direction};
    if(direction<0)pinned.current=false;
  }
  return {scroll,edges,navigate,
    onWheel:event=>release(Math.sign(event.deltaY)),
    onPointerDown:event=>{if(event.target===scroll.current){navigationReading.current=null;pinned.current=false;intent.current={at:performance.now(),direction:1};}},
    onKeyDown:event=>{
      if(event.target.closest('textarea,input,[contenteditable=true]'))return;
      if(['PageUp','Home','ArrowUp'].includes(event.key))release(-1);
      else if(['PageDown','End','ArrowDown',' '].includes(event.key))release(1);
    },
    onScroll:()=>{
      const node=scroll.current;
      if(!node||node.clientHeight===0)return;
      if(!editing.current&&intent.current.direction>0&&performance.now()-intent.current.at<2000&&node.scrollHeight-node.scrollTop-node.clientHeight<=8)pinned.current=true;
      refresh();
    },
    jump:()=>{navigationReading.current=null;navigation.current=null;cancelAnimationFrame(navigationFrame.current);pinned.current=true;refresh();scroll.current.scrollTo({top:scroll.current.scrollHeight,behavior:snapshot.reducedMotion?'instant':'smooth'});}
  };
}
