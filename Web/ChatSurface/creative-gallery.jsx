import React,{useEffect,useRef,useState} from 'react';
import {motion} from 'motion/react';
import {Card,Button} from '@desktop/ui';
import {GalleryGridTokens} from '@desktop/gallery-tokens';
import {CreativePreview} from './creative-preview.jsx';
import {creativeText} from './creative-model.mjs';
import {formatInterfaceMessage} from './localization.mjs';

// A bounded first paint, then native intersection-driven batches. Search always
// sees the complete catalog, not just the mounted viewport batch.
export function CreativeGallery({entries,layout,locale,reduced,suspended,busy,onOpen,onUse}){
 const[limit,setLimit]=useState(18),tail=useRef(null);
 const identity=entries.map(entry=>entry.id).join('|');
 useEffect(()=>setLimit(18),[identity]);
 useEffect(()=>{
  const target=tail.current;if(!target||limit>=entries.length)return;
  const observer=new IntersectionObserver(records=>{if(records.some(record=>record.isIntersecting))setLimit(value=>Math.min(value+18,entries.length));},{rootMargin:'180px'});
  observer.observe(target);return()=>observer.disconnect();
 },[limit,entries.length]);
 const ui=text=>formatInterfaceMessage({defaultMessage:text},undefined,locale);
 return <><ul role="list" className={layout==='list'?'creative-effect-list':GalleryGridTokens.grid+' creative-effect-grid'}>{entries.slice(0,limit).map(entry=><motion.li key={entry.id} layout={reduced?false:'position'} initial={false} transition={{layout:{type:'spring',stiffness:360,damping:35}}}>
  <Card className="creative-effect-card" backgroundClassName="bg-transparent" data-gallery-card={entry.id}>
   <div className="creative-effect-media"><CreativePreview entry={entry} reduced={reduced} suspended={suspended}/></div>
   <div className="creative-effect-caption"><Card.Link render={<button type="button"/>} className="creative-effect-name" aria-label={creativeText(entry.title,locale)} data-primary onClick={()=>onOpen(entry.id)}>{creativeText(entry.title,locale)}</Card.Link>{entry.family==='shotcraft'&&<span className="creative-effect-category">{creativeText(entry.categoryTitle,locale)}</span>}</div>
   <div className="creative-card-action"><Button size="sm" variant="secondary" disabled={busy} onClick={event=>{event.stopPropagation();onUse(entry);}}>{ui('以此创作')}</Button></div>
  </Card>
 </motion.li>)}</ul>{limit<entries.length&&<div ref={tail} className="creative-load-sentinel" aria-hidden="true"/>}</>;
}
