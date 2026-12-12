import {TaskPanel} from './task-panel.jsx';
import {QuestionDock} from './question-dock.jsx';
import {setInterfaceLocale} from './localization.mjs';
import {ReferenceLocale} from './reference-locale.jsx';
import React,{useState,useLayoutEffect} from 'react';
import {createRoot} from 'react-dom/client';
let update;
const pendingDecisions=new Map();
window.plaudeControlResult=result=>{const pending=pendingDecisions.get(result.token);if(!pending)return;pendingDecisions.delete(result.token);result.success?pending.resolve():pending.reject(new Error(result.error));};
const confirmQuestion=(form,replies)=>new Promise((resolve,reject)=>{const token=crypto.randomUUID();pendingDecisions.set(token,{resolve,reject});bridge('questionAnswers',form.itemID,{token,sessionID:form.sessionID,requestID:form.requestID,replies});});
const questionHeight=height=>bridge('height',String(height));
const questionDraft=(form,draft)=>bridge('questionDraft',form.itemID,{sessionID:form.sessionID,requestID:form.requestID,draft});
const bridge=(action,value='',extra={})=>window.webkit?.messageHandlers?.sidebar?.postMessage({action,value,...extra});
window.plaudeSidebarUpdate=snapshot=>{setInterfaceLocale(snapshot.locale||'zh-CN');update?.(snapshot);};
window.addEventListener('error',e=>bridge('rendererError',e.message));
window.addEventListener('unhandledrejection',e=>bridge('rendererError',String(e.reason)));
function App(){const[snapshot,setSnapshot]=useState(null);useLayoutEffect(()=>{update=setSnapshot;bridge('ready');return()=>{update=undefined;};},[]);useLayoutEffect(()=>{if(!snapshot)return;const doc=document.documentElement;doc.dataset.mode=snapshot.dark?'dark':'light';doc.dataset.reduceMotion=String(Boolean(snapshot.reducedMotion));doc.dataset.reducedMotion=String(Boolean(snapshot.reducedMotion));doc.dataset.scene=snapshot.scene;doc.style.colorScheme=snapshot.dark?'dark':'light';},[snapshot?.dark,snapshot?.reducedMotion,snapshot?.scene]);if(!snapshot)return null;return snapshot.scene==='question'?<QuestionDock snapshot={snapshot} onSubmit={confirmQuestion} onHeight={questionHeight} onDraft={questionDraft}/>:snapshot.scene==='activity'?<TaskPanel snapshot={snapshot} onAction={bridge}/>:null;}
createRoot(document.getElementById('root')).render(<ReferenceLocale><App/></ReferenceLocale>);
