import React,{useEffect,useRef,useState} from 'react';
import {motion,useReducedMotion} from 'motion/react';
import {$i as OriginalSpark} from '@reference/sidebar-ui';
import {ProviderThinkingMark} from './provider-mark.jsx';
import {ui} from './localization.mjs';

const showDelay = 120;
const regionMinimum = 280;
const regionExitDuration = 420;

function ProviderLoadingArt({provider,size,staticMark}) {
 if(provider!=='codex' && provider!=='antigravity') return null;
 return <ProviderThinkingMark provider={provider} size={size} state={staticMark ? 'settled' : 'thinking'} reduced={staticMark} className="provider-loading-art"/>;
}

export function LoadingMark({active,label,variant,reduced=false,provider='pi'}) {
 const systemReduced = useReducedMotion();
 const staticMark = reduced || systemReduced;
 const inline = variant === 'inline';
 const customProvider = provider === 'codex' || provider === 'antigravity';
 const [phase,setPhase] = useState('hidden');
 const since = useRef(0);

 useEffect(()=>{
  let timer;
  if(active && phase === 'hidden') {
   timer = setTimeout(()=>{
    since.current = performance.now();
    setPhase(inline || staticMark ? 'thinking' : 'entrance');
   },showDelay);
  } else if(active && phase === 'exit') {
   setPhase('entrance');
  } else if(!active && phase !== 'hidden') {
   if(inline || staticMark) setPhase('hidden');
   else if(phase === 'exit') {
    // WebKit may suspend the strip's finish event in a background window.
    timer = setTimeout(()=>setPhase('hidden'),customProvider ? 180 : regionExitDuration);
   } else {
    timer = setTimeout(()=>setPhase('exit'),Math.max(0,regionMinimum-(performance.now()-since.current)));
   }
  }
  return ()=>clearTimeout(timer);
 },[active,inline,phase,staticMark,customProvider]);

 if(phase === 'hidden' || !active && (inline || staticMark)) return null;

 const status = {
  'data-testid':'spark-loading',
  'data-loading-variant':variant,
  'data-loading-provider':provider,
  role:'status',
  'aria-live':'polite',
  'aria-busy':active,
 };
 const description = <span className="sr-only">{ui(label)}</span>;
 if(inline) {
  return <span {...status} className="spark-loading-inline">
   {customProvider
    ? <ProviderLoadingArt provider={provider} size={15} staticMark={staticMark} idPrefix="loading-inline"/>
    : <OriginalSpark size={14} state={staticMark ? undefined : 'thinking'} color="var(--cds-text-muted)"/>}
   {description}
  </span>;
 }

 // The travel of the original strip is local paint. The real transcript can
 // render immediately underneath it and keeps its own hit and focus targets.
 const ended = ()=>{
  if(phase === 'entrance' && active) setPhase('thinking');
  if(phase === 'exit' && !active) setPhase('hidden');
 };
 return <motion.div {...status} className="spark-loading-region" data-loading-phase={phase} initial={{opacity:0}}
  animate={{opacity:phase === 'exit' && customProvider ? 0 : 1}} transition={{duration:staticMark ? 0 : .16}}>
  <div className="spark-loading-stage">
   {customProvider
    ? <ProviderLoadingArt provider={provider} size={46} staticMark={staticMark} idPrefix="loading-region"/>
    : <OriginalSpark size={52} state={staticMark ? undefined : phase} onEnd={ended}/>}
  </div>
  {description}
 </motion.div>;
}
