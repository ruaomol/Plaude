import React,{useState} from 'react';
import {GrokCallReceipt} from '@grok/receipt';
import {ui} from './localization.mjs';
import {botCallTime,botCallTranscript} from './bot-call-record-model.mjs';

export function BotCallRecord({record,bots=[],reduced=false}){
 const [open,setOpen]=useState(false);
 // The live island already owns captions and controls. The chat receives one
 // compact record after the native call owner has actually ended this lifetime.
 if(!Number.isFinite(record.endedAt))return null;
 const entries=botCallTranscript(record);
 return <section className="bot-call-lane grok-call-ui" data-call-record={record.id} data-call-lifetime={record.lifetime} data-reduced={reduced} aria-label={ui('语音通话')}>
  <div className="bot-call-record" data-open={open}><GrokCallReceipt title={ui('语音聊天')} duration={botCallTime(record)} expanded={open} onToggle={()=>setOpen(value=>!value)} turns={open?entries.map(entry=>({id:entry.id,speaker:entry.role,text:entry.text,atMs:entry.atMs||record.startedAt})):[]} startedAtMs={record.startedAt}/></div>
 </section>;
}
