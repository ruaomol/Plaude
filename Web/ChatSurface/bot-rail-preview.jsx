import React,{useLayoutEffect,useRef} from 'react';
import {GrokRailPreviewContent,grokHoverStyles,grokHoverSurfaceProps,grokHoverContentProps} from '@grok/hover';
import {ui} from './localization.mjs';

// The original contact card renders native strings, never another transcript.
export function BotRailPreview({snapshot:s,bridge}){
 const host=useRef(),preview=s.preview;
 useLayoutEffect(()=>{
  const node=host.current;if(!node)return;
  const measure=()=>bridge('height',s.requestID,{height:Math.ceil(node.getBoundingClientRect().height)});
  const observer=new ResizeObserver(measure);observer.observe(node);measure();
  return()=>observer.disconnect();
 },[s.requestID,preview]);
 if(!preview)return null;
 const agent={...preview,isGroup:preview.kind==='room',awaitingUserResponse:preview.source==='pending'?preview.text:null};
 const author=preview.role==='user'?ui('你'):preview.speakerName;
 const recent=preview.role==='system'?ui('系统')+' · '+preview.text:preview.kind==='room'&&author?author+': '+preview.text:preview.text;
 return <main className="bot-rail-preview-surface" onPointerEnter={()=>bridge('botPreviewPointer',s.requestID,{inside:true})} onPointerLeave={()=>bridge('botPreviewPointer',s.requestID,{inside:false})}>
  <style>{grokHoverStyles}</style><div ref={host} className="grok-rail-preview grok-contact-hover" role="tooltip" data-preview-source={preview.source}>
   <div {...grokHoverSurfaceProps}><div {...grokHoverContentProps}><GrokRailPreviewContent agent={agent} displayName={preview.name} isHostReachable={true} draftPreview={preview.source==='draft'?preview.text:''} lastEntryPreview={['reply','call'].includes(preview.source)?recent:''}/></div></div>
  </div>
 </main>;
}
