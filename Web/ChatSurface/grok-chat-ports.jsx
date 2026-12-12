import React,{createContext,useContext} from 'react';
import {ui} from './localization.mjs';

// Only a React body/author slot crosses the original presentation closure.
// Session/RPC/file authority stays in AppStore and the existing renderer.
export const GrokMessageSlot=createContext(null);
export const useMessageName=()=>useContext(GrokMessageSlot)?.name||'';
export const useMessageAuthor=()=>useContext(GrokMessageSlot)?.author||null;
export const useMessageIntl=()=>({_ : descriptor=>ui(({ixkTse:'同事','4gj+eZ':'回复',IypfSa:'附件','/4aXfy':'你的消息'})[descriptor.id]||'回复')});
export function NativeMessageAuthor({id}){const author=useMessageAuthor();return author?<div id={id} className="grok-native-author">{author}</div>:null;}
export function NativeMessageBody(){return useContext(GrokMessageSlot)?.body||null;}
export function NativeUserBody({id}){return <div id={id} className="sand-message-content" dir="auto"><NativeMessageBody/></div>;}
export function NativeMessageText({as:Tag='span',size,...props}){return <Tag {...props}/>;}
