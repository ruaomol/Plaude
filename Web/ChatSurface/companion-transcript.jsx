import React,{useLayoutEffect,useRef,useState} from 'react';
import {createRoot} from 'react-dom/client';
import {Markdown} from './markdown.jsx';
import {CodeToolGroup} from './code-tools.jsx';
import {ImageGeneration} from './image-generation.jsx';
import {RendererEnvironment} from './renderer-host.jsx';
import {ReferenceLocale} from './reference-locale.jsx';
import {setInterfaceLocale,ui} from './localization.mjs';
import {companionTool,companionThought,companionUsage,appendTranslationRows,assignReplyUsage} from './companion-protocol.mjs';
let update;
window.plaudeCompanionUpdate=snapshot=>{setInterfaceLocale(snapshot.locale||'zh-CN');update?.(snapshot);};
const post=(s,action,value='')=>window.webkit?.messageHandlers?.companion?.postMessage({action,value,sessionID:s.sessionID,generation:s.generation});
function App(){
  const [s,setSnapshot]=useState(null),[follow,setFollow]=useState(true),scroll=useRef(),pinned=useRef(true),session=useRef();
  useLayoutEffect(()=>{update=setSnapshot;window.webkit?.messageHandlers?.companion?.postMessage({action:'ready'});return()=>{update=undefined;};},[]);
  useLayoutEffect(()=>{if(!s)return;const root=document.documentElement;root.dataset.mode=s.dark?'dark':'light';root.dataset.surface='companion';root.dataset.reducedMotion=String(Boolean(s.reducedMotion));root.style.colorScheme=s.dark?'dark':'light';if(session.current!==s.sessionID){session.current=s.sessionID;pinned.current=true;setFollow(true);}if(pinned.current&&scroll.current)scroll.current.scrollTop=scroll.current.scrollHeight;},[s]);
  useLayoutEffect(()=>{document.documentElement.dataset.companionCompact=String(Boolean(s?.compact));if(!s?.compact||!scroll.current)return;const report=()=>window.webkit?.messageHandlers?.companion?.postMessage({action:'height',value:String(scroll.current.scrollHeight),messageID:s.items?.at(-1)?.id,sessionID:s.sessionID,generation:s.generation});const observer=new ResizeObserver(report);observer.observe(scroll.current);report();return()=>observer.disconnect();},[s]);
  if(!s)return null;
  const action=(kind,value)=>post(s,kind,value),rows=appendTranslationRows(assignReplyUsage(s.items||[],s.usageSamples||[]),s.translations||[]);
  return <RendererEnvironment.Provider value={{dark:s.dark,reduced:s.reducedMotion,onAction:action}}><ReferenceLocale>
    <div className="companion-log" ref={scroll} onScroll={()=>{const n=scroll.current;pinned.current=n.scrollHeight-n.scrollTop-n.clientHeight<32;setFollow(pinned.current);}} role="log" aria-label={ui('对话记录')}>
      {rows.length===0?<div className="companion-empty"><span>{ui('小 C')}</span><p>{ui('说句话，或交给我一件事。')}</p></div>:rows.map(item=>{
        const copy=()=>post(s,'copyMessage',item.id);
        if(item.kind==='tool'&&item.widget?.type==='image_generation')return <ImageGeneration key={item.id} data={item.widget} onAction={action} reduced={s.reducedMotion} compact={s.compact}/>;
        if(item.kind==='tool'){const tool=companionTool(item);return <div className="companion-tool" key={item.id} title={tool.summary}><CodeToolGroup items={[tool]} locale={s.locale}/></div>;}
        if(item.kind==='thought')return <details className="companion-thought" key={item.id}><summary>{companionThought(item)||ui('思考过程')}</summary><Markdown text={item.text} dialect="thought" surface="popover"/></details>;
        if(item.kind==='notice')return <div className="companion-notice" key={item.id}>{item.text}</div>;
        return <article key={item.id} className={'companion-message '+(item.kind==='user'?'from-user':'from-c')} data-message-id={item.id} onDoubleClick={()=>{if(s.compact)post(s,'read',item.id);}}>
          {item.ephemeral&&<span className="companion-ephemeral">{ui('未计入对话')}</span>}
          {item.images?.length>0&&<div className="companion-images">{item.images.map(image=><button key={image.id} onClick={()=>post(s,'previewImage',image.id)} aria-label={ui('预览图片')}><img src={image.src} alt={ui('图片附件')}/></button>)}</div>}
          {item.text&&<Markdown text={item.text} dialect={item.kind==='user'?'human':'response'} streaming={item.pending===true} surface="popover" files={s.files||[]}/>}
          {item.error&&<p className="companion-error">{item.error}</p>}
          {!s.compact&&item.usage&&<div className="companion-usage" title={ui('本轮用量')}>{companionUsage(item.usage)} tok</div>}
          {!item.pending&&item.text&&<button className="companion-copy" onClick={copy} aria-label={ui('复制消息')}>{ui('复制')}</button>}
        </article>;
      })}
    </div>
    {!follow&&<button className="companion-latest" onClick={()=>{pinned.current=true;setFollow(true);scroll.current.scrollTo({top:scroll.current.scrollHeight,behavior:s.reducedMotion?'instant':'smooth'});}}>{ui('回到最新')}</button>}
  </ReferenceLocale></RendererEnvironment.Provider>;
}
createRoot(document.getElementById('root')).render(<App/>);
