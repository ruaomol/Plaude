import React,{useLayoutEffect,useRef,useState} from 'react';
import {useMorph} from '@bot/motion';

// Retain DS-Bot's actual interruptible height morph and native <details>
// keyboard semantics. Native reduced motion also disables the upstream hook.
export function useBotMorph(box,key,reduced){
 const disabled=useRef(null);
 useMorph(reduced?disabled:box,key);
 useLayoutEffect(()=>{if(reduced)for(const animation of box.current?.getAnimations()||[])if(animation.id==='bt-morph')animation.cancel();},[reduced]);
}
export function BotDisclosure({summary,children,className='',reduced=false,lazy=false}){
 const [open,setOpen]=useState(false),[visited,setVisited]=useState(false),box=useRef();
 useBotMorph(box,open,reduced);
 return <div ref={box} className="bot-disclosure-morph"><details className={className} open={open}>
  <summary onClick={event=>{event.preventDefault();setVisited(true);setOpen(value=>!value);}} aria-expanded={open}>{summary}</summary>
  {(!lazy||visited||open)&&children}
 </details></div>;
}
