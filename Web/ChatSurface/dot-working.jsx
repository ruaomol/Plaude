import React,{useId,useLayoutEffect,useState} from 'react';
import {Working} from '../../Resources/Reference/Pots/src/gateway/working.ts';
import {Icon} from './reference-compat.jsx';
import {ToolRow,Thumbnails} from './activity-timeline.jsx';
import {dotWorkCaption} from './dot-rows.mjs';
import {getIntl,ui} from './localization.mjs';

// Pots owns the lifetime of the typing sign. Once Pi starts sending steps
// they own the same bubble and stop the sign immediately.
function Typing({place,at,label}) {
  const [shown,setShown]=useState(false);
  useLayoutEffect(()=>{
    let mounted=true;
    const working=new Working({print:()=>{},sign:()=>({
      every:60000,
      async show(_,signal){if(mounted&&!signal.aborted)setShown(true);},
      async stop(){if(mounted)setShown(false);}
    })});
    working.start(place,at);
    return ()=>{mounted=false;working.close();};
  },[place,at]);
  return shown?<span className="dot-typing" role="status" aria-label={label}><i/><i/><i/></span>:null;
}

export function DotWorking({row,snapshot,turnID,files}) {
  const {items,live,quiet}=row;
  const [open,setOpen]=useState(false),[visited,setVisited]=useState(false),detailID=useId();
  const {dotMascot,sessionID,locale}=snapshot;
  const tools=items.filter(item=>item.kind==='tool');
  const failed=tools.some(item=>item.status==='failed');
  const title=live?dotWorkCaption(items,locale):!tools.length?ui('思考过程'):
    getIntl(locale).formatMessage({defaultMessage:'{count, plural, one {# step} other {# steps}}'},{count:tools.length});
  return <section className="dot-work" data-live={!!live} data-quiet={quiet&&!open} data-open={open}>
    {!items.length?<Typing place={sessionID} at={turnID} label={title}/>:
      <button type="button" className="dot-work-toggle" aria-expanded={open} aria-controls={detailID} onClick={()=>{setVisited(true);setOpen(value=>!value);}}>
        {live&&dotMascot?<img className="dot-thinking-face" src={dotMascot} alt=""/>:
          <Icon name={tools.length?'Checklist':'History'} customSize={15}/>}
        <span aria-live="polite">{title}</span>
        {failed&&<span className="dot-work-failure">{ui('失败')}</span>}
        <Icon name="CaretDown" customSize={12}/>
      </button>}
    {items.length>0&&<div id={detailID} className="dot-work-steps" aria-hidden={!open} inert={!open}>
      <div>{visited&&<>
        {items.map((item,i)=><ToolRow key={item.id} item={item} first={i===0} last={i===items.length-1} active={live&&i===items.length-1} animateThoughtText={false}/>)}
        {files.some(file=>file.thumbnail)&&<Thumbnails files={files}/>}
      </>}</div>
    </div>}
  </section>;
}
