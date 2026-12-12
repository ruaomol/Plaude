import React,{useLayoutEffect,useRef} from 'react';
import {BotCharacter,BotGroupCharacter} from './bot-character.mjs';

export function BotAvatar({shape='none',state='idle',reduced=false,paused=false,hovered=false,pointer,className='',enter=true,level=0,ambient=false,framing='stage',inactive=false}) {
 const host=useRef(),actor=useRef();
 useLayoutEffect(()=>{actor.current=new BotCharacter(host.current,{shape,state,reduced,paused,hovered,enter,level,ambient,framing});return()=>{actor.current.destroy();actor.current=null;};},[]);
 useLayoutEffect(()=>{actor.current?.update({shape,state,reduced,paused,hovered,level,ambient});},[shape,state,reduced,paused,hovered,level,ambient]);
 useLayoutEffect(()=>{if(pointer!==undefined){actor.current?.setPointer(pointer?.x||0,pointer?.y||0,!!pointer);actor.current?.sync();}},[pointer]);
 return <span ref={host} className={'bot-avatar '+className} aria-hidden="true" inert={inactive||undefined} style={{display:'inline-block',flex:'none',lineHeight:0}}/>;
}

export function BotGroupAvatar({members=[],state='idle',reduced=false,paused=false,expanded=false,maxMembers=4,className='',inactive=false}) {
 const host=useRef(),actor=useRef(),signature=JSON.stringify(members.map(m=>[m.id,m.accessory??m.avatarAccessory??m.shape??m.avatarShape]));
 useLayoutEffect(()=>{actor.current=new BotGroupCharacter(host.current,{members,state,reduced,paused,expanded,maxMembers});return()=>{actor.current.destroy();actor.current=null;};},[]);
 useLayoutEffect(()=>{actor.current?.update({members,state,reduced,paused,expanded,maxMembers});},[signature,state,reduced,paused,expanded,maxMembers]);
 return <span ref={host} className={'bot-group-avatar '+className} aria-hidden="true" inert={inactive||undefined} style={{display:'inline-block',flex:'none',lineHeight:0}}/>;
}
