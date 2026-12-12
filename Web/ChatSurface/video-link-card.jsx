import React,{useEffect,useRef,useState} from 'react';
import {Icon} from './reference-compat.jsx';
import {ui} from './localization.mjs';

function VideoLinkCard({rowID,owner,card,onAction}){
 const button=useRef(null);
 const requestedPreview=useRef(false);
 const [loadedCover,setLoadedCover]=useState('');
 useEffect(()=>{
  const node=button.current;
  if(!node||requestedPreview.current||!card.needsPreview||typeof IntersectionObserver!=='function')return;
  const observer=new IntersectionObserver(entries=>{
   if(!entries.some(entry=>entry.isIntersecting))return;
   observer.disconnect();
   requestedPreview.current=true;
   onAction('loadVideoLink',rowID,{videoID:card.id,videoOwner:owner});
  });
  observer.observe(node);
  return()=>observer.disconnect();
 },[rowID,owner,card.id,card.needsPreview,onAction]);
 return <button ref={button} className="video-link-card" type="button"
  aria-label={ui('打开链接')+' · '+card.title} title={card.url}
  onClick={()=>onAction('openVideoLink',rowID,{videoID:card.id,videoOwner:owner})}>
  <span className="video-link-visual" aria-hidden="true">
   {card.cover&&<img className={loadedCover===card.cover?'video-link-cover ready':'video-link-cover'}
    src={card.cover} alt="" loading="lazy" decoding="async" draggable={false}
    onLoad={()=>setLoadedCover(card.cover)}/>}
   <span className="video-link-play"><Icon name="PlayFilled" customSize={13} animated={false}/></span>
  </span>
  <span className="video-link-summary">
   <bdi className="video-link-title">{card.title}</bdi>
   <small className="video-link-source"><bdi>{card.source}</bdi>{card.detail&&<><span aria-hidden="true"> · </span><bdi>{card.detail}</bdi></>}</small>
  </span>
  <Icon className="video-link-external" name="ArrowOutSquare" customSize={13} animated={false} aria-hidden="true"/>
 </button>;
}

export function VideoLinkCards({item,onAction}){
 const row=item.videoLinks;
 if(!row?.cards?.length)return null;
 return <div className="video-link-cards">{row.cards.map(card=>
  <VideoLinkCard key={row.owner+':'+card.id} rowID={item.id} owner={row.owner} card={card} onAction={onAction}/>
 )}</div>;
}
