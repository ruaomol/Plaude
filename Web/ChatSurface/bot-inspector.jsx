import React,{useLayoutEffect,useRef,useState} from 'react';
import {createRoot} from 'react-dom/client';
import {GrokInspectorSection,GrokInspectorCard,GrokInspectorRow,inspectorStyles} from '@grok/inspector';
import {grokStyles} from '@grok/primitives';
import {setInterfaceLocale,ui} from './localization.mjs';
const send=(s,action,extra={})=>window.webkit?.messageHandlers.botInspector.postMessage({action,documentID:window.plaudeInspectorDocument,owner:s?.owner,botID:s?.botID,revision:s?.revision,...extra});
function App(){
 const [s,set]=useState(null),root=useRef(),latest=useRef();latest.current=s;
 useLayoutEffect(()=>{window.plaudeInspectorUpdate=value=>{setInterfaceLocale(value.locale);document.documentElement.dataset.mode=value.dark?'dark':'light';document.documentElement.dataset.reduced=String(!!value.reduced);set(value);};send(null,'ready');return()=>delete window.plaudeInspectorUpdate;},[]);
 useLayoutEffect(()=>{const observer=new ResizeObserver(()=>{const height=Math.ceil(root.current?.getBoundingClientRect().height||0);if(height)send(latest.current,'height',{height});});observer.observe(root.current);return()=>observer.disconnect();},[]);
 if(!s)return <main ref={root}/>;
 const row=(id,title,detail,icon,disabled=false)=><GrokInspectorRow key={id} id={id} paneKey={id} title={ui(title)} meta={<span className="inspector-row-preview">{detail}</span>} icon={icon} wrap="title-and-meta" isDisabled={disabled} onOpen={()=>send(s,id)}/>;
 return <main ref={root} className="grok-inspector grok-call-ui"><style>{grokStyles+'\n'+inspectorStyles}</style>
  <GrokInspectorSection heading={ui('资料')} headingId="inspector-profile"><GrokInspectorCard labelledBy="inspector-profile">
   {row('role','职责',s.role||ui('添加职责'),'user')}
   {row('instructions','工作约定',s.instructions||ui('添加工作约定'),'file-text')}
   {row('piModel','聊天模型',s.piModel||ui('跟随对话模型'),'sparkles')}
  </GrokInspectorCard></GrokInspectorSection>
  <GrokInspectorSection heading={ui('记忆')} headingId="inspector-memory"><GrokInspectorCard labelledBy="inspector-memory">
   {row('memory','记忆',s.memoryLoading?ui('正在加载…'):!s.memoryReady?ui('重新加载'):s.memory||ui('暂无记忆'),'brain',s.memoryLoading)}
  </GrokInspectorCard></GrokInspectorSection>
  <GrokInspectorSection heading={ui('产物')} headingId="inspector-files"><GrokInspectorCard labelledBy="inspector-files">
   {row('artifacts','产物',ui('查看全部文件'),'folder')}
  </GrokInspectorCard></GrokInspectorSection>
 </main>;
}
createRoot(document.getElementById('root')).render(<App/>);
