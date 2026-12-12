import React,{useEffect,useState} from 'react';
import {MotionConfig,motion} from 'motion/react';
import {tu as UIProvider} from '@reference/sidebar-ui';
import {ShortcutsModal as Modal} from '@reference/shortcut-modal';
import {LanguagePicker} from '@reference/language';
import {ui} from './localization.mjs';

function LanguageBody({snapshot,selected,pending,onSelect}){
 const options=[{value:'zh-CN',label:'中文（简体）',description:'Chinese (Simplified)'},{value:'en-US',label:'English (United States)',description:'English (United States)'},{value:'ja-JP',label:'日本語（日本）',description:'Japanese (Japan)'}];
 return <div className="language-document"><LanguagePicker className="mt-md" options={options} value={selected} onSelect={onSelect} disabled={Boolean(pending)} descriptionLang="en" groupLabel={ui('语言')}/><span className="sr-only" aria-live="polite">{pending?options.find(option=>option.value===selected)?.label:''}</span></div>;
}
const handle={id:'language-picker',resident:true,onSettled:()=>()=>{}};
const body={Component:LanguageBody,handle};
export function LanguageDocument({snapshot,bridge}){
 const[open,setOpen]=useState(true),[selected,setSelected]=useState(snapshot.locale||'zh-CN'),[pending,setPending]=useState('');
 useEffect(()=>{if(!pending||snapshot.locale!==pending)return;const timer=setTimeout(()=>setOpen(false),snapshot.reducedMotion?0:220);return()=>clearTimeout(timer);},[snapshot.locale,pending,snapshot.reducedMotion]);
 const choose=value=>{if(value===selected||pending)return;setSelected(value);setPending(value);bridge('setLanguage',value);};
 return <MotionConfig reducedMotion={snapshot.reducedMotion?'always':'user'}><UIProvider density="comfortable" mode={snapshot.dark?'dark':'light'} className="contents"><Modal open={open} onClose={()=>setOpen(false)} onCloseComplete={()=>bridge('accountClose','')} size="lg" header={{showClose:true}} title={<motion.span key={snapshot.locale||'zh-CN'} initial={{opacity:0,y:2}} animate={{opacity:1,y:0}} transition={{duration:snapshot.reducedMotion?0:.12}}>{ui('选择语言')}</motion.span>} body={body} bodyProps={{snapshot,selected,pending,onSelect:choose}}/></UIProvider></MotionConfig>;
}
