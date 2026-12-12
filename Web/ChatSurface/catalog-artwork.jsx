import React,{useEffect,useRef,useState} from 'react';
import {Flipbook} from '@desktop/creative-flipbook';
import {SourceArt} from './creative-art-data.mjs';

// Original artwork and original flipbook timing. The host owns only whether
// the visible page may animate; a detail view never keeps its hidden hero alive.
export function CatalogArtwork({kind,dark=false,reduced=false,suspended=false}){
 const node=useRef(null),[visible,setVisible]=useState(false),[hidden,setHidden]=useState(()=>typeof document!=='undefined'&&document.hidden);
 useEffect(()=>{
  const observer=new IntersectionObserver(entries=>setVisible(entries.at(-1)?.isIntersecting===true));
  if(node.current)observer.observe(node.current);
  const changed=()=>setHidden(document.hidden);
  document.addEventListener('visibilitychange',changed);
  return()=>{observer.disconnect();document.removeEventListener('visibilitychange',changed);};
 },[]);
 const playing=visible&&!hidden&&!reduced&&!suspended;
 return <span ref={node} className="catalog-promo-art" data-catalog-art={kind} data-playing={playing||undefined} aria-hidden="true">
  {kind==='plugins'&&SourceArt.plugins?<Flipbook data={SourceArt.plugins.data} playing={playing} iterations={Infinity} highlight="cactus" style={{width:'100%',height:'100%'}}/>:<img className="catalog-paper-plane" src={'plaude-chat://reference/customization/'+(kind==='plugins'?'plugins':'skills')+(dark?'-dark':'')+'.svg'} alt=""/>}
 </span>;
}
