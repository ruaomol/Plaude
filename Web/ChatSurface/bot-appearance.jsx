import React,{useLayoutEffect,useState} from 'react';
import {createRoot} from 'react-dom/client';
import {BotAvatar} from './bot-avatar.jsx';
import {ACCESSORIES,canonicalAccessory} from './bot-appearance-model.mjs';

let deliver;
const bridge=(action,value='')=>window.webkit?.messageHandlers?.botAppearance?.postMessage({action,value,nonce:window.plaudeAppearanceToken});
window.plaudeBotAppearanceUpdate=value=>deliver?.(value);
const accessories=Object.keys(ACCESSORIES);
const rows=[accessories.slice(0,5),accessories.slice(5,10),accessories.slice(10)];
function App(){
 const [s,set]=useState(null);
 useLayoutEffect(()=>{deliver=set;bridge('ready');return()=>{deliver=undefined;};},[]);
 useLayoutEffect(()=>{
  if(!s)return;
  const root=document.documentElement;
  root.lang=s.locale||'zh-CN';
  root.dataset.dark=String(!!s.dark);
  root.dataset.reduced=String(!!s.reduced);
 },[s?.locale,s?.dark,s?.reduced]);
 if(!s)return null;
 const shape=canonicalAccessory(s.shape);
 const label=value=>s.labels?.[value]||ACCESSORIES[value];
 return <section className="appearance-picker" data-compact={s.compact?'true':undefined} aria-label={s.title||'更换形象'}>
  <header><span className="appearance-tab">Bot</span><button className="appearance-reset" disabled={s.disabled||!s.canReset} onClick={()=>bridge('reset')}>{s.resetLabel||'重置'}</button></header>
  <div className="appearance-shapes" role="group" aria-label={s.shapeLabel||'同事形象'}>{rows.map((row,i)=><div key={i} className="appearance-shape-row">{row.map(accessory=><button key={accessory} className="appearance-shape" aria-label={label(accessory)} aria-pressed={shape===accessory} disabled={s.disabled} onClick={()=>bridge('shape',accessory)}>
   <BotAvatar shape={accessory} framing="compact" reduced={s.reduced} paused enter={false}/>
  </button>)}</div>)}</div>
 </section>;
}
createRoot(document.getElementById('root')).render(<App/>);
