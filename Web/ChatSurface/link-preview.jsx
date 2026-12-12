import React,{useLayoutEffect,useRef,useState} from 'react';
import {createPortal} from 'react-dom';
import {Icon} from './reference-compat.jsx';
import {ui} from './localization.mjs';
import {previewURL,previewPosition} from './link-preview-model.mjs';

let sequence=0;
const cardID='link-hover-preview';
export function LinkPreview({sessionID,onAction}) {
  const [preview,setPreview]=useState(null),[position,setPosition]=useState(null);
  const card=useRef(null),active=useRef(null),openTimer=useRef(null),closeTimer=useRef(null);
  const cache=useRef(new Map());
  useLayoutEffect(()=>{
    const cancelClose=()=>clearTimeout(closeTimer.current);
    const dismiss=()=>{
      clearTimeout(openTimer.current);cancelClose();
      const current=active.current;
      if(current){if(current.description)current.anchor.setAttribute('aria-describedby',current.description);else current.anchor.removeAttribute('aria-describedby');onAction('linkPreviewCancel',current.url,{requestID:current.id});}
      active.current=null;setPreview(null);setPosition(null);
    };
    const scheduleClose=()=>{clearTimeout(openTimer.current);cancelClose();closeTimer.current=setTimeout(dismiss,180);};
    const anchorFor=target=>{
      const anchor=target?.closest?.('.transcript-scroll a');
      return anchor?.closest('[data-session]')?.dataset.session===sessionID?anchor:null;
    };
    const enter=anchor=>{
      if(!window.getSelection()?.isCollapsed||document.querySelector('[data-selection-popup]'))return;
      const url=previewURL(anchor?.dataset.linkSource||anchor?.getAttribute('href'));
      if(!url)return;
      cancelClose();
      if(active.current?.anchor===anchor&&active.current.shown)return;
      dismiss();
      const current={anchor,url,id:'preview-'+Date.now()+'-'+(++sequence),description:anchor.getAttribute('aria-describedby'),shown:false};
      active.current=current;
      openTimer.current=setTimeout(()=>{
        if(active.current!==current||!anchor.isConnected)return;
        current.shown=true;anchor.setAttribute('aria-describedby',[current.description,cardID].filter(Boolean).join(' '));
        const entry=cache.current.get(url),cached=entry?.expires>Date.now()?entry.data:null;
        setPreview({url,id:current.id,loading:!cached,data:cached||{}});
        if(!cached)onAction('linkPreview',url,{requestID:current.id});
      },350);
    };
    const over=event=>{
      if(event.target?.closest?.('#'+cardID)){cancelClose();return;}
      const anchor=anchorFor(event.target);if(anchor)enter(anchor);
    };
    const out=event=>{
      const next=event.relatedTarget;
      if(next?.closest?.('#'+cardID)||active.current?.anchor.contains(next))return;
      if(event.target?.closest?.('#'+cardID)||anchorFor(event.target))scheduleClose();
    };
    const focus=event=>{if(event.target?.closest?.('#'+cardID)){cancelClose();return;}const anchor=anchorFor(event.target);if(anchor)enter(anchor);else dismiss();};
    const key=event=>{
      if(event.key==='Escape'&&active.current){const anchor=active.current.anchor;if(card.current?.contains(document.activeElement))anchor.focus({preventScroll:true});dismiss();event.preventDefault();}
      if(event.key==='Tab'&&!event.shiftKey&&event.target===active.current?.anchor&&card.current){event.preventDefault();card.current.querySelector('a')?.focus({preventScroll:true});}
      else if(event.key==='Tab'&&event.shiftKey&&event.target===card.current?.querySelector('a')){event.preventDefault();active.current?.anchor.focus({preventScroll:true});}
    };
    const receive=result=>{
      const current=active.current;
      if(!current||result.requestID!==current.id||result.url!==current.url)return;
      const data=result.data||{};
      if(!data.pending){cache.current.set(current.url,{data,expires:Date.now()+(data.unavailable?30_000:1800_000)});if(cache.current.size>48)cache.current.delete(cache.current.keys().next().value);}
      setPreview({url:current.url,id:current.id,loading:false,data});
    };
    const scroll=event=>{if(!event.target?.closest?.('#'+cardID)&&!(active.current&&!active.current.shown&&active.current.anchor===document.activeElement))dismiss();};
    const outside=event=>{if(!event.target?.closest?.('#'+cardID)&&!active.current?.anchor.contains(event.target))dismiss();};
    const visibility=()=>{if(document.hidden)dismiss();};
    const selected=()=>{if(!window.getSelection()?.isCollapsed)dismiss();};
    window.plaudeLinkPreview=receive;
    document.addEventListener('pointerover',over);document.addEventListener('pointerout',out);
    document.addEventListener('focusin',focus);document.addEventListener('focusout',out);
    document.addEventListener('keydown',key);document.addEventListener('scroll',scroll,true);
    document.addEventListener('pointerdown',outside);document.addEventListener('visibilitychange',visibility);
    document.addEventListener('selectionchange',selected);
    window.addEventListener('blur',dismiss);window.addEventListener('resize',dismiss);
    const focused=anchorFor(document.activeElement);if(focused)enter(focused);
    return()=>{
      dismiss();if(window.plaudeLinkPreview===receive)delete window.plaudeLinkPreview;
      document.removeEventListener('pointerover',over);document.removeEventListener('pointerout',out);
      document.removeEventListener('focusin',focus);document.removeEventListener('focusout',out);
      document.removeEventListener('keydown',key);document.removeEventListener('scroll',scroll,true);
      document.removeEventListener('pointerdown',outside);document.removeEventListener('visibilitychange',visibility);
      document.removeEventListener('selectionchange',selected);
      window.removeEventListener('blur',dismiss);window.removeEventListener('resize',dismiss);
    };
  },[sessionID,onAction]);
  useLayoutEffect(()=>{
    if(!preview||!card.current||!active.current)return;
    const update=()=>{
      const anchor=active.current?.anchor;if(!anchor?.isConnected){setPreview(null);return;}
      const size={height:card.current.scrollHeight+2};
      setPosition(previewPosition(anchor.getBoundingClientRect(),size,{width:window.innerWidth,height:window.innerHeight}));
    };
    update();const observer=new ResizeObserver(update);observer.observe(card.current);observer.observe(active.current.anchor);
    return()=>observer.disconnect();
  },[preview]);
  if(!preview)return null;
  const host=new URL(preview.url).hostname.replace(/^www\./,''),data=preview.data;
  const open=event=>{event.preventDefault();onAction('link',preview.url);};
  return createPortal(<section ref={card} id={cardID} role="region" aria-label={ui('链接预览')} aria-busy={preview.loading} className="link-preview" data-placement={position?.placement} style={position?{left:position.left,top:position.top,width:position.width,maxHeight:position.maxHeight}: {visibility:'hidden'}}>
    <header className="link-preview-header"><span className="link-preview-site">{data.icon?<img src={data.icon} alt="" onError={event=>{event.currentTarget.hidden=true;}}/>:<Icon name="Globe" customSize={16}/>}<bdi>{host}</bdi></span><a href={preview.url} onClick={open} aria-label={ui('打开链接')}><span>{ui('打开')}</span><Icon name="ArrowOutSquare" customSize={15}/></a></header>
    {data.image&&<a href={preview.url} onClick={open} tabIndex={-1} aria-hidden="true" className="link-preview-image"><img src={data.image} alt="" onError={event=>{event.currentTarget.parentElement.hidden=true;}}/></a>}
    {!data.image&&data.imagePending&&<div className="link-preview-image-placeholder" aria-hidden="true"/>}
    <div className="link-preview-body" aria-live="polite">
      {preview.loading?<div className="link-preview-skeleton" role="status" aria-label={ui('正在加载链接预览…')}><span/><span/><span/></div>:<><a href={preview.url} onClick={open} className="link-preview-title">{data.title||host}</a><p className="link-preview-description">{data.description||(data.unavailable?ui('暂时无法获取网页预览'):new URL(preview.url).pathname+new URL(preview.url).search)}</p></>}
    </div>
  </section>,document.body);
}
