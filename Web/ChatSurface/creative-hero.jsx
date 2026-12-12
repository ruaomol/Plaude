import React,{useEffect,useRef,useState} from 'react';
import {DiscoverPromo} from '@desktop/discover-promo';
import {Button} from '@desktop/ui';
import {Flipbook} from '@desktop/creative-flipbook';
import {SourceArt} from './creative-art-data.mjs';
import {formatInterfaceMessage} from './localization.mjs';

const emptyPending={pluginIds:new Set(),skillIds:new Set(),tryingKey:null};
const analytics={trackBlockViewed:()=>{},trackSeeAllClicked:()=>{},trackAddClicked:()=>{},trackItemClicked:()=>{},addContext:()=>({})};
const families=[
 {key:'mg',label:'MG Styles',section:'skills',headline:'让画面动起来',body:'15 种风格，选一个开始。',action:'浏览风格'},
 {key:'remocn',label:'Remocn',section:'plugins',headline:'从一个组件开始',body:'把动态组件，变成你的作品。',action:'浏览组件'},
 {key:'shotcraft',label:'Video Shotcraft',section:'plugins',headline:'给产品一个好镜头',body:'150 个镜头效果，从开场到收尾。',action:'查看镜头'},
];

// The signed AnimatedPictogram flipbook renderer owns frame stepping, source
// timing and repeat behaviour. The adapter controls only visibility/lifetime;
// it never repaints the source paths or restarts the art on hover or a snapshot.
export function CreativeHeroArtwork({family,reduced=false,suspended=false}){
 const element=useRef(null),[visible,setVisible]=useState(false),[hidden,setHidden]=useState(()=>document.hidden);
 const source=SourceArt[family];
 useEffect(()=>{
  const target=element.current;if(!target)return;
  const observer=new IntersectionObserver(entries=>setVisible(entries.at(-1)?.isIntersecting===true));
  const changed=()=>setHidden(document.hidden);
  observer.observe(target);document.addEventListener('visibilitychange',changed);
  return()=>{observer.disconnect();document.removeEventListener('visibilitychange',changed);};
 },[]);
 return <span ref={element} className="creative-hero-art" aria-hidden="true" data-source-art={source.name} data-art-playing={visible&&!hidden&&!reduced&&!suspended||undefined}>
  <Flipbook data={source.data} playing={visible&&!hidden&&!reduced&&!suspended} iterations={Infinity} highlight="cactus" style={{position:'absolute',inset:0,width:'100%',height:'100%',transform:'scale(1.2)',transformOrigin:'center'}}/>
 </span>;
}

// Original marketplace featured blocks with local catalogue routing. Clicking
// a CTA filters the library; installation and task submission stay native.
export function CreativeHero({family='all',locale='zh-CN',reduced=false,suspended=false,onBrowse}){
 const ui=(text,values)=>formatInterfaceMessage({defaultMessage:text},values,locale);
 const[featured,setFeatured]=useState(()=>Math.max(0,families.findIndex(entry=>entry.key===family)));
 useEffect(()=>{const index=families.findIndex(entry=>entry.key===family);if(index>=0)setFeatured(index);},[family]);
 const selected=[families[featured%families.length]];
 return <div className="creative-hero" data-creative-featured data-family={family}>
  {selected.map((entry,position)=>{
   const item={id:'creative-feature-'+entry.key,name:entry.label,description:ui(entry.body),provider:entry.label,source:'local'};
   const control=<Button variant="primary" size="sm" disabled={suspended} onClick={()=>onBrowse?.(entry.key)}>{ui(entry.action)}</Button>;
   return <section key={entry.key} className="creative-feature" aria-label={entry.label} data-creative-feature={entry.key}>
    <DiscoverPromo section={entry.section} position={position} block={{kind:'promo',key:item.id,size:'large',label:entry.label,headline:ui(entry.headline),body:ui(entry.body),art:<CreativeHeroArtwork family={entry.key} reduced={reduced} suspended={suspended}/>,items:[item]}} pending={emptyPending} deps={{overlay:{},analytics,nativeControl:control}} onSeeAll={()=>onBrowse?.(entry.key)}/>
   </section>;
  })}
  <nav className="creative-hero-navigation" aria-label={ui('精选效果')}><Button iconOnly variant="ghost" size="sm" icon="ArrowLeft" disabled={suspended} aria-label={ui('上一个精选')} onClick={()=>setFeatured(value=>(value+families.length-1)%families.length)}/><Button iconOnly variant="ghost" size="sm" icon="ArrowRight" disabled={suspended} aria-label={ui('下一个精选')} onClick={()=>setFeatured(value=>(value+1)%families.length)}/></nav>
 </div>;
}
